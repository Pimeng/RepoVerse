use std::collections::HashMap;

use repoverse_core::CommitGraph;

use crate::Layout;

use super::{
    Point, SpatialCommit, SpatialKind, SpatialNode, SpatialOptions, SpatialRegion, TimeSpacing,
};

pub(super) const GOLDEN_ANGLE: f32 = 2.399_963_1;

pub(super) fn positions(
    graph: &CommitGraph,
    lanes: &Layout,
    commits: &[SpatialCommit],
    options: SpatialOptions,
    canceled: &impl Fn() -> bool,
) -> Option<(Vec<SpatialNode>, Vec<SpatialRegion>)> {
    let mut topology_lanes = Vec::with_capacity(lanes.ids().len());
    for (row, id) in lanes.ids().iter().enumerate() {
        if row % 1024 == 0 && canceled() {
            return None;
        }
        topology_lanes.push(lanes.position(id).unwrap().lane);
    }
    let coordinates = match options.kind {
        SpatialKind::River => river(&topology_lanes, commits, options.time_spacing, canceled)?,
        SpatialKind::BranchTree => branch_tree(graph, lanes, canceled)?,
        SpatialKind::Galaxy => galaxy(commits, canceled)?,
    };
    let mut nodes = Vec::with_capacity(coordinates.len());
    let mut regions = Vec::<SpatialRegion>::new();
    let mut region_by_group = HashMap::new();
    let mut totals = Vec::<[f64; 3]>::new();
    for (row, (point, group)) in coordinates.into_iter().enumerate() {
        if row % 1024 == 0 && canceled() {
            return None;
        }
        let region = *region_by_group.entry(group).or_insert_with(|| {
            let index = regions.len();
            regions.push(SpatialRegion {
                group,
                center: [0.0; 3],
                count: 0,
                first_row: row,
            });
            totals.push([0.0; 3]);
            index
        });
        let point = point.map(|axis| axis * options.spacing);
        for (total, axis) in totals[region].iter_mut().zip(point) {
            *total += f64::from(axis);
        }
        regions[region].count += 1;
        nodes.push(SpatialNode {
            point,
            lane: topology_lanes[row],
            region: region as u32,
        });
    }
    for (region, total) in regions.iter_mut().zip(totals) {
        region.center = total.map(|axis| (axis / region.count as f64) as f32);
    }
    Some((nodes, regions))
}

fn river(
    lanes: &[usize],
    commits: &[SpatialCommit],
    time_spacing: TimeSpacing,
    canceled: &impl Fn() -> bool,
) -> Option<Vec<(Point, u64)>> {
    let mut coordinates = Vec::with_capacity(commits.len());
    let span = commits.len().saturating_sub(1) as f64;
    let real_range = (time_spacing == TimeSpacing::Real).then(|| {
        let mut times = commits.iter().map(|commit| commit.committer_seconds);
        let first = times.next().unwrap_or_default();
        let (earliest, latest) = times.fold((first, first), |(earliest, latest), seconds| {
            (earliest.min(seconds), latest.max(seconds))
        });
        let width = (i128::from(latest) - i128::from(earliest)) as f64;
        (i128::from(earliest), width.max(1.0))
    });
    let mut transversals = Vec::new();
    let mut coincidences = HashMap::new();
    for (row, commit) in commits.iter().enumerate() {
        if row % 1024 == 0 && canceled() {
            return None;
        }
        let lane = lanes[row];
        while transversals.len() <= lane {
            transversals.push(transverse(transversals.len(), 3.0));
        }
        let [x, mut y] = transversals[lane];
        let z = if let Some((earliest, width)) = real_range {
            // Equal timestamps stay at equal Z. Fan repeated points out along
            // the transverse axes so that several commits in one second remain pickable.
            let seen = coincidences
                .entry((commit.committer_seconds, lane))
                .or_insert(0);
            y += if *seen % 2 == 0 {
                -(*seen as f32 / 2.0).floor() * 0.9
            } else {
                (*seen as f32 / 2.0).ceil() * 0.9
            };
            *seen += 1;
            let elapsed = (i128::from(commit.committer_seconds) - earliest) as f64;
            elapsed / width * span - span / 2.0
        } else {
            span / 2.0 - row as f64
        };
        coordinates.push(([x, y, z as f32], lane as u64));
    }
    Some(coordinates)
}

fn branch_tree(
    graph: &CommitGraph,
    lanes: &Layout,
    canceled: &impl Fn() -> bool,
) -> Option<Vec<(Point, u64)>> {
    let mut depth = vec![0usize; lanes.ids().len()];
    // Every parent appears later in the 2D rows, so reversing the edge order
    // computes the longest loaded parent chain without recursion.
    for (index, edge) in lanes.edges().iter().rev().enumerate() {
        if index % 1024 == 0 && canceled() {
            return None;
        }
        if !edge.boundary {
            depth[edge.child.row] = depth[edge.child.row].max(depth[edge.parent.row] + 1);
        }
    }
    let mid_depth = depth.iter().copied().max().unwrap_or_default() as f32 * 0.5;
    let mut coordinates = Vec::with_capacity(lanes.ids().len());
    let mut tracks = vec![None; lanes.ids().len()];
    let mut track_positions = Vec::new();
    for (row, id) in lanes.ids().iter().enumerate() {
        if row % 1024 == 0 && canceled() {
            return None;
        }
        let track = tracks[row].unwrap_or_else(|| {
            let allocated = track_positions.len();
            track_positions.push(transverse(allocated, 4.0));
            allocated
        });
        // Only first-parent chains inherit a track. Other loaded parents take
        // another track when encountered unless an earlier chain claimed them.
        if let Some(position) = graph
            .parents(id)
            .and_then(|parents| parents.first())
            .and_then(|id| lanes.position(id))
            && tracks[position.row].is_none()
        {
            tracks[position.row] = Some(track);
        }
        let [x, y] = track_positions[track];
        coordinates.push(([x, y, depth[row] as f32 - mid_depth], track as u64));
    }
    Some(coordinates)
}

#[derive(Default)]
struct Cluster {
    count: usize,
    used: usize,
    center: Point,
}

impl Cluster {
    fn radius(&self) -> f32 {
        (self.count.saturating_sub(1) as f32).cbrt() * 1.75 + 1.0
    }
}

fn galaxy(commits: &[SpatialCommit], canceled: &impl Fn() -> bool) -> Option<Vec<(Point, u64)>> {
    let mut clusters = HashMap::<u64, Cluster>::new();
    for (row, commit) in commits.iter().enumerate() {
        if row % 1024 == 0 && canceled() {
            return None;
        }
        clusters.entry(commit.author_group).or_default().count += 1;
    }
    let mut ordered: Vec<_> = clusters.iter_mut().collect();
    ordered.sort_unstable_by_key(|(group, cluster)| (std::cmp::Reverse(cluster.count), **group));
    let area: f32 = ordered
        .iter()
        .map(|(_, cluster)| (cluster.radius() * 2.0 + 3.0).powi(2))
        .sum();
    let row_width = area.sqrt() * 1.3;
    let (mut x, mut y, mut row_height) = (-row_width * 0.5, -row_width * 0.35, 0.0f32);
    for (index, (_, cluster)) in ordered.into_iter().enumerate() {
        if index % 1024 == 0 && canceled() {
            return None;
        }
        let diameter = cluster.radius() * 2.0 + 3.0;
        if row_height > 0.0 && x + diameter > row_width * 0.5 {
            x = -row_width * 0.5;
            y += row_height;
            row_height = 0.0;
        }
        let radius = diameter * 0.5;
        cluster.center = [
            x + radius,
            y + radius,
            (index as f32 * GOLDEN_ANGLE).sin() * radius,
        ];
        x += diameter;
        row_height = row_height.max(diameter);
    }
    let mut coordinates = Vec::with_capacity(commits.len());
    for (row, commit) in commits.iter().enumerate() {
        if row % 1024 == 0 && canceled() {
            return None;
        }
        let cluster = clusters.get_mut(&commit.author_group).unwrap();
        let index = cluster.used as f64;
        cluster.used += 1;
        let radius = index.cbrt() * 1.75;
        let height = (index * std::f64::consts::SQRT_2).fract() * 2.0 - 1.0;
        let angle = index * f64::from(GOLDEN_ANGLE);
        let plane = radius * (1.0 - height * height).sqrt();
        let local = [
            (plane * angle.cos()) as f32,
            (plane * angle.sin()) as f32,
            (radius * height) as f32,
        ];
        let point = std::array::from_fn(|axis| cluster.center[axis] + local[axis]);
        coordinates.push((point, commit.author_group));
    }
    Some(coordinates)
}

fn transverse(index: usize, spacing: f32) -> [f32; 2] {
    let radius = (index as f32).sqrt() * spacing;
    let angle = (index as f64 * f64::from(GOLDEN_ANGLE)) % std::f64::consts::TAU;
    [radius * angle.cos() as f32, radius * angle.sin() as f32]
}
