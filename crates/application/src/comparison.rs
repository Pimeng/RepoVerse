use repoverse_core::{ChangeKind, Commit, DiffOptions, FileChange, ObjectId, Repository, Result};
use repoverse_git::{Cancellation, GitRepository};

const MAX_CHANGES: usize = 1_000;
const MAX_PATH_BYTES: usize = 512 * 1024;

/// Topological relationship of the commits in comparison order.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum CommitRelation {
    /// Both endpoints are the same commit.
    Same,
    /// The source ID is an explicit parent of the target in the raw Git object.
    FromParent,
    /// The target ID is an explicit parent of the source in the raw Git object.
    ToParent,
    /// The source is an indirect ancestor of the target in available history.
    FromAncestor,
    /// The target is an indirect ancestor of the source in available history.
    ToAncestor,
    /// Both sides have a common ancestor, and neither is an ancestor of the other.
    Diverged,
    /// Git found no common ancestor in available history.
    NoCommonAncestor,
}

/// Two fixed commit IDs, their topology relation and their directional tree diff.
pub struct CommitComparison {
    /// Source commit metadata.
    pub from: Commit,
    /// Destination commit metadata.
    pub to: Commit,
    /// Relationship derived from raw parent IDs or Git merge-base.
    pub relation: CommitRelation,
    /// Whether the snapshot is based on a shallow repository.
    pub shallow: bool,
    /// Statistics across every Git change, including those outside the preview.
    pub stats: ComparisonStats,
    /// Bounded preview in Git diff order, with original path bytes.
    pub changes: Vec<FileChange>,
}

/// Aggregate Git file and text-line changes for both versions.
#[derive(Default)]
pub struct ComparisonStats {
    /// Number of files with a diff entry.
    pub files: usize,
    /// Number of added files.
    pub added: usize,
    /// Number of modified files.
    pub modified: usize,
    /// Number of deleted files.
    pub deleted: usize,
    /// Number of files paired by Git rename detection.
    pub renamed: usize,
    /// Number of files with a type change.
    pub type_changed: usize,
    /// Number of binary entries without text line counts.
    pub binary: usize,
    /// Sum of Git's reported text line additions.
    pub added_lines: u64,
    /// Sum of Git's reported text line deletions.
    pub deleted_lines: u64,
}

pub(crate) fn compare_commits(
    repository: &GitRepository,
    from: &ObjectId,
    to: &ObjectId,
    shallow: bool,
    cancel: &Cancellation,
    progress: &impl Fn(u8),
) -> Result<CommitComparison> {
    let left = repository.commit(from)?;
    let right = repository.commit(to)?;
    progress(35);
    let relation = if from == to {
        CommitRelation::Same
    } else if right.parents.contains(from) {
        CommitRelation::FromParent
    } else if left.parents.contains(to) {
        CommitRelation::ToParent
    } else {
        match repository.merge_base(from, to)? {
            Some(base) if &base == from => CommitRelation::FromAncestor,
            Some(base) if &base == to => CommitRelation::ToAncestor,
            Some(_) => CommitRelation::Diverged,
            None => CommitRelation::NoCommonAncestor,
        }
    };
    progress(60);
    let mut diff = repository.diff(
        left.tree.as_str(),
        right.tree.as_str(),
        DiffOptions { patch: false },
    )?;
    let mut stats = ComparisonStats {
        files: diff.changes.len(),
        ..Default::default()
    };
    let mut shown = 0;
    let mut path_bytes = 0;
    for (index, change) in diff.changes.iter().enumerate() {
        if index % 1024 == 0 {
            cancel.check()?;
        }
        match change.kind {
            ChangeKind::Added | ChangeKind::Copied => stats.added += 1,
            ChangeKind::Deleted => stats.deleted += 1,
            ChangeKind::Modified => stats.modified += 1,
            ChangeKind::Renamed => stats.renamed += 1,
            ChangeKind::TypeChanged => stats.type_changed += 1,
        }
        stats.binary += usize::from(change.binary);
        stats.added_lines = stats
            .added_lines
            .saturating_add(change.additions.unwrap_or(0));
        stats.deleted_lines = stats
            .deleted_lines
            .saturating_add(change.deletions.unwrap_or(0));
        if shown == index && shown < MAX_CHANGES {
            let size = change
                .old
                .iter()
                .chain(&change.new)
                .map(|side| side.path.as_slice().len())
                .sum::<usize>();
            path_bytes += size;
            if path_bytes <= MAX_PATH_BYTES {
                shown += 1;
            }
        }
    }
    if shown < diff.changes.len() {
        diff.changes.truncate(shown);
        diff.changes.shrink_to_fit();
    }
    Ok(CommitComparison {
        from: left,
        to: right,
        relation,
        shallow,
        stats,
        changes: diff.changes,
    })
}
