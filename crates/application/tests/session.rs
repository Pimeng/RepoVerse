#[path = "../../../tests/fixtures/mod.rs"]
mod fixtures;

use std::{
    fs, thread,
    time::{Duration, Instant},
};

use fixtures::{Fixture, git};
use repoverse_application::{
    Event, InspectionEntry, InspectionPage, Payload, Request, SliceQuery, SliceResult, TaskHub,
    TaskId,
};
use repoverse_core::{Bytes, ChangeKind, Error, ObjectId};

fn result(hub: &mut TaskHub, id: TaskId) -> Event {
    let start = Instant::now();
    loop {
        if let Some(event) = hub.poll() {
            assert_eq!(event.id, id, "stale result escaped");
            return event;
        }
        assert!(
            start.elapsed() < Duration::from_secs(10),
            "task {id} stalled"
        );
        thread::sleep(Duration::from_millis(2));
    }
}

fn commit(fixture: &Fixture, name: &str, content: &[u8]) -> String {
    fs::write(fixture.repo.join(name), content).unwrap();
    git(&fixture.repo, ["add", "--", name], None);
    git(&fixture.repo, ["commit", "-qm", "fixture data"], None);
    String::from_utf8(git(&fixture.repo, ["rev-parse", "HEAD"], None))
        .unwrap()
        .trim()
        .to_owned()
}

fn inspection(
    hub: &mut TaskHub,
    from: Option<ObjectId>,
    to: &ObjectId,
    directory: &[u8],
    offset: usize,
) -> InspectionPage {
    let id = hub.submit(Request::Inspection {
        from,
        to: to.clone(),
        directory: Bytes::from(directory),
        offset,
    });
    let Payload::Inspection(page) = result(hub, id).result.unwrap() else {
        panic!("inspection page");
    };
    page
}

#[test]
fn inspection_pages_large_directories_and_keeps_the_real_parent_basis() {
    let fixture = Fixture::new();
    let directory = fixture.repo.join("src").join("nested");
    fs::create_dir_all(&directory).unwrap();
    for index in 0..129 {
        fs::write(directory.join(format!("file {index:03}.txt")), b"initial\n").unwrap();
    }
    let root: ObjectId = commit(&fixture, "--literal path.txt", b"first\n")
        .parse()
        .unwrap();
    git(&fixture.repo, ["add", "--", "src"], None);
    git(&fixture.repo, ["commit", "-qm", "large changes"], None);
    let read_head = || {
        String::from_utf8(git(&fixture.repo, ["rev-parse", "HEAD"], None))
            .unwrap()
            .trim()
            .parse::<ObjectId>()
            .unwrap()
    };
    let large = read_head();
    git(&fixture.repo, ["branch", "topic"], None);
    let main = commit(&fixture, "main file.txt", b"main\n")
        .parse()
        .unwrap();
    git(&fixture.repo, ["switch", "topic"], None);
    let topic = commit(&fixture, "asset.bin", b"\0binary").parse().unwrap();
    git(&fixture.repo, ["switch", "main"], None);
    git(
        &fixture.repo,
        ["merge", "--no-ff", "-qm", "merge", "topic"],
        None,
    );
    let merged = read_head();

    let mut hub = TaskHub::with_index_directory(None).unwrap();
    let open = hub.submit(Request::Open(fixture.repo.clone(), 20));
    assert!(matches!(
        result(&mut hub, open).result,
        Ok(Payload::Snapshot(_))
    ));
    let page = inspection(&mut hub, Some(root.clone()), &large, b"", 0);
    assert_eq!(page.file_count(), 129);
    assert_eq!(page.stats(), (129, 0, 0));
    assert!(
        matches!(&page.children[..], [InspectionEntry::Directory { path, files: 129 }] if path.as_slice() == b"src")
    );
    let page = inspection(&mut hub, Some(root.clone()), &large, b"src", 0);
    assert!(
        matches!(&page.children[..], [InspectionEntry::Directory { path, files: 129 }] if path.as_slice() == b"src/nested")
    );
    for (offset, count, expected) in [(0, 64, 0), (64, 64, 64), (128, 1, 128)] {
        let page = inspection(&mut hub, Some(root.clone()), &large, b"src/nested", offset);
        assert_eq!(page.children.len(), count);
        assert_eq!(page.child_count, 129);
        let InspectionEntry::File(index) = page.children[0] else {
            panic!("file");
        };
        let change = page.change(index).unwrap();
        let path = format!("src/nested/file {expected:03}.txt");
        assert_eq!(
            change.new.as_ref().unwrap().path.as_slice(),
            path.as_bytes()
        );
    }

    let missing_parent = hub.submit(Request::Inspection {
        from: None,
        to: merged.clone(),
        directory: Bytes::default(),
        offset: 0,
    });
    assert!(matches!(
        result(&mut hub, missing_parent).result,
        Err(Error::InvalidInput(_))
    ));
    let first_parent = inspection(&mut hub, Some(main), &merged, b"", 0);
    assert_eq!(first_parent.stats(), (0, 0, 1));
    let second_parent = inspection(&mut hub, Some(topic), &merged, b"", 0);
    assert_eq!(second_parent.stats(), (1, 0, 0));

    let cancel = hub.submit(Request::Inspection {
        from: Some(root.clone()),
        to: large.clone(),
        directory: Bytes::from(b"src/nested".as_slice()),
        offset: 0,
    });
    hub.cancel(cancel);
    assert!(matches!(
        result(&mut hub, cancel).result,
        Err(Error::Canceled)
    ));

    let chosen_path = Bytes::from(b"src/nested/file 128.txt".as_slice());
    let unchanged = hub.submit(Request::InspectionFocus {
        from: Some(root.clone()),
        to: large.clone(),
        path: Bytes::from(b"--literal path.txt".as_slice()),
    });
    let Payload::Inspection(empty) = result(&mut hub, unchanged).result.unwrap() else {
        panic!("unchanged file");
    };
    assert_eq!(empty.file_count(), 129);
    assert_eq!(empty.offset, None);
    assert_eq!(empty.child_count, 0);
    assert!(empty.children.is_empty());
    let focus = hub.submit(Request::InspectionFocus {
        from: Some(root.clone()),
        to: large.clone(),
        path: chosen_path.clone(),
    });
    let Payload::Inspection(page) = result(&mut hub, focus).result.unwrap() else {
        panic!("focused file");
    };
    assert_eq!(page.offset, None);
    assert_eq!(page.child_count, 1);
    let InspectionEntry::File(index) = page.children[0] else {
        panic!("focused file entry");
    };
    assert_eq!(
        page.change(index).unwrap().new.as_ref().unwrap().path,
        chosen_path
    );
    let patch = hub.submit(Request::DiffPath {
        from: Some(root),
        to: large,
        old: Bytes::default(),
        new: chosen_path.clone(),
    });
    let Payload::Diff(diff) = result(&mut hub, patch).result.unwrap() else {
        panic!("file diff");
    };
    assert_eq!(diff.changes.len(), 1);
    let change = &diff.changes[0];
    assert_eq!(change.kind, ChangeKind::Added);
    assert_eq!(change.new.as_ref().unwrap().path, chosen_path);
    let patch = diff.patch.as_ref().unwrap().as_slice();
    assert!(patch.windows(8).any(|window| window == b"+initial"));
    assert!(!patch.windows(12).any(|window| window == b"file 000.txt"));
}

#[test]
fn inspection_preserves_git_paths_in_saved_changes_and_diff() {
    for raw in [b"history-\xff.txt".as_slice(), br"back\slash.txt"] {
        check_raw_diff_path(raw);
    }
}

fn check_raw_diff_path(raw: &[u8]) {
    let fixture = Fixture::new();
    let blob = String::from_utf8(git(
        &fixture.repo,
        ["hash-object", "-w", "--stdin"],
        Some(b"fixture\n"),
    ))
    .unwrap();
    let mut entries = format!("100644 blob {}\t", blob.trim()).into_bytes();
    entries.extend_from_slice(raw);
    entries.push(0);
    let tree = String::from_utf8(git(&fixture.repo, ["mktree", "-z"], Some(&entries))).unwrap();
    let root = String::from_utf8(git(
        &fixture.repo,
        ["commit-tree", tree.trim(), "-m", "raw path"],
        None,
    ))
    .unwrap();
    git(
        &fixture.repo,
        ["update-ref", "refs/heads/main", root.trim()],
        None,
    );
    let id: ObjectId = root.trim().parse().unwrap();
    let mut hub = TaskHub::with_index_directory(None).unwrap();
    let open = hub.submit(Request::Open(fixture.repo.clone(), 1));
    assert!(matches!(
        result(&mut hub, open).result,
        Ok(Payload::Snapshot(_))
    ));
    let path = Bytes::from(raw);
    let focus = hub.submit(Request::InspectionFocus {
        from: None,
        to: id.clone(),
        path: path.clone(),
    });
    let Payload::Inspection(page) = result(&mut hub, focus).result.unwrap() else {
        panic!("focused file");
    };
    let InspectionEntry::File(index) = page.children[0] else {
        panic!("file entry");
    };
    assert_eq!(page.change(index).unwrap().new.as_ref().unwrap().path, path);
    let diff = hub.submit(Request::DiffPath {
        from: None,
        to: id,
        old: Bytes::default(),
        new: path.clone(),
    });
    let Payload::Diff(diff) = result(&mut hub, diff).result.unwrap() else {
        panic!("path diff");
    };
    assert_eq!(diff.changes[0].new.as_ref().unwrap().path, path);
    assert!(
        diff.patch
            .as_ref()
            .unwrap()
            .as_slice()
            .windows(8)
            .any(|part| part == b"+fixture")
    );
}

#[test]
fn pinned_history_survives_ref_changes_and_read_queries() {
    let fixture = Fixture::new();
    commit(&fixture, "README.md", b"first\n");
    let original = commit(&fixture, "README.md", b"second\n");
    let mut hub = TaskHub::new().unwrap();
    let id = hub.submit(Request::Open(fixture.repo.clone(), 1));
    let Payload::Snapshot(first) = result(&mut hub, id).result.unwrap() else {
        panic!("snapshot")
    };
    assert!(first.has_more);
    assert_eq!(first.layout.ids()[0].as_str(), original);

    let latest = commit(&fixture, "README.md", b"third\n");
    let id = hub.submit(Request::CheckRefs);
    assert!(matches!(
        result(&mut hub, id).result,
        Ok(Payload::RefsChanged(true))
    ));

    let id = hub.submit(Request::More(20));
    let Payload::Snapshot(page) = result(&mut hub, id).result.unwrap() else {
        panic!("snapshot")
    };
    assert!(page.moved_during_load);
    assert_eq!(page.layout.ids().len(), 2);
    assert!(!page.has_more);
    assert_eq!(page.resolve("HEAD").unwrap().as_str(), original);
    assert!(page.layout.ids().iter().all(|key| key.as_str() != latest));

    let commit = &page.layout.ids()[1];
    let id = hub.submit(Request::Diff(None, commit.clone()));
    let Payload::Diff(diff) = result(&mut hub, id).result.unwrap() else {
        panic!("diff")
    };
    assert_eq!(diff.changes.len(), 1);
    assert!(
        diff.patch
            .as_ref()
            .unwrap()
            .as_slice()
            .starts_with(b"diff --git ")
    );

    let id = hub.submit(Request::Tree(page.layout.ids()[0].clone()));
    let Payload::Tree(tree) = result(&mut hub, id).result.unwrap() else {
        panic!("tree")
    };
    let id = hub.submit(Request::Preview {
        tree: tree.id.clone(),
        id: tree.entries[0].id.clone(),
        path: Bytes::from(b"README.md".as_slice()),
    });
    let Payload::Preview(preview) = result(&mut hub, id).result.unwrap() else {
        panic!("preview")
    };
    assert_eq!(preview.size, 7);
    assert_eq!(preview.text_lines, Some(1));
    assert_eq!(
        preview.content.as_ref().unwrap().content.as_slice(),
        b"second\n"
    );
}

#[test]
fn switches_discard_old_jobs_and_cancellation_reports_by_id() {
    let a = Fixture::new();
    commit(&a, "a", b"one");
    let b = Fixture::new();
    let b_head = commit(&b, "b", b"two");
    let mut hub = TaskHub::new().unwrap();
    hub.submit(Request::Open(a.repo.clone(), 20));
    let id = hub.submit(Request::Open(b.repo.clone(), 20));
    let Payload::Snapshot(snapshot) = result(&mut hub, id).result.unwrap() else {
        panic!("snapshot")
    };
    assert_eq!(snapshot.layout.ids()[0].as_str(), b_head);
    let id = hub.submit(Request::History {
        text: String::new(),
        tip: None,
        offset: 0,
    });
    hub.cancel(id);
    assert!(matches!(result(&mut hub, id).result, Err(Error::Canceled)));

    let id = hub.submit(Request::Open(b.root.path().join("does-not-exist"), 20));
    assert!(matches!(
        result(&mut hub, id).result,
        Err(Error::NotRepository { .. })
    ));
    assert!(hub.snapshot().is_none());
}

fn evaluate(hub: &mut TaskHub, query: SliceQuery) -> SliceResult {
    let id = hub.submit(Request::Slice(query));
    let Payload::Slice(slice) = result(hub, id).result.unwrap() else {
        panic!("slice result")
    };
    slice
}

#[test]
fn history_slice_combines_exact_message_author_topology_dates_and_paths() {
    let fixture = Fixture::new();
    let source = &fixture.repo;
    fs::create_dir(source.join("src")).unwrap();
    fs::create_dir(source.join("src-other")).unwrap();
    let root = commit(&fixture, "src/main.txt", b"base\n");
    let main = commit(&fixture, "src-other/extra.txt", b"unrelated dir\n");
    git(source, ["checkout", "-qb", "topic", &root], None);
    let topic = commit(&fixture, "src/main.txt", b"topic\n");
    let topic_tree = String::from_utf8(git(source, ["rev-parse", "HEAD^{tree}"], None)).unwrap();
    let merged = String::from_utf8(git(
        source,
        [
            "commit-tree",
            topic_tree.trim(),
            "-p",
            &main,
            "-p",
            &topic,
            "-m",
            "Integrate theme",
            "-m",
            "This mixed CASE needle appears in the body.",
        ],
        None,
    ))
    .unwrap();
    let unrelated = String::from_utf8(git(
        source,
        [
            "commit-tree",
            topic_tree.trim(),
            "-m",
            "CASE NEEDLE in a separate root",
        ],
        None,
    ))
    .unwrap();
    git(
        source,
        ["update-ref", "refs/heads/main", merged.trim()],
        None,
    );
    git(
        source,
        ["update-ref", "refs/heads/unrelated", unrelated.trim()],
        None,
    );

    let mut hub = TaskHub::new().unwrap();
    let id = hub.submit(Request::Open(source.clone(), 20));
    let Payload::Snapshot(snapshot) = result(&mut hub, id).result.unwrap() else {
        panic!("snapshot")
    };
    let tip = snapshot.resolve("main").unwrap();
    let time = snapshot.summary(&tip).unwrap().unix_seconds;
    git(
        source,
        ["update-ref", "refs/heads/main", unrelated.trim()],
        None,
    );
    let query = SliceQuery {
        tip: Some(tip),
        author: "FIXTURE@EXAMPLE.test".into(),
        message: "case needle".into(),
        start: Some(time),
        end: Some(time),
        merges_only: true,
        path: Some(Bytes::from(b"src/".as_slice())),
    };
    let slice = evaluate(&mut hub, query);
    let rows = snapshot.layout.ids();
    assert_eq!(slice.rows.len(), 1);
    assert_eq!(rows[slice.rows[0]].as_str(), merged.trim());
    assert_eq!((slice.start, slice.end), (Some(time), Some(time)));
    assert_eq!(slice.contributor_count, 1);
    assert_eq!(slice.contributors[0].count, 1);
    assert_eq!(slice.activity[0].count, 1);
    assert_eq!(slice.paths.len(), 1);
    assert_eq!(slice.paths[0].path.as_slice(), b"src/main.txt");
    assert_eq!(slice.paths[0].count, 1);

    let slice = evaluate(
        &mut hub,
        SliceQuery {
            tip: Some(root.parse().unwrap()),
            ..SliceQuery::default()
        },
    );
    assert_eq!(slice.rows.len(), 1);
    assert_eq!(rows[slice.rows[0]].as_str(), root);
    let slice = evaluate(
        &mut hub,
        SliceQuery {
            path: Some(Bytes::from(b"src".as_slice())),
            ..SliceQuery::default()
        },
    );
    assert!(!slice.rows.iter().any(|&row| rows[row].as_str() == main));
    assert!(slice.rows.iter().any(|&row| rows[row].as_str() == topic));
    assert!(
        slice
            .rows
            .iter()
            .any(|&row| rows[row].as_str() == unrelated.trim())
    );
}

#[test]
fn path_slice_distinguishes_unloaded_parent_from_shallow_parent() {
    let fixture = Fixture::new();
    commit(&fixture, "one.txt", b"one\n");
    let tip = commit(&fixture, "two.txt", b"two\n");
    let shallow = fixture.root.path().join("shallow");
    git(
        fixture.root.path(),
        [
            "clone",
            "-q",
            "--no-local",
            "--depth=1",
            fixture.repo.to_str().unwrap(),
            shallow.to_str().unwrap(),
        ],
        None,
    );

    let mut hub = TaskHub::new().unwrap();
    let id = hub.submit(Request::Open(fixture.repo.clone(), 1));
    let Payload::Snapshot(snapshot) = result(&mut hub, id).result.unwrap() else {
        panic!("full repository snapshot")
    };
    assert_eq!(snapshot.graph.missing_parents().len(), 1);
    assert_eq!(snapshot.layout.ids()[0].as_str(), tip);
    let query = || SliceQuery {
        path: Some(Bytes::from(b"two.txt".as_slice())),
        ..SliceQuery::default()
    };
    let slice = evaluate(&mut hub, query());
    assert_eq!(slice.unavailable_path_parents, 0);
    assert_eq!(slice.rows, [0]);

    let id = hub.submit(Request::Open(shallow, 1));
    let Payload::Snapshot(snapshot) = result(&mut hub, id).result.unwrap() else {
        panic!("shallow snapshot")
    };
    assert!(snapshot.info.is_shallow);
    assert_eq!(snapshot.layout.ids()[0].as_str(), tip);
    let slice = evaluate(&mut hub, query());
    assert_eq!(slice.unavailable_path_parents, 1);
    assert!(slice.rows.is_empty());
    assert!(slice.paths.is_empty());
}
#[test]
fn index_extends_new_objects_and_searches_beyond_the_visible_prefix() {
    let fixture = Fixture::new();
    let root = commit(&fixture, "a", b"one");
    let first_tip = commit(&fixture, "a", b"two");
    let cache = fixture.root.path().join("index");
    let mut hub = TaskHub::with_index_directory(Some(cache.clone())).unwrap();
    let open = |hub: &mut TaskHub, limit| {
        let task = hub.submit(Request::Open(fixture.repo.clone(), limit));
        let Payload::Snapshot(s) = result(hub, task).result.unwrap() else {
            panic!("expected snapshot")
        };
        s
    };
    let first = open(&mut hub, 1);
    assert!(first.complete());
    assert_eq!(first.covered(), 2);
    assert_eq!((first.index_status.hits, first.index_status.misses), (0, 1));
    let latest = commit(&fixture, "a", b"three");
    let lookup = hub.submit(Request::History {
        text: root[..12].to_owned(),
        tip: None,
        offset: 0,
    });
    let Payload::History { entries, has_more } = result(&mut hub, lookup).result.unwrap() else {
        panic!("expected hits")
    };
    assert!(!has_more);
    assert_eq!(entries.len(), 1);
    assert_eq!((entries[0].id.as_str(), entries[0].row), (root.as_str(), 1));
    let more = hub.submit(Request::More(2));
    let Payload::Snapshot(next) = result(&mut hub, more).result.unwrap() else {
        panic!("expected snapshot")
    };
    assert_eq!(next.timings.order, Duration::ZERO);
    assert_eq!((next.index_status.hits, next.index_status.misses), (1, 0));
    assert_eq!(next.layout.ids()[0].as_str(), first_tip);
    let fresh = open(&mut hub, 3);
    assert_eq!((fresh.index_status.hits, fresh.index_status.misses), (2, 1));
    assert_eq!(fresh.layout.ids()[0].as_str(), latest);
    git(
        &fixture.repo,
        ["update-ref", "refs/heads/main", &root],
        None,
    );
    let rewound = open(&mut hub, 3);
    assert_eq!(rewound.covered(), 1);
    assert_eq!(
        (rewound.index_status.hits, rewound.index_status.misses),
        (1, 0)
    );
    let db = std::fs::read_dir(&cache)
        .unwrap()
        .map(|e| e.unwrap().path())
        .find(|p| p.extension().is_some_and(|s| s == "sqlite3"))
        .unwrap();
    let conn = rusqlite::Connection::open(&db).unwrap();
    conn.execute(
        "UPDATE objects SET raw=? WHERE lower(hex(oid))=?",
        rusqlite::params![b"damaged commit".as_slice(), root],
    )
    .unwrap();
    drop(conn);
    let damaged = open(&mut hub, 3);
    assert_eq!(damaged.index_status.misses, 1);
    assert!(damaged.index_status.status.contains("integrity"));
    assert_eq!(damaged.layout.ids()[0].as_str(), root);
    std::fs::write(&db, b"interrupted database").unwrap();
    let broken = open(&mut hub, 3);
    assert!(broken.index_status.status.starts_with("Using Git"));
    assert_eq!(broken.layout.ids()[0].as_str(), root);
    let clear = hub.submit(Request::ClearIndex(false));
    assert!(matches!(
        result(&mut hub, clear).result,
        Ok(Payload::Cache(_))
    ));
    assert!(!db.exists());
    assert_eq!(open(&mut hub, 3).index_status.misses, 1);
    let other = Fixture::new();
    commit(&other, "a", b"other");
    let job = hub.submit(Request::Open(other.repo.clone(), 2));
    result(&mut hub, job).result.unwrap();
    let clear = hub.submit(Request::ClearIndex(true));
    result(&mut hub, clear).result.unwrap();
    assert_eq!(std::fs::read_dir(cache).unwrap().count(), 1); // the interprocess lock.
}

#[test]
fn fixed_search_combines_message_identity_time_merge_and_reference() {
    use repoverse_application::SearchFilters;
    let fixture = Fixture::new();
    let root = commit(&fixture, "a", b"root");
    let side = commit(&fixture, "a", b"side");
    git(
        &fixture.repo,
        ["update-ref", "refs/heads/topic", &side],
        None,
    );
    let tree = String::from_utf8(git(&fixture.repo, ["rev-parse", "HEAD^{tree}"], None)).unwrap();
    let merge = String::from_utf8(git(
        &fixture.repo,
        [
            "commit-tree",
            tree.trim(),
            "-p",
            &root,
            "-p",
            &side,
            "-m",
            "headline",
            "-m",
            "Private second line",
        ],
        None,
    ))
    .unwrap();
    git(
        &fixture.repo,
        ["update-ref", "refs/heads/main", merge.trim()],
        None,
    );
    let mut hub = TaskHub::with_index_directory(None).unwrap();
    let open = hub.submit(Request::Open(fixture.repo.clone(), 1));
    let Payload::Snapshot(snapshot) = result(&mut hub, open).result.unwrap() else {
        panic!("snapshot")
    };
    let tip = snapshot.resolve("main").unwrap();
    let instant = snapshot.summary(&tip).unwrap().unix_seconds;
    git(
        &fixture.repo,
        ["update-ref", "refs/heads/main", &root],
        None,
    );
    for (name, expected) in [("main", 1), ("topic", 0)] {
        let search = hub.submit(Request::Search {
            text: "".into(),
            tip: Some(snapshot.resolve(name).unwrap()),
            offset: 0,
            filters: SearchFilters {
                message: "second LINE".into(),
                author: "EXAMPLE.test".into(),
                committer: "RepoVerse".into(),
                start: Some(instant),
                end: Some(instant),
                merges: true,
            },
        });
        let Payload::History { entries, .. } = result(&mut hub, search).result.unwrap() else {
            panic!("search")
        };
        assert_eq!(entries.len(), expected);
    }
}

#[test]
fn configured_index_inside_worktree_is_bypassed() {
    let fixture = Fixture::new();
    commit(&fixture, "a", b"one");
    let inside = fixture.repo.join("unsafe-cache");
    let mut hub = TaskHub::with_index_directory(Some(inside.clone())).unwrap();
    let id = hub.submit(Request::Open(fixture.repo.clone(), 10));
    let Payload::Snapshot(s) = result(&mut hub, id).result.unwrap() else {
        panic!("snapshot")
    };
    assert_eq!(s.index_status.bytes, 0);
    assert!(!inside.exists());
}
#[test]
fn shallow_deepen_linked_worktree_and_sha256_reopen_each_capture_live_reachability() {
    let fixture = Fixture::new();
    let root = commit(&fixture, "a", b"root");
    let tip = commit(&fixture, "a", b"tip");
    let cache = fixture.root.path().join("cache");
    let mut hub = TaskHub::with_index_directory(Some(cache)).unwrap();
    let open = |hub: &mut TaskHub, path: &std::path::Path| {
        let id = hub.submit(Request::Open(path.to_owned(), 10));
        let Payload::Snapshot(s) = result(hub, id).result.unwrap() else {
            panic!("snapshot")
        };
        s
    };
    let normal = open(&mut hub, &fixture.repo);
    assert_eq!(normal.index_status.misses, 2);
    let linked = fixture.root.path().join("linked");
    git(
        &fixture.repo,
        [
            "worktree",
            "add",
            "--detach",
            linked.to_str().unwrap(),
            &root,
        ],
        None,
    );
    let linked_view = open(&mut hub, &linked);
    assert_eq!(linked_view.resolve("HEAD").unwrap().as_str(), root);
    assert_eq!(
        (
            linked_view.index_status.hits,
            linked_view.index_status.misses
        ),
        (2, 0)
    );
    let shallow = fixture.root.path().join("shallow");
    git(
        fixture.root.path(),
        [
            "clone",
            "-q",
            "--no-local",
            "--depth=1",
            fixture.repo.to_str().unwrap(),
            shallow.to_str().unwrap(),
        ],
        None,
    );
    let initial = open(&mut hub, &shallow);
    assert_eq!(initial.covered(), 1);
    assert_eq!(initial.graph.missing_parents()[0].as_str(), root);
    git(&shallow, ["fetch", "-q", "--unshallow", "origin"], None);
    let full = open(&mut hub, &shallow);
    assert_eq!(full.covered(), 2);
    assert_eq!(full.layout.ids()[0].as_str(), tip);
    assert_eq!((full.index_status.hits, full.index_status.misses), (1, 1));
    let bare = fixture.root.path().join("sha256.git");
    git(
        fixture.root.path(),
        [
            "init",
            "-q",
            "--bare",
            "--object-format=sha256",
            "-b",
            "main",
            bare.to_str().unwrap(),
        ],
        None,
    );
    let tree = String::from_utf8(git(&bare, ["mktree"], Some(b""))).unwrap();
    let id = String::from_utf8(git(
        &bare,
        ["commit-tree", tree.trim(), "-m", "sha256"],
        None,
    ))
    .unwrap();
    git(&bare, ["update-ref", "refs/heads/main", id.trim()], None);
    let cold = open(&mut hub, &bare);
    assert!(cold.info.is_bare);
    assert_eq!(cold.layout.ids()[0].as_str().len(), 64);
    let warm = open(&mut hub, &bare);
    assert_eq!((warm.index_status.hits, warm.index_status.misses), (1, 0));
    let moved = fixture.root.path().join("moved.git");
    fs::rename(bare, &moved).unwrap();
    let relocated = open(&mut hub, &moved);
    assert_eq!(relocated.layout.ids()[0].as_str(), id.trim());
    assert_eq!(relocated.index_status.misses, 1);
}
#[test]
fn missing_loose_object_is_not_resurrected_by_a_warm_cache() {
    let fixture = Fixture::new();
    let older = commit(&fixture, "a", b"root");
    commit(&fixture, "a", b"next");
    let mut hub = TaskHub::with_index_directory(Some(fixture.root.path().join("cache"))).unwrap();
    let open = hub.submit(Request::Open(fixture.repo.clone(), 10));
    result(&mut hub, open).result.unwrap();
    git(
        &fixture.repo,
        ["commit-graph", "write", "--reachable"],
        None,
    );
    assert!(
        fixture
            .repo
            .join(".git/objects/info/commit-graph")
            .is_file()
    );
    let objects = fixture.repo.join(".git/objects");
    let loose = objects.join(&older[..2]).join(&older[2..]);
    fs::remove_file(loose).unwrap();
    let open = hub.submit(Request::Open(fixture.repo.clone(), 10));
    match result(&mut hub, open).result {
        Ok(Payload::Snapshot(s)) => assert!(!s.layout.ids().iter().any(|id| id.as_str() == older)),
        Err(Error::Git { .. }) => (), // Git may diagnose a missing traversal parent.
        _ => panic!("unexpected response to a removed commit"),
    }
}
#[test]
fn separately_reachable_shallow_parent_preserves_search_rows_on_expansion() {
    let f = Fixture::new();
    let tree = String::from_utf8(git(&f.repo, ["mktree"], Some(b""))).unwrap();
    let raw = |parent: &str, when: i64, title: &str| {
        let data = format!(
            "tree {}\n{parent}author Fixture <f@example.test> {when} +0000\ncommitter Fixture <f@example.test> {when} +0000\n\n{title}\n",
            tree.trim()
        );
        String::from_utf8(git(
            &f.repo,
            ["hash-object", "-t", "commit", "-w", "--stdin"],
            Some(data.as_bytes()),
        ))
        .unwrap()
        .trim()
        .to_owned()
    };
    let older = raw("", 1_800_000_000, "parent");
    let newer = raw(&format!("parent {older}\n"), 1_600_000_000, "shallow child");
    git(&f.repo, ["update-ref", "refs/heads/main", &older], None);
    git(&f.repo, ["update-ref", "refs/heads/side", &newer], None);
    fs::write(f.repo.join(".git/shallow"), format!("{newer}\n")).unwrap();
    let original = String::from_utf8(git(
        &f.repo,
        ["rev-list", "--topo-order", &older, &newer],
        None,
    ))
    .unwrap();
    assert_eq!(original.lines().next(), Some(older.as_str()));
    let mut hub = TaskHub::with_index_directory(None).unwrap();
    let open = hub.submit(Request::Open(f.repo.clone(), 1));
    let Payload::Snapshot(s) = result(&mut hub, open).result.unwrap() else {
        panic!("snapshot")
    };
    assert_eq!(s.layout.ids()[0].as_str(), newer);
    let query = hub.submit(Request::History {
        text: older.clone(),
        tip: None,
        offset: 0,
    });
    let Payload::History { entries, .. } = result(&mut hub, query).result.unwrap() else {
        panic!("search")
    };
    assert_eq!(
        (entries[0].row, entries[0].id.as_str()),
        (1, older.as_str())
    );
    let more = hub.submit(Request::More(2));
    let Payload::Snapshot(s) = result(&mut hub, more).result.unwrap() else {
        panic!("snapshot")
    };
    assert_eq!(s.layout.ids()[1].as_str(), older);
    let reach = hub.submit(Request::History {
        text: "".into(),
        tip: Some(s.resolve("side").unwrap()),
        offset: 0,
    });
    let Payload::History { entries, .. } = result(&mut hub, reach).result.unwrap() else {
        panic!("search")
    };
    assert_eq!(entries.len(), 1);
    assert_eq!(entries[0].id.as_str(), newer);
    let tip = s.resolve("side").unwrap();
    let highlight = hub.submit(Request::Highlight(tip.clone()));
    let Payload::Highlight(rows) = result(&mut hub, highlight).result.unwrap() else {
        panic!("highlight");
    };
    assert_eq!(rows, [0]);
    let slice = evaluate(
        &mut hub,
        SliceQuery {
            tip: Some(tip),
            ..SliceQuery::default()
        },
    );
    assert_eq!(slice.rows, [0]);
    let reverse = hub.submit(Request::Descendants(s.resolve("main").unwrap()));
    let Payload::Highlight(rows) = result(&mut hub, reverse).result.unwrap() else {
        panic!("descendants");
    };
    assert_eq!(rows, [1]);
    // Raw parentage is still available for inspection and exact object comparisons.
    assert_eq!(
        s.graph.parents(&s.layout.ids()[0]).unwrap(),
        &[s.layout.ids()[1].clone()]
    );
}
