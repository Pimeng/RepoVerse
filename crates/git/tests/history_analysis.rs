#[path = "../../../tests/fixtures/mod.rs"]
mod fixtures;

use std::{fs, path::Path};

use fixtures::{Fixture, git};
use repoverse_core::{ChangeKind, Error, ObjectId};
use repoverse_git::{Cancellation, GitRepository, HistoryComparison, decode_history_changes};

fn id(output: Vec<u8>) -> ObjectId {
    String::from_utf8(output)
        .unwrap()
        .trim_end()
        .parse()
        .unwrap()
}

fn blob(dir: &Path, bytes: &[u8]) -> ObjectId {
    id(git(dir, ["hash-object", "-w", "--stdin"], Some(bytes)))
}

fn tree(dir: &Path, entries: &[(&ObjectId, &[u8])]) -> ObjectId {
    let mut input = Vec::new();
    for (object, name) in entries {
        input.extend_from_slice(format!("100644 blob {object}\t").as_bytes());
        input.extend_from_slice(name);
        input.push(0);
    }
    id(git(dir, ["mktree", "-z"], Some(&input)))
}

fn commit(dir: &Path, tree: &ObjectId, subject: &str, parents: &[&ObjectId]) -> ObjectId {
    let mut args = vec!["commit-tree", tree.as_str(), "-m", subject];
    for parent in parents {
        args.extend(["-p", parent.as_str()]);
    }
    id(git(dir, args, None))
}

fn edge(commit: &ObjectId, parent: Option<&ObjectId>) -> HistoryComparison {
    HistoryComparison {
        commit: commit.clone(),
        parent: parent.cloned(),
    }
}

#[test]
fn batched_edges_preserve_merge_base_raw_renames_and_committed_binary_attributes() {
    let fixture = Fixture::new();
    let dir = &fixture.repo;
    let old_path = b"old-\xff \t:name";
    let new_path = b"new-\xfe\n:name";
    let same = b"same-blob.txt";
    let data = blob(dir, b"first\nsecond\n");
    let text = blob(dir, b"text\n");
    let updated = blob(dir, b"new text\n");
    let branch_file = blob(dir, b"independent branch entry\n");
    let attrs = blob(dir, b"forced.bin -diff\n");
    let root_tree = tree(
        dir,
        &[
            (&data, old_path),
            (&data, same),
            (&text, b"forced.bin"),
            (&attrs, b".gitattributes"),
        ],
    );
    let renamed_tree = tree(
        dir,
        &[
            (&data, new_path),
            (&data, same),
            (&text, b"forced.bin"),
            (&attrs, b".gitattributes"),
        ],
    );
    let side_tree = tree(
        dir,
        &[
            (&data, old_path),
            (&data, same),
            (&updated, b"forced.bin"),
            (&branch_file, b"side.txt"),
            (&attrs, b".gitattributes"),
        ],
    );
    let merged_tree = tree(
        dir,
        &[
            (&data, new_path),
            (&data, same),
            (&updated, b"forced.bin"),
            (&branch_file, b"side.txt"),
            (&attrs, b".gitattributes"),
        ],
    );
    let root = commit(dir, &root_tree, "root", &[]);
    let rename = commit(dir, &renamed_tree, "rename", &[&root]);
    let side = commit(dir, &side_tree, "side", &[&root]);
    let merge = commit(dir, &merged_tree, "merge", &[&rename, &side]);
    let empty = commit(dir, &merged_tree, "empty", &[&merge]);
    git(dir, ["update-ref", "refs/heads/main", empty.as_str()], None);

    // No worktree, local attributes, local user driver or ordering setting participates.
    fs::create_dir_all(dir.join(".git/info")).unwrap();
    fs::write(dir.join(".git/info/attributes"), b"forced.bin diff\n").unwrap();
    fs::write(dir.join(".gitattributes"), b"forced.bin diff\n").unwrap();
    git(dir, ["config", "diff.external", "should-not-run"], None);
    git(dir, ["config", "diff.renames", "false"], None);

    let repo = GitRepository::open(dir).unwrap();
    let path = repo.analysis_first_parent_path(&empty, 10).unwrap();
    assert_eq!(path, [&empty, &merge, &rename, &root].map(Clone::clone));
    let commits = repo.analysis_commits(path).unwrap();
    assert_eq!(commits[1].parents, [&rename, &side].map(Clone::clone));
    assert_eq!(commits[1].subject.as_slice(), b"merge");
    assert_eq!(commits[1].author.email.as_slice(), b"fixture@example.test");
    assert_eq!(commits[1].committer.name.as_slice(), b"RepoVerse Fixture");
    assert_ne!(
        commits[1].author_unix_seconds,
        commits[1].committer_unix_seconds
    );
    let edges = vec![
        edge(&empty, Some(&merge)),
        edge(&merge, Some(&rename)),
        edge(&rename, Some(&root)),
        edge(&root, None),
    ];
    let batch = repo.history_changes(&empty, edges.clone(), true).unwrap();
    assert!(!batch.rename_detection_limited);
    assert!(batch.comparisons[0].is_empty());
    let merged = &batch.comparisons[1];
    assert_eq!(merged.len(), 2);
    let forced = merged
        .iter()
        .find(|e| e.new.as_ref().unwrap().path.as_slice() == b"forced.bin")
        .unwrap();
    assert!(forced.binary);
    assert_eq!((forced.additions, forced.deletions), (None, None));
    let side_add = merged
        .iter()
        .find(|e| e.new.as_ref().unwrap().path.as_slice() == b"side.txt")
        .unwrap();
    assert_eq!(side_add.kind, ChangeKind::Added);
    assert_eq!((side_add.additions, side_add.deletions), (Some(1), Some(0)));
    let renamed = &batch.comparisons[2];
    assert_eq!(renamed.len(), 1);
    assert_eq!(renamed[0].kind, ChangeKind::Renamed);
    assert_eq!(renamed[0].similarity, Some(100));
    assert_eq!(renamed[0].old.as_ref().unwrap().path.as_slice(), old_path);
    assert_eq!(renamed[0].new.as_ref().unwrap().path.as_slice(), new_path);
    assert_eq!(batch.comparisons[3].len(), 4);

    let cached = decode_history_changes(&edges, &batch.raw).unwrap();
    assert_eq!(cached[2][0].kind, ChangeKind::Renamed);
    let wrong_order = edges.iter().rev().cloned().collect::<Vec<_>>();
    assert!(decode_history_changes(&wrong_order, &batch.raw).is_err());
    assert!(decode_history_changes(&edges, &batch.raw[..batch.raw.len() - 1]).is_err());
    let no_renames = repo
        .history_changes(&empty, vec![edge(&rename, Some(&root))], false)
        .unwrap();
    let kinds: Vec<_> = no_renames.comparisons[0]
        .iter()
        .map(|change| change.kind)
        .collect();
    assert_eq!(kinds, [ChangeKind::Added, ChangeKind::Deleted]);
}

#[test]
fn shallow_and_unavailable_parents_do_not_become_creations() {
    let fixture = Fixture::new();
    let dir = &fixture.repo;
    let data = blob(dir, b"data\n");
    let root_tree = tree(dir, &[(&data, b"file")]);
    let parent = commit(dir, &root_tree, "root", &[]);
    let child = commit(dir, &root_tree, "child", &[&parent]);
    git(dir, ["update-ref", "refs/heads/main", child.as_str()], None);
    let repo = GitRepository::open(dir).unwrap();
    let shallow = dir.join(".git/shallow");
    fs::write(&shallow, format!("{child}\n")).unwrap();
    assert_eq!(
        repo.analysis_first_parent_path(&child, 10).unwrap(),
        [child.clone()]
    );
    let mut metadata = repo.analysis_commits(vec![child.clone()]).unwrap();
    assert_eq!(metadata.remove(0).parents, [parent.clone()]);
    assert!(matches!(
        repo.history_changes(&child, vec![edge(&child, None)], true),
        Err(Error::InvalidInput(_))
    ));
    fs::remove_file(shallow).unwrap();

    let (prefix, suffix) = parent.as_str().split_at(2);
    let missing = dir.join(".git/objects").join(prefix).join(suffix);
    // A writable copy of the per-test commit is retained under a name Git cannot resolve.
    fs::rename(&missing, missing.with_extension("missing")).unwrap();
    assert_eq!(
        repo.analysis_first_parent_path(&child, 10).unwrap(),
        [child.clone()]
    );
    assert!(
        repo.history_changes(&child, vec![edge(&child, Some(&parent))], true)
            .is_err()
    );

    let cancel = Cancellation::default();
    cancel.cancel();
    let canceled = repo.with_cancellation(cancel);
    assert!(matches!(
        canceled.history_changes(&child, vec![edge(&child, Some(&parent))], true),
        Err(Error::Canceled)
    ));
}

#[test]
fn large_batch_keeps_empty_comparisons_in_order() {
    let fixture = Fixture::new();
    let dir = &fixture.repo;
    // The object builder prepares history through one Git process. Empty comparisons
    // exercise explicit output framing independently of changed file records.
    let mut input = String::new();
    for index in 1..=1024 {
        input.push_str(&format!("commit refs/heads/main\nmark :{index}\ncommitter Test <test@example.test> 1704200000 +0000\ndata 5\nempty\n\n"));
    }
    git(dir, ["fast-import", "--quiet"], Some(input.as_bytes()));
    let tip = id(git(dir, ["rev-parse", "HEAD"], None));
    let repo = GitRepository::open(dir).unwrap();
    let path = repo.analysis_first_parent_path(&tip, 1025).unwrap();
    assert_eq!(path.len(), 1024);
    let edges = path
        .iter()
        .enumerate()
        .map(|(i, child)| edge(child, path.get(i + 1)))
        .collect::<Vec<_>>();
    let batch = repo.history_changes(&tip, edges, true).unwrap();
    assert_eq!(batch.comparisons.len(), 1024);
    assert!(batch.comparisons.iter().all(Vec::is_empty));
    assert_eq!(batch.raw.len(), 1024 * 41);
}

#[test]
fn cached_batch_rejects_non_repository_paths() {
    let child: ObjectId = "1".repeat(40).parse().unwrap();
    let blob = "2".repeat(40);
    let absent = "0".repeat(40);
    let raw = format!("{child}\0:000000 100644 {absent} {blob} A\0../escape\01\t0\t../escape\0");
    assert!(matches!(
        decode_history_changes(&[edge(&child, None)], raw.as_bytes()),
        Err(Error::InvalidData(_))
    ));
}

#[test]
fn isolated_analysis_view_reads_sha256_bare_objects() {
    let fixture = Fixture::new();
    git(
        fixture.root.path(),
        ["init", "--bare", "--object-format=sha256", "sha256.git"],
        None,
    );
    let dir = fixture.root.path().join("sha256.git");
    let data = blob(&dir, b"sha256\n");
    let root_tree = tree(&dir, &[(&data, b"document.txt")]);
    let root = commit(&dir, &root_tree, "sha256 root", &[]);
    let repo = GitRepository::open(&dir).unwrap();
    let batch = repo
        .history_changes(&root, vec![edge(&root, None)], true)
        .unwrap();
    assert_eq!(root.as_str().len(), 64);
    assert_eq!(batch.comparisons[0][0].new.as_ref().unwrap().id, data);
    assert_eq!(batch.comparisons[0][0].additions, Some(1));
}

#[test]
fn rename_candidate_limit_is_explicit() {
    let fixture = Fixture::new();
    let dir = &fixture.repo;
    let before = blob(dir, b"before\n");
    let after = blob(dir, b"after\n");
    let before_names: Vec<_> = (0..1001)
        .map(|index| format!("before-{index:04}"))
        .collect();
    let after_names: Vec<_> = (0..1001).map(|index| format!("after-{index:04}")).collect();
    let before_entries: Vec<_> = before_names
        .iter()
        .map(|name| (&before, name.as_bytes()))
        .collect();
    let after_entries: Vec<_> = after_names
        .iter()
        .map(|name| (&after, name.as_bytes()))
        .collect();
    let before_tree = tree(dir, &before_entries);
    let after_tree = tree(dir, &after_entries);
    let root = commit(dir, &before_tree, "before", &[]);
    let child = commit(dir, &after_tree, "after", &[&root]);
    let repo = GitRepository::open(dir).unwrap();
    let batch = repo
        .history_changes(&child, vec![edge(&child, Some(&root))], true)
        .unwrap();
    assert!(batch.rename_detection_limited);
    assert_eq!(batch.comparisons[0].len(), 2002);
}
