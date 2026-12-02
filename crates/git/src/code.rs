use std::collections::HashMap;

use repoverse_core::{Bytes, CodeChange, CodeEntry, CodePage, EntryKind, Error, ObjectId, Result};

use crate::{
    GitRepository, batch, diff,
    process::{Input, METADATA_LIMIT, NULL_DEVICE, RECORD_LIMIT, check_limit, oid, record},
    repository::nul_fields,
    tree::parse_entry,
};

const MAX_ENTRIES: u64 = 1_000_000;
const PATH_LIMIT: u64 = 64 * 1024;

pub(crate) fn valid_path(path: &[u8]) -> bool {
    !path.contains(&0)
        && path
            .split(|&b| b == b'/')
            .all(|component| !matches!(component, b"" | b"." | b".."))
}

pub(crate) fn entries(
    repo: &GitRepository,
    tree: &ObjectId,
    prefix: &[u8],
    recursive: bool,
    offset: usize,
    limit: usize,
) -> Result<CodePage> {
    repo.require_full_id(tree)?;
    check_limit(prefix.len() as u64, PATH_LIMIT, "code directory path bytes")?;
    check_limit(limit as u64, MAX_ENTRIES, "code page entries")?;
    if !prefix.is_empty() && !valid_path(prefix) {
        return Err(Error::InvalidInput(
            "expected a repository-relative directory path".into(),
        ));
    }
    let mut prefix = prefix.to_vec();
    if !prefix.is_empty() {
        prefix.push(b'/');
    }
    let mut args = vec!["ls-tree", "--full-tree", "-z"];
    if recursive {
        args.extend(["-r", "-t"]);
    }
    args.extend([tree.as_str(), "--"]);
    let width = tree.as_str().len();
    let mut page = repo
        .git
        .run(
            "list code directory",
            &args,
            Input::None,
            &[],
            move |mut pipes| {
                let mut total = 0;
                let mut entries = Vec::new();
                let mut output_bytes = 0;
                let mut path_bytes = 0;
                while let Some(row) =
                    record(&mut pipes.output, 0, RECORD_LIMIT, "code tree record bytes")?
                {
                    total += 1;
                    output_bytes += row.len() as u64 + 1;
                    check_limit(total as u64, MAX_ENTRIES, "code tree entries")?;
                    check_limit(output_bytes, METADATA_LIMIT, "code tree listing bytes")?;
                    if total <= offset || entries.len() == limit {
                        continue;
                    }
                    let entry = parse_entry(&row)?;
                    let path = entry.path.as_slice();
                    if entry.id.as_str().len() != width
                        || !valid_path(path)
                        || (!recursive && path.contains(&b'/'))
                    {
                        return Err(Error::InvalidData(
                            "invalid code tree path or object ID".into(),
                        ));
                    }
                    let full_length = (prefix.len() + path.len()) as u64;
                    check_limit(full_length, PATH_LIMIT, "code path bytes")?;
                    // A deep raw prefix repeats for every returned sibling, even when
                    // ls-tree emits short names. Bound the materialized page as well.
                    path_bytes += full_length;
                    check_limit(path_bytes, METADATA_LIMIT, "code page path bytes")?;
                    let path = if prefix.is_empty() {
                        entry.path
                    } else {
                        Bytes::new([prefix.as_slice(), path].concat())
                    };
                    entries.push(CodeEntry {
                        path,
                        id: entry.id,
                        mode: entry.mode,
                        kind: entry.kind,
                        size: None,
                    });
                }
                Ok(CodePage { entries, total })
            },
        )?
        .value;

    let has_blob =
        |entry: &CodeEntry| matches!(entry.kind, EntryKind::Blob | EntryKind::SymbolicLink);
    let ids: Vec<_> = page
        .entries
        .iter()
        .filter(|entry| has_blob(entry))
        .map(|entry| entry.id.clone())
        .collect();
    let sizes = repo.blob_sizes(&ids)?;
    for (entry, size) in page
        .entries
        .iter_mut()
        .filter(|entry| has_blob(entry))
        .zip(sizes)
    {
        entry.size = size;
    }
    Ok(page)
}

impl GitRepository {
    /// Looks up uncompressed sizes without reading blob contents. Results follow input order.
    ///
    /// Duplicate objects share one query. A missing object has unknown size. A present
    /// object of an unexpected kind is a data error. Up to one million IDs are accepted.
    pub fn blob_sizes(&self, ids: &[ObjectId]) -> Result<Vec<Option<u64>>> {
        self.git.check_canceled()?;
        check_limit(ids.len() as u64, MAX_ENTRIES, "blob size queries")?;
        if ids.is_empty() {
            return Ok(Vec::new());
        }
        let mut indices = HashMap::new();
        let mut unique = Vec::new();
        let mut input = Vec::new();
        for (index, id) in ids.iter().enumerate() {
            if index % 1024 == 0 {
                self.git.check_canceled()?;
            }
            self.require_full_id(id)?;
            if let std::collections::hash_map::Entry::Vacant(slot) = indices.entry(id) {
                slot.insert(unique.len());
                unique.push(id.clone());
                input.extend_from_slice(id.as_str().as_bytes());
                input.push(0);
            }
        }
        let sizes = self
            .git
            .run(
                "read code blob sizes",
                &["cat-file", "--batch-check", "--buffer", "-Z"],
                Input::Bytes(input),
                &[],
                move |mut pipes| {
                    let mut sizes = Vec::with_capacity(unique.len());
                    for id in unique {
                        let size = match batch::header(&mut pipes.output, 0)? {
                            Some(header) if header.id == id && header.kind == "blob" => {
                                Some(header.size)
                            }
                            None => None,
                            Some(_) => {
                                return Err(Error::InvalidData(format!(
                                    "unexpected object in blob size response for {id}"
                                )));
                            }
                        };
                        sizes.push(size);
                    }
                    batch::require_eof(&mut pipes.output)?;
                    Ok(sizes)
                },
            )?
            .value;
        Ok(ids.iter().map(|id| sizes[indices[id]]).collect())
    }

    /// Reads changed trees and files between two full commit IDs without computing a patch
    /// or line statistics. Rename scores are reported only when Git detects a rename.
    pub fn code_changes(&self, from: &ObjectId, to: &ObjectId) -> Result<Vec<CodeChange>> {
        self.require_full_id(from)?;
        self.require_full_id(to)?;
        let attributes = format!("--attr-source={to}");
        let order_file = format!("diff.orderFile={NULL_DEVICE}");
        let output = self.git.capture(
            "compare code trees",
            &[
                attributes.as_str(),
                "-c",
                &order_file,
                "-c",
                "core.bigFileThreshold=16m",
                "diff-tree",
                "--no-commit-id",
                "--no-abbrev",
                "--no-ext-diff",
                "--no-textconv",
                "--no-relative",
                "--ignore-submodules=none",
                "--find-renames=50%",
                "-l1000",
                "-r",
                "-t",
                "--raw",
                "-z",
                from.as_str(),
                to.as_str(),
                "--",
            ],
            &[],
            METADATA_LIMIT,
        )?;
        let mut fields = nul_fields(&output.value)?;
        let mut changes = Vec::new();
        while let Some(header) = fields.next() {
            if changes.len() % 1024 == 0 {
                self.git.check_canceled()?;
            }
            check_limit(changes.len() as u64 + 1, MAX_ENTRIES, "code changes")?;
            let change = diff::parse_raw(header, &mut fields)?;
            for side in [&change.old, &change.new].into_iter().flatten() {
                self.require_full_id(&side.id)?;
                check_limit(
                    side.path.as_slice().len() as u64,
                    PATH_LIMIT,
                    "changed code path bytes",
                )?;
                if !valid_path(side.path.as_slice()) {
                    return Err(Error::InvalidData("invalid path in code tree delta".into()));
                }
            }
            changes.push(change);
        }
        Ok(changes)
    }

    /// Returns a newest-first sequence along recorded first-parent ancestry. The start
    /// commit is included, and shallow history stops at its locally available boundary.
    pub fn first_parent_path(&self, start: &ObjectId, limit: usize) -> Result<Vec<ObjectId>> {
        self.walk_first_parent(start, limit, false)
    }

    /// Returns the exact newest-first first-parent path subject to the commit limit.
    ///
    /// This walk stops at the first shallow or unavailable parent. The last readable
    /// commit's raw parent list distinguishes a missing ancestor from a true root.
    pub fn analysis_first_parent_path(
        &self,
        start: &ObjectId,
        limit: usize,
    ) -> Result<Vec<ObjectId>> {
        self.walk_first_parent(start, limit, true)
    }

    fn walk_first_parent(
        &self,
        start: &ObjectId,
        limit: usize,
        allow_missing: bool,
    ) -> Result<Vec<ObjectId>> {
        self.require_full_id(start)?;
        check_limit(limit as u64, MAX_ENTRIES, "code playback commits")?;
        if limit == 0 {
            return Err(Error::InvalidInput(
                "first-parent path limit must be positive".into(),
            ));
        }
        let count = format!("--max-count={limit}");
        let width = start.as_str().len();
        let mut args = vec!["rev-list", "--first-parent", &count];
        if allow_missing {
            args.push("--missing=allow-any");
        }
        args.extend([start.as_str(), "--"]);
        let ids = self
            .git
            .run(
                "read first-parent path",
                &args,
                Input::None,
                &[],
                move |mut pipes| {
                    let mut ids = Vec::new();
                    while let Some(row) =
                        record(&mut pipes.output, b'\n', 128, "first-parent object ID")?
                    {
                        if row.len() != width || ids.len() == limit {
                            return Err(Error::InvalidData("invalid first-parent walk".into()));
                        }
                        ids.push(oid(&row)?);
                    }
                    Ok(ids)
                },
            )?
            .value;
        if ids.first() != Some(start) {
            return Err(Error::InvalidRevision(start.to_string()));
        }
        Ok(ids)
    }
}
