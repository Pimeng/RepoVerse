//! Desktop repository sessions and background queries without renderer types.

pub mod code_world;
mod comparison;
mod index;
mod inspection;
mod related;
mod search;
mod slice;
mod snapshot;
mod spatial;
mod state;
mod temporal;
mod worker;

pub use comparison::{CommitComparison, CommitRelation, ComparisonStats};
pub use index::IndexStatus;
pub use inspection::{InspectionEntry, InspectionPage};
pub use related::{RelatedCommits, RelatedDirection};
pub use search::{SearchFilters, SearchHit};
pub use slice::{SliceQuery, SliceResult};
pub use snapshot::{Overview, Snapshot, Timings};
pub use spatial::{SpatialKind, SpatialOptions, SpatialScene, TimeSpacing};
pub use state::{AppState, View, Viewport};
pub use temporal::{DateBasis, EventOrder, Timeline};
pub use worker::{Event, Payload, Preview, Request, TaskHub, TaskId, TaskKind};
