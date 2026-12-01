use std::{
    collections::{BTreeMap, VecDeque},
    sync::Arc,
};

use repoverse_core::{Bytes, Diff, Error, FileChange, ObjectId, Result};
use repoverse_git::Cancellation;

const FILE_LIMIT: usize = 20_000;
const PATH_BUDGET: usize = 8 * 1024 * 1024;
const PAGE_SIZE: usize = 64;

#[derive(Clone, PartialEq)]
pub(crate) struct InspectionKey(pub Option<ObjectId>, pub ObjectId);

/// One bounded page of immediate children in the change hierarchy.
pub struct InspectionPage {
    /// Explicit parent of the comparison. Roots use the empty tree.
    pub from: Option<ObjectId>,
    /// Commit being inspected.
    pub to: ObjectId,
    /// Directory path bytes, or empty for the root.
    pub directory: Bytes,
    /// Offset of the first child in this page, or absent for an exact file lookup.
    pub offset: Option<usize>,
    /// Total immediate children in the bounded hierarchy.
    pub child_count: usize,
    /// Children that fit on this page.
    pub children: Vec<InspectionEntry>,
    summary: Arc<InspectionSummary>,
}

impl InspectionPage {
    /// Total files changed between the explicit comparison endpoints.
    pub fn file_count(&self) -> usize {
        self.summary.total
    }

    /// Files retained in the bounded hierarchy.
    pub fn retained_files(&self) -> usize {
        self.summary.diff.changes.len()
    }

    /// Git's aggregate text additions, text deletions, and binary file count.
    pub fn stats(&self) -> (u64, u64, usize) {
        self.summary.stats
    }

    /// Returns the original change for an entry in the page.
    pub fn change(&self, index: usize) -> Option<&FileChange> {
        self.summary.diff.changes.get(index)
    }
}

/// A visible directory or one real Git change.
pub enum InspectionEntry {
    /// Directory with its raw path and the number of retained files below it.
    Directory { path: Bytes, files: usize },
    /// Change at its original index in Git's Diff result.
    File(usize),
}

struct InspectionSummary {
    diff: Arc<Diff>,
    total: usize,
    stats: (u64, u64, usize),
}

#[derive(Default)]
pub(crate) struct InspectionCache {
    // A small normal Inspector response can be shared with its 3D counterpart.
    legacy: Option<(InspectionKey, Arc<Diff>)>,
    summaries: VecDeque<(InspectionKey, Arc<InspectionSummary>)>,
}

impl InspectionCache {
    pub fn contains(&self, key: &InspectionKey) -> bool {
        self.summaries.iter().any(|(saved, _)| saved == key)
    }

    pub fn regular_summary(
        &mut self,
        key: InspectionKey,
        load: impl FnOnce() -> Result<Diff>,
    ) -> Result<Arc<Diff>> {
        if let Some((_, diff)) = self.legacy.as_ref().filter(|(saved, _)| *saved == key) {
            return Ok(diff.clone());
        }
        let diff = Arc::new(load()?);
        if diff.changes.len() <= FILE_LIMIT && path_storage(&diff) <= PATH_BUDGET {
            self.legacy = Some((key, diff.clone()));
        }
        Ok(diff)
    }

    pub fn page(
        &mut self,
        key: InspectionKey,
        directory: Bytes,
        offset: Option<usize>,
        load: impl FnOnce() -> Result<Diff>,
        cancel: &Cancellation,
        progress: impl Fn(u8),
    ) -> Result<InspectionPage> {
        if !directory.as_slice().is_empty() {
            validate_path(&directory)?;
        }
        let summary =
            if let Some(index) = self.summaries.iter().position(|(saved, _)| *saved == key) {
                self.summaries.remove(index).expect("cached inspection").1
            } else {
                let mut diff = match self.legacy.as_ref().filter(|(saved, _)| *saved == key) {
                    Some((_, diff)) => diff.clone(),
                    None => Arc::new(load()?),
                };
                progress(70);
                let total = diff.changes.len();
                let mut stats = (0u64, 0u64, 0);
                let mut bytes = 0usize;
                let mut retained = 0;
                for (index, change) in diff.changes.iter().enumerate() {
                    if index % 256 == 0 {
                        cancel.check()?;
                    }
                    stats.0 = stats.0.saturating_add(change.additions.unwrap_or(0));
                    stats.1 = stats.1.saturating_add(change.deletions.unwrap_or(0));
                    stats.2 += usize::from(change.binary);
                    bytes = bytes.saturating_add(change_path_storage(change));
                    if index < FILE_LIMIT && bytes <= PATH_BUDGET {
                        retained += 1;
                    }
                }
                if retained < total {
                    // A summary above the retention limit is never shared with the ordinary Inspector.
                    let diff = Arc::get_mut(&mut diff).expect("uncached large diff");
                    diff.changes.truncate(retained);
                    diff.changes.shrink_to_fit();
                }
                Arc::new(InspectionSummary { diff, total, stats })
            };
        self.summaries.push_back((key.clone(), summary.clone()));
        if self.summaries.len() > 2 {
            self.summaries.pop_front();
        }
        progress(88);
        page(key, directory, offset, summary, cancel)
    }
}

fn page(
    key: InspectionKey,
    directory: Bytes,
    offset: Option<usize>,
    summary: Arc<InspectionSummary>,
    cancel: &Cancellation,
) -> Result<InspectionPage> {
    let Some(start) = offset else {
        let mut found = None;
        for (index, change) in summary.diff.changes.iter().enumerate() {
            if index % 256 == 0 {
                cancel.check()?;
            }
            if change
                .new
                .as_ref()
                .or(change.old.as_ref())
                .is_some_and(|side| side.path == directory)
            {
                found = Some(index);
                break;
            }
        }
        if found.is_none() && summary.diff.changes.len() < summary.total {
            let (resource, limit) = if summary.diff.changes.len() == FILE_LIMIT {
                ("retained inspection changes", FILE_LIMIT)
            } else {
                ("retained inspection path bytes", PATH_BUDGET)
            };
            return Err(Error::LimitExceeded {
                resource,
                limit: limit as u64,
            });
        }
        return Ok(InspectionPage {
            from: key.0,
            to: key.1,
            directory,
            offset,
            child_count: usize::from(found.is_some()),
            children: found.into_iter().map(InspectionEntry::File).collect(),
            summary,
        });
    };
    // Directory names sort ahead of files. The boolean also distinguishes a deleted
    // file from a directory created at the same path.
    let mut children = BTreeMap::new();
    for (index, change) in summary.diff.changes.iter().enumerate() {
        if index % 256 == 0 {
            cancel.check()?;
        }
        let Some(side) = change.new.as_ref().or(change.old.as_ref()) else {
            return Err(Error::InvalidData("change without a path".into()));
        };
        let raw = side.path.as_slice();
        let relative = if directory.as_slice().is_empty() {
            raw
        } else if let Some(rest) = raw
            .strip_prefix(directory.as_slice())
            .and_then(|rest| rest.strip_prefix(b"/"))
        {
            rest
        } else {
            continue;
        };
        if let Some(slash) = relative.iter().position(|byte| *byte == b'/') {
            *children.entry((false, &relative[..slash], 0)).or_insert(0) += 1;
        } else {
            children.insert((true, relative, index), 0);
        }
    }
    let child_count = children.len();
    let children = children
        .into_iter()
        .skip(start)
        .take(PAGE_SIZE)
        .map(|((is_file, name, index), files)| {
            if is_file {
                return InspectionEntry::File(index);
            }
            let mut raw_path = directory.as_slice().to_vec();
            if !raw_path.is_empty() {
                raw_path.push(b'/');
            }
            raw_path.extend_from_slice(name);
            InspectionEntry::Directory {
                path: Bytes::new(raw_path),
                files,
            }
        })
        .collect();
    Ok(InspectionPage {
        from: key.0,
        to: key.1,
        directory,
        offset,
        child_count,
        children,
        summary,
    })
}

fn path_storage(diff: &Diff) -> usize {
    diff.changes.iter().map(change_path_storage).sum()
}

fn change_path_storage(change: &FileChange) -> usize {
    change
        .old
        .iter()
        .chain(&change.new)
        .map(|side| side.path.as_slice().len())
        .sum()
}

pub(crate) fn validate_path(path: &Bytes) -> Result<()> {
    let raw = path.as_slice();
    if raw.len() > 64 * 1024
        || raw.contains(&0)
        || raw
            .split(|byte| *byte == b'/')
            .any(|segment| matches!(segment, b"" | b"." | b".."))
    {
        return Err(Error::InvalidInput(
            "invalid repository-relative file path".into(),
        ));
    }
    Ok(())
}
