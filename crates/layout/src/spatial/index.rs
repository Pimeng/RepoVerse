use super::{Bounds, Point, SpatialChunk, SpatialEdge, SpatialNode};

const CHUNK_CAPACITY: usize = 192;

enum Children {
    Chunks(usize),
    Nodes(usize, usize),
}

struct Partition {
    bounds: Bounds,
    children: Children,
}

#[derive(Default)]
pub(super) struct SpatialIndex {
    partitions: Vec<Partition>,
}

impl SpatialIndex {
    pub(super) fn build(
        nodes: &[SpatialNode],
        edges: &[SpatialEdge],
        canceled: &impl Fn() -> bool,
    ) -> Option<(Self, Vec<SpatialChunk>)> {
        let mut index = Self::default();
        let mut chunks = Vec::new();
        if nodes.is_empty() {
            return Some((index, chunks));
        }
        let mut rows: Vec<_> = (0..nodes.len()).collect();
        index.partition(nodes, &mut rows, &mut chunks, canceled)?;
        let mut chunk_by_row = vec![0; nodes.len()];
        for (index, chunk) in chunks.iter().enumerate() {
            for &row in &chunk.rows {
                chunk_by_row[row] = index;
            }
        }
        for (index, edge) in edges.iter().enumerate() {
            if index % 2048 == 0 && canceled() {
                return None;
            }
            let chunk = &mut chunks[chunk_by_row[edge.child]];
            chunk.edges.push(index);
            for point in edge.points {
                chunk.edge_bounds.include(point);
            }
        }
        Some((index, chunks))
    }

    fn partition(
        &mut self,
        nodes: &[SpatialNode],
        rows: &mut [usize],
        chunks: &mut Vec<SpatialChunk>,
        canceled: &impl Fn() -> bool,
    ) -> Option<usize> {
        if canceled() {
            return None;
        }
        let points = |row: &usize| nodes[*row].point;
        let bounds = Bounds::from_points(rows.iter().map(points));
        let index = self.partitions.len();
        self.partitions.push(Partition {
            bounds,
            children: Children::Chunks(chunks.len()),
        });
        if rows.len() <= CHUNK_CAPACITY {
            rows.sort_unstable();
            let mut total = [0.0; 3];
            for point in rows.iter().map(points) {
                for (total, axis) in total.iter_mut().zip(point) {
                    *total += f64::from(axis);
                }
            }
            chunks.push(SpatialChunk {
                bounds,
                edge_bounds: bounds,
                rows: rows.to_vec(),
                edges: Vec::new(),
                center: total.map(|axis| (axis / rows.len() as f64) as f32),
            });
        } else {
            let axis = (0..3)
                .max_by(|&a, &b| bounds.extent(a).total_cmp(&bounds.extent(b)))
                .unwrap();
            let middle = rows.len() / 2;
            rows.select_nth_unstable_by(middle, |&a, &b| {
                nodes[a].point[axis]
                    .total_cmp(&nodes[b].point[axis])
                    .then(a.cmp(&b))
            });
            let (left, right) = rows.split_at_mut(middle);
            let left = self.partition(nodes, left, chunks, canceled)?;
            let right = self.partition(nodes, right, chunks, canceled)?;
            self.partitions[index].children = Children::Nodes(left, right);
        }
        Some(index)
    }

    pub(super) fn candidates(&self, ray: &Ray) -> Vec<usize> {
        if self.partitions.is_empty() {
            return Vec::new();
        }
        let mut matching = Vec::new();
        let mut stack = vec![0];
        while let Some(index) = stack.pop() {
            let partition = &self.partitions[index];
            if !ray.intersects(partition.bounds) {
                continue;
            }
            match partition.children {
                Children::Chunks(chunk) => matching.push(chunk),
                Children::Nodes(left, right) => stack.extend([right, left]),
            }
        }
        matching
    }
}

pub(super) struct Ray {
    origin: Point,
    direction: Point,
    max_distance: f32,
    start_radius: f32,
    slope: f32,
}

impl Ray {
    pub(super) fn new(
        origin: Point,
        direction: Point,
        max_distance: f32,
        start_radius: f32,
        slope: f32,
    ) -> Option<Self> {
        if !origin.into_iter().chain(direction).all(f32::is_finite)
            || ![max_distance, start_radius, slope]
                .into_iter()
                .all(|value| value.is_finite() && value >= 0.0)
        {
            return None;
        }
        let length = dot(direction, direction).sqrt();
        if length == 0.0 || !length.is_finite() {
            return None;
        }
        Some(Self {
            origin,
            direction: direction.map(|axis| axis / length),
            max_distance,
            start_radius,
            slope,
        })
    }

    fn intersects(&self, bounds: Bounds) -> bool {
        // Maximum depth for any point in this partition gives an upper bound
        // on the picking radius. Expanded AABB tests may admit extra chunks.
        let furthest = std::array::from_fn(|axis| {
            if self.direction[axis] >= 0.0 {
                bounds.max[axis] - self.origin[axis]
            } else {
                bounds.min[axis] - self.origin[axis]
            }
        });
        let depth = dot(furthest, self.direction).clamp(0.0, self.max_distance);
        let radius = self.start_radius + depth * self.slope;
        let mut entry = 0.0f32;
        let mut exit = self.max_distance;
        for axis in 0..3 {
            let origin = self.origin[axis];
            let offset = self.direction[axis];
            let lower = bounds.min[axis] - radius;
            let upper = bounds.max[axis] + radius;
            if offset == 0.0 {
                if origin < lower || origin > upper {
                    return false;
                }
                continue;
            }
            let a = (lower - origin) / offset;
            let b = (upper - origin) / offset;
            entry = entry.max(a.min(b));
            exit = exit.min(a.max(b));
            if entry > exit {
                return false;
            }
        }
        true
    }

    pub(super) fn projected_distance(&self, point: Point) -> Option<(f32, f32)> {
        let delta = std::array::from_fn(|axis| point[axis] - self.origin[axis]);
        let depth = dot(delta, self.direction);
        if depth < 0.0 || depth > self.max_distance {
            return None;
        }
        let radius = self.start_radius + depth * self.slope;
        let lateral = std::array::from_fn(|axis| delta[axis] - depth * self.direction[axis]);
        let distance = dot(lateral, lateral).sqrt();
        (distance <= radius).then(|| {
            let projected = if radius == 0.0 {
                0.0
            } else {
                distance / radius
            };
            (projected, depth)
        })
    }
}

fn dot(a: Point, b: Point) -> f32 {
    a.into_iter().zip(b).map(|(a, b)| a * b).sum()
}
