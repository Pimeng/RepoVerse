//! Deterministic 3D commit layouts and spatial queries without renderer types.

mod arrange;
mod index;

use std::{
    collections::HashSet,
    time::{Duration, Instant},
};

use repoverse_core::{CommitGraph, ObjectId};

use self::index::SpatialIndex;
use crate::Layout;

/// Layout algorithm version used to identify reproducible coordinates.
pub const ALGORITHM_VERSION: u32 = 1;

/// A world-space point or direction in X/Y/Z order.
pub type Point = [f32; 3];

/// Selects the spatial dimensions emphasized by a layout.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum SpatialKind {
    /// Time extends along Z; concurrent channels spread along X and Y.
    #[default]
    River,
    /// Parent depth extends along Z, with first-parent tracks arranged radially.
    BranchTree,
    /// Commits occupy separate regions grouped by recorded author.
    Galaxy,
}

/// Time-axis metric for the river.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum TimeSpacing {
    /// Equal intervals in deterministic parent-first topological order.
    #[default]
    Compressed,
    /// Proportional intervals in recorded committer seconds, including clock skew.
    Real,
}

/// Layout controls applied to the same graph and metadata.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpatialOptions {
    /// Spatial arrangement.
    pub kind: SpatialKind,
    /// Time-axis metric used only by the river.
    pub time_spacing: TimeSpacing,
    /// Positive world scale. Normalized into the range 0.1 to 100.
    pub spacing: f32,
}

impl Default for SpatialOptions {
    fn default() -> Self {
        Self {
            kind: SpatialKind::River,
            time_spacing: TimeSpacing::Compressed,
            spacing: 1.0,
        }
    }
}

/// Layout input for one row of the canonical desktop graph.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct SpatialCommit {
    /// Original Git committer timestamp in Unix seconds.
    pub committer_seconds: i64,
    /// Stable author grouping key supplied by the snapshot.
    pub author_group: u64,
}

/// Axis-aligned bounds in world units.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Bounds {
    /// Inclusive minimum coordinate.
    pub min: Point,
    /// Inclusive maximum coordinate.
    pub max: Point,
}

impl Bounds {
    /// Midpoint of the bounds.
    pub fn center(self) -> Point {
        std::array::from_fn(|axis| self.min[axis] + self.extent(axis) * 0.5)
    }

    /// Measures the width along an axis in X/Y/Z order.
    pub fn extent(self, axis: usize) -> f32 {
        self.max[axis] - self.min[axis]
    }

    /// Tests whether the point lies in the inclusive volume.
    pub fn contains(self, point: Point) -> bool {
        (0..3).all(|axis| point[axis] >= self.min[axis] && point[axis] <= self.max[axis])
    }

    fn from_points(mut points: impl Iterator<Item = Point>) -> Self {
        let Some(first) = points.next() else {
            return Self::default();
        };
        let mut bounds = Self {
            min: first,
            max: first,
        };
        for point in points {
            bounds.include(point);
        }
        bounds
    }

    fn include(&mut self, point: Point) {
        for (axis, value) in point.into_iter().enumerate() {
            self.min[axis] = self.min[axis].min(value);
            self.max[axis] = self.max[axis].max(value);
        }
    }
}

/// One commit's location. The node's index is its row in the source 2D layout.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpatialNode {
    /// Rendered center in world coordinates.
    pub point: Point,
    /// Original topology routing lane. Its value has no branch ownership meaning.
    pub lane: usize,
    /// Index of the node's layout region.
    pub region: u32,
}

/// A distinct directed Git parent edge, in source-row and raw parent order.
#[derive(Clone, Debug, PartialEq)]
pub struct SpatialEdge {
    /// Row of the commit containing the parent header.
    pub child: usize,
    /// Row of a loaded parent.
    pub parent: Option<usize>,
    /// Full ID of a parent outside the loaded graph.
    pub boundary_parent: Option<ObjectId>,
    /// Index of the first occurrence in the raw Git parent list.
    pub parent_order: usize,
    /// Polyline from the child to the parent or boundary endpoint.
    pub points: [Point; 4],
}

/// A labelled grouping based on the chosen layout's organizing dimension.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpatialRegion {
    /// Routing lane, branch track, or author key depending on the layout.
    pub group: u64,
    /// Center of the member commit points.
    pub center: Point,
    /// Number of member commits.
    pub count: usize,
    /// Canonical row of a member, suitable for fetching a label from the snapshot.
    pub first_row: usize,
}

/// A bounded detail batch and the aggregate that can stand in for its commits.
#[derive(Clone, Debug, PartialEq)]
pub struct SpatialChunk {
    /// Bounding box of the actual commit centers, for culling and hit testing.
    pub bounds: Bounds,
    /// Bounds expanded to include the paths of every edge owned by this chunk.
    pub edge_bounds: Bounds,
    /// Canonical commit rows contained in the chunk, sorted in ascending order.
    pub rows: Vec<usize>,
    /// Edge indexes owned by this chunk. Each edge is assigned to its child chunk.
    pub edges: Vec<usize>,
    /// Centroid of the member commit points.
    pub center: Point,
}

/// Spatial arrangement, batching metadata and index for an existing commit graph.
pub struct SpatialLayout {
    /// Normalized options used to build this layout.
    pub options: SpatialOptions,
    /// Nodes indexed by their original 2D layout row, sharing its ID mapping.
    pub nodes: Vec<SpatialNode>,
    /// True parent edges with their paths, including boundaries.
    pub edges: Vec<SpatialEdge>,
    /// Semantic regions for this layout.
    pub regions: Vec<SpatialRegion>,
    /// Spatial detail batches, also used as far-distance aggregates.
    pub chunks: Vec<SpatialChunk>,
    /// Bounds of every commit center and all edge paths.
    pub bounds: Bounds,
    /// Time spent computing coordinates, regions and edge paths.
    pub layout_time: Duration,
    /// Time spent indexing commit positions and partitioning render batches.
    pub index_time: Duration,
    index: SpatialIndex,
}

impl SpatialLayout {
    /// Locates nodes and true parent edges, then partitions them into spatial chunks.
    ///
    /// The metadata must be in the order of `lanes.ids()`; None indicates a
    /// mismatched length or cooperative cancellation during construction.
    pub fn build(
        graph: &CommitGraph,
        lanes: &Layout,
        commits: &[SpatialCommit],
        mut options: SpatialOptions,
        canceled: impl Fn() -> bool,
    ) -> Option<Self> {
        if commits.len() != lanes.ids().len() || canceled() {
            return None;
        }
        options.spacing = if options.spacing.is_finite() {
            options.spacing.clamp(0.1, 100.0)
        } else {
            SpatialOptions::default().spacing
        };
        let started = Instant::now();
        let (nodes, regions) = arrange::positions(graph, lanes, commits, options, &canceled)?;
        let edges = arrange_edges(graph, lanes, &nodes, options, &canceled)?;
        let bounds = Bounds::from_points(
            nodes
                .iter()
                .map(|node| node.point)
                .chain(edges.iter().flat_map(|edge| edge.points)),
        );
        let layout_time = started.elapsed();
        let started = Instant::now();
        let (index, chunks) = SpatialIndex::build(&nodes, &edges, &canceled)?;
        Some(Self {
            options,
            nodes,
            edges,
            regions,
            chunks,
            bounds,
            layout_time,
            index_time: started.elapsed(),
            index,
        })
    }

    /// Returns chunk indexes whose node bounds can intersect a picking ray.
    ///
    /// The allowed distance from the ray grows from `start_radius` by `slope`
    /// units per unit of depth. Results are conservative for screen-space picking.
    pub fn candidate_chunks(
        &self,
        origin: Point,
        direction: Point,
        max_distance: f32,
        start_radius: f32,
        slope: f32,
    ) -> Vec<usize> {
        index::Ray::new(origin, direction, max_distance, start_radius, slope)
            .map_or_else(Vec::new, |ray| self.index.candidates(&ray))
    }

    /// Finds the visible row closest to the ray in projected distance.
    ///
    /// Uses the same radius metric as `candidate_chunks` and resolves ties by
    /// distance from the origin, then row. The caller supplies eligibility.
    pub fn pick(
        &self,
        origin: Point,
        direction: Point,
        max_distance: f32,
        start_radius: f32,
        slope: f32,
        visible: impl Fn(usize) -> bool,
    ) -> Option<usize> {
        let ray = index::Ray::new(origin, direction, max_distance, start_radius, slope)?;
        self.index
            .candidates(&ray)
            .into_iter()
            .flat_map(|chunk| self.chunks[chunk].rows.iter().copied())
            .filter(|&row| visible(row))
            .filter_map(|row| {
                ray.projected_distance(self.nodes[row].point)
                    .map(|(distance, depth)| (distance, depth, row))
            })
            .min_by(|a, b| {
                a.0.total_cmp(&b.0)
                    .then_with(|| a.1.total_cmp(&b.1))
                    .then_with(|| a.2.cmp(&b.2))
            })
            .map(|(_, _, row)| row)
    }
}

fn arrange_edges(
    graph: &CommitGraph,
    lanes: &Layout,
    nodes: &[SpatialNode],
    options: SpatialOptions,
    canceled: &impl Fn() -> bool,
) -> Option<Vec<SpatialEdge>> {
    let mut edges = Vec::with_capacity(lanes.edges().len());
    let mut seen = HashSet::new();
    for (child, id) in lanes.ids().iter().enumerate() {
        if child % 1024 == 0 && canceled() {
            return None;
        }
        let start = nodes[child].point;
        let parents = graph.parents(id).unwrap_or_default();
        seen.clear();
        for (parent_order, id) in parents.iter().enumerate() {
            if parent_order % 1024 == 0 && parents.len() > 1024 && canceled() {
                return None;
            }
            if parents.len() > 1 && !seen.insert(id) {
                continue;
            }
            let parent = lanes.position(id).map(|position| position.row);
            let end = parent.map_or_else(
                || boundary_point(start, parent_order, options.spacing),
                |parent| nodes[parent].point,
            );
            edges.push(SpatialEdge {
                child,
                parent,
                boundary_parent: parent.is_none().then(|| id.clone()),
                parent_order,
                points: edge_path(start, end, options.kind),
            });
        }
    }
    Some(edges)
}

fn boundary_point(start: Point, index: usize, spacing: f32) -> Point {
    let spread = (index as f32).sqrt() * spacing;
    let angle = index as f32 * arrange::GOLDEN_ANGLE;
    [
        start[0] + spread * angle.cos(),
        start[1] + spread * angle.sin(),
        start[2] - 0.85 * spacing,
    ]
}

fn edge_path(start: Point, end: Point, kind: SpatialKind) -> [Point; 4] {
    if kind == SpatialKind::Galaxy {
        [start, blend(start, end, 0.33), blend(start, end, 0.66), end]
    } else {
        let delta = end[2] - start[2];
        [
            start,
            [start[0], start[1], start[2] + delta * 0.26],
            [end[0], end[1], start[2] + delta * 0.74],
            end,
        ]
    }
}

fn blend(start: Point, end: Point, amount: f32) -> Point {
    std::array::from_fn(|axis| start[axis] + (end[axis] - start[axis]) * amount)
}
