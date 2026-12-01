#[path = "../../../tests/fixtures/mod.rs"]
mod fixtures;

use std::{
    fs, thread,
    time::{Duration, Instant},
};

use fixtures::{Fixture, git};
use repoverse_application::{
    CommitComparison, CommitRelation, Payload, RelatedDirection, Request, TaskHub, TaskId,
};
use repoverse_core::{ChangeKind, Error, ObjectId, Result};

fn wait(hub: &mut TaskHub, id: TaskId) -> Result<Payload> {
    let started = Instant::now();
    loop {
        if let Some(event) = hub.poll() {
            assert_eq!(event.id, id);
            return event.result;
        }
        assert!(started.elapsed() < Duration::from_secs(10), "task stalled");
        thread::sleep(Duration::from_millis(2));
    }
}

fn commit(fixture: &Fixture, title: &str) -> ObjectId {
    git(&fixture.repo, ["add", "--all"], None);
    git(&fixture.repo, ["commit", "-qm", title], None);
    String::from_utf8(git(&fixture.repo, ["rev-parse", "HEAD"], None))
        .unwrap()
        .trim()
        .parse()
        .unwrap()
}

fn open(hub: &mut TaskHub, fixture: &Fixture, limit: usize) {
    let id = hub.submit(Request::Open(fixture.repo.clone(), limit));
    assert!(matches!(wait(hub, id).unwrap(), Payload::Snapshot(_)));
}

fn compare(hub: &mut TaskHub, from: &ObjectId, to: &ObjectId) -> Box<CommitComparison> {
    let id = hub.submit(Request::Comparison(from.clone(), to.clone()));
    let Payload::Comparison(result) = wait(hub, id).unwrap() else {
        panic!("expected a comparison");
    };
    result
}

#[test]
fn comparison_preserves_a_real_rename_binary_and_direction() {
    let fixture = Fixture::new();
    fs::create_dir(fixture.repo.join("src")).unwrap();
    fs::write(fixture.repo.join("src/old.txt"), "only moved\n").unwrap();
    fs::write(fixture.repo.join("keep.txt"), "alpha\n").unwrap();
    let from = commit(&fixture, "source");
    fs::rename(
        fixture.repo.join("src/old.txt"),
        fixture.repo.join("new.txt"),
    )
    .unwrap();
    fs::write(fixture.repo.join("keep.txt"), "alpha\nbeta\n").unwrap();
    fs::write(fixture.repo.join("asset.bin"), b"\0binary").unwrap();
    let to = commit(&fixture, "target");

    let mut hub =
        TaskHub::with_index_directory(Some(fixture.root.path().join("test-index"))).unwrap();
    open(&mut hub, &fixture, 1);
    let result = compare(&mut hub, &from, &to);
    assert_eq!(result.relation, CommitRelation::FromParent);
    assert_eq!(result.from.id, from);
    assert_eq!(result.to.id, to);
    assert_eq!(result.stats.files, 3);
    assert_eq!(result.stats.added, 1);
    assert_eq!(result.stats.modified, 1);
    assert_eq!(result.stats.renamed, 1);
    assert_eq!(result.stats.binary, 1);
    assert_eq!(result.stats.added_lines, 1);
    assert_eq!(result.stats.deleted_lines, 0);
    let rename = result
        .changes
        .iter()
        .find(|entry| entry.kind == ChangeKind::Renamed)
        .unwrap();
    assert_eq!(rename.old.as_ref().unwrap().path.as_slice(), b"src/old.txt");
    assert_eq!(rename.new.as_ref().unwrap().path.as_slice(), b"new.txt");
    assert_eq!(rename.similarity, Some(100));
    let modified = result
        .changes
        .iter()
        .find(|entry| entry.kind == ChangeKind::Modified)
        .unwrap();
    assert_eq!(
        modified.old.as_ref().unwrap().path,
        modified.new.as_ref().unwrap().path
    );

    let reversed = compare(&mut hub, &to, &from);
    assert_eq!(reversed.relation, CommitRelation::ToParent);
    assert_eq!(reversed.stats.deleted, 1);
    assert_eq!(reversed.stats.added_lines, 0);
    assert_eq!(reversed.stats.deleted_lines, 1);
    let same = compare(&mut hub, &from, &from);
    assert_eq!(same.relation, CommitRelation::Same);
    assert!(same.changes.is_empty());
}

#[test]
fn comparison_distinguishes_indirect_ancestry_divergence_and_separate_roots() {
    let fixture = Fixture::new();
    fs::write(fixture.repo.join("a.txt"), "root\n").unwrap();
    let root = commit(&fixture, "root");
    fs::write(fixture.repo.join("a.txt"), "middle\n").unwrap();
    commit(&fixture, "middle");
    fs::write(fixture.repo.join("a.txt"), "main\n").unwrap();
    let main = commit(&fixture, "main");
    git(
        &fixture.repo,
        ["switch", "-qc", "topic", root.as_str()],
        None,
    );
    fs::write(fixture.repo.join("a.txt"), "topic\n").unwrap();
    let topic = commit(&fixture, "topic");
    let tree = String::from_utf8(git(&fixture.repo, ["rev-parse", "HEAD^{tree}"], None)).unwrap();
    let unrelated: ObjectId = String::from_utf8(git(
        &fixture.repo,
        ["commit-tree", tree.trim(), "-m", "separate"],
        None,
    ))
    .unwrap()
    .trim()
    .parse()
    .unwrap();
    let mut hub = TaskHub::with_index_directory(None).unwrap();
    open(&mut hub, &fixture, 2);
    assert_eq!(
        compare(&mut hub, &root, &main).relation,
        CommitRelation::FromAncestor
    );
    assert_eq!(
        compare(&mut hub, &main, &root).relation,
        CommitRelation::ToAncestor
    );
    assert_eq!(
        compare(&mut hub, &main, &topic).relation,
        CommitRelation::Diverged
    );
    assert_eq!(
        compare(&mut hub, &main, &unrelated).relation,
        CommitRelation::NoCommonAncestor
    );
    let id = hub.submit(Request::Comparison(main, topic));
    hub.cancel(id);
    assert!(matches!(wait(&mut hub, id), Err(Error::Canceled)));
}

#[test]
fn related_selection_keeps_nearest_fixed_rows_and_respects_limits() {
    let fixture = Fixture::new();
    fs::write(fixture.repo.join("a.txt"), "root\n").unwrap();
    let root = commit(&fixture, "root");
    fs::write(fixture.repo.join("a.txt"), "middle\n").unwrap();
    let middle = commit(&fixture, "middle");
    fs::write(fixture.repo.join("a.txt"), "latest\n").unwrap();
    let latest = commit(&fixture, "latest");
    let mut hub = TaskHub::with_index_directory(None).unwrap();
    open(&mut hub, &fixture, 3);

    let id = hub.submit(Request::Related(
        latest.clone(),
        RelatedDirection::Ancestors,
        2,
    ));
    let Payload::Related(ancestors) = wait(&mut hub, id).unwrap() else {
        panic!("expected ancestors");
    };
    assert_eq!(ancestors.ids, [latest.clone(), middle.clone()]);
    assert_eq!(ancestors.rows, [0, 1]);
    assert!(ancestors.limited);
    let id = hub.submit(Request::Related(
        root.clone(),
        RelatedDirection::Descendants,
        3,
    ));
    let Payload::Related(descendants) = wait(&mut hub, id).unwrap() else {
        panic!("expected descendants");
    };
    assert_eq!(descendants.ids, [root, middle, latest]);
    assert_eq!(descendants.rows, [2, 1, 0]);
    assert!(!descendants.limited);
}

#[test]
fn workspace_checks_distinguish_existing_off_window_commits_and_unavailable_objects() {
    let fixture = Fixture::new();
    fs::write(fixture.repo.join("a.txt"), "root\n").unwrap();
    let root = commit(&fixture, "root");
    fs::write(fixture.repo.join("a.txt"), "recent\n").unwrap();
    let head = commit(&fixture, "head");
    let tree: ObjectId = String::from_utf8(git(&fixture.repo, ["rev-parse", "HEAD^{tree}"], None))
        .unwrap()
        .trim()
        .parse()
        .unwrap();
    let missing: ObjectId = "1".repeat(40).parse().unwrap();
    let wrong_format: ObjectId = "2".repeat(64).parse().unwrap();
    let mut hub = TaskHub::with_index_directory(None).unwrap();
    open(&mut hub, &fixture, 1);
    assert!(hub.snapshot().unwrap().layout.position(&root).is_none());

    let id = hub.submit(Request::WorkspaceAvailability(vec![
        root.clone(),
        missing.clone(),
        tree.clone(),
        wrong_format.clone(),
        head.clone(),
    ]));
    let Payload::WorkspaceAvailability(availability) = wait(&mut hub, id).unwrap() else {
        panic!("expected checked objects");
    };
    assert_eq!(
        availability,
        [
            (root.clone(), true),
            (missing, false),
            (tree, false),
            (wrong_format, false),
            (head, true)
        ]
    );
    let id = hub.submit(Request::WorkspaceAvailability(vec![root]));
    hub.cancel(id);
    assert!(matches!(wait(&mut hub, id), Err(Error::Canceled)));
}
