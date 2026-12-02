use repoverse_core::{
    Bytes, EntryKind, Error, FileChange, ObjectId, Repository, Result, TreeEntry, TreeOptions,
};
use repoverse_git::{
    AnalysisCommit, Cancellation, GitRepository, HistoryComparison, decode_history_changes,
};
use sha2::{Digest, Sha256};

use super::{AnalysisBoundary, AnalysisCoverage, AnalysisRange, AnalysisScope};
use crate::{Snapshot, inspection::validate_path};

const COMMIT_LIMIT: usize = 100_000;
const CHANGE_LIMIT: usize = 500_000;
const METADATA_LIMIT: usize = 64 * 1024 * 1024;
const BATCH_SIZE: usize = 1024;

pub(super) fn scope(
    snapshot: &Snapshot,
    repo: &GitRepository,
    id: &ObjectId,
    range: Option<AnalysisRange>,
    renames: bool,
) -> Result<AnalysisScope> {
    let commit = repo
        .analysis_commits(vec![id.clone()])?
        .pop()
        .ok_or_else(|| Error::InvalidRevision(id.to_string()))?;
    let time = commit.committer_unix_seconds;
    let (start, end) = match range {
        None => (None, None),
        Some(AnalysisRange::All) => (None, Some(time)),
        Some(AnalysisRange::Days(days)) if days > 0 => (
            Some(time.saturating_sub(i64::from(days) * 86_400)),
            Some(time),
        ),
        Some(AnalysisRange::Custom { start, end }) if start <= end && start <= time => {
            (Some(start), Some(end.min(time)))
        }
        _ => return Err(Error::InvalidInput("invalid analysis time range".into())),
    };
    Ok(AnalysisScope {
        git_dir: snapshot.info.git_dir.clone(),
        object_format: snapshot.info.object_format.clone(),
        commit: commit.id,
        tree: commit.tree,
        snapshot_time: time,
        start,
        end,
        renames,
    })
}

pub(crate) struct Scan<'a> {
    pub snapshot: &'a Snapshot,
    pub repo: &'a GitRepository,
    pub cancel: &'a Cancellation,
    pub progress: &'a dyn Fn(u8),
}

impl Scan<'_> {
    pub fn run(
        &self,
        scope: &AnalysisScope,
        mut visit: impl FnMut(&AnalysisCommit, Vec<FileChange>) -> Result<bool>,
    ) -> Result<AnalysisCoverage> {
        self.cancel.check()?;
        let mut path = self
            .repo
            .analysis_first_parent_path(&scope.commit, COMMIT_LIMIT + 1)?;
        if path.first() != Some(&scope.commit) {
            return Err(Error::InvalidRevision(scope.commit.to_string()));
        }
        let shallow = path
            .iter()
            .position(|id| self.snapshot.order.shallow_roots.contains(id));
        if let Some(last) = shallow {
            path.truncate(last + 1);
        }
        let len = path.len().min(COMMIT_LIMIT);
        let mut coverage = AnalysisCoverage::default();
        let mut metadata_bytes = 0;
        (self.progress)(20);
        'scan: for (chunk, ids) in path[..len].chunks(BATCH_SIZE).enumerate() {
            self.cancel.check()?;
            let commits = self.repo.analysis_commits(ids.to_vec())?;
            let base = chunk * BATCH_SIZE;
            if commits.len() != ids.len() {
                return Err(Error::InvalidData(
                    "incomplete analysis metadata batch".into(),
                ));
            }
            let mut edges = Vec::with_capacity(commits.len());
            for (index, commit) in commits.iter().enumerate() {
                let parent = commit.parents.first().cloned();
                let next = path.get(base + index + 1);
                if shallow == Some(base + index) {
                    coverage.boundary = AnalysisBoundary::Shallow;
                    break;
                }
                match (parent.as_ref(), next) {
                    (Some(parent), Some(next)) if parent == next => (),
                    (None, None) => (),
                    (Some(_), None) => {
                        coverage.boundary = AnalysisBoundary::Missing;
                        break;
                    }
                    _ => {
                        return Err(Error::InvalidData(
                            "invalid first-parent analysis path".into(),
                        ));
                    }
                }
                edges.push(HistoryComparison {
                    commit: commit.id.clone(),
                    parent,
                });
            }
            let mut offset = 0;
            while offset < edges.len() {
                self.cancel.check()?;
                let mut count = edges.len() - offset;
                let changes = loop {
                    let group = &edges[offset..offset + count];
                    match self.changes(scope, group, &mut coverage) {
                        Ok(changes) => break changes,
                        Err(error) if resource_boundary(&error).is_some() => {
                            if count == 1 {
                                coverage.boundary =
                                    resource_boundary(&error).expect("classified error");
                                break 'scan;
                            }
                            count /= 2;
                        }
                        Err(error) => return Err(error),
                    }
                };
                for (commit, changes) in commits[offset..offset + count].iter().zip(changes) {
                    self.cancel.check()?;
                    metadata_bytes += [
                        &commit.author.name,
                        &commit.author.email,
                        &commit.committer.name,
                        &commit.committer.email,
                    ]
                    .iter()
                    .map(|field| field.as_slice().len())
                    .sum::<usize>();
                    metadata_bytes += changes
                        .iter()
                        .flat_map(|change| change.old.iter().chain(change.new.iter()))
                        .map(|side| side.path.as_slice().len())
                        .sum::<usize>();
                    if coverage.scanned_changes + changes.len() > CHANGE_LIMIT
                        || metadata_bytes > METADATA_LIMIT
                    {
                        coverage.boundary = AnalysisBoundary::ChangeLimit;
                        break 'scan;
                    }
                    coverage.oldest = Some(commit.id.clone());
                    coverage.scanned += 1;
                    coverage.scanned_changes += changes.len();
                    if !visit(commit, changes)? {
                        coverage.boundary = AnalysisBoundary::EventLimit;
                        break 'scan;
                    }
                }
                offset += count;
                (self.progress)(20 + (coverage.scanned * 65 / len) as u8);
            }
            if edges.len() < commits.len() {
                coverage.oldest = Some(commits[edges.len()].id.clone());
                break;
            }
        }
        if coverage.boundary == AnalysisBoundary::Root && path.len() > len {
            coverage.boundary = AnalysisBoundary::CommitLimit;
        }
        coverage.cache_bytes = self.snapshot.index.analysis_bytes();
        Ok(coverage)
    }

    fn changes(
        &self,
        scope: &AnalysisScope,
        edges: &[HistoryComparison],
        coverage: &mut AnalysisCoverage,
    ) -> Result<Vec<Vec<FileChange>>> {
        let index = &self.snapshot.index;
        let key = batch_key(scope, &self.snapshot.git_version, edges);
        if let Some(raw) = index.read_analysis(&key)
            && let Ok(parsed) = decode_history_changes(edges, &raw)
        {
            coverage.cache_hits += 1;
            return Ok(parsed);
        }
        coverage.git_batches += 1;
        let batch = self
            .repo
            .history_changes(&scope.commit, edges.to_vec(), scope.renames)?;
        self.cancel.check()?;
        coverage.rename_detection_limited |= batch.rename_detection_limited;
        if !batch.rename_detection_limited {
            index.save_analysis(&key, &batch.raw, self.cancel);
        }
        Ok(batch.comparisons)
    }
}

fn batch_key(scope: &AnalysisScope, git_version: &str, edges: &[HistoryComparison]) -> [u8; 32] {
    let mut digest = Sha256::new();
    for field in [
        b"repoverse-first-parent-raw-numstat-v2".as_slice(),
        scope.git_dir.as_slice(),
        scope.object_format.as_bytes(),
        scope.commit.as_str().as_bytes(),
        git_version.as_bytes(),
        &[u8::from(scope.renames)],
    ] {
        digest.update((field.len() as u64).to_le_bytes());
        digest.update(field);
    }
    for edge in edges {
        digest.update(edge.commit.as_str());
        digest.update([u8::from(edge.parent.is_some())]);
        if let Some(parent) = &edge.parent {
            digest.update(parent.as_str());
        }
    }
    // Time windows and directory pages reuse the same immutable edges. An
    // omitted shallow edge never contributes to the key or the aggregates.
    digest.finalize().into()
}

fn resource_boundary(error: &Error) -> Option<AnalysisBoundary> {
    match error {
        Error::LimitExceeded { .. } | Error::Timeout { .. } => Some(AnalysisBoundary::ChangeLimit),
        Error::InvalidRevision(_) => Some(AnalysisBoundary::Missing),
        Error::Git { stderr, .. }
            if [
                "bad tree object",
                "unable to read",
                "bad object",
                "missing blob",
            ]
            .iter()
            .any(|message| stderr.contains(message)) =>
        {
            Some(AnalysisBoundary::Missing)
        }
        _ => None,
    }
}

pub(super) fn tree_entry(repo: &GitRepository, tree: &ObjectId, path: &Bytes) -> Result<TreeEntry> {
    validate_path(path)?;
    let mut tree = tree.clone();
    let mut parts = path.as_slice().split(|byte| *byte == b'/').peekable();
    while let Some(part) = parts.next() {
        let entry = repo
            .tree(tree.as_str(), TreeOptions::default())?
            .entries
            .into_iter()
            .find(|entry| entry.path.as_slice() == part)
            .ok_or_else(|| Error::PathNotFound(path.clone()))?;
        if parts.peek().is_none() {
            return Ok(entry);
        }
        if entry.kind != EntryKind::Tree {
            return Err(Error::PathNotFound(path.clone()));
        }
        tree = entry.id;
    }
    Err(Error::PathNotFound(path.clone()))
}
