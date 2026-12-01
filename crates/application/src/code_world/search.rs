use repoverse_core::{Bytes, CodeEntry, CodeSnapshot, ObjectId, Repository, Result};
use repoverse_git::{Cancellation, GitRepository};
use std::collections::HashMap;
use std::sync::Arc;

use super::{CITY_PAGE_SIZE, CodeCache, TREE_LIMIT, check_complete, parent};

/// Full historical path search with extension and inclusive blob size limits.
pub struct CodeSearchQuery {
    /// Exact selected commit.
    pub commit: ObjectId,
    /// Case-insensitive substring in the full path.
    pub text: String,
    /// Optional ASCII extension, with or without a leading dot.
    pub extension: String,
    /// Minimum known file size in bytes.
    pub min: Option<u64>,
    /// Maximum known file size in bytes.
    pub max: Option<u64>,
    /// First result to return.
    pub offset: usize,
}

/// A path and its exact directory-page location.
pub struct CodeSearchHit {
    /// Raw code entry with original object identity.
    pub entry: CodeEntry,
    /// Directory to open.
    pub directory: Bytes,
    /// Starting offset of its city page.
    pub page: usize,
}

/// Bounded search results over all paths in one pinned Git tree.
pub struct CodeSearch {
    /// Commit and tree against which the results were evaluated.
    pub snapshot: Arc<CodeSnapshot>,
    /// Number of matching paths before paging.
    pub total: usize,
    /// Search result offset.
    pub offset: usize,
    /// Real file count in the searched tree, including symbolic links and gitlinks.
    pub files: usize,
    /// Real directory entries in the searched tree, excluding the implicit root.
    pub directories: usize,
    /// Up to 64 matching rows.
    pub entries: Vec<CodeSearchHit>,
    /// True for counts covering the entire snapshot, false for an exact lookup in one directory.
    pub full_tree: bool,
}

pub(super) struct SearchIndex {
    root: ObjectId,
    entries: Vec<(CodeEntry, usize)>,
    directories: usize,
}

impl CodeCache {
    pub(crate) fn search(
        &mut self,
        repo: &GitRepository,
        q: &CodeSearchQuery,
        cancel: &Cancellation,
    ) -> Result<CodeSearch> {
        let snapshot = self.head(repo, &q.commit)?;
        if self
            .search
            .as_ref()
            .is_none_or(|s| s.root != snapshot.root_tree)
        {
            let page = repo.code_entries(&snapshot.root_tree, &[], true, 0, TREE_LIMIT)?;
            check_complete(page.total, page.entries.len())?;
            let mut entries = page.entries;
            entries.sort_unstable_by(|a, b| a.path.as_slice().cmp(b.path.as_slice()));
            let mut counts = HashMap::new();
            let mut rows = Vec::with_capacity(entries.len());
            let mut directories = 0;
            for (i, entry) in entries.into_iter().enumerate() {
                if i % 512 == 0 {
                    cancel.check()?;
                }
                let dir = parent(entry.path.as_slice());
                let index = counts.entry(dir.to_vec()).or_insert(0);
                let page = *index / CITY_PAGE_SIZE * CITY_PAGE_SIZE;
                *index += 1;
                directories += usize::from(entry.kind == repoverse_core::EntryKind::Tree);
                rows.push((entry, page));
            }
            self.search = Some(SearchIndex {
                root: snapshot.root_tree.clone(),
                entries: rows,
                directories,
            });
        }
        let search = self.search.as_ref().expect("prepared search index");
        let text = q.text.to_lowercase();
        let extension = q.extension.trim_start_matches('.').as_bytes();
        let mut total = 0;
        let mut entries = Vec::new();
        for (i, (entry, page)) in search.entries.iter().enumerate() {
            if i % 512 == 0 {
                cancel.check()?;
            }
            if (!extension.is_empty() && !entry.extension().eq_ignore_ascii_case(extension))
                || q.min
                    .is_some_and(|min| entry.size.is_none_or(|size| size < min))
                || q.max
                    .is_some_and(|max| entry.size.is_none_or(|size| size > max))
                || (!text.is_empty()
                    && !crate::display_text(entry.path.as_slice(), false)
                        .to_lowercase()
                        .contains(&text))
            {
                continue;
            }
            if total >= q.offset && entries.len() < 64 {
                entries.push(CodeSearchHit {
                    entry: entry.clone(),
                    directory: Bytes::from(parent(entry.path.as_slice())),
                    page: *page,
                });
            }
            total += 1;
        }
        Ok(CodeSearch {
            snapshot,
            total,
            offset: q.offset,
            entries,
            files: search.entries.len() - search.directories,
            directories: search.directories,
            full_tree: true,
        })
    }
}

impl CodeCache {
    pub(crate) fn locate(
        &mut self,
        repo: &GitRepository,
        commit: &ObjectId,
        path: &Bytes,
        cancel: &Cancellation,
    ) -> Result<CodeSearch> {
        crate::inspection::validate_path(path)?;
        let snapshot = self.head(repo, commit)?;
        let directory = Bytes::from(parent(path.as_slice()));
        if let Some(index) = self
            .search
            .as_ref()
            .filter(|index| index.root == snapshot.root_tree)
        {
            let hit = index
                .entries
                .binary_search_by(|(entry, _)| entry.path.as_slice().cmp(path.as_slice()))
                .ok()
                .map(|i| {
                    let (entry, page) = &index.entries[i];
                    CodeSearchHit {
                        entry: entry.clone(),
                        directory,
                        page: *page,
                    }
                });
            return Ok(CodeSearch {
                snapshot,
                total: usize::from(hit.is_some()),
                offset: 0,
                entries: hit.into_iter().collect(),
                files: index.entries.len() - index.directories,
                directories: index.directories,
                full_tree: true,
            });
        }
        let active = self.directory(repo, &snapshot, &directory, cancel)?;
        let mut entries = Vec::new();
        let mut directories = 0;
        for (i, entry) in active.entries.values().enumerate() {
            if i % 512 == 0 {
                cancel.check()?;
            }
            directories += usize::from(entry.kind == repoverse_core::EntryKind::Tree);
            if entry.path == *path {
                entries.push(CodeSearchHit {
                    entry: entry.clone(),
                    directory: directory.clone(),
                    page: i / CITY_PAGE_SIZE * CITY_PAGE_SIZE,
                });
            }
        }
        let files = active.entries.len() - directories;
        self.active = Some(active);
        Ok(CodeSearch {
            snapshot,
            total: entries.len(),
            offset: 0,
            entries,
            files,
            directories,
            full_tree: false,
        })
    }
}
