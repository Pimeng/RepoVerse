use std::io::{BufRead, Write};

use repoverse_core::{
    Bytes, EntryKind, Error, FileContent, ObjectId, Result, Tree, TreeEntry, TreeOptions,
};

use crate::{
    GitRepository, batch,
    process::{Input, METADATA_LIMIT, RECORD_LIMIT, check_limit, oid, record, text},
    repository::{required, split_once},
};

const MAX_BLOB_BYTES: u64 = 64 * 1024 * 1024;
const MAX_TRAVERSED_BYTES: u64 = 128 * 1024 * 1024;

pub(crate) fn blob_size(repo: &GitRepository, id: &ObjectId) -> Result<u64> {
    let id = id.clone();
    Ok(repo
        .git
        .run(
            "read blob size",
            &["cat-file", "--batch-command"],
            Input::Interactive,
            &[],
            move |mut pipes| {
                let mut input = pipes
                    .input
                    .take()
                    .ok_or_else(|| Error::InvalidData("missing object input".into()))?;
                let header = batch::request(&mut input, &mut pipes.output, "info", &id)?;
                validate_kind(&header, EntryKind::Blob)?;
                drop(input);
                batch::require_eof(&mut pipes.output)?;
                Ok(header.size)
            },
        )?
        .value)
}

pub(crate) fn list(repo: &GitRepository, revision: &str, options: TreeOptions) -> Result<Tree> {
    let id = repo.resolve_tree(revision)?;
    let mut args = vec!["ls-tree", "-z", "--full-tree"];
    if options.recursive {
        args.extend(["-r", "-t"]);
    }
    args.extend([id.as_str(), "--"]);
    let entries = repo
        .git
        .run("list tree", &args, Input::None, &[], move |mut pipes| {
            let mut entries = Vec::new();
            let mut bytes = 0u64;
            while let Some(line) = record(&mut pipes.output, 0, RECORD_LIMIT, "tree record bytes")?
            {
                bytes += line.len() as u64 + 1;
                check_limit(bytes, METADATA_LIMIT, "tree listing bytes")?;
                check_limit(entries.len() as u64 + 1, 1_000_000, "tree entries")?;
                entries.push(parse_entry(&line)?);
            }
            Ok(entries)
        })?
        .value;
    Ok(Tree { id, entries })
}

pub(crate) fn parse_entry(line: &[u8]) -> Result<TreeEntry> {
    let (meta, path) = split_once(line, b'\t')
        .ok_or_else(|| Error::InvalidData("tree entry has no path separator".into()))?;
    let mut fields = meta.split(|&byte| byte == b' ');
    let mode = required(fields.next(), "tree mode")?;
    let object_kind = required(fields.next(), "tree object type")?;
    let id = oid(required(fields.next(), "tree entry ID")?)?;
    let kind = EntryKind::from_mode(parse_mode(mode)?)?;
    if object_kind != git_kind(kind).as_bytes() || fields.next().is_some() || path.is_empty() {
        return Err(Error::InvalidData("invalid tree entry".into()));
    }
    Ok(TreeEntry {
        path: Bytes::from(path),
        id,
        kind,
        mode: text(mode)?.into(),
    })
}

pub(crate) fn read(
    repo: &GitRepository,
    revision: &str,
    path: &[u8],
    max_bytes: u64,
) -> Result<FileContent> {
    check_limit(path.len() as u64, 64 * 1024, "historical path bytes")?;
    let components = path.split(|&byte| byte == b'/');
    check_limit(
        components.clone().count() as u64,
        1024,
        "historical path depth",
    )?;
    if components
        .clone()
        .any(|part| matches!(part, b"" | b"." | b"..") || part.contains(&0))
    {
        return Err(Error::InvalidInput(
            "use a non-empty Git path, relative to the tree root".into(),
        ));
    }
    let root = repo.resolve_tree(revision)?;
    let path = Bytes::from(path);
    Ok(repo
        .git
        .run(
            "read historical file",
            &["cat-file", "--batch-command"],
            Input::Interactive,
            &[],
            move |mut pipes| {
                let mut stdin = pipes
                    .input
                    .take()
                    .ok_or_else(|| Error::InvalidData("missing object input".into()))?;
                let mut id = root;
                let mut kind = EntryKind::Tree;
                let mut traversed = 0u64;
                for name in path.as_slice().split(|&byte| byte == b'/') {
                    if kind != EntryKind::Tree {
                        return Err(Error::PathNotFound(path));
                    }
                    let header = batch::request(&mut stdin, &mut pipes.output, "info", &id)?;
                    validate_kind(&header, kind)?;
                    traversed = traversed.saturating_add(header.size);
                    check_limit(traversed, MAX_TRAVERSED_BYTES, "traversed tree bytes")?;
                    let raw = object_body(
                        &mut stdin,
                        &mut pipes.output,
                        header,
                        METADATA_LIMIT,
                        "tree object bytes",
                    )?;
                    let found = find_entry(&raw, id.as_str().len(), name)?;
                    (id, kind) = found.ok_or_else(|| Error::PathNotFound(path.clone()))?;
                }
                if !matches!(kind, EntryKind::Blob | EntryKind::SymbolicLink) {
                    return Err(Error::NotFile(path));
                }
                let header = batch::request(&mut stdin, &mut pipes.output, "info", &id)?;
                validate_kind(&header, kind)?;
                let size = header.size;
                let limit = max_bytes.min(MAX_BLOB_BYTES);
                let raw = object_body(&mut stdin, &mut pipes.output, header, limit, "blob bytes")?;
                drop(stdin);
                batch::require_eof(&mut pipes.output)?;
                Ok(FileContent {
                    path,
                    id,
                    kind,
                    size,
                    content: Bytes::new(raw),
                })
            },
        )?
        .value)
}

fn validate_kind(object: &batch::Header, kind: EntryKind) -> Result<()> {
    if object.kind != git_kind(kind) {
        return Err(Error::InvalidData(format!(
            "object {} has unexpected type",
            object.id
        )));
    }
    Ok(())
}

fn object_body(
    input: &mut impl Write,
    output: &mut impl BufRead,
    expected: batch::Header,
    limit: u64,
    resource: &'static str,
) -> Result<Vec<u8>> {
    // Request the payload only after checking its uncompressed size.
    check_limit(expected.size, limit, resource)?;
    let object = batch::request(input, output, "contents", &expected.id)?;
    if object.kind != expected.kind || object.size != expected.size {
        return Err(Error::InvalidData(
            "object metadata changed during read".into(),
        ));
    }
    batch::body(output, object.size, limit, resource)
}

fn git_kind(kind: EntryKind) -> &'static str {
    match kind {
        EntryKind::Tree => "tree",
        EntryKind::Blob | EntryKind::SymbolicLink => "blob",
        EntryKind::Submodule => "commit",
    }
}

fn find_entry(
    mut raw: &[u8],
    oid_width: usize,
    name: &[u8],
) -> Result<Option<(ObjectId, EntryKind)>> {
    if !oid_width.is_multiple_of(2) {
        return Err(Error::InvalidData("odd tree object ID width".into()));
    }
    let width = oid_width / 2;
    while !raw.is_empty() {
        let (mode, tail) = split_once(raw, b' ').ok_or_else(invalid_raw)?;
        let (entry_name, tail) = split_once(tail, 0).ok_or_else(invalid_raw)?;
        let (hash, rest) = tail.split_at_checked(width).ok_or_else(invalid_raw)?;
        if entry_name == name {
            let id = hex_id(hash)?;
            let kind = EntryKind::from_mode(parse_mode(mode)?)?;
            return Ok(Some((id, kind)));
        }
        raw = rest;
    }
    Ok(None)
}

fn hex_id(hash: &[u8]) -> Result<ObjectId> {
    let digits = b"0123456789abcdef";
    let mut hex = String::with_capacity(hash.len() * 2);
    for &byte in hash {
        hex.push(char::from(digits[usize::from(byte >> 4)]));
        hex.push(char::from(digits[usize::from(byte & 0xf)]));
    }
    hex.parse()
}

pub(crate) fn parse_mode(bytes: &[u8]) -> Result<u32> {
    u32::from_str_radix(text(bytes)?, 8)
        .map_err(|_| Error::InvalidData("invalid octal file mode".into()))
}

fn invalid_raw() -> Error {
    Error::InvalidData("malformed raw tree".into())
}
