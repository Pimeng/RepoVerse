#[path = "../../../tests/fixtures/mod.rs"]
mod fixtures;

use fixtures::{Fixture, git};
use repoverse_application::{
    Payload, Request, TaskHub, TaskId,
    code_world::{CITY_PAGE_SIZE, CodeFrame, CodePathQuery, CodeSearchQuery, CodeWorldQuery},
};
use repoverse_core::{Bytes, ChangeKind, EntryKind, Error, ObjectId, Result};
use std::{
    fs, thread,
    time::{Duration, Instant},
};

fn wait(hub: &mut TaskHub, id: TaskId) -> Result<Payload> {
    let end = Instant::now() + Duration::from_secs(20);
    loop {
        if let Some(event) = hub.poll() {
            assert_eq!(event.id, id);
            return event.result;
        }
        assert!(Instant::now() < end, "worker stalled");
        thread::sleep(Duration::from_millis(3));
    }
}

fn run(hub: &mut TaskHub, request: Request) -> Result<Payload> {
    let id = hub.submit(request);
    wait(hub, id)
}

fn id(raw: Vec<u8>) -> ObjectId {
    std::str::from_utf8(&raw).unwrap().trim().parse().unwrap()
}

fn commit(f: &Fixture, title: &str) -> ObjectId {
    git(&f.repo, ["add", "--all"], None);
    git(&f.repo, ["commit", "-qm", title], None);
    id(git(&f.repo, ["rev-parse", "HEAD"], None))
}

fn hub(f: &Fixture) -> TaskHub {
    let mut hub = TaskHub::with_index_directory(Some(f.root.path().join("indexes"))).unwrap();
    assert!(matches!(
        run(&mut hub, Request::Open(f.repo.clone(), 1)).unwrap(),
        Payload::Snapshot(_)
    ));
    hub
}

fn city(
    hub: &mut TaskHub,
    to: &ObjectId,
    from: Option<&ObjectId>,
    dir: &[u8],
    offset: usize,
) -> Box<CodeFrame> {
    let req = Request::CodeWorld(CodeWorldQuery {
        from: from.cloned(),
        to: to.clone(),
        directory: Bytes::from(dir),
        offset,
        comparison: from.is_some(),
    });
    let Payload::CodeWorld(frame) = run(hub, req).unwrap() else {
        panic!("wrong payload")
    };
    frame
}

#[test]
fn real_moves_update_only_the_loaded_directory_in_both_directions() {
    let f = Fixture::new();
    fs::create_dir(f.repo.join("src")).unwrap();
    fs::write(f.repo.join("src/original.rs"), "unchanged rename\n").unwrap();
    fs::write(f.repo.join("keep"), "original\n").unwrap();
    fs::write(f.repo.join("removed.bin"), b"\0original binary").unwrap();
    let before = commit(&f, "before");
    fs::create_dir(f.repo.join("docs")).unwrap();
    fs::rename(
        f.repo.join("src/original.rs"),
        f.repo.join("docs/current.rs"),
    )
    .unwrap();
    fs::remove_file(f.repo.join("removed.bin")).unwrap();
    fs::write(f.repo.join("keep"), "different contents\n").unwrap();
    let after = commit(&f, "after");
    let mut hub = hub(&f);
    let first = city(&mut hub, &before, None, b"", 0);
    assert_eq!((first.files, first.directories), (2, 1));
    let frame = city(&mut hub, &after, Some(&before), b"", 0);
    assert_eq!(
        (frame.files, frame.directories, frame.changed_files),
        (1, 1, 3)
    );
    for name in [b"src".as_slice(), b"docs"] {
        let entry = frame
            .entries
            .iter()
            .find(|e| e.path.as_slice() == name)
            .unwrap();
        assert_eq!(entry.changes, 1);
    }
    let new = city(&mut hub, &after, Some(&before), b"docs", 0);
    assert_eq!(new.from.unwrap().commit, before);
    let row = &new.entries[0];
    assert_eq!(row.change, Some(ChangeKind::Renamed));
    assert_eq!(
        row.old.as_ref().unwrap().path.as_slice(),
        b"src/original.rs"
    );
    assert_eq!(row.new.as_ref().unwrap().size, Some(17));
    let reverse = city(&mut hub, &before, Some(&after), b"docs", 0);
    assert_eq!(reverse.files, 0);
    assert_eq!(reverse.total, 1);
    assert_eq!(
        reverse.entries[0].new.as_ref().unwrap().path.as_slice(),
        b"src/original.rs"
    );
    let old = city(&mut hub, &before, None, b"src", 0);
    assert_eq!(old.entries[0].new.as_ref().unwrap().kind, EntryKind::Blob);
    let root = city(&mut hub, &after, None, b"", 0);
    assert_eq!(root.total, 2);
}

#[test]
fn search_locates_raw_paths_on_the_right_page_even_with_a_duplicate_blob() {
    let f = Fixture::new();
    let blob = id(git(&f.repo, ["hash-object", "-w", "--stdin"], Some(b"x")));
    let mut tree = Vec::new();
    for i in 0..=CITY_PAGE_SIZE {
        tree.extend_from_slice(format!("100644 blob {blob}\tf{i:04}.rs\0").as_bytes());
    }
    tree.extend_from_slice(format!("100644 blob {blob}\tz").as_bytes());
    tree.extend_from_slice(b"\xff.rs\0");
    let root = id(git(&f.repo, ["mktree", "-z"], Some(&tree)));
    let rev = id(git(
        &f.repo,
        ["commit-tree", root.as_str(), "-m", "lots"],
        None,
    ));
    git(
        &f.repo,
        ["update-ref", "refs/heads/main", rev.as_str()],
        None,
    );
    let mut hub = hub(&f);
    let raw = Bytes::from(b"z\xff.rs".as_slice());
    let Payload::CodeSearch(result) =
        run(&mut hub, Request::CodeLocate(rev.clone(), raw.clone())).unwrap()
    else {
        panic!()
    };
    assert_eq!(result.entries.len(), 1);
    assert_eq!(result.entries[0].page, CITY_PAGE_SIZE);
    assert_eq!(result.entries[0].entry.path, raw);
    let page = city(&mut hub, &rev, None, b"", result.entries[0].page);
    assert_eq!(page.entries.last().unwrap().path, raw);
    let query = CodeSearchQuery {
        commit: rev.clone(),
        text: "".into(),
        extension: ".RS".into(),
        min: Some(1),
        max: Some(1),
        offset: CITY_PAGE_SIZE,
    };
    let Payload::CodeSearch(found) = run(&mut hub, Request::CodeSearch(query)).unwrap() else {
        panic!()
    };
    assert_eq!(found.total, CITY_PAGE_SIZE + 2);
    assert_eq!(found.entries.len(), 2);
    assert_eq!(found.entries[1].entry.path, raw);
    let escaped_query = CodeSearchQuery {
        commit: rev.clone(),
        text: r"z\xff.rs".into(),
        extension: String::new(),
        min: None,
        max: None,
        offset: 0,
    };
    let Payload::CodeSearch(escaped) = run(&mut hub, Request::CodeSearch(escaped_query)).unwrap()
    else {
        panic!()
    };
    assert_eq!(escaped.total, 1);
    assert_eq!(escaped.entries[0].entry.path, raw);
    // A superseded lookup cannot replace the exact hit for the currently presented version.
    hub.submit(Request::CodeLocate(
        rev.clone(),
        Bytes::from(b"missing".as_slice()),
    ));
    let Payload::CodeSearch(hit) =
        run(&mut hub, Request::CodeLocate(rev.clone(), raw.clone())).unwrap()
    else {
        panic!()
    };
    assert!(hit.full_tree);
    assert_eq!(hit.entries[0].page, CITY_PAGE_SIZE);
    assert_eq!(hit.entries[0].entry.path, raw);
    let task = hub.submit(Request::CodeLocate(rev, raw));
    hub.cancel(task);
    assert!(matches!(wait(&mut hub, task), Err(Error::Canceled)));
}

#[test]
fn playback_pins_first_parent_and_validates_explicit_merge_parent_outside_window() {
    let f = Fixture::new();
    fs::write(f.repo.join("file"), "base").unwrap();
    let base = commit(&f, "base");
    fs::write(f.repo.join("file"), "main").unwrap();
    let main = commit(&f, "main");
    let root = id(git(&f.repo, ["rev-parse", "HEAD^{tree}"], None));
    let side = id(git(
        &f.repo,
        [
            "commit-tree",
            root.as_str(),
            "-p",
            base.as_str(),
            "-m",
            "topic",
        ],
        None,
    ));
    let merge = id(git(
        &f.repo,
        [
            "commit-tree",
            root.as_str(),
            "-p",
            main.as_str(),
            "-p",
            side.as_str(),
            "-m",
            "merge",
        ],
        None,
    ));
    git(
        &f.repo,
        ["update-ref", "refs/heads/main", merge.as_str()],
        None,
    );
    let mut hub = hub(&f);
    let path = |explicit: Vec<ObjectId>, limit, stride| {
        Request::CodePath(CodePathQuery {
            tip: merge.clone(),
            explicit,
            limit,
            stride,
        })
    };
    let Payload::CodePath(sample) = run(&mut hub, path(vec![], 3, 2)).unwrap() else {
        panic!()
    };
    assert_eq!(sample.ids, [base.clone(), merge.clone()]);
    assert_eq!(sample.walked, 3);
    let Payload::CodePath(short) = run(&mut hub, path(vec![], 2, 1)).unwrap() else {
        panic!()
    };
    assert_eq!(short.ids, [main.clone(), merge.clone()]);
    assert!(short.truncated);
    let explicit = vec![base.clone(), side.clone(), merge.clone()];
    let Payload::CodePath(branch) = run(&mut hub, path(explicit.clone(), 3, 1)).unwrap() else {
        panic!()
    };
    assert_eq!(branch.ids, explicit);
    assert!(matches!(
        run(&mut hub, path(vec![main, side, merge.clone()], 3, 1)),
        Err(Error::InvalidInput(_))
    ));
}

#[test]
fn explicit_playback_rejects_an_unavailable_oldest_endpoint() {
    let f = Fixture::new();
    fs::write(f.repo.join("file"), "base").unwrap();
    commit(&f, "base");
    let tree = id(git(&f.repo, ["rev-parse", "HEAD^{tree}"], None));
    let missing: ObjectId = "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef".parse().unwrap();
    let raw = format!(
        "tree {tree}\nparent {missing}\nauthor x <x@example.test> 1700000000 +0000\ncommitter x <x@example.test> 1700000000 +0000\n\ndangling child\n"
    );
    let child = id(git(
        &f.repo,
        ["hash-object", "-t", "commit", "-w", "--stdin"],
        Some(raw.as_bytes()),
    ));
    let mut hub = hub(&f);
    let q = CodePathQuery {
        tip: child.clone(),
        explicit: vec![missing, child],
        limit: 2,
        stride: 1,
    };
    assert!(run(&mut hub, Request::CodePath(q)).is_err());
}

#[test]
fn deepening_after_open_preserves_captured_playback_boundary_until_refresh() {
    let f = Fixture::new();
    fs::write(f.repo.join("file"), "ancient").unwrap();
    let ancient = commit(&f, "ancient");
    fs::write(f.repo.join("file"), "boundary").unwrap();
    let boundary = commit(&f, "boundary");
    fs::write(f.repo.join("file"), "tip").unwrap();
    let tip = commit(&f, "tip");
    fs::write(f.repo.join(".git/shallow"), format!("{boundary}\n")).unwrap();
    let mut hub = hub(&f);
    fs::remove_file(f.repo.join(".git/shallow")).unwrap();
    let path = |explicit| {
        Request::CodePath(CodePathQuery {
            tip: tip.clone(),
            explicit,
            limit: 9,
            stride: 1,
        })
    };
    let Payload::CodePath(visible) = run(&mut hub, path(vec![])).unwrap() else {
        panic!()
    };
    assert_eq!(visible.ids, [boundary.clone(), tip.clone()]);
    assert!(matches!(
        run(&mut hub, path(vec![ancient, boundary, tip.clone()])),
        Err(Error::InvalidInput(_))
    ));
}

#[test]
fn exact_change_lookup_reports_truncation_instead_of_an_unchanged_path() {
    let f = Fixture::new();
    let blob = id(git(
        &f.repo,
        ["hash-object", "-w", "--stdin"],
        Some(b"file"),
    ));
    let mut listing = Vec::new();
    for i in 0..20_001 {
        listing.extend_from_slice(format!("100644 blob {blob}\tf{i:05}\0").as_bytes());
    }
    let root = id(git(&f.repo, ["mktree", "-z"], Some(&listing)));
    let rev = id(git(
        &f.repo,
        ["commit-tree", root.as_str(), "-m", "many additions"],
        None,
    ));
    git(
        &f.repo,
        ["update-ref", "refs/heads/main", rev.as_str()],
        None,
    );
    let mut hub = hub(&f);
    let last = Request::InspectionFocus {
        from: None,
        to: rev,
        path: Bytes::from(b"f20000".as_slice()),
    };
    assert!(matches!(
        run(&mut hub, last),
        Err(Error::LimitExceeded { limit: 20_000, .. })
    ));
}
