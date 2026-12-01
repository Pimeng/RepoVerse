//! Deterministic, renderer-independent lane layout for a commit DAG.

use std::{
    collections::{BTreeSet, HashMap, HashSet},
    ops::Range,
};

use repoverse_core::{CommitGraph, ObjectId};

pub mod city;
pub mod spatial;

/// A row and lane in the laid-out graph.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Position {
    /// Child-before-parent position in the displayed history.
    pub row: usize,
    /// Column assigned by the routing algorithm.
    pub lane: usize,
}

/// The connection from a child row to its parent or to a boundary marker.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Edge {
    /// Source commit.
    pub child: Position,
    /// Loaded parent position or the visual end of a boundary hint.
    pub parent: Position,
    /// True when the parent object is outside the loaded graph.
    pub boundary: bool,
}

/// Layout output and its viewport index. All coordinates use integer grid units.
pub struct Layout {
    ids: Vec<ObjectId>,
    positions: HashMap<ObjectId, Position>,
    lanes: usize,
    edges: Vec<Edge>,
    buckets: Vec<Vec<Vec<usize>>>,
}

impl Layout {
    /// Reserves the child's lane for its first parent whenever that parent has
    /// no existing lane. Lanes describe routing only, never branch ownership.
    pub fn build(graph: &CommitGraph) -> Self {
        Self::build_interruptible(graph, || false).expect("uninterrupted layout")
    }

    /// Builds a layout with a cooperative cancellation check between batches.
    pub fn build_interruptible(graph: &CommitGraph, canceled: impl Fn() -> bool) -> Option<Self> {
        let input_rows: HashMap<_, _> = graph
            .nodes()
            .iter()
            .enumerate()
            .map(|(row, node)| (&node.id, row))
            .collect();
        let input_is_ordered = graph.nodes().iter().enumerate().all(|(row, node)| {
            node.parents
                .iter()
                .all(|id| input_rows.get(id).is_none_or(|parent| *parent > row))
        });
        let ids: Vec<_> = if input_is_ordered {
            graph.nodes().iter().map(|node| node.id.clone()).collect()
        } else {
            graph.topological_order().to_vec()
        };
        let mut positions: HashMap<_, _> = ids
            .iter()
            .enumerate()
            .map(|(row, id)| (id.clone(), Position { row, lane: 0 }))
            .collect();
        let mut active = HashMap::new();
        let mut free = BTreeSet::new();
        let mut lanes = 0;
        let mut edges = Vec::new();
        for (row, id) in ids.iter().enumerate() {
            if row % 1024 == 0 && canceled() {
                return None;
            }
            let lane = active
                .remove(id)
                .unwrap_or_else(|| acquire(&mut free, &mut lanes));
            let child = Position { row, lane };
            positions.insert(id.clone(), child);
            let mut own_lane = Some(lane);
            let mut boundary_lanes = Vec::new();
            let mut seen = HashSet::new();
            for parent in graph.parents(id).unwrap_or_default() {
                if !seen.insert(parent) {
                    continue;
                }
                let (target, boundary) = if let Some(position) = positions.get(parent) {
                    let parent_lane = *active.entry(parent.clone()).or_insert_with(|| {
                        own_lane
                            .take()
                            .unwrap_or_else(|| acquire(&mut free, &mut lanes))
                    });
                    (
                        Position {
                            row: position.row,
                            lane: parent_lane,
                        },
                        false,
                    )
                } else {
                    let boundary_lane = own_lane
                        .take()
                        .unwrap_or_else(|| acquire(&mut free, &mut lanes));
                    boundary_lanes.push(boundary_lane);
                    (
                        Position {
                            row: row + 1,
                            lane: boundary_lane,
                        },
                        true,
                    )
                };
                edges.push(Edge {
                    child,
                    parent: target,
                    boundary,
                });
            }
            if let Some(released) = own_lane {
                free.insert(released);
            }
            free.extend(boundary_lanes);
        }
        // Each edge is stored once, in a band as wide as its span or larger.
        // A viewport can find crossing edges by also reading the preceding band.
        let mut buckets = Vec::<Vec<Vec<usize>>>::new();
        for (index, edge) in edges.iter().enumerate() {
            if index % 4096 == 0 && canceled() {
                return None;
            }
            let span = (edge.parent.row - edge.child.row).next_power_of_two();
            let level = span.trailing_zeros() as usize;
            let band = edge.child.row / span;
            if buckets.len() <= level {
                buckets.resize_with(level + 1, Vec::new);
            }
            if buckets[level].len() <= band {
                buckets[level].resize_with(band + 1, Vec::new);
            }
            buckets[level][band].push(index);
        }
        Some(Self {
            ids,
            positions,
            lanes,
            edges,
            buckets,
        })
    }

    /// Commit IDs indexed by row.
    pub fn ids(&self) -> &[ObjectId] {
        &self.ids
    }

    /// Resolves a commit ID to its row and lane.
    pub fn position(&self, id: &ObjectId) -> Option<Position> {
        self.positions.get(id).copied()
    }

    /// Number of lanes occupied at some point in the layout.
    pub fn lanes(&self) -> usize {
        self.lanes
    }

    /// Visits edges whose vertical spans intersect the requested row range.
    pub fn visible_edges(&self, rows: Range<usize>) -> impl Iterator<Item = &Edge> {
        self.buckets
            .iter()
            .enumerate()
            .flat_map(move |(level, bands)| {
                let first = ((rows.start >> level).saturating_sub(1)).min(bands.len());
                let last = ((rows.end >> level) + 1).min(bands.len());
                bands[first..last].iter().flatten().filter_map({
                    let empty = rows.is_empty();
                    let start = rows.start;
                    let end = rows.end;
                    move |&index| {
                        let edge = &self.edges[index];
                        (!empty && edge.child.row < end && edge.parent.row >= start).then_some(edge)
                    }
                })
            })
    }

    /// Every edge, in source-row and raw-parent order.
    pub fn edges(&self) -> &[Edge] {
        &self.edges
    }
}

fn acquire(free: &mut BTreeSet<usize>, lanes: &mut usize) -> usize {
    free.pop_first().unwrap_or_else(|| {
        *lanes += 1;
        *lanes - 1
    })
}
