use std::collections::HashSet;

use repoverse_core::{Error, ObjectId, Result};
use repoverse_git::Cancellation;

use crate::Snapshot;

/// Traverse the loaded graph in one direction from a seed commit.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum RelatedDirection {
    /// Follow available parent links, which is also used for reference reachability.
    Ancestors,
    /// Follow available child links.
    Descendants,
}

/// A bounded set of nearest loaded commits in traversal order.
pub struct RelatedCommits {
    /// Fixed session rows, beginning with the seed object.
    pub rows: Vec<usize>,
    /// Full Git IDs corresponding to the rows.
    pub ids: Vec<ObjectId>,
    /// Whether additional loaded objects exist beyond the selection limit.
    pub limited: bool,
}

pub(crate) fn select_related(
    snapshot: &Snapshot,
    seed: &ObjectId,
    direction: RelatedDirection,
    limit: usize,
    cancel: &Cancellation,
) -> Result<RelatedCommits> {
    let seed_row = snapshot.layout.position(seed).ok_or_else(|| {
        Error::InvalidInput("the starting commit is outside the loaded graph".into())
    })?;
    let limit = limit.clamp(1, 10_000);
    let ids = snapshot.layout.ids();
    let mut rows = vec![seed_row.row];
    let mut visited = HashSet::from([seed_row.row]);
    let mut cursor = 0;
    let mut limited = false;
    // Appending to the output doubles as the breadth-first queue. A selection
    // never allocates a mark array proportional to the whole graph.
    'walk: while let Some(&row) = rows.get(cursor) {
        cancel.check()?;
        cursor += 1;
        let id = &ids[row];
        let adjacent = match direction {
            RelatedDirection::Ancestors if !snapshot.order.shallow_roots.contains(id) => {
                snapshot.graph.parents(id).unwrap_or_default()
            }
            RelatedDirection::Ancestors => &[],
            RelatedDirection::Descendants => snapshot.graph.children(id),
        };
        for neighbor in adjacent {
            cancel.check()?;
            if direction == RelatedDirection::Descendants
                && snapshot.order.shallow_roots.contains(neighbor)
            {
                continue;
            }
            if let Some(position) = snapshot.layout.position(neighbor)
                && visited.insert(position.row)
            {
                if rows.len() == limit {
                    limited = true;
                    break 'walk;
                }
                rows.push(position.row);
            }
        }
    }
    Ok(RelatedCommits {
        ids: rows.iter().map(|&row| ids[row].clone()).collect(),
        rows,
        limited,
    })
}
