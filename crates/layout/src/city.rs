//! Rectangle subdivision for the children of a Git tree. Path bytes determine
//! ordering and district membership. Blob identity and object size do not.

use std::collections::BTreeSet;

/// Width and depth of one directory district in world units.
pub const CITY_SPAN: f32 = 96.0;
const SECTORS: usize = 16;

/// Metadata required to place one direct child of the directory being viewed.
#[derive(Clone, Copy, Debug)]
pub struct CityInput<'a> {
    /// Complete repository-relative path in its original encoding.
    pub path: &'a [u8],
    /// A real tree occupies a wider, low parcel which the user can enter.
    pub directory: bool,
    /// Known blob length in bytes. Absence is distinct from an empty blob.
    pub bytes: Option<u64>,
}

/// Ground-plane center, inset footprint and building height in world units.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct CityLot {
    /// Center on the X axis.
    pub x: f32,
    /// Center on the Z axis.
    pub z: f32,
    /// Footprint on the X axis, after leaving a street between neighbors.
    pub width: f32,
    /// Footprint on the Z axis, after leaving a street between neighbors.
    pub depth: f32,
    /// Height above ground.
    pub height: f32,
}

/// Maps bytes logarithmically to height. Trees and unknown lengths have their
/// own fixed marker profiles. Consumers must display absent measurements as unknown.
pub fn city_height(directory: bool, bytes: Option<u64>) -> f32 {
    if directory {
        0.65
    } else {
        bytes.map_or(1.25, |size| 1.0 + (size as f64 + 1.0).log2() as f32 * 0.43)
    }
}

/// Packs one page of unique raw paths in a square centered on the origin.
/// Leaf parcels have one unit of weight and directories four. The result
/// follows input order. Cancellation discards the entire layout.
pub fn layout_city(inputs: &[CityInput<'_>], canceled: impl Fn() -> bool) -> Option<Vec<CityLot>> {
    if canceled() {
        return None;
    }
    // Dense directories occupy a fixed 4x4 grid. An insertion can rebalance
    // only its own sector while ordinary small directories use all available land.
    let dense = inputs.len() >= 128;
    let mut groups: [BTreeSet<(&[u8], usize)>; SECTORS] = Default::default();
    for (index, input) in inputs.iter().enumerate() {
        if index % 256 == 0 && canceled() {
            return None;
        }
        let sector = if dense { sector_for(input.path) } else { 0 };
        groups[sector].insert((input.path, index));
    }
    let mut result = vec![CityLot::default(); inputs.len()];
    let side = if dense { CITY_SPAN / 4.0 } else { CITY_SPAN };
    for (sector, group) in groups.into_iter().enumerate() {
        if group.is_empty() {
            continue;
        }
        let mut rows = Vec::with_capacity(group.len());
        let mut weights = vec![0_usize];
        for (_, index) in group {
            if rows.len() % 256 == 0 && canceled() {
                return None;
            }
            rows.push(index);
            weights.push(weights.last()? + if inputs[index].directory { 4 } else { 1 });
        }
        let x = (sector % 4) as f32 * side - CITY_SPAN * 0.5;
        let z = (sector / 4) as f32 * side - CITY_SPAN * 0.5;
        let mut pending = vec![(0, rows.len(), x, z, side, side)];
        let mut processed = 0;
        while let Some((start, end, x, z, width, depth)) = pending.pop() {
            if processed % 256 == 0 && canceled() {
                return None;
            }
            processed += 1;
            if end == start + 1 {
                let index = rows[start];
                let gap = (width.min(depth) * 0.11).min(1.1);
                result[index] = CityLot {
                    x: x + width * 0.5,
                    z: z + depth * 0.5,
                    width: width - gap,
                    depth: depth - gap,
                    height: city_height(inputs[index].directory, inputs[index].bytes),
                };
                continue;
            }
            let total = weights[end] - weights[start];
            let half = weights[start] + total.div_ceil(2);
            let after = weights[start + 1..end].partition_point(|w| *w < half) + start + 1;
            let cut = if after == end
                || (after > start + 1
                    && weights[after - 1].abs_diff(half) <= weights[after].abs_diff(half))
            {
                after - 1
            } else {
                after
            };
            let share = (weights[cut] - weights[start]) as f32 / total as f32;
            if width >= depth {
                let span = width * share;
                pending.push((cut, end, x + span, z, width - span, depth));
                pending.push((start, cut, x, z, span, depth));
            } else {
                let span = depth * share;
                pending.push((cut, end, x, z + span, width, depth - span));
                pending.push((start, cut, x, z, width, span));
            }
        }
    }
    Some(result)
}

fn sector_for(path: &[u8]) -> usize {
    // Stable FNV-1a, independent of process seed and host pointer width.
    let hash = path.iter().fold(0x811c9dc5_u32, |h, b| {
        (h ^ u32::from(*b)).wrapping_mul(0x01000193)
    });
    ((hash ^ (hash >> 16)) & 15) as usize
}
