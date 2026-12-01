use std::{
    borrow::Cow,
    collections::HashSet,
    fs::File,
    io::{BufWriter, Read, Seek, SeekFrom, Write},
    sync::Mutex,
};

use repoverse_core::{
    Bytes, Commit, CommitGraph, CommitPage, DefaultTips, Error, GraphNode, GraphPage,
    GraphReference, Head, HistoryQuery, ObjectId, Page, Reference, Repository, Result,
};

use crate::{
    GitRepository, batch, commit,
    process::{Git, Input, check_limit, oid, record},
    repository::validate_revision,
};

const MAX_ENTRIES: usize = 1_000_000;
const MAX_SKIP: usize = 10_000_000;
const MAX_TIPS: usize = 1024;
const COMMIT_LIMIT: u64 = 4 * 1024 * 1024;
const WALK_BYTES_LIMIT: u64 = 512 * 1024 * 1024;

/// Bounded display metadata for one row of a desktop history snapshot.
#[derive(Clone, Debug)]
pub struct CommitSummary {
    /// First line of the recorded commit message, clipped by byte length.
    pub subject: Bytes,
    /// Recorded author name, clipped by byte length.
    pub author: Bytes,
    /// Recorded author email, bounded by the snapshot's per-commit budget.
    pub author_email: Bytes,
    /// Author time in seconds since the Unix epoch.
    pub author_unix_seconds: i64,
    /// Committer time in seconds since the Unix epoch.
    pub unix_seconds: i64,
}

/// Stable order and traversal boundaries captured once for a desktop session.
pub struct HistoryOrder {
    /// Full IDs in Git's child-before-parent order.
    pub ids: Vec<ObjectId>,
    /// Roots reported by Git in a shallow repository, including cut edges.
    pub shallow_roots: HashSet<ObjectId>,
    /// Number of captured rows, including the disk-backed suffix.
    pub covered: usize,
    overflow: Option<Mutex<File>>,
    width: usize,
    /// Whether a storage or traversal limit prevented capturing every reachable row.
    pub truncated: bool,
}

impl HistoryOrder {
    pub(crate) fn replace_prefix(&mut self, ordered: &[ObjectId]) -> Result<()> {
        let prefix = ordered.len().min(self.ids.len());
        self.ids[..prefix].clone_from_slice(&ordered[..prefix]);
        if ordered.len() > prefix {
            let spool = self
                .overflow
                .as_mut()
                .ok_or_else(|| Error::InvalidData("missing history order file".into()))?;
            let file = spool
                .get_mut()
                .map_err(|_| Error::InvalidData("history order is unavailable".into()))?;
            file.seek(SeekFrom::Start(0))?;
            let mut writer = BufWriter::new(file);
            for id in &ordered[prefix..] {
                writer.write_all(id.as_str().as_bytes())?;
            }
            writer.flush()?;
        }
        Ok(())
    }

    /// Returns bounded batches in snapshot order, including rows outside the layout window.
    pub fn batches(
        &self,
        size: usize,
    ) -> impl Iterator<Item = Result<(usize, Cow<'_, [ObjectId]>)>> {
        let mut row = 0;
        std::iter::from_fn(move || {
            if row >= self.covered {
                return None;
            }
            let start = row;
            let end = (row + size.clamp(1, MAX_ENTRIES)).min(self.covered);
            if start < self.ids.len() {
                row = end.min(self.ids.len());
                return Some(Ok((start, Cow::Borrowed(&self.ids[start..row]))));
            }
            row = end;
            Some((|| {
                let spool = self
                    .overflow
                    .as_ref()
                    .ok_or_else(|| Error::InvalidData("missing history order file".into()))?;
                let mut file = spool
                    .lock()
                    .map_err(|_| Error::InvalidData("history order is unavailable".into()))?;
                file.seek(SeekFrom::Start(
                    ((start - self.ids.len()) * self.width) as u64,
                ))?;
                let mut bytes = vec![0; (end - start) * self.width];
                file.read_exact(&mut bytes)?;
                let parsed = bytes
                    .chunks_exact(self.width)
                    .map(oid)
                    .collect::<Result<Vec<_>>>()?;
                Ok((start, Cow::Owned(parsed)))
            })())
        })
    }
}

impl GitRepository {
    /// Captures the searchable row range and shallow roots in a single fixed-tip walk.
    pub fn history_order(&self, tips: &[ObjectId], shallow: bool) -> Result<HistoryOrder> {
        check_limit(tips.len() as u64, MAX_ENTRIES as u64, "snapshot tips")?;
        let mut order = HistoryOrder {
            ids: Vec::new(),
            shallow_roots: HashSet::new(),
            truncated: false,
            covered: 0,
            overflow: None,
            width: 0,
        };
        if tips.is_empty() {
            return Ok(order);
        }
        let mut input = Vec::new();
        for tip in tips {
            self.require_full_id(tip)?;
            writeln!(input, "{tip}")?;
        }
        let width = tips[0].as_str().len();
        order.width = width;
        let temp = std::env::temp_dir().canonicalize().ok();
        let allow_spool = temp.as_deref().is_some_and(|root| {
            [&self.git_dir, &self.common_dir]
                .into_iter()
                .chain(self.work_tree.as_ref())
                .all(|dir| {
                    crate::process::os_path(dir.as_slice())
                        .and_then(|p| Ok(p.canonicalize()?))
                        .is_ok_and(|p| !root.starts_with(p))
                })
        });
        let count = format!("--max-count={}", MAX_SKIP + 1);
        let mut args = vec![
            "rev-list",
            "--topo-order",
            "--missing=allow-any",
            &count,
            "--stdin",
        ];
        if shallow {
            args.push("--parents");
        }
        let mut captured = self
            .git
            .run(
                "capture history order",
                &args,
                Input::Bytes(input),
                &[],
                move |mut pipes| {
                    let mut spool: Option<BufWriter<File>> = None;
                    while let Some(line) =
                        record(&mut pipes.output, b'\n', COMMIT_LIMIT, "history row")?
                    {
                        let mut fields = line.split(|&b| b == b' ');
                        let raw = fields.next().unwrap_or_default();
                        if raw.len() != width {
                            return Err(Error::InvalidData("invalid history ID width".into()));
                        }
                        if order.truncated || order.covered == MAX_SKIP {
                            order.truncated = true;
                            continue;
                        }
                        let id = oid(raw)?;
                        if order.ids.len() < MAX_ENTRIES {
                            order.ids.push(id.clone());
                        } else {
                            if spool.is_none() && allow_spool {
                                spool = tempfile::tempfile().ok().map(BufWriter::new);
                            }
                            if spool.as_mut().is_none_or(|f| f.write_all(raw).is_err()) {
                                order.truncated = true;
                                continue;
                            }
                        }
                        if shallow && fields.next().is_none() {
                            order.shallow_roots.insert(id);
                        }
                        order.covered += 1;
                    }
                    if let Some(writer) = spool {
                        if let Ok(file) = writer.into_inner() {
                            order.overflow = Some(Mutex::new(file));
                        } else {
                            order.truncated = true;
                            order.covered = order.ids.len();
                        }
                    }
                    Ok(order)
                },
            )?
            .value;
        if shallow {
            self.normalize_shallow_order(&mut captured)?;
        }
        Ok(captured)
    }

    /// Batch-reads exact raw commits under the same size and process limits as CLI history.
    pub fn raw_commits(&self, ids: Vec<ObjectId>) -> Result<Vec<Vec<u8>>> {
        check_limit(ids.len() as u64, MAX_ENTRIES as u64, "commit count")?;
        for id in &ids {
            self.require_full_id(id)?;
        }
        load_owned(&self.git, ids, |_id, raw| Ok(raw))
    }
}

impl CommitSummary {
    /// Parses cached or freshly read commit bytes using the backend's bounded summary parser.
    pub fn from_raw(id: ObjectId, bytes: &[u8]) -> Result<(GraphNode, Self)> {
        commit::summary(id, bytes)
    }
}

/// Decodes original commit headers and the full message for a fixed-object query.
pub fn decode_commit(id: ObjectId, bytes: &[u8]) -> Result<Commit> {
    commit::parse(id, bytes)
}

/// A fixed-tip history page, with raw edges and a parallel display summary.
pub struct SnapshotHistory {
    /// Pagination relative to the supplied object IDs.
    pub page: Page,
    /// Graph nodes in Git's traversal order and their display summaries.
    pub entries: Vec<(GraphNode, CommitSummary)>,
}

pub(crate) fn snapshot_history(
    git: &Git,
    tips: &[ObjectId],
    limit: usize,
    skip: usize,
) -> Result<SnapshotHistory> {
    check_limit(limit as u64, MAX_ENTRIES as u64, "history page length")?;
    check_limit(skip as u64, MAX_SKIP as u64, "history skip")?;
    check_limit(tips.len() as u64, MAX_ENTRIES as u64, "snapshot tips")?;
    if limit == 0 || tips.iter().any(|id| !matches!(id.as_str().len(), 40 | 64)) {
        return Err(Error::InvalidInput(
            "snapshot requires a positive limit and full object IDs".into(),
        ));
    }
    let (page, ids) = walk(git, tips, &[], limit, skip)?;
    Ok(SnapshotHistory {
        page,
        entries: load(git, ids, commit::summary)?,
    })
}

pub(crate) fn read_commit(git: &Git, id: &ObjectId) -> Result<Commit> {
    load(git, vec![id.clone()], commit::parse)?
        .pop()
        .ok_or_else(|| Error::InvalidRevision(id.to_string()))
}

pub(crate) fn commits(repo: &GitRepository, query: &HistoryQuery) -> Result<CommitPage> {
    let selection = select(repo, query, false)?;
    let (page, ids) = walk(
        &repo.git,
        &selection.tips,
        &selection.exclude,
        query.limit,
        query.skip,
    )?;
    Ok(CommitPage {
        page,
        tips: selection.tips,
        commits: load(&repo.git, ids, commit::parse)?,
    })
}

pub(crate) fn graph(repo: &GitRepository, query: &HistoryQuery) -> Result<GraphPage> {
    let selection = select(repo, query, true)?;
    let (page, ids) = walk(
        &repo.git,
        &selection.tips,
        &selection.exclude,
        query.limit,
        query.skip,
    )?;
    let nodes = load(&repo.git, ids, commit::graph_node)?;
    let mut references: Vec<_> = selection
        .refs
        .into_iter()
        .filter_map(|reference| {
            reference.commit_id.map(|tip| GraphReference {
                name: reference.name,
                tip,
            })
        })
        .collect();
    if let Some(tip) = selection.head.as_ref().and_then(Head::id) {
        references.insert(
            0,
            GraphReference {
                name: Bytes::from(b"HEAD".as_slice()),
                tip: tip.clone(),
            },
        );
    }
    Ok(GraphPage {
        page,
        tips: selection.tips,
        graph: CommitGraph::new(nodes, references)?,
    })
}

struct Selection {
    tips: Vec<ObjectId>,
    exclude: Vec<ObjectId>,
    head: Option<Head>,
    refs: Vec<Reference>,
}

fn select(repo: &GitRepository, query: &HistoryQuery, graph: bool) -> Result<Selection> {
    if query.limit == 0 {
        return Err(Error::InvalidInput("history limit must be positive".into()));
    }
    check_limit(
        query.limit as u64,
        MAX_ENTRIES as u64,
        "history page length",
    )?;
    check_limit(query.skip as u64, MAX_SKIP as u64, "history skip")?;
    check_limit(
        query.include.len().saturating_add(query.exclude.len()) as u64,
        MAX_TIPS as u64,
        "explicit revisions",
    )?;

    let default = query.include.is_empty();
    let head = (default || graph).then(|| repo.head()).transpose()?;
    let refs = if graph || (default && query.default_tips == DefaultTips::All) {
        repo.refs()?
    } else {
        Vec::new()
    };
    let mut expressions = Vec::new();
    for expression in query.include.iter().chain(&query.exclude) {
        validate_revision(expression)?;
        expressions.push(expression.clone());
    }
    let mut resolved = batch::check_commits(&repo.git, &expressions)?
        .into_iter()
        .zip(expressions)
        .map(|(id, expression)| id.ok_or(Error::InvalidRevision(expression)));
    let mut tips = resolved
        .by_ref()
        .take(query.include.len())
        .collect::<Result<Vec<_>>>()?;
    let exclude = resolved.collect::<Result<Vec<_>>>()?;
    if default {
        tips.extend(head.as_ref().and_then(Head::id).cloned());
        if query.default_tips == DefaultTips::All {
            tips.extend(
                refs.iter()
                    .filter_map(|reference| reference.commit_id.clone()),
            );
        }
    }
    let mut seen = HashSet::new();
    tips.retain(|id| seen.insert(id.clone()));
    Ok(Selection {
        tips,
        exclude,
        head,
        refs,
    })
}

fn walk(
    git: &Git,
    tips: &[ObjectId],
    exclude: &[ObjectId],
    limit: usize,
    skip: usize,
) -> Result<(Page, Vec<ObjectId>)> {
    let mut ids = if tips.is_empty() {
        Vec::new()
    } else {
        let mut input = Vec::new();
        for tip in tips {
            writeln!(input, "{tip}")?;
        }
        for exclude in exclude {
            writeln!(input, "^{exclude}")?;
        }
        git.run(
            "walk history",
            &[
                "rev-list",
                "--topo-order",
                "--missing=allow-any",
                &format!("--max-count={}", limit + 1),
                &format!("--skip={skip}"),
                "--stdin",
            ],
            Input::Bytes(input),
            &[],
            move |mut pipes| {
                let mut ids = Vec::new();
                while let Some(line) =
                    record(&mut pipes.output, b'\n', 1024, "revision line bytes")?
                {
                    check_limit(ids.len() as u64 + 1, limit as u64 + 1, "revision count")?;
                    ids.push(oid(&line)?);
                }
                Ok(ids)
            },
        )?
        .value
    };
    let has_more = ids.len() > limit;
    ids.truncate(limit);
    Ok((
        Page {
            skip,
            limit,
            has_more,
        },
        ids,
    ))
}

pub(crate) fn load<T: Send + 'static>(
    git: &Git,
    ids: Vec<ObjectId>,
    mut parse: impl FnMut(ObjectId, &[u8]) -> Result<T> + Send + 'static,
) -> Result<Vec<T>> {
    load_owned(git, ids, move |id, raw| parse(id, &raw))
}

fn load_owned<T: Send + 'static>(
    git: &Git,
    ids: Vec<ObjectId>,
    mut parse: impl FnMut(ObjectId, Vec<u8>) -> Result<T> + Send + 'static,
) -> Result<Vec<T>> {
    if ids.is_empty() {
        return Ok(Vec::new());
    }
    let mut input = Vec::new();
    for id in &ids {
        writeln!(input, "{id}")?;
    }
    Ok(git
        .run(
            "read commits",
            &["cat-file", "--batch", "--buffer"],
            Input::Bytes(input),
            &[],
            move |mut pipes| {
                let mut commits = Vec::with_capacity(ids.len());
                let mut total_size = 0u64;
                for id in ids {
                    let object = batch::header(&mut pipes.output, b'\n')?
                        .ok_or_else(|| Error::InvalidData(format!("commit {id} is unavailable")))?;
                    if object.id != id || object.kind != "commit" {
                        return Err(Error::InvalidData(
                            "unexpected object while reading commits".into(),
                        ));
                    }
                    total_size = total_size.saturating_add(object.size);
                    check_limit(total_size, WALK_BYTES_LIMIT, "uncompressed history bytes")?;
                    let raw =
                        batch::body(&mut pipes.output, object.size, COMMIT_LIMIT, "commit bytes")?;
                    commits.push(parse(id, raw)?);
                }
                batch::require_eof(&mut pipes.output)?;
                Ok(commits)
            },
        )?
        .value)
}
