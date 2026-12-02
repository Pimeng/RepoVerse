use std::{collections::HashMap, ffi::OsStr, iter::Peekable};

use repoverse_core::{
    Bytes, ChangeKind, CodeChange, Diff, DiffOptions, DiffSide, EntryKind, Error, FileChange,
    Result,
};

use crate::{
    GitRepository,
    process::{METADATA_LIMIT, NULL_DEVICE, check_limit, oid, os_path, text},
    repository::{nul_fields, required},
    tree::parse_mode,
};

const PATCH_LIMIT: u64 = 32 * 1024 * 1024;

pub(crate) fn compare(
    repo: &GitRepository,
    from: &str,
    to: &str,
    options: DiffOptions,
    paths: &[Bytes],
) -> Result<Diff> {
    let from_tree = repo.resolve_tree(from)?;
    let to_tree = repo.resolve_tree(to)?;
    if from_tree == to_tree {
        return Ok(Diff {
            from_tree,
            to_tree,
            changes: Vec::new(),
            patch: options.patch.then(Bytes::default),
        });
    }
    let attributes = format!("--attr-source={to_tree}");
    let order_file = format!("diff.orderFile={NULL_DEVICE}");
    let diff_args = [
        attributes.as_str(),
        "-c",
        order_file.as_str(),
        "-c",
        "core.bigFileThreshold=16m",
        "diff-tree",
        "--no-commit-id",
        "--no-abbrev",
        "--no-ext-diff",
        "--no-textconv",
        "--no-color",
        "--no-relative",
        "--ignore-submodules=none",
        "--submodule=short",
        "--diff-algorithm=myers",
        "--no-indent-heuristic",
        "--find-renames=50%",
        "-l1000",
        "-r",
    ];
    let tail = [from_tree.as_str(), to_tree.as_str(), "--"];
    let paths = paths
        .iter()
        .map(|path| os_path(path.as_slice()))
        .collect::<Result<Vec<_>>>()?;
    let mut args = diff_args.map(OsStr::new).to_vec();
    let mut summary_args = args.clone();
    summary_args.extend(["--raw", "--numstat", "-z"].map(OsStr::new));
    summary_args.extend(tail.map(OsStr::new));
    summary_args.extend(paths.iter().map(|path| path.as_os_str()));
    let output = repo
        .git
        .capture("diff summary", &summary_args, &[], METADATA_LIMIT)?;
    let changes = parse_summary(&output.value)?;
    let patch = if options.patch {
        args.extend(
            [
                "--patch",
                "--full-index",
                "--unified=3",
                "--src-prefix=a/",
                "--dst-prefix=b/",
            ]
            .map(OsStr::new),
        );
        args.extend(tail.map(OsStr::new));
        args.extend(paths.iter().map(|path| path.as_os_str()));
        let output = repo.git.capture("diff patch", &args, &[], PATCH_LIMIT)?;
        Some(Bytes::new(output.value))
    } else {
        None
    };
    Ok(Diff {
        from_tree,
        to_tree,
        changes,
        patch,
    })
}

fn parse_summary(bytes: &[u8]) -> Result<Vec<FileChange>> {
    let mut fields = nul_fields(bytes)?.peekable();
    let changes = parse_summary_fields(&mut fields)?;
    if fields.next().is_some() {
        return Err(Error::InvalidData("unexpected diff summary record".into()));
    }
    Ok(changes)
}

pub(crate) fn parse_summary_fields<'a>(
    fields: &mut Peekable<impl Iterator<Item = &'a [u8]>>,
) -> Result<Vec<FileChange>> {
    let mut changes = Vec::new();
    while let Some(raw) = fields.next_if(|line| line.starts_with(b":")) {
        check_limit(changes.len() as u64 + 1, 1_000_000, "diff entries")?;
        let change = parse_raw(raw, fields)?;
        changes.push(FileChange {
            kind: change.kind,
            old: change.old,
            new: change.new,
            similarity: change.similarity,
            additions: None,
            deletions: None,
            binary: false,
        });
    }

    // Both formats use original path bytes, including both names for renames and copies.
    // Borrow the paths from the raw records while matching the numstat records.
    let index = changes
        .iter()
        .enumerate()
        .map(|(index, change)| Ok((path_key(change)?, index)))
        .collect::<Result<HashMap<_, _>>>()?;
    let mut stats = (0..changes.len())
        .map(|_| None)
        .collect::<Vec<Option<Stats>>>();
    while let Some(line) = fields.next_if(|line| line.contains(&b'\t')) {
        let (key, counts) = parse_stat(line, fields)?;
        let &index = index
            .get(&key)
            .ok_or_else(|| Error::InvalidData("numstat has no matching change".into()))?;
        match &mut stats[index] {
            Some(total) => total.add(counts)?,
            slot => *slot = Some(counts),
        }
    }
    for (change, stat) in changes.iter_mut().zip(stats) {
        let stat = stat.ok_or_else(|| Error::InvalidData("diff change has no numstat".into()))?;
        change.additions = stat.additions;
        change.deletions = stat.deletions;
        change.binary = stat.additions.is_none();
    }
    Ok(changes)
}

pub(crate) fn parse_raw<'a>(
    line: &[u8],
    fields: &mut impl Iterator<Item = &'a [u8]>,
) -> Result<CodeChange> {
    let line = line
        .strip_prefix(b":")
        .ok_or_else(|| Error::InvalidData("expected raw diff header".into()))?;
    let mut tokens = line.split(|&byte| byte == b' ');
    let old_mode = required(tokens.next(), "old diff mode")?;
    let new_mode = required(tokens.next(), "new diff mode")?;
    let old_id = required(tokens.next(), "old diff ID")?;
    let new_id = required(tokens.next(), "new diff ID")?;
    let status = required(tokens.next(), "diff status")?;
    let old_path = required(fields.next(), "diff path")?;
    let (kind, similarity, new_path) = match status {
        b"A" => (ChangeKind::Added, None, old_path),
        b"D" => (ChangeKind::Deleted, None, old_path),
        b"M" => (ChangeKind::Modified, None, old_path),
        b"T" => (ChangeKind::TypeChanged, None, old_path),
        [relation @ (b'R' | b'C'), score @ ..] => {
            let score = text(score)?
                .parse::<u8>()
                .ok()
                .filter(|&score| score <= 100)
                .ok_or_else(|| Error::InvalidData("invalid path similarity".into()))?;
            (
                if *relation == b'R' {
                    ChangeKind::Renamed
                } else {
                    ChangeKind::Copied
                },
                Some(score),
                required(fields.next(), "rename or copy destination")?,
            )
        }
        _ => return Err(Error::InvalidData("unknown raw diff status".into())),
    };
    if tokens.next().is_some() {
        return Err(Error::InvalidData("extra fields in raw diff".into()));
    }
    Ok(CodeChange {
        kind,
        old: side(old_mode, old_id, old_path)?,
        new: side(new_mode, new_id, new_path)?,
        similarity,
    })
}

fn side(mode: &[u8], id: &[u8], path: &[u8]) -> Result<Option<DiffSide>> {
    let numeric_mode = parse_mode(mode)?;
    if numeric_mode == 0 {
        return Ok(None);
    }
    Ok(Some(DiffSide {
        path: Bytes::from(path),
        id: oid(id)?,
        mode: text(mode)?.to_owned(),
        kind: EntryKind::from_mode(numeric_mode)?,
    }))
}

type PathKey<'a> = (Option<&'a [u8]>, &'a [u8]);

fn path_key(change: &FileChange) -> Result<PathKey<'_>> {
    let old = change.old.as_ref().map(|side| side.path.as_slice());
    let new = change.new.as_ref().map(|side| side.path.as_slice());
    let path = required(new.or(old), "change path")?;
    Ok((
        old.filter(|_| matches!(change.kind, ChangeKind::Renamed | ChangeKind::Copied)),
        path,
    ))
}

struct Stats {
    additions: Option<u64>,
    deletions: Option<u64>,
}

impl Stats {
    fn add(&mut self, other: Self) -> Result<()> {
        fn sum(a: Option<u64>, b: Option<u64>) -> Result<Option<u64>> {
            match a.zip(b) {
                Some((a, b)) => a
                    .checked_add(b)
                    .map(Some)
                    .ok_or_else(|| Error::InvalidData("line count overflow".into())),
                None => Ok(None),
            }
        }
        self.additions = sum(self.additions, other.additions)?;
        self.deletions = sum(self.deletions, other.deletions)?;
        Ok(())
    }
}

fn parse_stat<'a>(
    line: &'a [u8],
    fields: &mut impl Iterator<Item = &'a [u8]>,
) -> Result<(PathKey<'a>, Stats)> {
    let mut parts = line.splitn(3, |&byte| byte == b'\t');
    let additions = required(parts.next(), "numstat additions")?;
    let deletions = required(parts.next(), "numstat deletions")?;
    let path = required(parts.next(), "numstat path")?;
    let key = if path.is_empty() {
        (
            Some(required(fields.next(), "numstat old path")?),
            required(fields.next(), "numstat new path")?,
        )
    } else {
        (None, path)
    };
    let (additions, deletions) = if additions == b"-" && deletions == b"-" {
        (None, None)
    } else {
        (Some(line_count(additions)?), Some(line_count(deletions)?))
    };
    Ok((
        key,
        Stats {
            additions,
            deletions,
        },
    ))
}

fn line_count(bytes: &[u8]) -> Result<u64> {
    text(bytes)?
        .parse()
        .map_err(|_| Error::InvalidData("invalid numstat line count".into()))
}
