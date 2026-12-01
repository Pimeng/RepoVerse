use repoverse_layout::city::{CITY_SPAN, CityInput, city_height, layout_city};

#[test]
fn lossless_ordered_paths_make_disjoint_parcels_independent_of_input_order() {
    let mut inputs = [
        CityInput {
            path: b"one",
            directory: false,
            bytes: Some(0),
        },
        CityInput {
            path: b"\xff",
            directory: true,
            bytes: None,
        },
        CityInput {
            path: b"\xef\xbf\xbd",
            directory: false,
            bytes: None,
        },
        CityInput {
            path: b"two",
            directory: false,
            bytes: Some(8192),
        },
    ];
    let lots = layout_city(&inputs, || false).unwrap();
    for (index, a) in lots.iter().enumerate() {
        assert!(a.x.abs() + a.width * 0.5 <= CITY_SPAN * 0.5);
        assert!(a.z.abs() + a.depth * 0.5 <= CITY_SPAN * 0.5);
        for b in &lots[index + 1..] {
            assert!(
                (a.x - b.x).abs() * 2.0 > a.width + b.width
                    || (a.z - b.z).abs() * 2.0 > a.depth + b.depth
            );
        }
    }
    assert!(lots[1].width * lots[1].depth > 3.0 * lots[0].width * lots[0].depth);
    inputs.reverse();
    let mut reversed = layout_city(&inputs, || false).unwrap();
    reversed.reverse();
    assert_eq!(lots, reversed);
    assert_ne!(city_height(false, Some(0)), city_height(false, None));
    assert!(city_height(false, Some(u64::MAX)).is_finite());
}

#[test]
fn tall_files_keep_their_parcel_and_insertions_are_local_in_dense_directories() {
    let names: Vec<_> = (0..1001).map(|n| format!("file{n:04}")).collect();
    let mut inputs: Vec<_> = names
        .iter()
        .map(|name| CityInput {
            path: name.as_bytes(),
            directory: false,
            bytes: Some(1024),
        })
        .collect();
    let before = layout_city(&inputs[..1000], || false).unwrap();
    inputs[0].bytes = Some(16384);
    let resized = layout_city(&inputs[..1000], || false).unwrap();
    assert!(resized[0].height > before[0].height);
    assert_eq!(resized[0].x, before[0].x);
    assert_eq!(resized[1..], before[1..]);
    let after = layout_city(&inputs, || false).unwrap();
    assert!(resized.iter().zip(after).filter(|(a, b)| **a == *b).count() > 875);
    let calls = std::cell::Cell::new(0);
    assert!(
        layout_city(&inputs, || {
            calls.set(calls.get() + 1);
            calls.get() > 2
        })
        .is_none()
    );
}
