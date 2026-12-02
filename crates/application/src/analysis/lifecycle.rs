use repoverse_core::{
    Bytes, ChangeKind, DiffSide, EntryKind, Error, FileChange, Identity, ObjectId, Result,
};
use repoverse_git::AnalysisCommit;

use super::{
    AnalysisCoverage, AnalysisScope,
    scan::{self, Scan},
};

const EVENT_LIMIT: usize = 2048;

/// Historical file selection by full commit ID and original Git path bytes.
pub struct LifecycleQuery {
    /// Commit containing the selected file.
    pub commit: ObjectId,
    /// Exact repository-relative path at that commit.
    pub path: Bytes,
}

/// One side of an actual first-parent change.
pub struct RevisionSide {
    /// Original Git path, including spelling before a move.
    pub path: Bytes,
    /// Full object ID of this entry.
    pub object: ObjectId,
    /// Git tree entry kind, including a gitlink when present.
    pub kind: EntryKind,
    /// Uncompressed size, when the underlying blob is available.
    pub size: Option<u64>,
}

/// Lifecycle classification, including a new episode at a reused path.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum LifecycleKind {
    /// Git reports an addition with no detected source on this edge.
    Created,
    /// Git reports an addition after an earlier deletion at this path.
    Recreated,
    /// An addition after a previous occupant moved away from this path.
    Discontinuous,
    /// Same path with a content or mode change.
    Modified,
    /// Git detected a rename across this edge.
    Renamed,
    /// Git associates the addition with a possible source in the prior tree.
    Copied,
    /// The old version was removed on this edge.
    Deleted,
    /// Git reports a different tree entry type at the same path.
    TypeChanged,
}

/// A lifecycle event with enough metadata to open either side on demand.
pub struct LifecycleEvent {
    /// Child commit of the comparison.
    pub commit: ObjectId,
    /// Real first parent or empty for a true root.
    pub parent: Option<ObjectId>,
    /// First subject line as recorded in Git.
    pub subject: Bytes,
    /// Committer time in Unix seconds. Event order follows ancestry.
    pub time: i64,
    /// Recorded author, prior to any mailmap conversion.
    pub author: Identity,
    /// Recorded committer, prior to any mailmap conversion.
    pub committer: Identity,
    /// How Git relates the old and new side of the event.
    pub kind: LifecycleKind,
    /// Old path/object for comparison and preview.
    pub old: Option<RevisionSide>,
    /// New path/object for comparison and preview.
    pub new: Option<RevisionSide>,
    /// Added lines from Git numstat, absent for binary or unknown data.
    pub added: Option<u64>,
    /// Deleted lines from Git numstat, absent for binary or unknown data.
    pub deleted: Option<u64>,
    /// Git's similarity percentage for an explicitly detected rename or copy.
    pub similarity: Option<u8>,
    /// Episode number, starting at zero for the selected version.
    pub episode: usize,
}

/// File lifecycle ordered from the selected version back through ancestry.
pub struct Lifecycle {
    /// Exact repository, commit and traversal parameters.
    pub scope: AnalysisScope,
    /// The selected file at the anchor commit, even with no visible events.
    pub selected: RevisionSide,
    /// Real change comparisons, newest first by parent traversal.
    pub events: Vec<LifecycleEvent>,
    /// History coverage, including shallow and resource-limited edges.
    pub coverage: AnalysisCoverage,
}

pub(crate) fn trace(scan: &Scan<'_>, query: &LifecycleQuery) -> Result<Lifecycle> {
    let scope = scan::scope(scan.snapshot, scan.repo, &query.commit, None, true)?;
    let chosen = scan::tree_entry(scan.repo, &scope.tree, &query.path)?;
    if chosen.kind == EntryKind::Tree {
        return Err(Error::NotFile(chosen.path));
    }
    let mut selected = RevisionSide {
        path: query.path.clone(),
        object: chosen.id,
        kind: chosen.kind,
        size: None,
    };
    let mut trace = Trace {
        path: query.path.clone(),
        live: true,
        episode: 0,
        beginning: None,
        events: Vec::new(),
    };
    let mut coverage = scan.run(&scope, |commit, changes| {
        if trace.events.len() == EVENT_LIMIT {
            return Ok(false);
        }
        trace.record(commit, changes);
        Ok(true)
    })?;
    let sides = std::iter::once(&mut selected).chain(
        trace
            .events
            .iter_mut()
            .flat_map(|event| event.old.iter_mut().chain(event.new.iter_mut())),
    );
    let sides: Vec<_> = sides
        .filter(|side| matches!(side.kind, EntryKind::Blob | EntryKind::SymbolicLink))
        .collect();
    let ids: Vec<_> = sides.iter().map(|side| side.object.clone()).collect();
    let sizes =
        scan.snapshot
            .index
            .blob_metrics(scan.repo, &scope.object_format, &ids, scan.cancel)?;
    for (side, size) in sides.into_iter().zip(sizes) {
        side.size = size;
    }
    coverage.cache_bytes = scan.snapshot.index.analysis_bytes();
    Ok(Lifecycle {
        scope,
        selected,
        events: trace.events,
        coverage,
    })
}

struct Trace {
    path: Bytes,
    live: bool,
    episode: usize,
    beginning: Option<usize>,
    events: Vec<LifecycleEvent>,
}

impl Trace {
    fn record(&mut self, commit: &AnalysisCommit, changes: Vec<FileChange>) {
        let Some(change) = changes.into_iter().find(|change| {
            if self.live {
                change
                    .new
                    .as_ref()
                    .is_some_and(|side| side.path == self.path)
            } else {
                matches!(change.kind, ChangeKind::Deleted | ChangeKind::Renamed)
                    && change
                        .old
                        .as_ref()
                        .is_some_and(|side| side.path == self.path)
            }
        }) else {
            return;
        };

        if !self.live {
            self.live = true;
            self.episode += 1;
            if let Some(index) = self.beginning.take() {
                self.events[index].kind = if change.kind == ChangeKind::Deleted {
                    LifecycleKind::Recreated
                } else {
                    LifecycleKind::Discontinuous
                };
            }
        }
        let kind = match change.kind {
            ChangeKind::Added => {
                self.live = false;
                self.beginning = Some(self.events.len());
                LifecycleKind::Created
            }
            ChangeKind::Copied => {
                // Copy detection relates versions without making the source path
                // an earlier occupant of the selected destination path.
                self.live = false;
                LifecycleKind::Copied
            }
            ChangeKind::Deleted => LifecycleKind::Deleted,
            ChangeKind::Modified => LifecycleKind::Modified,
            ChangeKind::TypeChanged => LifecycleKind::TypeChanged,
            ChangeKind::Renamed => {
                if let Some(old) = &change.old {
                    self.path = old.path.clone();
                }
                LifecycleKind::Renamed
            }
        };
        self.events.push(LifecycleEvent {
            commit: commit.id.clone(),
            parent: commit.parents.first().cloned(),
            subject: commit.subject.clone(),
            time: commit.committer_unix_seconds,
            author: identity(&commit.author),
            committer: identity(&commit.committer),
            kind,
            old: change.old.map(side),
            new: change.new.map(side),
            added: change.additions,
            deleted: change.deletions,
            similarity: change.similarity,
            episode: self.episode,
        });
    }
}

fn identity(identity: &Identity) -> Identity {
    Identity {
        name: identity.name.clone(),
        email: identity.email.clone(),
    }
}

fn side(side: DiffSide) -> RevisionSide {
    RevisionSide {
        path: side.path,
        object: side.id,
        kind: side.kind,
        size: None,
    }
}
