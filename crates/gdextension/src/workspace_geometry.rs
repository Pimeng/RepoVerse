use std::collections::BTreeSet;

use godot::prelude::*;
use repoverse_application::TaskHub;

const MAX_ROWS: usize = 20_000;
const MAX_EDGES: usize = 32_768;

pub(crate) fn edges(hub: &TaskHub, rows: &[i32], internal: bool) -> VarDictionary {
    let (Some(snapshot), Some(scene)) = (hub.snapshot(), hub.spatial_scene()) else {
        return VarDictionary::new();
    };
    let routes = &scene.layout.edges;
    let ids = snapshot.layout.ids();
    let rows: BTreeSet<_> = rows
        .iter()
        .take(MAX_ROWS)
        .filter_map(|&row| usize::try_from(row).ok().filter(|&row| row < ids.len()))
        .collect();
    let mut children = rows.clone();
    let mut limited = false;
    // Routes are stored in child and Git parent order. The graph already has
    // reverse adjacency, so an edit never scans the full scene's edge list.
    if !internal {
        'collect: for &row in &rows {
            for id in snapshot.graph.children(&ids[row]) {
                if let Some(position) = snapshot.layout.position(id) {
                    children.insert(position.row);
                }
                if children.len() > MAX_EDGES {
                    limited = true;
                    break 'collect;
                }
            }
        }
    }
    let mut affected = Vec::new();
    'selection: for child in children {
        let start = routes.partition_point(|route| route.child < child);
        let child_selected = rows.contains(&child);
        for (index, route) in routes.iter().enumerate().skip(start) {
            if route.child != child {
                break;
            }
            let parent_selected = route.parent.is_some_and(|parent| rows.contains(&parent));
            if parent_selected || (!internal && child_selected) {
                if affected.len() == MAX_EDGES {
                    limited = true;
                    break 'selection;
                }
                affected.push(index);
            }
        }
    }
    let ends: PackedVector2Array = affected
        .iter()
        .map(|&index| {
            let route = &routes[index];
            Vector2::new(route.child as f32, route.parent.map_or(-1.0, |r| r as f32))
        })
        .collect();
    let points: PackedVector3Array = affected
        .iter()
        .flat_map(|&index| {
            let points = routes[index].points.map(|[x, y, z]| Vector3::new(x, y, z));
            if internal {
                // A compact board can place far-apart source rows next to
                // each other. Interpolating straight segments keeps its links
                // inside the board after the endpoint displacements.
                [
                    points[0],
                    points[0].lerp(points[3], 1.0 / 3.0),
                    points[0].lerp(points[3], 2.0 / 3.0),
                    points[3],
                ]
            } else {
                points
            }
        })
        .collect();
    let mut result = VarDictionary::new();
    result.set("ends", ends);
    result.set("points", points);
    result.set("limited", limited);
    result
}
