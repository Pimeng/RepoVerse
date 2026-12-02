use repoverse_core::{Error, Result};
use repoverse_git::Cancellation;

use crate::Snapshot;

/// One deterministic playback order, indexed by stable rows of the loaded graph.
pub struct EventOrder {
    /// Event rank to graph row. Rank zero is the earliest event in this order.
    pub rows: Vec<usize>,
    /// Graph row to event rank, the inverse of [`Self::rows`].
    pub ranks: Vec<usize>,
    /// Recorded Unix seconds by event rank. Topology mode shows committer dates.
    pub times: Vec<i64>,
    /// Graph rows with at least one loaded parent occurring later in this order.
    pub conflicts: Vec<usize>,
    /// Sorted event ranks of commits with more than one recorded parent.
    pub merges: Vec<usize>,
}

impl EventOrder {
    fn new(rows: Vec<usize>, times_by_row: &[i64]) -> Self {
        let mut ranks = vec![0; rows.len()];
        let mut times = Vec::with_capacity(rows.len());
        for (rank, &row) in rows.iter().enumerate() {
            ranks[row] = rank;
            times.push(times_by_row[row]);
        }
        Self {
            rows,
            ranks,
            times,
            conflicts: Vec::new(),
            merges: Vec::new(),
        }
    }

    fn calendar(times_by_row: &[i64]) -> Self {
        let mut rows: Vec<_> = (0..times_by_row.len()).collect();
        // A tie follows the same parent-first order as topology playback.
        rows.sort_unstable_by_key(|&row| (times_by_row[row], std::cmp::Reverse(row)));
        Self::new(rows, times_by_row)
    }

    /// Determines whether a commit has occurred at the supplied cursor.
    /// A cursor is a count, so zero exposes no events and `rows.len()` exposes all.
    pub fn visible(&self, row: usize, cursor: usize) -> bool {
        self.ranks.get(row).is_some_and(|&rank| rank < cursor)
    }
}

/// Git signature date to use for calendar playback or a date-based jump.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum DateBasis {
    /// Timestamp recorded in the committer signature.
    Committer,
    /// Timestamp recorded in the author signature.
    Author,
}

/// Immutable event orders over the same loaded snapshot. Changing the cursor does not alter layout.
pub struct Timeline {
    /// Loaded parents occur before all of their loaded children.
    pub topology: EventOrder,
    /// Sequence sorted by the original committer timestamp.
    pub committer: EventOrder,
    /// Sequence sorted by the original author timestamp.
    pub author: EventOrder,
}

impl Timeline {
    /// Builds the three playback indexes and marks clock ordering conflicts on a worker.
    pub fn build(snapshot: &Snapshot, cancel: &Cancellation) -> Result<Self> {
        let ids = snapshot.layout.ids();
        let mut committer_times = Vec::with_capacity(ids.len());
        let mut author_times = Vec::with_capacity(ids.len());
        for (row, id) in ids.iter().enumerate() {
            if row % 1024 == 0 {
                cancel.check()?;
            }
            let summary = snapshot
                .summary(id)
                .ok_or_else(|| Error::InvalidData(format!("commit {id} has no summary")))?;
            committer_times.push(summary.unix_seconds);
            author_times.push(summary.author_unix_seconds);
        }
        let mut timeline = Self::from_times(&committer_times, &author_times);
        for (row, id) in ids.iter().enumerate() {
            if row % 1024 == 0 {
                cancel.check()?;
            }
            let parents = snapshot.graph.parents(id).unwrap_or_default();
            if parents.len() > 1 {
                for order in [
                    &mut timeline.topology,
                    &mut timeline.committer,
                    &mut timeline.author,
                ] {
                    order.merges.push(order.ranks[row]);
                }
            }
            let loaded_parents = parents
                .iter()
                .filter_map(|parent| snapshot.layout.position(parent).map(|pos| pos.row));
            timeline.mark_conflicts(row, loaded_parents);
        }
        for order in [
            &mut timeline.topology,
            &mut timeline.committer,
            &mut timeline.author,
        ] {
            order.merges.sort_unstable();
        }
        cancel.check()?;
        Ok(timeline)
    }

    fn from_times(committer: &[i64], author: &[i64]) -> Self {
        Self {
            topology: EventOrder::new((0..committer.len()).rev().collect(), committer),
            committer: EventOrder::calendar(committer),
            author: EventOrder::calendar(author),
        }
    }

    fn mark_conflicts(&mut self, row: usize, parents: impl Iterator<Item = usize> + Clone) {
        for order in [&mut self.committer, &mut self.author] {
            if parents.clone().any(|p| order.ranks[p] > order.ranks[row]) {
                order.conflicts.push(row);
            }
        }
    }

    /// Count of calendar events at or before `timestamp`, including every simultaneous event.
    pub fn calendar_cursor(&self, basis: DateBasis, timestamp: i64) -> usize {
        let order = match basis {
            DateBasis::Committer => &self.committer,
            DateBasis::Author => &self.author,
        };
        order.times.partition_point(|&time| time <= timestamp)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn calendar_uses_raw_dates_and_ties_favor_parent_first() {
        let mut timeline = Timeline::from_times(&[5, 10, 5, 30], &[50, 20, 50, 10]);
        timeline.mark_conflicts(0, [1, 2].into_iter());
        assert_eq!(timeline.topology.rows, [3, 2, 1, 0]);
        assert_eq!(timeline.committer.rows, [2, 0, 1, 3]);
        assert_eq!(timeline.committer.conflicts, [0]);
        assert_eq!(timeline.author.rows, [3, 1, 2, 0]);
        assert!(timeline.author.conflicts.is_empty());
        assert_eq!(timeline.calendar_cursor(DateBasis::Committer, 4), 0);
        assert_eq!(timeline.calendar_cursor(DateBasis::Committer, 5), 2);
        assert_eq!(timeline.calendar_cursor(DateBasis::Author, 20), 2);
        assert_eq!(timeline.calendar_cursor(DateBasis::Committer, i64::MAX), 4);
    }

    #[test]
    fn seeks_and_rewinds_have_no_dependency_on_previous_cursor() {
        let timeline = Timeline::from_times(&[5, 1, 3], &[7, 2, 1]);
        let order = &timeline.committer;
        let visibility = |cursor| {
            (0..3)
                .map(|row| order.visible(row, cursor))
                .collect::<Vec<_>>()
        };
        assert_eq!(visibility(3), [true, true, true]);
        assert_eq!(visibility(1), [false, true, false]);
        assert_eq!(visibility(0), [false, false, false]);
        assert_eq!(visibility(1), [false, true, false]);
        assert!(!order.visible(3, 3));
        assert_eq!(
            Timeline::from_times(&[], &[]).calendar_cursor(DateBasis::Author, 0),
            0
        );
    }
}
