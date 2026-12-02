//! Reproducible history analysis over a fixed commit and its first-parent edges.

mod analytics;
mod lifecycle;
mod scan;

pub(crate) use analytics::AnalyticsCache;
pub use analytics::{AnalyticsEntry, AnalyticsPage, AnalyticsQuery, ContributorActivity};
pub(crate) use lifecycle::trace;
pub use lifecycle::{Lifecycle, LifecycleEvent, LifecycleKind, LifecycleQuery, RevisionSide};
pub(crate) use scan::Scan;

use repoverse_core::{Bytes, ObjectId};

/// Inclusive range measured by the selected commit's committer clock.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum AnalysisRange {
    /// All available ancestors through the selected commit's time.
    #[default]
    All,
    /// A window of UTC days ending at the selected commit's time.
    Days(u32),
    /// An inclusive Unix-seconds interval, capped at the selected commit's time.
    Custom {
        /// First included committer second.
        start: i64,
        /// Last requested committer second.
        end: i64,
    },
}

/// Exact repository and snapshot identity, with the analysis settings applied.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct AnalysisScope {
    /// Absolute Git directory bytes of the opened repository.
    pub git_dir: Bytes,
    /// Stored Git object format.
    pub object_format: String,
    /// First-parent starting point, selected by its full object ID.
    pub commit: ObjectId,
    /// Root tree of the selected commit.
    pub tree: ObjectId,
    /// Committer time recorded on the selected commit.
    pub snapshot_time: i64,
    /// Inclusive lower bound on committer time, when filtering by time.
    pub start: Option<i64>,
    /// Inclusive upper bound on committer time, when filtering by time.
    pub end: Option<i64>,
    /// Whether Git rename detection was requested for this scan.
    pub renames: bool,
}

/// The specific condition that ended the scan.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum AnalysisBoundary {
    /// A commit with no recorded parent was reached.
    #[default]
    Root,
    /// The session captured a shallow boundary.
    Shallow,
    /// The next commit or a required tree was unavailable locally.
    Missing,
    /// The configured commit budget was reached.
    CommitLimit,
    /// The change-record or Git output budget was reached.
    ChangeLimit,
    /// The lifecycle result reached its event budget.
    EventLimit,
}

/// Scan provenance and limits. A shallow boundary's own edge is never diffed.
#[derive(Clone, Debug, Default)]
pub struct AnalysisCoverage {
    /// Ending condition for the available first-parent scan.
    pub boundary: AnalysisBoundary,
    /// Oldest reached commit, possibly a boundary with an unscanned edge.
    pub oldest: Option<ObjectId>,
    /// Number of first-parent edge or root comparisons consumed.
    pub scanned: usize,
    /// Number of change records consumed, before time or path filters.
    pub scanned_changes: usize,
    /// Git skipped inexact rename detection for at least one comparison.
    pub rename_detection_limited: bool,
    /// Number of diff batches read from the disposable SQLite cache.
    pub cache_hits: usize,
    /// Number of diff batches requested from Git during the scan.
    pub git_batches: usize,
    /// Current size of the repository's disposable cache database.
    pub cache_bytes: u64,
    /// This request projected a new page from the current in-memory aggregation.
    pub reused: bool,
}

impl AnalysisCoverage {
    /// Whether every first-parent comparison and configured rename pass was available.
    pub fn complete(&self) -> bool {
        self.boundary == AnalysisBoundary::Root && !self.rename_detection_limited
    }
}
