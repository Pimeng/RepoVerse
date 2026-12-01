use std::{collections::HashMap, sync::Arc};

use repoverse_core::{Error, RefKind, Result};
use repoverse_git::Cancellation;
use repoverse_layout::spatial::{SpatialCommit, SpatialLayout};

pub use repoverse_layout::spatial::{SpatialKind, SpatialOptions, TimeSpacing};

use crate::{Snapshot, Timeline};

/// Renderer data derived from the currently loaded graph, keyed by the shared row index.
pub struct SpatialScene {
    /// Geometry and spatial index produced on the worker.
    pub layout: SpatialLayout,
    /// Event orderings for the same graph, reusable between layouts.
    pub timeline: Arc<Timeline>,
    /// HEAD, branch, and tag flags, using bits one, two, and four respectively.
    pub markers: Vec<u8>,
    /// Deterministic author group for each row.
    pub authors: Vec<i32>,
    /// Year bucket measured from Unix epoch for each row's committer date.
    pub periods: Vec<i32>,
}

impl SpatialScene {
    pub(crate) fn build(
        snapshot: &Snapshot,
        options: SpatialOptions,
        timeline: Arc<Timeline>,
        cancel: &Cancellation,
    ) -> Result<Self> {
        let ids = snapshot.layout.ids();
        let mut markers = vec![0; ids.len()];
        if let Some(position) = snapshot
            .info
            .head
            .id()
            .and_then(|id| snapshot.layout.position(id))
        {
            markers[position.row] |= 1;
        }
        for entry in snapshot.refs.iter() {
            if let Some(position) = entry
                .commit_id
                .as_ref()
                .and_then(|id| snapshot.layout.position(id))
            {
                markers[position.row] |= match entry.kind {
                    RefKind::LocalBranch | RefKind::RemoteBranch => 2,
                    RefKind::Tag => 4,
                    RefKind::Other => 0,
                };
            }
        }
        let mut groups = HashMap::new();
        let mut commits = Vec::with_capacity(ids.len());
        let mut authors = Vec::with_capacity(ids.len());
        let mut periods = Vec::with_capacity(ids.len());
        for (row, id) in ids.iter().enumerate() {
            if row % 1024 == 0 {
                cancel.check()?;
            }
            let record = snapshot
                .summary(id)
                .ok_or_else(|| Error::InvalidData(format!("missing commit summary for {id}")))?;
            let key = if record.author_email.as_slice().is_empty() {
                record.author.as_slice()
            } else {
                record.author_email.as_slice()
            };
            let next = groups.len() as u64;
            let author_group = *groups
                .entry((record.author_email.as_slice().is_empty(), key))
                .or_insert(next);
            let committer_seconds = record.unix_seconds;
            commits.push(SpatialCommit {
                committer_seconds,
                author_group,
            });
            authors.push(author_group as i32);
            periods.push(
                committer_seconds
                    .div_euclid(31_557_600)
                    .clamp(i32::MIN as i64, i32::MAX as i64) as i32,
            );
        }
        let layout =
            SpatialLayout::build(&snapshot.graph, &snapshot.layout, &commits, options, || {
                cancel.is_canceled()
            })
            .ok_or(Error::Canceled)?;
        Ok(Self {
            layout,
            timeline,
            markers,
            authors,
            periods,
        })
    }
}
