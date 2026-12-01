use std::io::{BufRead, Read, Write};

use repoverse_core::{Error, ObjectId, Result};

use crate::process::{Git, Input, check_limit, oid, record, text};

pub(crate) struct Header {
    pub id: ObjectId,
    pub kind: String,
    pub size: u64,
}

// For object checks and reads, Git reports the size of the exact raw object.
pub(crate) fn header(reader: &mut impl BufRead, delimiter: u8) -> Result<Option<Header>> {
    let line = record(reader, delimiter, 8192, "object header bytes")?
        .ok_or_else(|| Error::InvalidData("missing object response".into()))?;
    if line.ends_with(b" missing") || line.ends_with(b" ambiguous") {
        return Ok(None);
    }
    let mut fields = line.split(|&byte| byte == b' ');
    let id = oid(field(fields.next())?)?;
    let kind = text(field(fields.next())?)?.to_owned();
    let size = text(field(fields.next())?)?
        .parse()
        .map_err(|_| Error::InvalidData("invalid Git object size".into()))?;
    if fields.next().is_some() {
        return Err(Error::InvalidData("extra fields in object header".into()));
    }
    Ok(Some(Header { id, kind, size }))
}

fn field(value: Option<&[u8]>) -> Result<&[u8]> {
    value.ok_or_else(|| Error::InvalidData("malformed object header".into()))
}

pub(crate) fn body(
    reader: &mut impl Read,
    size: u64,
    limit: u64,
    resource: &'static str,
) -> Result<Vec<u8>> {
    check_limit(size, limit, resource)?;
    let mut bytes = vec![0; size as usize];
    reader.read_exact(&mut bytes)?;
    let mut delimiter = [0];
    reader.read_exact(&mut delimiter)?;
    if delimiter != *b"\n" {
        return Err(Error::InvalidData("missing object body terminator".into()));
    }
    Ok(bytes)
}

pub(crate) fn check_commits(git: &Git, expressions: &[String]) -> Result<Vec<Option<ObjectId>>> {
    if expressions.is_empty() {
        return Ok(Vec::new());
    }
    let mut input = Vec::new();
    for expr in expressions {
        input.extend_from_slice(expr.as_bytes());
        input.extend_from_slice(b"^{commit}\x00");
    }
    let count = expressions.len();
    Ok(git
        .run(
            "check commits",
            &["cat-file", "--batch-check", "-Z"],
            Input::Bytes(input),
            &[],
            move |mut pipes| {
                let mut ids = Vec::with_capacity(count);
                for _ in 0..count {
                    let found = header(&mut pipes.output, 0)?;
                    ids.push(
                        found
                            .filter(|object| object.kind == "commit")
                            .map(|object| object.id),
                    );
                }
                require_eof(&mut pipes.output)?;
                Ok(ids)
            },
        )?
        .value)
}

pub(crate) fn require_eof(reader: &mut impl BufRead) -> Result<()> {
    if !reader.fill_buf()?.is_empty() {
        return Err(Error::InvalidData("unexpected extra Git output".into()));
    }
    Ok(())
}

pub(crate) fn request(
    stdin: &mut impl Write,
    reader: &mut impl BufRead,
    command: &str,
    id: &ObjectId,
) -> Result<Header> {
    writeln!(stdin, "{command} {id}")?;
    let object = header(reader, b'\n')?
        .ok_or_else(|| Error::InvalidData(format!("object {id} is unavailable")))?;
    if object.id != *id {
        return Err(Error::InvalidData(
            "unexpected object ID in response".into(),
        ));
    }
    Ok(object)
}
