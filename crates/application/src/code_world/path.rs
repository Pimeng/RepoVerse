use crate::Snapshot;
use repoverse_core::{Error, ObjectId, Result};
use repoverse_git::{Cancellation, GitRepository, decode_commit};

/// Requested ancestry path. Explicit paths are ordered oldest to newest.
pub struct CodePathQuery {
    /// Selected tip of the path.
    pub tip: ObjectId,
    /// Ordered immediate parent/child pairs. Empty requests first-parent history.
    pub explicit: Vec<ObjectId>,
    /// Maximum number of original commits before sampling.
    pub limit: usize,
    /// Sampling distance, with both end frames retained.
    pub stride: usize,
}

/// A validated ancestor path with explicit sampling and coverage metadata.
pub struct CodePath {
    /// Displayed versions in oldest-first order.
    pub ids: Vec<ObjectId>,
    /// Number of actual commits in the selected range before sampling.
    pub walked: usize,
    /// Number of history steps between keyframes.
    pub stride: usize,
    /// True when the first-parent range continues past the configured limit.
    pub truncated: bool,
}

pub(crate) fn build(
    snapshot: &Snapshot,
    repo: &GitRepository,
    q: &CodePathQuery,
    cancel: &Cancellation,
) -> Result<CodePath> {
    if !(1..=100_000).contains(&q.limit) || !(1..=100_000).contains(&q.stride) {
        return Err(Error::InvalidInput(
            "playback limit and stride must be between 1 and 100000".into(),
        ));
    }
    let (commits, truncated) = if q.explicit.is_empty() {
        let mut path = repo.first_parent_path(&q.tip, q.limit + 1)?;
        // Deepening a shallow repository after opening it cannot extend this session's
        // captured ancestry. A refresh starts a new session at the new boundary.
        if let Some(boundary) = path
            .iter()
            .position(|id| snapshot.order.shallow_roots.contains(id))
        {
            path.truncate(boundary + 1);
        }
        let truncated = path.len() > q.limit;
        path.truncate(q.limit);
        path.reverse();
        (path, truncated)
    } else {
        if q.explicit.len() > q.limit || q.explicit.last() != Some(&q.tip) {
            return Err(Error::InvalidInput(
                "explicit path must end at the tip and fit the selected range".into(),
            ));
        }
        validate_explicit(snapshot, repo, &q.explicit, cancel)?;
        (q.explicit.clone(), false)
    };
    let walked = commits.len();
    let ids = commits
        .into_iter()
        .enumerate()
        .filter_map(|(i, id)| (i % q.stride == 0 || i + 1 == walked).then_some(id))
        .collect();
    Ok(CodePath {
        ids,
        walked,
        stride: q.stride,
        truncated,
    })
}

fn validate_explicit(
    snapshot: &Snapshot,
    repo: &GitRepository,
    ids: &[ObjectId],
    cancel: &Cancellation,
) -> Result<()> {
    let mut expected = None;
    for group in ids.chunks(128) {
        cancel.check()?;
        let outside: Vec<_> = group
            .iter()
            .filter(|id| snapshot.graph.parents(id).is_none())
            .cloned()
            .collect();
        let mut objects = if outside.is_empty() {
            Vec::new()
        } else {
            repo.raw_commits(outside)?
        }
        .into_iter();
        for child in group {
            cancel.check()?;
            // Read every off-window commit, including the oldest endpoint. Its name in
            // a child's parent header is not proof the parent object is present locally.
            let commit;
            let parents = if let Some(parents) = snapshot.graph.parents(child) {
                parents
            } else {
                commit = decode_commit(child.clone(), &objects.next().expect("requested commit"))?;
                &commit.parents
            };
            if let Some(parent) = expected
                && (snapshot.order.shallow_roots.contains(child) || !parents.contains(parent))
            {
                return Err(Error::InvalidInput(
                    "explicit playback requires a direct available Git parent at each step".into(),
                ));
            }
            expected = Some(child);
        }
    }
    Ok(())
}
