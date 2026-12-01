use godot::prelude::*;
use repoverse_application::{EventOrder, SliceResult, SpatialScene};

use crate::convert;

pub(crate) fn value<T: FromGodot>(data: &VarDictionary, key: &str) -> Option<T> {
    data.get(key)?.try_to().ok()
}

fn vector(point: [f32; 3]) -> Vector3 {
    Vector3::new(point[0], point[1], point[2])
}

fn rows(values: &[usize]) -> PackedInt32Array {
    values.iter().map(|&row| row as i32).collect()
}

fn order(data: &EventOrder) -> VarDictionary {
    let mut order = VarDictionary::new();
    order.set("rows", rows(&data.rows));
    order.set("ranks", rows(&data.ranks));
    order.set("times", PackedInt64Array::from(data.times.as_slice()));
    order.set("conflicts", rows(&data.conflicts));
    order.set("merges", rows(&data.merges));
    order
}

pub(crate) fn scene(scene: &SpatialScene) -> VarDictionary {
    let layout = &scene.layout;
    let mut data = VarDictionary::new();
    let bounds = |min, max| Aabb::new(vector(min), vector(max) - vector(min));
    data.set("bounds", bounds(layout.bounds.min, layout.bounds.max));
    data.set(
        "position",
        layout
            .nodes
            .iter()
            .map(|node| vector(node.point))
            .collect::<PackedVector3Array>(),
    );
    data.set(
        "lanes",
        layout
            .nodes
            .iter()
            .map(|node| node.lane as i32)
            .collect::<PackedInt32Array>(),
    );
    data.set(
        "regions",
        layout
            .nodes
            .iter()
            .map(|node| node.region as i32)
            .collect::<PackedInt32Array>(),
    );
    data.set("authors", PackedInt32Array::from(scene.authors.as_slice()));
    data.set("periods", PackedInt32Array::from(scene.periods.as_slice()));
    data.set("markers", PackedByteArray::from(scene.markers.as_slice()));
    data.set(
        "references",
        scene
            .markers
            .iter()
            .enumerate()
            .filter_map(|(row, &flags)| (flags != 0).then_some(row as i32))
            .collect::<PackedInt32Array>(),
    );
    let chunks: Array<VarDictionary> = layout
        .chunks
        .iter()
        .map(|chunk| {
            let mut data = VarDictionary::new();
            data.set("bounds", bounds(chunk.bounds.min, chunk.bounds.max));
            data.set(
                "edge_bounds",
                bounds(chunk.edge_bounds.min, chunk.edge_bounds.max),
            );
            data.set("center", vector(chunk.center));
            data.set("rows", rows(&chunk.rows));
            data.set(
                "edge_rows",
                chunk
                    .edges
                    .iter()
                    .map(|&index| {
                        let edge = &layout.edges[index];
                        Vector2::new(
                            edge.child as f32,
                            edge.parent.map_or(-1.0, |row| row as f32),
                        )
                    })
                    .collect::<PackedVector2Array>(),
            );
            data.set(
                "edge_points",
                chunk
                    .edges
                    .iter()
                    .flat_map(|&index| layout.edges[index].points.map(vector))
                    .collect::<PackedVector3Array>(),
            );
            data
        })
        .collect();
    data.set("chunks", chunks);
    let mut groups: Vec<_> = layout.regions.iter().enumerate().collect();
    groups.sort_unstable_by_key(|&(index, region)| (std::cmp::Reverse(region.count), index));
    data.set(
        "legend_groups",
        groups
            .iter()
            .take(12)
            .map(|&(index, region)| {
                let mut entry = VarDictionary::new();
                entry.set("region", index as i64);
                entry.set("row", region.first_row as i64);
                entry.set("count", region.count as i64);
                entry
            })
            .collect::<Array<VarDictionary>>(),
    );
    data.set("region_count", layout.regions.len() as i64);
    data.set("layout_ms", layout.layout_time.as_secs_f64() * 1000.0);
    data.set("index_ms", layout.index_time.as_secs_f64() * 1000.0);
    let mut timeline = VarDictionary::new();
    timeline.set("topology", order(&scene.timeline.topology));
    timeline.set("committer", order(&scene.timeline.committer));
    timeline.set("author", order(&scene.timeline.author));
    data.set("timeline", timeline);
    data
}

pub(crate) fn slice(slice: &SliceResult) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("rows", rows(&slice.rows));
    if let Some((start, end)) = slice.author_bounds {
        data.set("author_start", start);
        data.set("author_end", end);
    }
    data.set("mask", PackedByteArray::from(slice.mask.as_slice()));
    data.set(
        "overview_marks",
        slice
            .overview_marks
            .iter()
            .map(|&(row, lane)| Vector2::new(lane as f32, row as f32))
            .collect::<PackedVector2Array>(),
    );
    if let Some(time) = slice.start {
        data.set("start", time);
    }
    if let Some(time) = slice.end {
        data.set("end", time);
    }
    data.set("contributor_count", slice.contributor_count as i64);
    data.set(
        "unavailable_path_parents",
        slice.unavailable_path_parents as i64,
    );
    data.set("paths_truncated", slice.paths_truncated);
    data.set(
        "contributors",
        slice
            .contributors
            .iter()
            .map(|person| {
                let mut entry = VarDictionary::new();
                entry.set("name", convert::bytes(&person.name));
                entry.set("email", convert::bytes(&person.email));
                entry.set("count", person.count as i64);
                entry
            })
            .collect::<Array<VarDictionary>>(),
    );
    data.set(
        "activity",
        slice
            .activity
            .iter()
            .map(|bin| bin.count as i32)
            .collect::<PackedInt32Array>(),
    );
    data.set(
        "paths",
        slice
            .paths
            .iter()
            .map(|path| {
                let mut entry = VarDictionary::new();
                entry.set("path", convert::bytes(&path.path));
                entry.set("count", path.count as i64);
                entry
            })
            .collect::<Array<VarDictionary>>(),
    );
    data
}
