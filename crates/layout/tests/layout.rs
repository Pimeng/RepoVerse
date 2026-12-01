use repoverse_core::{CommitGraph, GraphNode, ObjectId};
use repoverse_layout::Layout;

fn oid(index: usize) -> ObjectId {
    format!("{index:040x}").parse().unwrap()
}

#[test]
fn deterministic_lanes_keep_all_edges_and_boundaries() {
    let dag = [
        (8, vec![6, 5, 3]),
        (6, vec![4]),
        (5, vec![2, 2]),
        (4, vec![2]),
        (3, vec![2]),
        (2, vec![99]),
        (7, vec![]),
    ];
    let graph = CommitGraph::new(
        dag.iter()
            .map(|(id, parents)| GraphNode {
                id: oid(*id),
                parents: parents.iter().copied().map(oid).collect(),
            })
            .collect(),
        vec![],
    )
    .unwrap();
    let first = Layout::build(&graph);
    let second = Layout::build(&graph);
    assert_eq!(first.edges(), second.edges());
    assert_eq!(first.ids(), second.ids());
    assert_eq!(first.edges().len(), 8);
    assert_eq!(first.edges().iter().filter(|edge| edge.boundary).count(), 1);
    assert_eq!(
        first.position(&oid(8)).unwrap().lane,
        first.position(&oid(6)).unwrap().lane
    );
    for range in [0..1, 1..4, 3..6, 6..7] {
        let candidates: Vec<_> = first.visible_edges(range.clone()).copied().collect();
        let spanning: Vec<_> = first
            .edges()
            .iter()
            .filter(|edge| edge.child.row < range.end && edge.parent.row >= range.start)
            .collect();
        assert_eq!(candidates.len(), spanning.len());
        assert!(spanning.iter().all(|edge| candidates.contains(edge)));
    }
    assert!(Layout::build_interruptible(&graph, || true).is_none());
    assert_eq!(first.visible_edges(3..3).count(), 0);
}

#[test]
fn non_topological_input_is_reordered_by_edges() {
    let graph = CommitGraph::new(
        vec![
            GraphNode {
                id: oid(1),
                parents: vec![],
            },
            GraphNode {
                id: oid(2),
                parents: vec![oid(1)],
            },
        ],
        vec![],
    )
    .unwrap();
    let layout = Layout::build(&graph);
    assert_eq!(layout.ids(), &[oid(2), oid(1)]);
    assert!(
        layout
            .edges()
            .iter()
            .all(|edge| edge.child.row < edge.parent.row)
    );
}
