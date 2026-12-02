#[path = "../../../tests/fixtures/mod.rs"]
mod fixtures;

use std::{
    fs,
    path::Path,
    thread,
    time::{Duration, Instant},
};

use fixtures::{Fixture, git};
use repoverse_application::{
    Event, Payload, Request, TaskHub,
    analysis::{
        AnalysisBoundary, AnalysisRange, AnalyticsPage, AnalyticsQuery, Lifecycle, LifecycleKind,
        LifecycleQuery,
    },
};
use repoverse_core::{Bytes, Error, ObjectId};

fn oid(value: Vec<u8>) -> ObjectId {
    std::str::from_utf8(&value).unwrap().trim().parse().unwrap()
}

fn commit(fixture: &Fixture, title: &str, time: i64, email: &str) -> ObjectId {
    let repo = &fixture.repo;
    git(repo, ["add", "--all"], None);
    let tree = oid(git(repo, ["write-tree"], None));
    let tip = git(
        repo,
        ["for-each-ref", "--format=%(objectname)", "refs/heads/main"],
        None,
    );
    let parent = if tip.is_empty() {
        String::new()
    } else {
        format!("parent {}\n", oid(tip))
    };
    let raw = format!(
        "tree {tree}\n{parent}author Recorded Person <{email}> {} +0000\ncommitter Recorded Integrator <integrator@fixture> {time} +0000\n\n{title}\n",
        time - 2,
    );
    let id = oid(git(
        repo,
        ["hash-object", "-t", "commit", "-w", "--stdin"],
        Some(raw.as_bytes()),
    ));
    git(repo, ["update-ref", "refs/heads/main", id.as_str()], None);
    id
}

fn wait(hub: &mut TaskHub) -> Event {
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        if let Some(event) = hub.poll() {
            return event;
        }
        assert!(Instant::now() < deadline, "background request stalled");
        thread::sleep(Duration::from_millis(2));
    }
}

fn request(hub: &mut TaskHub, request: Request) -> Payload {
    let task = hub.submit(request);
    let event = wait(hub);
    assert_eq!(event.id, task);
    event.result.unwrap()
}

fn hub(fixture: &Fixture, repo: &Path) -> TaskHub {
    let mut hub = TaskHub::with_index_directory(Some(fixture.root.path().join("indexes"))).unwrap();
    assert!(matches!(
        request(&mut hub, Request::Open(repo.to_owned(), 1)),
        Payload::Snapshot(_)
    ));
    hub
}

fn lifecycle(hub: &mut TaskHub, id: &ObjectId, path: &[u8]) -> Box<Lifecycle> {
    let request = Request::FileLifecycle(LifecycleQuery {
        commit: id.clone(),
        path: Bytes::from(path),
    });
    let Payload::FileLifecycle(lifecycle) = self::request(hub, request) else {
        panic!("wrong task result")
    };
    lifecycle
}

fn analytics(
    hub: &mut TaskHub,
    id: &ObjectId,
    directory: &[u8],
    range: AnalysisRange,
) -> Box<AnalyticsPage> {
    let request = Request::RepositoryAnalytics(AnalyticsQuery {
        commit: id.clone(),
        directory: Bytes::from(directory),
        offset: 0,
        limit: 32,
        range,
    });
    let Payload::RepositoryAnalytics(analytics) = self::request(hub, request) else {
        panic!("wrong task result")
    };
    analytics
}

#[test]
fn lifecycle_follows_git_renames_and_separates_deleted_episodes_and_duplicate_blobs() {
    let f = Fixture::new();
    fs::write(f.repo.join("original.rs"), b"example file\n").unwrap();
    fs::write(f.repo.join("unrelated.rs"), b"example file\n").unwrap();
    let root = commit(&f, "same blob, separate paths", 1700000000, "one@fixture");
    fs::create_dir(f.repo.join("code")).unwrap();
    fs::rename(f.repo.join("original.rs"), f.repo.join("code/current.rs")).unwrap();
    let rename = commit(&f, "move file", 1700000010, "one@fixture");
    fs::write(
        f.repo.join("code/current.rs"),
        b"example file\nsecond line\n",
    )
    .unwrap();
    let modify = commit(&f, "edit file", 1700000020, "one@fixture");
    fs::remove_file(f.repo.join("code/current.rs")).unwrap();
    let remove = commit(&f, "delete file", 1700000030, "one@fixture");
    fs::write(f.repo.join("code/current.rs"), b"\0binary\n").unwrap();
    let add = commit(&f, "recreate as binary", 1700000040, "two@fixture");
    let mut hub = hub(&f, &f.repo);
    let found = lifecycle(&mut hub, &add, b"code/current.rs");
    assert!(found.coverage.complete());
    assert_eq!(found.scope.commit, add);
    assert_eq!(found.selected.size, Some(8));
    let got: Vec<_> = found
        .events
        .iter()
        .map(|event| (&event.commit, event.kind, event.episode))
        .collect();
    assert_eq!(
        got,
        [
            (&add, LifecycleKind::Recreated, 0),
            (&remove, LifecycleKind::Deleted, 1),
            (&modify, LifecycleKind::Modified, 1),
            (&rename, LifecycleKind::Renamed, 1),
            (&root, LifecycleKind::Created, 1),
        ]
    );
    assert_eq!(found.events[0].added, None);
    assert_eq!(found.events[2].added, Some(1));
    let renamed = &found.events[3];
    assert_eq!(renamed.parent.as_ref(), Some(&root));
    assert_eq!(
        renamed.old.as_ref().unwrap().path.as_slice(),
        b"original.rs"
    );
    assert_eq!(
        renamed.new.as_ref().unwrap().path.as_slice(),
        b"code/current.rs"
    );
    let duplicate = lifecycle(&mut hub, &add, b"unrelated.rs");
    assert_eq!(duplicate.events.len(), 1);
    assert_eq!(duplicate.events[0].commit, root);
    assert_eq!(duplicate.coverage.cache_hits, 1);
}

#[test]
fn git_copy_links_a_source_without_merging_lifecycles() {
    let f = Fixture::new();
    let source = b"one\ntwo\nthree\nfour\nfive\n";
    fs::write(f.repo.join("source"), source).unwrap();
    let root = commit(&f, "source", 1700000000, "one@fixture");
    fs::write(f.repo.join("copy"), source).unwrap();
    fs::write(
        f.repo.join("source"),
        [source.as_slice(), b"six\n"].concat(),
    )
    .unwrap();
    let tip = commit(&f, "copy and change source", 1700000010, "two@fixture");
    let mut hub = hub(&f, &f.repo);
    let copy = lifecycle(&mut hub, &tip, b"copy");
    assert_eq!(copy.events.len(), 1);
    let event = &copy.events[0];
    assert_eq!(event.kind, LifecycleKind::Copied);
    assert_eq!(event.similarity, Some(100));
    assert_eq!(event.parent.as_ref(), Some(&root));
    assert_eq!(event.old.as_ref().unwrap().path.as_slice(), b"source");
    assert_eq!(event.new.as_ref().unwrap().path.as_slice(), b"copy");
    assert_eq!(lifecycle(&mut hub, &tip, b"source").events.len(), 2);
}

#[test]
fn metrics_use_selected_commit_time_and_deduplicate_people_across_directories() {
    let f = Fixture::new();
    fs::create_dir_all(f.repo.join("src/sub")).unwrap();
    for path in ["src/a", "src/sub/b", "stable"] {
        fs::write(f.repo.join(path), b"old\n").unwrap();
    }
    let _root = commit(&f, "initial", 1700000000, "one@fixture");
    for path in ["src/a", "src/sub/b"] {
        fs::write(f.repo.join(path), b"old\nnew\n").unwrap();
    }
    let anchor = commit(&f, "selected", 1700001000, "two@fixture");
    fs::write(f.repo.join("stable"), b"new after snapshot\n").unwrap();
    let _later = commit(&f, "future", 1700002000, "three@fixture");
    let mut hub = hub(&f, &f.repo);
    let range = AnalysisRange::Custom {
        start: 1700000001,
        end: 1700003000,
    };
    let page = analytics(&mut hub, &anchor, b"", range);
    assert_eq!(page.scope.end, Some(1700001000));
    let [src, stable] = page.entries.as_slice() else {
        panic!("wrong directory entries")
    };
    assert!(src.directory);
    assert_eq!(
        (src.files, src.changes, src.average, src.authors, src.added),
        (2, Some(2), Some(1.0), Some(1), Some(2))
    );
    assert_eq!(src.commits, [anchor.clone()]);
    assert_eq!(stable.changes, Some(0));
    assert_eq!(stable.recent, None);
    assert_eq!(page.contributors[0].email.as_slice(), b"two@fixture");
    assert_eq!(page.committers[0].email.as_slice(), b"integrator@fixture");
    let nested = analytics(&mut hub, &anchor, b"src/sub", range);
    assert!(nested.coverage.reused);
    assert_eq!(nested.entries[0].bytes, Some(8));
    let full = analytics(&mut hub, &anchor, b"", AnalysisRange::All);
    assert_eq!(full.contributors.len(), 2);
    assert_ne!(full.contributors[0].id, full.contributors[1].id);
    assert_eq!(full.entries[0].authors, Some(2));
    assert_eq!(full.coverage.cache_hits, 1);
    assert!(matches!(
        request(&mut hub, Request::ClearIndex(false)),
        Payload::Cache(_)
    ));
    let rebuilt = analytics(&mut hub, &anchor, b"", AnalysisRange::All);
    assert_eq!(rebuilt.coverage.git_batches, 1);
    assert_eq!(rebuilt.coverage.cache_hits, 0);
    assert!(!rebuilt.coverage.reused);
}

#[test]
fn shallow_boundary_never_becomes_creation_and_cancellation_returns_no_metrics() {
    let f = Fixture::new();
    fs::write(f.repo.join("existing"), b"old\n").unwrap();
    let boundary = commit(&f, "initial", 1700000000, "one@fixture");
    fs::write(f.repo.join("existing"), b"old\nnew\n").unwrap();
    fs::write(f.repo.join("untouched"), b"new\n").unwrap();
    let tip = commit(&f, "selected", 1700001000, "two@fixture");
    git(&f.repo, ["rev-parse", "--verify", boundary.as_str()], None);
    // The same shallow boundary file Git uses after a shallow fetch. The parent
    // object may exist locally, but remains excluded from this captured session.
    fs::write(f.repo.join(".git/shallow"), format!("{tip}\n")).unwrap();
    let mut hub = hub(&f, &f.repo);
    let found = lifecycle(&mut hub, &tip, b"existing");
    assert_eq!(found.coverage.boundary, AnalysisBoundary::Shallow);
    assert_eq!(found.coverage.oldest.as_ref(), Some(&tip));
    assert!(found.events.is_empty());
    let id = hub.submit(Request::RepositoryAnalytics(AnalyticsQuery {
        commit: tip.clone(),
        directory: Bytes::default(),
        offset: 0,
        limit: 10,
        range: AnalysisRange::All,
    }));
    hub.cancel(id);
    let canceled = wait(&mut hub);
    assert_eq!(canceled.id, id);
    assert!(matches!(canceled.result, Err(Error::Canceled)));
    let observed = analytics(&mut hub, &tip, b"", AnalysisRange::All);
    assert_eq!(observed.entries[0].changes, None);
    assert_eq!(observed.entries[0].created, None);
    assert_eq!(observed.entries[0].bytes, Some(8));
}
