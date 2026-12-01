use std::collections::HashMap;

use repoverse_core::FileChange;

type Paths<'a> = (&'a [u8], &'a [u8]);

pub(crate) fn file_lines(patch: &[u8], changes: &[FileChange]) -> Vec<Option<usize>> {
    let keys: HashMap<_, _> = changes
        .iter()
        .enumerate()
        .filter_map(|(index, change)| {
            let old = change.old.as_ref().map(|side| side.path.as_slice());
            let new = change.new.as_ref().map(|side| side.path.as_slice());
            Some(((old.or(new)?, new.or(old)?), index))
        })
        .collect();
    let mut lines = vec![None; changes.len()];
    for (row, line) in patch.split(|byte| *byte == b'\n').enumerate() {
        if let Some(header) = line.strip_prefix(b"diff --git ")
            && let Some(index) = find_header(header, &keys)
        {
            lines[index].get_or_insert(row);
        }
    }
    lines
}

fn find_header(header: &[u8], keys: &HashMap<Paths<'_>, usize>) -> Option<usize> {
    if header.starts_with(b"\"") {
        let end = quoted_end(header)?;
        let (first, rest) = header.split_at(end);
        return lookup(first, rest.strip_prefix(b" ")?, keys);
    }
    // Git leaves ordinary spaces unquoted. A path can itself contain " b/",
    // so require an exact pair from the raw change records before assigning it.
    header
        .iter()
        .enumerate()
        .filter(|&(index, byte)| {
            *byte == b' '
                && matches!(
                    header.get(index + 1..),
                    Some([b'b', b'/', ..] | [b'"', b'b', b'/', ..])
                )
        })
        .find_map(|(index, _)| lookup(&header[..index], &header[index + 1..], keys))
}

fn lookup(old: &[u8], new: &[u8], keys: &HashMap<Paths<'_>, usize>) -> Option<usize> {
    let old = unquote(old)?;
    let new = unquote(new)?;
    let pair = (old.strip_prefix(b"a/")?, new.strip_prefix(b"b/")?);
    keys.get(&pair).copied()
}

fn quoted_end(bytes: &[u8]) -> Option<usize> {
    let mut escaped = false;
    for (index, byte) in bytes.iter().copied().enumerate().skip(1) {
        if byte == b'"' && !escaped {
            return Some(index + 1);
        }
        escaped = byte == b'\\' && !escaped;
    }
    None
}

fn unquote(bytes: &[u8]) -> Option<std::borrow::Cow<'_, [u8]>> {
    use std::borrow::Cow;
    if !bytes.starts_with(b"\"") {
        return Some(Cow::Borrowed(bytes));
    }
    if quoted_end(bytes)? != bytes.len() {
        return None;
    }
    let mut body = bytes[1..bytes.len() - 1].iter().copied();
    let mut output = Vec::new();
    while let Some(byte) = body.next() {
        output.push(if byte == b'\\' {
            match body.next()? {
                escaped @ (b'\\' | b'"') => escaped,
                b'a' => 7,
                b'b' => 8,
                b't' => 9,
                b'n' => 10,
                b'v' => 11,
                b'f' => 12,
                b'r' => 13,
                first @ b'0'..=b'3' => {
                    let second @ b'0'..=b'7' = body.next()? else {
                        return None;
                    };
                    let third @ b'0'..=b'7' = body.next()? else {
                        return None;
                    };
                    (first - b'0') * 64 + (second - b'0') * 8 + (third - b'0')
                }
                _ => return None,
            }
        } else {
            byte
        });
    }
    Some(Cow::Owned(output))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_spaces_renames_and_raw_bytes() {
        let keys = HashMap::from([
            ((b"ordinary b/path".as_slice(), b"new name".as_slice()), 1),
            ((b"odd\xff.txt".as_slice(), b"odd\xff.txt".as_slice()), 2),
            ((b"before".as_slice(), b"with\ttab".as_slice()), 3),
        ]);
        assert_eq!(find_header(b"a/ordinary b/path b/new name", &keys), Some(1));
        assert_eq!(
            find_header(br#""a/odd\377.txt" "b/odd\377.txt""#, &keys),
            Some(2)
        );
        assert_eq!(find_header(br#"a/before "b/with\ttab""#, &keys), Some(3));
    }
}
