use std::{
    collections::{HashMap, HashSet},
    io::Write,
};

use repoverse_core::{Bytes, Error, ObjectId, Result};

use crate::{
    GitRepository, batch, commit, history,
    process::{Input, METADATA_LIMIT, NULL_DEVICE, check_limit, oid, read_bounded},
    repository::{nul_fields, required},
};

const PATH_BYTES: u64 = 64 * 1024;
const QUERY_COMMITS: u64 = 1_000_000;
const MAX_DISTINCT_PATHS: usize = 100_000;
const MAX_MATCHES: usize = 12;

/// Exact loaded commit and its recorded first parent, if any.
pub struct PathComparison {
    /// Commit owning the target snapshot.
    pub commit: ObjectId,
    /// The recorded first parent. An actual root has no parent.
    pub parent: Option<ObjectId>,
    /// Whether a recorded parent is already known to be present in the loaded history.
    pub parent_loaded: bool,
}

/// Result of checking a literal path against a set of commit snapshots.
#[derive(Default)]
pub struct PathChanges {
    /// Commits whose first-parent comparison had at least one matching path.
    pub commits: HashSet<ObjectId>,
    /// Up to 12 leading raw paths and their commit counts.
    pub paths: Vec<(Bytes, usize)>,
    /// Commit comparisons skipped because the first parent was unavailable.
    pub unavailable_parents: usize,
    /// Whether the distinct path count exceeded the statistics limit.
    pub paths_truncated: bool,
}

impl GitRepository {
    /// Filters exact commit objects by Unicode-lowercased literal substrings.
    /// Authors match recorded name or email. Messages include the subject and body.
    pub fn filter_commit_text(
        &self,
        ids: Vec<ObjectId>,
        author: &str,
        message: &str,
    ) -> Result<Vec<ObjectId>> {
        check_limit(ids.len() as u64, QUERY_COMMITS, "slice candidate commits")?;
        let author = author.to_lowercase();
        let message = message.to_lowercase();
        if author.is_empty() && message.is_empty() {
            return Ok(ids);
        }
        for id in &ids {
            self.require_full_id(id)?;
        }
        let results = history::load(&self.git, ids, move |id, raw| {
            let data = commit::parse(id, raw)?;
            let matches = (author.is_empty()
                || contains(&data.author.name, &author)
                || contains(&data.author.email, &author))
                && (message.is_empty() || contains(&data.message, &message));
            Ok(matches.then_some(data.id))
        })?;
        Ok(results.into_iter().flatten().collect())
    }

    /// Reads changed paths in one batch against each commit's recorded first parent.
    /// The path is literal and repository-relative. A directory matches its subtree.
    /// A shallow or unavailable parent never counts as an empty tree.
    pub fn filter_path_changes(
        &self,
        targets: Vec<PathComparison>,
        path: &[u8],
    ) -> Result<PathChanges> {
        check_limit(
            targets.len() as u64,
            QUERY_COMMITS,
            "slice candidate commits",
        )?;
        let path = validate_path(path)?;
        let mut boundary = HashSet::new();
        for target in &targets {
            self.require_full_id(&target.commit)?;
            if let Some(parent) = &target.parent {
                self.require_full_id(parent)?;
                if !target.parent_loaded {
                    boundary.insert(parent);
                }
            }
        }
        let expressions: Vec<_> = boundary.into_iter().map(ToString::to_string).collect();
        let available: HashSet<_> = batch::check_commits(&self.git, &expressions)?
            .into_iter()
            .flatten()
            .collect();

        let mut input = Vec::new();
        let mut candidates = HashSet::with_capacity(targets.len());
        let mut result = PathChanges::default();
        for target in targets {
            if candidates.contains(&target.commit) {
                continue;
            }
            if let Some(parent) = &target.parent {
                if !target.parent_loaded && !available.contains(parent) {
                    result.unavailable_parents += 1;
                    continue;
                }
                writeln!(input, "{} {parent}", target.commit)?;
            } else {
                writeln!(input, "{}", target.commit)?;
            }
            candidates.insert(target.commit);
        }
        if candidates.is_empty() {
            return Ok(result);
        }

        let order_file = format!("diff.orderFile={NULL_DEVICE}");
        let mut args = vec![
            "-c",
            &order_file,
            "diff-tree",
            "--stdin",
            "--root",
            "-m",
            "-r",
            "--raw",
            "--no-abbrev",
            "-z",
            "--no-renames",
            "--no-ext-diff",
            "--no-textconv",
            "--no-relative",
            "--ignore-submodules=none",
            "--",
        ];
        // Windows process arguments are Unicode. Git's raw metadata keeps the exact
        // bytes when the path cannot safely be expressed as a command argument.
        if let Ok(literal) = std::str::from_utf8(path)
            && literal.len() <= 4096
            && !literal.contains('\\')
        {
            args.push(literal);
        }
        let output = self.git.run(
            "filter changed paths",
            &args,
            Input::Bytes(input),
            &[],
            |mut pipes| {
                read_bounded(
                    &mut pipes.output,
                    METADATA_LIMIT,
                    "changed path output bytes",
                )
            },
        )?;
        parse_changes(&output.value, &candidates, path, &mut result)?;
        Ok(result)
    }
}

fn contains(value: &Bytes, lower: &str) -> bool {
    String::from_utf8_lossy(value.as_slice())
        .to_lowercase()
        .contains(lower)
}

fn validate_path(path: &[u8]) -> Result<&[u8]> {
    check_limit(path.len() as u64, PATH_BYTES, "slice path bytes")?;
    let path = path.strip_suffix(b"/").unwrap_or(path);
    if path.contains(&0)
        || path
            .split(|&byte| byte == b'/')
            .any(|part| matches!(part, b"" | b"." | b".."))
    {
        return Err(Error::InvalidInput(
            "expected a literal repository-relative path".into(),
        ));
    }
    Ok(path)
}

fn parse_changes(
    output: &[u8],
    candidates: &HashSet<ObjectId>,
    path: &[u8],
    result: &mut PathChanges,
) -> Result<()> {
    let mut fields = nul_fields(output)?;
    let mut paths = HashMap::<&[u8], usize>::new();
    let mut current: Option<ObjectId> = None;
    while let Some(field) = fields.next() {
        if let Some(header) = field.strip_prefix(b":") {
            let commit = current
                .as_ref()
                .ok_or_else(|| Error::InvalidData("missing path comparison commit ID".into()))?;
            validate_change_header(header, commit.as_str().len())?;
            let changed = required(fields.next(), "raw changed path")?;
            check_limit(changed.len() as u64, PATH_BYTES, "changed path bytes")?;
            if changed == path
                || changed
                    .strip_prefix(path)
                    .is_some_and(|suffix| suffix.starts_with(b"/"))
            {
                result.commits.insert(commit.clone());
                if let Some(count) = paths.get_mut(changed) {
                    *count += 1;
                } else if paths.len() < MAX_DISTINCT_PATHS {
                    paths.insert(changed, 1);
                } else {
                    result.paths_truncated = true;
                }
            }
        } else {
            let id = oid(field)?;
            if !candidates.contains(&id) {
                return Err(Error::InvalidData(
                    "unrequested path comparison commit".into(),
                ));
            }
            current = Some(id);
        }
    }
    let mut ranked: Vec<_> = paths.into_iter().collect();
    ranked.sort_unstable_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(b.0)));
    result.paths = ranked
        .into_iter()
        .take(MAX_MATCHES)
        .map(|(bytes, count)| (Bytes::from(bytes), count))
        .collect();
    Ok(())
}

fn validate_change_header(header: &[u8], width: usize) -> Result<()> {
    let mut fields = header.split(|&byte| byte == b' ');
    let valid_mode =
        |field: &[u8]| field.len() == 6 && field.iter().all(|byte| matches!(byte, b'0'..=b'7'));
    let valid_id = |field: &[u8]| field.len() == width && field.iter().all(u8::is_ascii_hexdigit);
    if fields.next().is_some_and(valid_mode)
        && fields.next().is_some_and(valid_mode)
        && fields.next().is_some_and(valid_id)
        && fields.next().is_some_and(valid_id)
        && matches!(fields.next(), Some(b"A" | b"D" | b"M" | b"T"))
        && fields.next().is_none()
    {
        Ok(())
    } else {
        Err(Error::InvalidData("unexpected changed path header".into()))
    }
}
