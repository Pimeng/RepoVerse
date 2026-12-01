//! Lazy historical directories, object metrics and temporal city frames.

mod changes;
mod path;
pub(crate) use path::build as build_path;
mod search;

use std::{
    collections::{BTreeMap, VecDeque},
    sync::Arc,
};

use repoverse_core::{
    Bytes, ChangeKind, CodeEntry, CodeSnapshot, EntryKind, Error, ObjectId, Repository, Result,
    TreeOptions,
};
use repoverse_git::{Cancellation, GitRepository};
use repoverse_layout::city::{CityInput, CityLot, layout_city};

use crate::{index::IndexLocation, inspection::validate_path};

pub use path::{CodePath, CodePathQuery};
pub use search::{CodeSearch, CodeSearchHit, CodeSearchQuery};

/// Maximum number of real lots transferred to Godot per directory page.
pub const CITY_PAGE_SIZE: usize = 1024;
const TREE_LIMIT: usize = 1_000_000;

/// A directory at a precise commit, optionally shown against another exact version.
pub struct CodeWorldQuery {
    /// Old version for temporal layers or the previously presented playback frame.
    pub from: Option<ObjectId>,
    /// Version whose directory will become the current working set.
    pub to: ObjectId,
    /// Raw root-relative directory path. An empty path selects the root.
    pub directory: Bytes,
    /// First visible lot in bytewise path order.
    pub offset: usize,
    /// Enables persistent temporal comparison presentation.
    pub comparison: bool,
}

/// One city lot and the original Git entries usable by the preview and diff viewers.
pub struct CodeLot {
    /// Raw path within the displayed directory on this side of a move.
    pub path: Bytes,
    /// New-side metadata, including a rename destination outside the displayed directory.
    pub new: Option<CodeEntry>,
    /// Old-side metadata, including a rename source outside the displayed directory.
    pub old: Option<CodeEntry>,
    /// Git classification. None identifies an unchanged entry.
    pub change: Option<ChangeKind>,
    /// Number of affected descendant files, or one for a changed file.
    pub changes: usize,
    /// Deterministic coordinates shared by the two versions.
    pub lot: CityLot,
    /// Old-side height using the same metric encoding as the right-hand city.
    pub old_height: f32,
}

/// Bounded city frame. Counts cover immediate children, including off-page children.
pub struct CodeFrame {
    /// Current pinned commit and its root tree.
    pub snapshot: Arc<CodeSnapshot>,
    /// Pinned comparison base or previously displayed version.
    pub from: Option<Arc<CodeSnapshot>>,
    /// Requested raw directory path.
    pub directory: Bytes,
    /// First visible index in the union of both sides.
    pub offset: usize,
    /// Number of union entries before paging.
    pub total: usize,
    /// Number of files, symbolic links and gitlinks in the current directory.
    pub files: usize,
    /// Number of immediate directories in the current directory.
    pub directories: usize,
    /// Number of distinct changed leaves under this directory.
    pub changed_files: usize,
    /// True when both endpoints were explicitly selected for comparison.
    pub comparison: bool,
    /// Bounded window of lots.
    pub entries: Vec<CodeLot>,
}

type Listing = BTreeMap<Vec<u8>, CodeEntry>;

struct Directory {
    commit: ObjectId,
    path: Bytes,
    entries: Listing,
}

/// All mutable code data belongs to a single repository epoch and background worker.
#[derive(Default)]
pub(crate) struct CodeCache {
    heads: VecDeque<Arc<CodeSnapshot>>,
    active: Option<Directory>,
    delta: Option<changes::Delta>,
    search: Option<search::SearchIndex>,
}

impl CodeCache {
    fn head(&mut self, repo: &GitRepository, commit: &ObjectId) -> Result<Arc<CodeSnapshot>> {
        if let Some(snapshot) = self
            .heads
            .iter()
            .find(|snapshot| snapshot.commit == *commit)
        {
            return Ok(snapshot.clone());
        }
        let snapshot = Arc::new(repo.code_snapshot(commit)?);
        if self.heads.len() == 16 {
            self.heads.pop_front();
        }
        self.heads.push_back(snapshot.clone());
        Ok(snapshot)
    }

    fn directory(
        &mut self,
        repo: &GitRepository,
        snapshot: &CodeSnapshot,
        directory: &Bytes,
        cancel: &Cancellation,
    ) -> Result<Directory> {
        if self
            .active
            .as_ref()
            .is_some_and(|active| active.commit == snapshot.commit && active.path == *directory)
        {
            return Ok(self.active.take().expect("matched active directory"));
        }
        let mut tree = Some(snapshot.root_tree.clone());
        if !directory.as_slice().is_empty() {
            validate_path(directory)?;
            // Drilling from a district to one of its immediate children needs no ancestor walk.
            if let Some(active) = self.active.as_ref().filter(|active| {
                active.commit == snapshot.commit
                    && active.path.as_slice() == parent(directory.as_slice())
            }) {
                tree = active
                    .entries
                    .get(directory.as_slice())
                    .filter(|e| e.kind == EntryKind::Tree)
                    .map(|e| e.id.clone());
            } else {
                for name in directory.as_slice().split(|b| *b == b'/') {
                    cancel.check()?;
                    let Some(id) = tree else { break };
                    tree = repo
                        .tree(id.as_str(), TreeOptions::default())?
                        .entries
                        .into_iter()
                        .find(|entry| {
                            entry.kind == EntryKind::Tree && entry.path.as_slice() == name
                        })
                        .map(|entry| entry.id);
                }
            }
        }
        let mut entries = Listing::new();
        if let Some(tree) = tree {
            let page = repo.code_entries(&tree, directory.as_slice(), false, 0, TREE_LIMIT)?;
            check_complete(page.total, page.entries.len())?;
            for (index, entry) in page.entries.into_iter().enumerate() {
                if index % 512 == 0 {
                    cancel.check()?;
                }
                entries.insert(entry.path.as_slice().to_vec(), entry);
            }
        }
        Ok(Directory {
            commit: snapshot.commit.clone(),
            path: directory.clone(),
            entries,
        })
    }

    pub(crate) fn frame(
        &mut self,
        repo: &GitRepository,
        query: &CodeWorldQuery,
        index: &IndexLocation,
        cancel: &Cancellation,
        progress: &impl Fn(u8),
    ) -> Result<CodeFrame> {
        let snapshot = self.head(repo, &query.to)?;
        let from = query
            .from
            .as_ref()
            .map(|id| self.head(repo, id))
            .transpose()?;
        let mut active = self.directory(
            repo,
            from.as_deref().unwrap_or(&snapshot),
            &query.directory,
            cancel,
        )?;
        progress(35);
        let mut changes = changes::PageChanges::default();
        if let Some(from) = &from
            && from.root_tree != snapshot.root_tree
        {
            if !self
                .delta
                .as_ref()
                .is_some_and(|d| d.from == from.commit && d.to == snapshot.commit)
            {
                self.delta = Some(changes::Delta::new(repo, &from.commit, &snapshot.commit)?);
            }
            let delta = self.delta.as_ref().expect("installed delta");
            changes = delta.apply(&mut active, repo, index, &snapshot.object_format, cancel)?;
        }
        active.commit = snapshot.commit.clone();
        progress(75);
        let page = changes.page(&active, query.offset, from.is_some(), cancel)?;
        let inputs: Vec<_> = page
            .rows
            .iter()
            .map(|row| {
                let entry = row
                    .new
                    .as_ref()
                    .filter(|e| parent(e.path.as_slice()) == query.directory.as_slice())
                    .or(row.old.as_ref())
                    .expect("visible side");
                CityInput {
                    path: &row.path,
                    directory: entry.kind == EntryKind::Tree,
                    bytes: entry.size,
                }
            })
            .collect();
        let lots = layout_city(&inputs, || cancel.is_canceled()).ok_or(Error::Canceled)?;
        let entries = page
            .rows
            .into_iter()
            .zip(lots)
            .map(|(row, lot)| CodeLot {
                old_height: row.old.as_ref().map_or(0., |e| {
                    repoverse_layout::city::city_height(e.kind == EntryKind::Tree, e.size)
                }),
                path: Bytes::new(row.path),
                old: row.old,
                new: row.new,
                change: row.kind,
                changes: row.changes,
                lot,
            })
            .collect();
        self.active = Some(active);
        Ok(CodeFrame {
            snapshot,
            from,
            directory: query.directory.clone(),
            offset: page.offset,
            total: page.total,
            files: page.files,
            directories: page.directories,
            changed_files: changes.file_count,
            comparison: query.comparison,
            entries,
        })
    }
}

fn parent(raw: &[u8]) -> &[u8] {
    raw.iter()
        .rposition(|b| *b == b'/')
        .map_or(&[], |i| &raw[..i])
}

fn check_complete(total: usize, read: usize) -> Result<()> {
    if total != read {
        return Err(Error::LimitExceeded {
            resource: "indexed code entries",
            limit: TREE_LIMIT as u64,
        });
    }
    Ok(())
}
