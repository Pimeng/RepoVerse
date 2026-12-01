use std::collections::{HashMap, HashSet};

use repoverse_core::{CommitGraph, GraphNode, ObjectId};
use repoverse_layout::{
    Layout,
    spatial::{Point, SpatialCommit, SpatialKind, SpatialLayout, SpatialOptions, TimeSpacing},
};

fn oid(index: usize) -> ObjectId {
    format!("{index:040x}").parse().unwrap()
}

fn graph(entries: &[(usize, &[usize])]) -> CommitGraph {
    CommitGraph::new(
        entries
            .iter()
            .map(|&(id, parents)| GraphNode {
                id: oid(id),
                parents: parents.iter().copied().map(oid).collect(),
            })
            .collect(),
        vec![],
    )
    .unwrap()
}

#[test]
fn all_layouts_keep_ids_octopus_parents_independent_roots_and_shallow_boundaries() {
    let graph = graph(&[
        (19, &[13]),
        (12, &[]),
        (16, &[12]),
        (14, &[12]),
        (22, &[19, 16, 14, 14]),
        (13, &[99]),
        (28, &[]),
    ]);
    let lanes = Layout::build(&graph);
    let metadata = vec![SpatialCommit::default(); lanes.ids().len()];
    for kind in [
        SpatialKind::River,
        SpatialKind::BranchTree,
        SpatialKind::Galaxy,
    ] {
        let options = SpatialOptions {
            kind,
            ..SpatialOptions::default()
        };
        let layout = SpatialLayout::build(&graph, &lanes, &metadata, options, || false).unwrap();
        let repeated = SpatialLayout::build(&graph, &lanes, &metadata, options, || false).unwrap();
        assert_eq!(layout.nodes, repeated.nodes);
        assert_eq!(layout.edges, repeated.edges);
        assert_eq!(layout.chunks, repeated.chunks);
        assert_eq!(layout.regions, repeated.regions);
        assert_eq!(layout.bounds, repeated.bounds);

        let edges: HashSet<_> = layout
            .edges
            .iter()
            .map(|edge| {
                assert_eq!(edge.points[0], layout.nodes[edge.child].point);
                if let Some(row) = edge.parent {
                    assert_eq!(edge.points[3], layout.nodes[row].point);
                }
                assert!(
                    edge.points
                        .iter()
                        .all(|&point| layout.bounds.contains(point))
                );
                let parent = edge.parent.map_or_else(
                    || edge.boundary_parent.as_ref().unwrap(),
                    |row| &lanes.ids()[row],
                );
                (lanes.ids()[edge.child].clone(), parent.clone())
            })
            .collect();
        assert_eq!(
            edges,
            [
                (19, 13),
                (16, 12),
                (14, 12),
                (22, 19),
                (22, 16),
                (22, 14),
                (13, 99)
            ]
            .into_iter()
            .map(|(child, parent)| (oid(child), oid(parent)))
            .collect()
        );
        assert_eq!(
            layout
                .edges
                .iter()
                .filter(|edge| lanes.ids()[edge.child] == oid(22))
                .map(|edge| edge.parent_order)
                .collect::<Vec<_>>(),
            [0, 1, 2]
        );
        assert_ne!(
            layout.nodes[lanes.position(&oid(12)).unwrap().row].point,
            layout.nodes[lanes.position(&oid(28)).unwrap().row].point
        );
    }
}

#[test]
fn river_preserves_clock_skew_and_true_time_intervals_when_requested() {
    let graph = graph(&[(4, &[3]), (3, &[2]), (2, &[1]), (1, &[])]);
    let lanes = Layout::build(&graph);
    let metadata = [40, 10, 10, 20].map(|committer_seconds| SpatialCommit {
        committer_seconds,
        author_group: 0,
    });
    let compressed =
        SpatialLayout::build(&graph, &lanes, &metadata, SpatialOptions::default(), || {
            false
        })
        .unwrap();
    let real = SpatialLayout::build(
        &graph,
        &lanes,
        &metadata,
        SpatialOptions {
            time_spacing: TimeSpacing::Real,
            spacing: 2.0,
            ..SpatialOptions::default()
        },
        || false,
    )
    .unwrap();

    let z = |layout: &SpatialLayout, row: usize| layout.nodes[row].point[2];
    assert!(z(&compressed, 3) < z(&compressed, 2));
    assert!(z(&real, 3) > z(&real, 2));
    assert_eq!(z(&real, 1), z(&real, 2));
    assert_ne!(real.nodes[1].point, real.nodes[2].point);
    assert_eq!(z(&real, 0) - z(&real, 3), 4.0);
    assert_eq!(z(&real, 3) - z(&real, 2), 2.0);
}

#[test]
fn galaxy_groups_by_author_and_keeps_origin_rows() {
    let graph = graph(&[(5, &[4]), (4, &[3]), (3, &[2]), (2, &[1]), (1, &[])]);
    let lanes = Layout::build(&graph);
    let metadata = [55, 10, 55, 10, 55].map(|author_group| SpatialCommit {
        committer_seconds: 0,
        author_group,
    });
    let layout = SpatialLayout::build(
        &graph,
        &lanes,
        &metadata,
        SpatialOptions {
            kind: SpatialKind::Galaxy,
            ..SpatialOptions::default()
        },
        || false,
    )
    .unwrap();

    assert_eq!(layout.regions.len(), 2);
    assert_eq!(layout.regions[0].count, 3);
    assert_eq!(layout.regions[1].count, 2);
    assert_ne!(layout.regions[0].center, layout.regions[1].center);
    for (row, node) in layout.nodes.iter().enumerate() {
        assert_eq!(
            layout.regions[node.region as usize].group,
            metadata[row].author_group
        );
    }
}

#[test]
fn spatial_index_prunes_distant_chunks_and_respects_pick_eligibility() {
    let parents: Vec<_> = (1..500).map(|row| [row]).collect();
    let entries: Vec<_> = parents
        .iter()
        .map(|parent| (parent[0] + 1, parent.as_slice()))
        .chain([(1, [].as_slice())])
        .rev()
        .collect();
    let graph = graph(&entries);
    let lanes = Layout::build(&graph);
    let metadata = vec![SpatialCommit::default(); lanes.ids().len()];
    let layout = SpatialLayout::build(&graph, &lanes, &metadata, SpatialOptions::default(), || {
        false
    })
    .unwrap();

    let mut chunks_by_row = HashMap::new();
    let mut edges = HashSet::new();
    for (index, chunk) in layout.chunks.iter().enumerate() {
        assert!(chunk.bounds.contains(chunk.center));
        assert!(chunk.rows.len() > 1);
        for &row in &chunk.rows {
            assert_eq!(chunks_by_row.insert(row, index), None);
            assert!(chunk.bounds.contains(layout.nodes[row].point));
        }
        for &edge in &chunk.edges {
            assert!(edges.insert(edge));
            assert_eq!(chunks_by_row[&layout.edges[edge].child], index);
            assert!(
                layout.edges[edge]
                    .points
                    .iter()
                    .all(|&point| chunk.edge_bounds.contains(point))
            );
        }
    }
    assert_eq!(chunks_by_row.len(), layout.nodes.len());
    assert_eq!(edges.len(), layout.edges.len());

    let target = 210;
    let node = layout.nodes[target];
    let origin: Point = [node.point[0] + 30.0, node.point[1], node.point[2]];
    let direction = [-1.0, 0.0, 0.0];
    let candidates = layout.candidate_chunks(origin, direction, 100.0, 0.1, 0.04);
    assert!(candidates.contains(&chunks_by_row[&target]));
    assert!(candidates.len() < layout.chunks.len());
    assert_eq!(
        layout.pick(origin, direction, 100.0, 0.1, 0.04, |_| true),
        Some(target)
    );
    assert_eq!(
        layout.pick(origin, direction, 100.0, 0.1, 0.04, |row| row > target),
        Some(target + 1)
    );
    assert_eq!(
        layout.pick(origin, direction, 5.0, 0.0, 0.04, |_| true),
        None
    );
}

#[test]
fn empty_layout_and_worker_cancellation_are_explicit() {
    let graph = graph(&[]);
    let lanes = Layout::build(&graph);
    let options = SpatialOptions::default();
    let layout = SpatialLayout::build(&graph, &lanes, &[], options, || false).unwrap();
    assert!(layout.nodes.is_empty());
    assert!(layout.chunks.is_empty());
    assert!(layout.edges.is_empty());
    assert!(layout.regions.is_empty());
    assert!(
        layout
            .candidate_chunks([0.0; 3], [0.0, 0.0, 1.0], 10.0, 0.0, 0.1)
            .is_empty()
    );
    assert!(SpatialLayout::build(&graph, &lanes, &[], options, || true).is_none());
    assert!(
        SpatialLayout::build(&graph, &lanes, &[SpatialCommit::default()], options, || {
            false
        })
        .is_none()
    );
}
