use repoverse_core::{Bytes, Commit, Error, GitDate, GraphNode, Identity, ObjectId, Result};

use crate::{
    CommitSummary,
    process::{oid, text},
    repository::split_once,
};

pub(crate) fn summary(id: ObjectId, raw: &[u8]) -> Result<(GraphNode, CommitSummary)> {
    let (headers, message) = sections(raw)?;
    let node = graph_node(id, raw)?;
    let mut author = Bytes::default();
    let mut author_email = Bytes::default();
    let mut author_unix_seconds = 0;
    let mut unix_seconds = 0;
    for line in headers.split(|byte| *byte == b'\n') {
        if let Some(value) = line.strip_prefix(b"author ") {
            let (identity, date) = signature(value)?;
            author = clipped(identity.name.as_slice(), 128);
            author_email = clipped(identity.email.as_slice(), 256);
            author_unix_seconds = date.unix_seconds;
        } else if let Some(value) = line.strip_prefix(b"committer ") {
            unix_seconds = signature(value)?.1.unix_seconds;
        }
    }
    Ok((
        node,
        CommitSummary {
            subject: subject(message),
            author,
            author_email,
            author_unix_seconds,
            unix_seconds,
        },
    ))
}

pub(crate) fn subject(message: &[u8]) -> Bytes {
    clipped(
        message
            .split(|&byte| byte == b'\n')
            .next()
            .unwrap_or_default(),
        240,
    )
}

fn clipped(bytes: &[u8], limit: usize) -> Bytes {
    let mut end = limit.min(bytes.len());
    if let Ok(text) = std::str::from_utf8(bytes) {
        while !text.is_char_boundary(end) {
            end -= 1;
        }
    }
    Bytes::from(&bytes[..end])
}

pub(crate) fn parse(id: ObjectId, raw: &[u8]) -> Result<Commit> {
    let (headers, message) = sections(raw)?;
    let mut tree = None;
    let mut parents = Vec::new();
    let mut author = None;
    let mut committer = None;
    let mut encoding = None;
    for line in headers.split(|&byte| byte == b'\n') {
        if let Some(value) = line.strip_prefix(b"tree ") {
            set_once(&mut tree, related_id(value, &id)?, "tree")?;
        } else if let Some(parent) = line.strip_prefix(b"parent ") {
            parents.push(related_id(parent, &id)?);
        } else if let Some(value) = line.strip_prefix(b"author ") {
            set_once(&mut author, signature(value)?, "author")?;
        } else if let Some(value) = line.strip_prefix(b"committer ") {
            set_once(&mut committer, signature(value)?, "committer")?;
        } else if let Some(value) = line.strip_prefix(b"encoding ") {
            set_once(&mut encoding, Bytes::from(value), "encoding")?;
        }
    }
    let (author, author_date) = author.ok_or_else(|| missing("author"))?;
    let (committer, committer_date) = committer.ok_or_else(|| missing("committer"))?;
    Ok(Commit {
        id,
        parents,
        tree: tree.ok_or_else(|| missing("tree"))?,
        author,
        committer,
        author_date,
        committer_date,
        message: Bytes::from(message),
        encoding,
    })
}

pub(crate) fn graph_node(id: ObjectId, raw: &[u8]) -> Result<GraphNode> {
    let (headers, _) = sections(raw)?;
    let parents = headers
        .split(|&byte| byte == b'\n')
        .filter_map(|line| line.strip_prefix(b"parent "))
        .map(|parent| related_id(parent, &id))
        .collect::<Result<Vec<_>>>()?;
    Ok(GraphNode { id, parents })
}

fn sections(raw: &[u8]) -> Result<(&[u8], &[u8])> {
    let offset = raw
        .windows(2)
        .position(|window| window == b"\n\n")
        .ok_or_else(|| Error::InvalidData("commit has no header terminator".into()))?;
    Ok((&raw[..offset], &raw[offset + 2..]))
}

fn related_id(bytes: &[u8], id: &ObjectId) -> Result<ObjectId> {
    if bytes.len() != id.as_str().len() {
        return Err(Error::InvalidData(
            "inconsistent object ID lengths in commit".into(),
        ));
    }
    oid(bytes)
}

fn signature(bytes: &[u8]) -> Result<(Identity, GitDate)> {
    let malformed = || Error::InvalidData("malformed commit identity or date".into());
    let close = bytes
        .iter()
        .rposition(|&byte| byte == b'>')
        .ok_or_else(malformed)?;
    let open = bytes[..close]
        .iter()
        .rposition(|&byte| byte == b'<')
        .ok_or_else(malformed)?;
    let name = &bytes[..open];
    let Some(date) = bytes[close + 1..].strip_prefix(b" ") else {
        return Err(malformed());
    };
    let (timestamp, tz) = split_once(date, b' ').ok_or_else(malformed)?;
    let unix_seconds = text(timestamp)?.parse().map_err(|_| malformed())?;
    if !matches!(tz, [b'+' | b'-', digits @ ..] if digits.len() == 4 && digits.iter().all(u8::is_ascii_digit))
    {
        return Err(malformed());
    }
    Ok((
        Identity {
            name: Bytes::from(name.strip_suffix(b" ").unwrap_or(name)),
            email: Bytes::from(&bytes[open + 1..close]),
        },
        GitDate {
            unix_seconds,
            offset: text(tz)?.to_owned(),
        },
    ))
}

fn set_once<T>(slot: &mut Option<T>, value: T, field: &str) -> Result<()> {
    if slot.replace(value).is_some() {
        return Err(Error::InvalidData(format!("duplicate commit {field}")));
    }
    Ok(())
}

fn missing(field: &str) -> Error {
    Error::InvalidData(format!("missing commit {field}"))
}
