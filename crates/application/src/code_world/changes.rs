use std::collections::{BTreeMap, HashMap, HashSet};

use repoverse_core::{ChangeKind, CodeChange, CodeEntry, DiffSide, EntryKind, ObjectId, Result};
use repoverse_git::{Cancellation, GitRepository};

use super::{CITY_PAGE_SIZE, Directory, parent};
use crate::index::IndexLocation;

pub(super) struct Delta {
    pub from: ObjectId,
    pub to: ObjectId,
    changes: Vec<CodeChange>,
}

impl Delta {
    pub fn new(repo: &GitRepository, from: &ObjectId, to: &ObjectId) -> Result<Self> {
        Ok(Self {
            from: from.clone(),
            to: to.clone(),
            changes: repo.code_changes(from, to)?,
        })
    }

    pub fn apply(
        &self,
        active: &mut Directory,
        repo: &GitRepository,
        index: &IndexLocation,
        format: &str,
        cancel: &Cancellation,
    ) -> Result<PageChanges> {
        let dir = active.path.as_slice();
        let mut projection = PageChanges::default();
        let mut selected = Vec::new();
        let mut sizes = HashMap::new();
        let mut missing = HashSet::new();
        for (idx, change) in self.changes.iter().enumerate() {
            if idx % 256 == 0 {
                cancel.check()?;
            }
            let child = |side: Option<&DiffSide>| {
                let side = side.filter(|s| s.kind != EntryKind::Tree)?;
                immediate(dir, side.path.as_slice()).map(<[u8]>::to_vec)
            };
            let old_child = child(change.old.as_ref());
            let new_child = child(change.new.as_ref());
            if old_child.is_some() || new_child.is_some() {
                projection.file_count += 1;
                if new_child != old_child
                    && let Some(key) = &new_child
                {
                    *projection.counts.entry(key.clone()).or_default() += 1;
                }
                if let Some(key) = old_child {
                    *projection.counts.entry(key).or_default() += 1;
                }
            }
            let here = |side: &DiffSide| parent(side.path.as_slice()) == dir;
            let key = change
                .new
                .as_ref()
                .filter(|s| here(s))
                .or_else(|| change.old.as_ref().filter(|s| here(s)));
            let Some(key) = key else { continue };
            selected.push((key.path.as_slice(), change));
            for side in change
                .old
                .iter()
                .chain(&change.new)
                .filter(|s| matches!(s.kind, EntryKind::Blob | EntryKind::SymbolicLink))
            {
                if let Some(entry) = active
                    .entries
                    .get(side.path.as_slice())
                    .filter(|e| e.id == side.id)
                {
                    sizes.insert(side.id.clone(), entry.size);
                } else {
                    missing.insert(side.id.clone());
                }
            }
        }
        missing.retain(|id| !sizes.contains_key(id));
        let ids: Vec<_> = missing.into_iter().collect();
        if !ids.is_empty() {
            let fetched = index.blob_metrics(repo, format, &ids, cancel)?;
            sizes.extend(ids.into_iter().zip(fetched));
        }
        let entry = |side: &DiffSide| CodeEntry {
            path: side.path.clone(),
            id: side.id.clone(),
            mode: side.mode.clone(),
            kind: side.kind,
            size: sizes.get(&side.id).copied().flatten(),
        };
        // Remove every old side first so swapping paths cannot overwrite a pending deletion.
        for (_, change) in &selected {
            if let Some(old) = &change.old
                && parent(old.path.as_slice()) == dir
            {
                active.entries.remove(old.path.as_slice());
            }
        }
        for (idx, (key, change)) in selected.into_iter().enumerate() {
            if idx % 256 == 0 {
                cancel.check()?;
            }
            let old = change.old.as_ref().map(entry);
            let new = change.new.as_ref().map(entry);
            if let Some(new) = &new
                && parent(new.path.as_slice()) == dir
            {
                active
                    .entries
                    .insert(new.path.as_slice().to_vec(), new.clone());
            }
            let row = projection.rows.entry(key.to_vec()).or_insert_with(|| Row {
                path: key.to_vec(),
                new: None,
                old: None,
                kind: Some(change.kind),
                changes: 0,
            });
            if old.is_some() {
                row.old = old;
            }
            if new.is_some() {
                row.new = new;
            }
            if let (Some(before), Some(after)) = (&row.old, &row.new)
                && before.kind != after.kind
            {
                row.kind = Some(ChangeKind::TypeChanged);
            }
        }
        Ok(projection)
    }
}

// The first child below a scope, preserving raw bytes for unrelated-looking names.
fn immediate<'a>(dir: &[u8], path: &'a [u8]) -> Option<&'a [u8]> {
    let prefix = if dir.is_empty() {
        0
    } else {
        path.strip_prefix(dir)?.strip_prefix(b"/")?;
        dir.len() + 1
    };
    let rest = &path[prefix..];
    Some(&path[..prefix + rest.iter().position(|&b| b == b'/').unwrap_or(rest.len())])
}

#[derive(Clone)]
pub(super) struct Row {
    pub path: Vec<u8>,
    pub old: Option<CodeEntry>,
    pub new: Option<CodeEntry>,
    pub kind: Option<ChangeKind>,
    pub changes: usize,
}

#[derive(Default)]
pub(super) struct PageChanges {
    rows: BTreeMap<Vec<u8>, Row>,
    counts: HashMap<Vec<u8>, usize>,
    pub file_count: usize,
}

pub(super) struct Page {
    pub rows: Vec<Row>,
    pub total: usize,
    pub files: usize,
    pub directories: usize,
    pub offset: usize,
}

impl PageChanges {
    pub fn page(
        &self,
        active: &Directory,
        offset: usize,
        has_base: bool,
        cancel: &Cancellation,
    ) -> Result<Page> {
        // Merge the sparse deletion stream with the real target listing. Only clone metadata
        // for the visible page; most paths in a playback transition are untouched.
        let deleted = || {
            self.rows
                .iter()
                .filter(|(key, _)| !active.entries.contains_key(key.as_slice()))
        };
        let total = active.entries.len() + deleted().count();
        let offset = ((offset.min(total.saturating_sub(1))) / CITY_PAGE_SIZE) * CITY_PAGE_SIZE;
        let mut left = deleted().peekable();
        let mut right = active.entries.iter().peekable();
        let mut rows = Vec::with_capacity(CITY_PAGE_SIZE.min(total));
        let mut directories = 0;
        for i in 0..total {
            if i % 512 == 0 {
                cancel.check()?;
            }
            let shown = i >= offset && i - offset < CITY_PAGE_SIZE;
            let take_left = match (left.peek(), right.peek()) {
                (Some((a, _)), Some((b, _))) => a < b,
                (Some(_), None) => true,
                _ => false,
            };
            if take_left {
                let (key, row) = left.next().expect("deleted entry");
                if shown {
                    let mut row = row.clone();
                    row.changes = self.counts.get(key).copied().unwrap_or_default();
                    rows.push(row);
                }
            } else {
                let (key, entry) = right.next().expect("target entry");
                directories += usize::from(entry.kind == EntryKind::Tree);
                if shown {
                    let mut row = self.rows.get(key).cloned().unwrap_or_else(|| Row {
                        path: key.clone(),
                        new: Some(entry.clone()),
                        old: has_base.then(|| entry.clone()),
                        kind: None,
                        changes: 0,
                    });
                    row.changes = self.counts.get(key).copied().unwrap_or_default();
                    rows.push(row);
                }
            }
        }
        Ok(Page {
            rows,
            total,
            files: active.entries.len() - directories,
            directories,
            offset,
        })
    }
}
