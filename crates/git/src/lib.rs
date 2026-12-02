//! Read-only Git CLI backend for RepoVerse.

mod analysis;
mod batch;
mod code;
mod commit;
mod diff;
mod history;
mod process;
mod repository;
mod shallow;
mod slice;
mod tree;

pub use analysis::{AnalysisCommit, HistoryChanges, HistoryComparison, decode_history_changes};
pub use history::{CommitSummary, HistoryOrder, SnapshotHistory, decode_commit};
pub use process::Cancellation;
pub use repository::GitRepository;
pub use slice::{PathChanges, PathComparison};
