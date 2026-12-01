use std::collections::{BTreeSet, HashMap};

use repoverse_core::{Bytes, Error, ObjectId, Result};
use repoverse_git::{Cancellation, PathComparison};

use crate::{Snapshot, worker::reachable};

/// Combinable conditions for a slice of the active snapshot. All conditions must match.
#[derive(Debug, Default)]
pub struct SliceQuery {
    /// Keep only loaded ancestors of this commit, including the tip.
    pub tip: Option<ObjectId>,
    /// Case-insensitive literal substring of the recorded author name or email.
    pub author: String,
    /// Inclusive lower bound on recorded committer Unix seconds.
    pub start: Option<i64>,
    /// Inclusive upper bound on recorded committer Unix seconds.
    pub end: Option<i64>,
    /// Case-insensitive literal substring of the recorded complete message.
    pub message: String,
    /// Require two or more distinct parent IDs.
    pub merges_only: bool,
    /// Exact repository-relative file or directory bytes. Checks first-parent changes.
    pub path: Option<Bytes>,
}

/// A recorded author identity and its activity in the slice.
pub struct Contributor {
    /// Display name from the newest match in the shared topology order.
    pub name: Bytes,
    /// Recorded address from that same commit.
    pub email: Bytes,
    /// Number of matching commits for this identity.
    pub count: usize,
}

/// Inclusive interval of UTC committer seconds and the matching commit count.
pub struct ActivityBin {
    /// Earliest second covered by this interval.
    pub start: i64,
    /// Latest second covered by this interval.
    pub end: i64,
    /// Number of matching commits in the interval.
    pub count: usize,
}

/// Activity for a literal changed path in the requested subtree.
pub struct PathCount {
    /// Original repository-relative path bytes.
    pub path: Bytes,
    /// Number of matching commits changing the path relative to the first parent.
    pub count: usize,
}

/// Slice membership and statistics scoped to the active snapshot window.
#[derive(Default)]
pub struct SliceResult {
    /// Matching commit rows in shared topology order.
    pub rows: Vec<usize>,
    /// Row-indexed membership for the two renderers. An empty mask means no conditions.
    pub mask: Vec<u8>,
    /// Matching occupancy in the same grid as the two-dimensional overview.
    pub overview_marks: Vec<(usize, usize)>,
    /// Earliest committer timestamp among matches.
    pub start: Option<i64>,
    /// Latest committer timestamp among matches.
    pub end: Option<i64>,
    /// Inclusive author-time bounds among matching commits.
    pub author_bounds: Option<(i64, i64)>,
    /// Distinct recorded identities in the retained summary metadata.
    pub contributor_count: usize,
    /// Up to 12 leading contributors, ranked by activity.
    pub contributors: Vec<Contributor>,
    /// Up to 24 contiguous bins covering the committer time range.
    pub activity: Vec<ActivityBin>,
    /// Up to 12 leading paths, populated by the optional path query.
    pub paths: Vec<PathCount>,
    /// Commit comparisons skipped because their first parent is unavailable.
    pub unavailable_path_parents: usize,
    /// Whether the path statistics reached their distinct path cap.
    pub paths_truncated: bool,
}

/// Evaluates a history slice on the worker, including any cancellable Git reads.
pub(crate) fn run_slice(
    snapshot: &Snapshot,
    query: &SliceQuery,
    cancel: &Cancellation,
) -> Result<SliceResult> {
    if query
        .start
        .zip(query.end)
        .is_some_and(|(start, end)| start > end)
    {
        return Err(Error::InvalidInput(
            "slice start is later than its end".into(),
        ));
    }
    let reachability = query
        .tip
        .as_ref()
        .map(|tip| reachable(snapshot, tip, cancel))
        .transpose()?;
    let mut candidates = Vec::new();
    for (row, id) in snapshot.layout.ids().iter().enumerate() {
        if row % 1024 == 0 {
            cancel.check()?;
        }
        if reachability.as_ref().is_some_and(|bitmap| !bitmap[row]) {
            continue;
        }
        let time = snapshot
            .summary(id)
            .map_or(0, |summary| summary.unix_seconds);
        if query.start.is_some_and(|start| time < start) || query.end.is_some_and(|end| time > end)
        {
            continue;
        }
        let parents = snapshot.graph.parents(id).unwrap_or_default();
        if query.merges_only
            && !parents
                .first()
                .is_some_and(|first| parents.iter().any(|id| id != first))
        {
            continue;
        }
        candidates.push(id.clone());
    }

    let repository = snapshot.repository(cancel.clone());
    let mut candidates =
        repository.filter_commit_text(candidates, &query.author, &query.message)?;
    let mut result = SliceResult::default();
    if let Some(path) = &query.path {
        let mut comparisons = Vec::with_capacity(candidates.len());
        for (index, id) in candidates.iter().enumerate() {
            if index % 1024 == 0 {
                cancel.check()?;
            }
            let parent = snapshot.graph.parents(id).and_then(<[_]>::first);
            comparisons.push(PathComparison {
                commit: id.clone(),
                parent: parent.cloned(),
                parent_loaded: parent.is_some_and(|id| snapshot.layout.position(id).is_some()),
            });
        }
        let paths = repository.filter_path_changes(comparisons, path.as_slice())?;
        candidates.retain(|id| paths.commits.contains(id));
        result.paths = paths
            .paths
            .into_iter()
            .map(|(path, count)| PathCount { path, count })
            .collect();
        result.unavailable_path_parents = paths.unavailable_parents;
        result.paths_truncated = paths.paths_truncated;
    }

    let mut times = Vec::with_capacity(candidates.len());
    let mut authors = HashMap::new();
    let mut marks = BTreeSet::new();
    if query.tip.is_some()
        || query.start.is_some()
        || query.end.is_some()
        || query.merges_only
        || !query.author.is_empty()
        || !query.message.is_empty()
        || query.path.is_some()
    {
        result.mask.resize(snapshot.layout.ids().len(), 0);
    }
    for (index, id) in candidates.iter().enumerate() {
        if index % 1024 == 0 {
            cancel.check()?;
        }
        let position = snapshot
            .layout
            .position(id)
            .expect("slice ID belongs to snapshot");
        let summary = snapshot.summary(id).expect("loaded commit summary");
        let name = summary.author.as_slice();
        let email = summary.author_email.as_slice();
        // Group by recorded email, falling back to raw name for authors with no email.
        let key = (
            email.is_empty(),
            if email.is_empty() { name } else { email },
        );
        let entry = authors.entry(key).or_insert((name, email, 0));
        entry.2 += 1;
        result.rows.push(position.row);
        let author_time = summary.author_unix_seconds;
        let bounds = result
            .author_bounds
            .get_or_insert((author_time, author_time));
        bounds.0 = bounds.0.min(author_time);
        bounds.1 = bounds.1.max(author_time);
        if !result.mask.is_empty() {
            result.mask[position.row] = 1;
            let overview = &snapshot.overview;
            marks.insert((
                position.row / overview.rows_per_bin * overview.rows_per_bin,
                position.lane / overview.lanes_per_bin * overview.lanes_per_bin,
            ));
        }
        times.push(summary.unix_seconds);
    }
    result.overview_marks = marks.into_iter().collect();
    result.contributor_count = authors.len();
    let mut ranked: Vec<_> = authors.into_values().collect();
    ranked.sort_unstable_by(|a, b| b.2.cmp(&a.2).then(a.0.cmp(b.0)).then(a.1.cmp(b.1)));
    result.contributors = ranked
        .into_iter()
        .take(12)
        .map(|(name, email, count)| Contributor {
            name: Bytes::from(name),
            email: Bytes::from(email),
            count,
        })
        .collect();
    if let (Some(&start), Some(&end)) = (times.iter().min(), times.iter().max()) {
        result.start = Some(start);
        result.end = Some(end);
        result.activity = activity(start, end, &times);
    }
    cancel.check()?;
    Ok(result)
}

fn activity(start: i64, end: i64, times: &[i64]) -> Vec<ActivityBin> {
    let origin = i128::from(start);
    let span = i128::from(end) - origin + 1;
    let width = (span + 23) / 24;
    let mut bins: Vec<_> = (0..((span + width - 1) / width))
        .map(|index| ActivityBin {
            start: (origin + index * width) as i64,
            end: (origin + ((index + 1) * width).min(span) - 1) as i64,
            count: 0,
        })
        .collect();
    for &time in times {
        bins[((i128::from(time) - origin) / width) as usize].count += 1;
    }
    bins
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn activity_bins_include_endpoints_and_preserve_gaps() {
        let bins = activity(5, 6, &[5, 5, 6]);
        assert_eq!(bins.iter().map(|bin| bin.count).collect::<Vec<_>>(), [2, 1]);
        let bins = activity(i64::MIN, i64::MAX, &[i64::MIN, 0, i64::MAX]);
        assert_eq!(bins.len(), 24);
        assert_eq!(bins[0].start, i64::MIN);
        assert_eq!(bins[0].count, 1);
        assert_eq!(bins.last().unwrap().end, i64::MAX);
        assert_eq!(bins.last().unwrap().count, 1);
        assert_eq!(bins.iter().map(|bin| bin.count).sum::<usize>(), 3);
        assert!(bins.windows(2).all(|pair| pair[0].end + 1 == pair[1].start));
    }
}
