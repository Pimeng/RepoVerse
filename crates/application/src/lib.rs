//! Desktop repository sessions and background queries without renderer types.

pub mod analysis;
pub mod code_world;
mod comparison;
mod index;
mod inspection;
mod related;
pub mod research;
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

/// Formats untrusted Git bytes for a desktop label or a multiline text viewer.
/// Invalid bytes and display controls are escaped. Exact identity remains the raw byte string.
pub fn display_text(raw: &[u8], multiline: bool) -> String {
    let mut out = String::with_capacity(raw.len());
    for chunk in raw.utf8_chunks() {
        for ch in chunk.valid().chars() {
            if matches!(ch, '\n' | '\r' | '\t') && multiline {
                out.push(ch);
            } else if ch.is_control()
                || matches!(ch, '\u{061c}' | '\u{200e}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
            {
                out.extend(ch.escape_default());
            } else {
                out.push(ch);
            }
        }
        for byte in chunk.invalid() {
            use std::fmt::Write;
            let _ = write!(out, "\\x{byte:02x}");
        }
    }
    out
}
