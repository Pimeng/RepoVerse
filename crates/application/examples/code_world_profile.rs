//! Measures the Rust worker through its normal task queue. Arguments are local repository,
//! fixed full commit ID, UTF-8 directory to open, and number of independent sessions.

use repoverse_application::{
    Payload, Request, TaskHub,
    code_world::{CodePathQuery, CodeSearchQuery, CodeWorldQuery},
};
use repoverse_core::{Bytes, EntryKind, Error, ObjectId, Result};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    env,
    path::PathBuf,
    thread,
    time::{Duration, Instant},
};

fn timed(hub: &mut TaskHub, request: Request) -> Result<(Payload, f64)> {
    let start = Instant::now();
    let id = hub.submit(request);
    loop {
        if let Some(event) = hub.poll() {
            assert_eq!(event.id, id);
            return Ok((
                event.result?,
                (start.elapsed().as_secs_f64() * 1e6).round() / 1000.0,
            ));
        }
        thread::sleep(Duration::from_millis(1));
    }
}

fn frame(
    to: &ObjectId,
    from: Option<&ObjectId>,
    path: &[u8],
    offset: usize,
    comparison: bool,
) -> Request {
    Request::CodeWorld(CodeWorldQuery {
        to: to.clone(),
        from: from.cloned(),
        directory: Bytes::from(path),
        offset,
        comparison,
    })
}

fn session(
    repo: &std::path::Path,
    commit: &ObjectId,
    directory: &[u8],
    index: &std::path::Path,
) -> Result<Value> {
    let mut hub = TaskHub::with_index_directory(Some(index.into()))?;
    let mut times = BTreeMap::new();
    let (snapshot, ms) = timed(&mut hub, Request::Open(repo.into(), 64))?;
    let Payload::Snapshot(snapshot) = snapshot else {
        unreachable!()
    };
    times.insert("repository_open", ms);
    let covered = snapshot.covered();
    drop(snapshot);
    let (outer, ms) = timed(&mut hub, frame(commit, None, &[], 0, false))?;
    let Payload::CodeWorld(outer) = outer else {
        unreachable!()
    };
    times.insert("root_city", ms);
    let root = outer.snapshot.root_tree.clone();
    let root_lots = outer.entries.len();
    let (page, ms) = timed(&mut hub, frame(commit, None, directory, 0, false))?;
    let Payload::CodeWorld(page) = page else {
        unreachable!()
    };
    times.insert("directory_first", ms);
    let children = page.total;
    let (last, ms) = timed(&mut hub, frame(commit, None, directory, usize::MAX, false))?;
    let Payload::CodeWorld(last) = last else {
        unreachable!()
    };
    times.insert("directory_last_page", ms);
    let selected = last
        .entries
        .iter()
        .filter_map(|lot| lot.new.as_ref())
        .find(|entry| entry.kind == EntryKind::Blob)
        .or_else(|| {
            page.entries
                .iter()
                .filter_map(|lot| lot.new.as_ref())
                .find(|entry| entry.kind == EntryKind::Blob)
        })
        .ok_or_else(|| Error::InvalidInput("choose a directory containing a blob".into()))?;
    let (_, ms) = timed(
        &mut hub,
        Request::CodeLocate(commit.clone(), selected.path.clone()),
    )?;
    times.insert("locate_file", ms);
    let (_, ms) = timed(
        &mut hub,
        Request::Preview {
            tree: root.clone(),
            id: selected.id.clone(),
            path: selected.path.clone(),
        },
    )?;
    times.insert("preview", ms);
    let search = || {
        Request::CodeSearch(CodeSearchQuery {
            commit: commit.clone(),
            text: "repoverse-no-match-219466f".into(),
            extension: String::new(),
            min: None,
            max: None,
            offset: 0,
        })
    };
    let (counts, ms) = timed(&mut hub, search())?;
    let Payload::CodeSearch(counts) = counts else {
        unreachable!()
    };
    times.insert("first_full_search", ms);
    let (_, ms) = timed(&mut hub, search())?;
    times.insert("repeat_full_search", ms);
    let (path, ms) = timed(
        &mut hub,
        Request::CodePath(CodePathQuery {
            tip: commit.clone(),
            explicit: vec![],
            stride: 1,
            limit: 4,
        }),
    )?;
    let Payload::CodePath(path) = path else {
        unreachable!()
    };
    times.insert("first_parent_path", ms);
    let mut transitions = Vec::new();
    if path.ids.len() > 1 {
        let (_, ms) = timed(&mut hub, frame(&path.ids[0], None, &[], 0, false))?;
        times.insert("keyframe", ms);
        for versions in path.ids.windows(2) {
            let (result, ms) = timed(
                &mut hub,
                frame(&versions[1], Some(&versions[0]), &[], 0, false),
            )?;
            let Payload::CodeWorld(f) = result else {
                unreachable!()
            };
            transitions.push(json!({"ms":ms,"changed_files":f.changed_files}));
        }
        let (_, ms) = timed(&mut hub, frame(commit, path.ids.first(), &[], 0, true))?;
        times.insert("temporal_comparison", ms);
    }
    drop((page, last, outer, counts.entries));
    let start = Instant::now();
    hub.clear();
    times.insert(
        "clear_submit",
        (start.elapsed().as_secs_f64() * 1e6).round() / 1000.0,
    );
    drop(hub);
    times.insert(
        "clear_and_join",
        (start.elapsed().as_secs_f64() * 1e6).round() / 1000.0,
    );
    Ok(
        json!({"commit":commit,"tree":root,"captured_commits":covered,"files":counts.files,
        "directories":counts.directories,"root_lots":root_lots,"directory_children":children,
        "playback_ids":path.ids,"timings_ms":times,"transitions":transitions}),
    )
}

fn main() -> std::result::Result<(), Box<dyn std::error::Error>> {
    let mut args = env::args_os().skip(1);
    let repo = PathBuf::from(args.next().ok_or("missing repository")?);
    let commit: ObjectId = args
        .next()
        .ok_or("missing revision")?
        .to_string_lossy()
        .parse()?;
    let directory = args.next().ok_or("missing directory")?;
    let samples: usize = args
        .next()
        .ok_or("missing sample count")?
        .to_string_lossy()
        .parse()?;
    if !(1..=100).contains(&samples) {
        return Err("expected 1 to 100 sessions".into());
    }
    let index = tempfile::tempdir()?;
    let mut sessions = Vec::new();
    for _ in 0..samples {
        sessions.push(session(
            &repo,
            &commit,
            directory.to_string_lossy().as_bytes(),
            index.path(),
        )?);
    }
    println!("{}", serde_json::to_string(&sessions)?);
    Ok(())
}
