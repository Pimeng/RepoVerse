use crate::Snapshot;
use repoverse_core::{Error, ObjectId, Result};
use repoverse_git::{Cancellation, GitRepository};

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
        // Verify even a single explicit ID, which need not belong to the loaded window.
        if snapshot.graph.parents(&q.tip).is_none() {
            repo.commit(&q.tip)?;
        }
        for pair in q.explicit.windows(2) {
            cancel.check()?;
            let child = &pair[1];
            let parent = &pair[0];
            let valid = !snapshot.order.shallow_roots.contains(child)
                && match snapshot.graph.parents(child) {
                    Some(parents) => parents.contains(parent),
                    None => repo.commit(child)?.parents.contains(parent),
                };
            if !valid {
                return Err(Error::InvalidInput(
                    "explicit playback requires a direct available Git parent at each step".into(),
                ));
            }
        }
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
