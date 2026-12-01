#[path = "../../../tests/fixtures/mod.rs"]
mod fixtures;

use std::{ffi::OsStr, fs, path::Path};

use fixtures::{Fixture, git};
use repoverse_core::{
    Bytes, ChangeKind, DefaultTips, DiffOptions, EntryKind, Error, Head, HistoryQuery, ObjectId,
    RefKind, Repository, TreeOptions,
};
use repoverse_git::{GitRepository, PathComparison};

fn query(default_tips: DefaultTips) -> HistoryQuery {
    HistoryQuery {
        include: vec![],
        exclude: vec![],
        default_tips,
        limit: 100,
        skip: 0,
    }
}

fn id(out: Vec<u8>) -> ObjectId {
    String::from_utf8(out).unwrap().trim_end().parse().unwrap()
}

fn rev(dir: &Path, expr: &str) -> ObjectId {
    id(git(dir, ["rev-parse", "--verify", expr], None))
}

fn file_commit(dir: &Path, name: &str, bytes: &[u8], message: &str) -> ObjectId {
    fs::write(dir.join(name), bytes).unwrap();
    git(dir, ["add", "--", name], None);
    git(dir, ["commit", "-qm", message], None);
    rev(dir, "HEAD")
}

fn tree(dir: &Path, entries: &[(EntryKind, &ObjectId, &[u8])]) -> ObjectId {
    let mut input = Vec::new();
    for &(kind, object, name) in entries {
        let entry = match kind {
            EntryKind::Tree => "040000 tree",
            EntryKind::Blob => "100644 blob",
            EntryKind::SymbolicLink => "120000 blob",
            EntryKind::Submodule => "160000 commit",
        };
        input.extend_from_slice(format!("{entry} {object}\t").as_bytes());
        input.extend_from_slice(name);
        input.push(0);
    }
    id(git(dir, ["mktree", "-z", "--missing"], Some(&input)))
}

fn blob(dir: &Path, bytes: &[u8]) -> ObjectId {
    id(git(dir, ["hash-object", "-w", "--stdin"], Some(bytes)))
}

fn commit_tree(dir: &Path, tree: &ObjectId, parent: Option<&ObjectId>) -> ObjectId {
    let mut args = vec!["commit-tree", tree.as_str(), "-m", "code snapshot"];
    if let Some(parent) = parent {
        args.extend(["-p", parent.as_str()]);
    }
    id(git(dir, args, None))
}

#[test]
fn code_pages_preserve_path_identity_modes_and_unknown_blob_sizes() {
    let fixture = Fixture::new();
    let dir = &fixture.repo;
    let binary = blob(dir, b"\0\xff\r\n");
    let empty = blob(dir, b"");
    let target = blob(dir, b"../../outside");
    let absent: ObjectId = "0101010101010101010101010101010101010101".parse().unwrap();
    let children = tree(
        dir,
        &[
            (EntryKind::Blob, &binary, b"odd-\xff.RS"),
            (EntryKind::Blob, &binary, b"same.bin"),
            (EntryKind::Blob, &absent, b"unavailable"),
            (EntryKind::Submodule, &absent, b"foreign"),
            (EntryKind::SymbolicLink, &target, b"link"),
            (EntryKind::Blob, &empty, b".gitkeep"),
        ],
    );
    let root = tree(dir, &[(EntryKind::Tree, &children, b"src")]);
    let first = commit_tree(dir, &root, None);
    let repo = GitRepository::open(dir).unwrap();
    let snapshot = repo.code_snapshot(&first).unwrap();
    assert_eq!(snapshot.commit, first);
    assert_eq!(snapshot.git_dir, repo.info().unwrap().git_dir);
    assert_eq!(snapshot.root_tree, root);
    assert!(snapshot.parents.is_empty());
    assert!(repo.code_snapshot(&root).is_err());
    let top = repo.code_entries(&root, b"", false, 0, 5).unwrap();
    assert_eq!(top.total, 1);
    assert_eq!(top.entries[0].id, children);
    assert_eq!(top.entries[0].size, None);
    let all = repo.code_entries(&root, b"", true, 0, 32).unwrap();
    assert_eq!(all.total, 7);
    let by_path = |path: &[u8]| {
        all.entries
            .iter()
            .find(|e| e.path.as_slice() == path)
            .unwrap()
    };
    let odd = by_path(b"src/odd-\xff.RS");
    assert_eq!(odd.id, by_path(b"src/same.bin").id);
    assert_eq!(odd.extension(), b"RS");
    assert_eq!(odd.file_type(), "source");
    assert_eq!(odd.size, Some(4));
    assert_eq!(by_path(b"src/link").size, Some(13));
    assert_eq!(by_path(b"src/link").file_type(), "symlink");
    assert_eq!(by_path(b"src/unavailable").size, None);
    assert_eq!(by_path(b"src/foreign").size, None);
    assert_eq!(by_path(b"src/foreign").file_type(), "submodule");
    assert_eq!(by_path(b"src/.gitkeep").size, Some(0));
    assert_eq!(by_path(b"src/.gitkeep").extension(), b"");
    let page = repo.code_entries(&children, b"src", false, 2, 2).unwrap();
    assert_eq!(page.total, 6);
    assert_eq!(page.entries, all.entries[3..5]);
    assert!(
        repo.code_entries(&children, b"src", false, usize::MAX, 4)
            .unwrap()
            .entries
            .is_empty()
    );
    assert!(
        repo.code_entries(&children, b"../src", false, 0, 4)
            .is_err()
    );
    assert_eq!(
        repo.blob_sizes(&[binary.clone(), absent, binary, empty])
            .unwrap(),
        [Some(4), None, Some(4), Some(0)]
    );
    assert!(repo.blob_sizes(&[root.clone()]).is_err());
    let cancel = repoverse_git::Cancellation::default();
    cancel.cancel();
    assert!(matches!(
        repo.with_cancellation(cancel)
            .code_entries(&root, b"", true, 0, 5),
        Err(Error::Canceled)
    ));
}

#[test]
fn code_deltas_reconstruct_recursive_tree_including_empty_trees_and_type_changes() {
    use std::collections::BTreeMap;
    let fixture = Fixture::new();
    let dir = &fixture.repo;
    let source = blob(dir, b"same file at a new name\n");
    let deleted = blob(dir, b"deleted\n");
    let new = blob(dir, b"introduced\n");
    let empty = tree(dir, &[]);
    let moved = tree(dir, &[(EntryKind::Blob, &source, b"name-\xfe")]);
    let before = tree(
        dir,
        &[
            (EntryKind::Blob, &deleted, b"nowdir"),
            (EntryKind::Tree, &empty, b"empty-before"),
            (EntryKind::Tree, &moved, b"before"),
        ],
    );
    let nowdir = tree(dir, &[(EntryKind::Blob, &new, b"new")]);
    let after = tree(
        dir,
        &[
            (EntryKind::Tree, &nowdir, b"nowdir"),
            (EntryKind::Tree, &moved, b"after"),
            (EntryKind::Tree, &empty, b"empty-after"),
        ],
    );
    let first = commit_tree(dir, &before, None);
    let second = commit_tree(dir, &after, Some(&first));
    let repo = GitRepository::open(dir).unwrap();
    assert_eq!(
        repo.code_snapshot(&second).unwrap().parents,
        [first.clone()]
    );
    assert_eq!(
        repo.first_parent_path(&second, 2).unwrap(),
        [second.clone(), first.clone()]
    );
    assert_eq!(
        repo.first_parent_path(&second, 1).unwrap(),
        [second.clone()]
    );
    let as_map = |tree: &ObjectId| {
        repo.code_entries(tree, b"", true, 0, 32)
            .unwrap()
            .entries
            .into_iter()
            .map(|e| (e.path.as_slice().to_vec(), (e.kind, e.id)))
            .collect::<BTreeMap<_, _>>()
    };
    for (from, to, before, after) in [
        (&first, &second, &before, &after),
        (&second, &first, &after, &before),
    ] {
        let mut state = as_map(before);
        let changes = repo.code_changes(from, to).unwrap();
        assert!(changes.iter().any(|c| c.kind == ChangeKind::Renamed
            && c.similarity == Some(100)
            && c.new.as_ref().unwrap().kind == EntryKind::Blob));
        for change in &changes {
            if let Some(side) = &change.old {
                assert_eq!(
                    state.remove(side.path.as_slice()),
                    Some((side.kind, side.id.clone()))
                );
            }
        }
        for change in changes {
            if let Some(side) = change.new {
                assert!(
                    state
                        .insert(side.path.as_slice().to_vec(), (side.kind, side.id))
                        .is_none()
                );
            }
        }
        assert_eq!(state, as_map(after));
    }
}

#[test]
fn deep_directory_page_bounds_materialized_raw_paths() {
    let f = Fixture::new();
    let file = blob(&f.repo, b"x");
    let names: Vec<_> = (0..1050).map(|i| format!("f{i:04}")).collect();
    let entries: Vec<_> = names
        .iter()
        .map(|n| (EntryKind::Blob, &file, n.as_bytes()))
        .collect();
    let district = tree(&f.repo, &entries);
    let prefix = vec![b'd'; 65_000];
    let root = tree(&f.repo, &[(EntryKind::Tree, &district, &prefix)]);
    let repo = GitRepository::open(&f.repo).unwrap();
    let entry = repo
        .code_entries(&root, b"", false, 0, 1)
        .unwrap()
        .entries
        .pop()
        .unwrap();
    assert_eq!(entry.path.as_slice(), prefix);
    assert!(matches!(
        repo.code_entries(&entry.id, entry.path.as_slice(), false, 0, 1050),
        Err(Error::LimitExceeded {
            resource: "code page path bytes",
            ..
        })
    ));
    let small = repo
        .code_entries(&entry.id, entry.path.as_slice(), false, 1049, 5)
        .unwrap();
    assert_eq!(small.total, 1050);
    assert_eq!(small.entries[0].path.as_slice().len(), 65_006);
    assert_eq!(small.entries[0].size, Some(1));
}

#[test]
fn path_slice_accepts_arbitrary_git_bytes_and_literal_pathspec_metacharacters() {
    let fixture = Fixture::new();
    let dir = &fixture.repo;
    let file = blob(dir, b"contents\n");
    let root_tree = tree(
        dir,
        &[
            (EntryKind::Blob, &file, b"odd-\xff.txt"),
            (EntryKind::Blob, &file, b"meta[1].txt"),
            (EntryKind::Blob, &file, b"meta1.txt"),
        ],
    );
    let root = id(git(
        dir,
        ["commit-tree", root_tree.as_str(), "-m", "root"],
        None,
    ));
    let repository = GitRepository::open(dir).unwrap();
    let compare = || {
        vec![PathComparison {
            commit: root.clone(),
            parent: None,
            parent_loaded: false,
        }]
    };
    for path in [b"odd-\xff.txt".as_slice(), b"meta[1].txt"] {
        let result = repository.filter_path_changes(compare(), path).unwrap();
        assert!(result.commits.contains(&root));
        assert_eq!(result.paths, [(Bytes::from(path), 1)]);
    }
    let result = repository
        .filter_path_changes(compare(), b"meta[2].txt")
        .unwrap();
    assert!(result.commits.is_empty());
    assert!(result.paths.is_empty());
}

#[test]
fn empty_discovery_remotes_and_errors() {
    let f = Fixture::new();
    let nested = f.repo.join("one/two");
    fs::create_dir_all(&nested).unwrap();
    git(
        &f.repo,
        [
            "config",
            "--add",
            "remote.Origin.url",
            "https://example.test/repo.git",
        ],
        None,
    );
    git(
        &f.repo,
        [
            "config",
            "--add",
            "remote.Origin.url",
            "https://example.test/mirror.git",
        ],
        None,
    );
    git(
        &f.repo,
        ["config", "remote.Origin.pushurl", "ssh://example.test/push"],
        None,
    );
    let repo = GitRepository::open(nested).unwrap();
    let info = repo.info().unwrap();
    assert!(!info.is_bare && !info.is_shallow);
    assert_eq!(info.git_dir, info.common_dir);
    assert!(info.work_tree.is_some());
    assert!(
        matches!(info.head, Head::Unborn { reference } if reference.as_slice() == b"refs/heads/main")
    );
    assert_eq!(info.remotes.len(), 1);
    assert_eq!(info.remotes[0].name.as_slice(), b"Origin");
    assert_eq!(info.remotes[0].fetch_urls.len(), 2);
    assert_eq!(
        info.remotes[0].push_urls[0].as_slice(),
        b"ssh://example.test/push"
    );
    assert!(repo.refs().unwrap().is_empty());
    assert!(
        repo.commits(&query(DefaultTips::Head))
            .unwrap()
            .commits
            .is_empty()
    );
    assert!(
        repo.graph(&query(DefaultTips::All))
            .unwrap()
            .graph
            .nodes()
            .is_empty()
    );
    assert!(matches!(
        repo.tree("HEAD", TreeOptions::default()),
        Err(Error::InvalidRevision(_))
    ));
    assert!(matches!(
        GitRepository::open(f.root.path()),
        Err(Error::NotRepository { .. })
    ));
    assert!(matches!(
        GitRepository::open(f.root.path().join("missing")),
        Err(Error::NotRepository { .. })
    ));
}

#[test]
fn linear_pagination_branches_tags_and_revision_ranges() {
    let f = Fixture::new();
    let first = file_commit(&f.repo, "a.txt", b"a\n", "first");
    let second = file_commit(&f.repo, "a.txt", b"b\n", "second");
    git(&f.repo, ["branch", "side", first.as_str()], None);
    git(&f.repo, ["tag", "lightweight", second.as_str()], None);
    git(
        &f.repo,
        ["tag", "-am", "annotated", "marked", first.as_str()],
        None,
    );
    git(
        &f.repo,
        [
            "-c",
            "advice.nestedTag=false",
            "tag",
            "-am",
            "nested",
            "outer",
            "marked",
        ],
        None,
    );
    git(
        &f.repo,
        ["update-ref", "refs/remotes/origin/main", second.as_str()],
        None,
    );
    git(
        &f.repo,
        [
            "symbolic-ref",
            "refs/remotes/origin/HEAD",
            "refs/remotes/origin/main",
        ],
        None,
    );
    let repo = GitRepository::open(&f.repo).unwrap();
    let refs = repo.refs().unwrap();
    assert_eq!(
        refs.iter()
            .filter(|reference| reference.kind == RefKind::Tag)
            .count(),
        3
    );
    let outer = refs
        .iter()
        .find(|reference| reference.name.as_slice() == b"refs/tags/outer")
        .unwrap();
    assert_ne!(outer.id, first);
    assert_eq!(outer.commit_id.as_ref(), Some(&first));
    let symbolic = refs
        .iter()
        .find(|reference| reference.symbolic_target.is_some())
        .unwrap();
    assert_eq!(
        symbolic.symbolic_target.as_ref().unwrap().as_slice(),
        b"refs/remotes/origin/main"
    );
    let mut query = query(DefaultTips::Head);
    query.limit = 1;
    let page = repo.commits(&query).unwrap();
    let commit = &page.commits[0];
    assert!(page.page.has_more);
    assert_eq!(commit.id, second);
    assert_eq!(commit.parents, std::slice::from_ref(&first));
    assert_eq!(commit.message.as_slice(), b"second\n");
    assert_eq!(commit.author_date.offset, "+0530");
    assert_eq!(commit.committer_date.offset, "-0200");
    assert_eq!(commit.author.name.as_slice(), b"RepoVerse Fixture");
    assert_eq!(commit.committer.email.as_slice(), b"fixture@example.test");
    assert_eq!(commit.tree, rev(&f.repo, "HEAD^{tree}"));
    assert!(commit.encoding.is_none());
    query.skip = 1;
    let page = repo.commits(&query).unwrap();
    assert_eq!(page.commits[0].id, first);
    assert!(!page.page.has_more);
    query.skip = 0;
    query.exclude = vec!["side".into()];
    query.include = vec!["outer".into(), "HEAD".into()];
    let page = repo.commits(&query).unwrap();
    assert_eq!(page.commits[0].id, second);
    assert!(!page.page.has_more);
    query.include.push("--all".into());
    assert!(matches!(
        repo.commits(&query),
        Err(Error::InvalidRevision(_))
    ));
}

#[test]
fn merge_octopus_and_disconnected_history() {
    let f = Fixture::new();
    let root = file_commit(&f.repo, "root", b"r", "root");
    git(&f.repo, ["switch", "-qc", "side"], None);
    let side = file_commit(&f.repo, "side", b"s", "side");
    git(&f.repo, ["switch", "-q", "main"], None);
    let main = file_commit(&f.repo, "main", b"m", "main");
    git(
        &f.repo,
        ["merge", "-q", "--no-ff", "-m", "merge", "side"],
        None,
    );
    let merge = rev(&f.repo, "HEAD");
    git(&f.repo, ["switch", "-qc", "first"], None);
    let first = file_commit(&f.repo, "first", b"1", "first");
    git(&f.repo, ["switch", "-qc", "second", merge.as_str()], None);
    let second = file_commit(&f.repo, "second", b"2", "second");
    git(&f.repo, ["switch", "-q", "main"], None);
    let tip = file_commit(&f.repo, "tip", b"t", "tip");
    git(
        &f.repo,
        ["merge", "-q", "-m", "octopus", "first", "second"],
        None,
    );
    let octopus = rev(&f.repo, "HEAD");
    let independent = id(git(
        &f.repo,
        ["commit-tree", "HEAD^{tree}", "-m", "independent"],
        None,
    ));
    git(
        &f.repo,
        ["branch", "independent", independent.as_str()],
        None,
    );

    let repo = GitRepository::open(&f.repo).unwrap();
    let page = repo.graph(&query(DefaultTips::All)).unwrap();
    let graph = page.graph;
    assert_eq!(graph.nodes().len(), 9);
    assert!(graph.missing_parents().is_empty());
    assert_eq!(
        graph.parents(&merge).unwrap(),
        &[main.clone(), side.clone()]
    );
    assert_eq!(graph.parents(&octopus).unwrap(), &[tip, first, second]);
    assert!(graph.parents(&root).unwrap().is_empty());
    assert!(graph.parents(&independent).unwrap().is_empty());
    let children = graph.children(&root);
    assert!(children.contains(&main) && children.contains(&side) && children.len() == 2);
    let order = graph.topological_order();
    for node in graph.nodes() {
        let child = order.iter().position(|item| item == &node.id).unwrap();
        for parent in &node.parents {
            assert!(order.iter().position(|item| item == parent).unwrap() > child);
        }
    }
    assert_eq!(
        graph.reachable_from_ref(b"refs/heads/main").unwrap().len(),
        8
    );
    assert_eq!(
        graph
            .reachable_from_ref(b"refs/heads/independent")
            .unwrap()
            .len(),
        1
    );
}

#[test]
fn bare_linked_detached_and_shallow_worktrees() {
    let f = Fixture::new();
    let parent = file_commit(&f.repo, "a", b"a", "first");
    let tip = file_commit(&f.repo, "a", b"b", "second");
    git(&f.repo, ["checkout", "-q", "--detach"], None);
    let repo = GitRepository::open(&f.repo).unwrap();
    assert!(matches!(repo.head().unwrap(), Head::Detached { id } if id == tip));

    let linked = f.root.path().join("linked worktree");
    git(
        &f.repo,
        [
            OsStr::new("worktree"),
            OsStr::new("add"),
            OsStr::new("-q"),
            OsStr::new("--detach"),
            linked.as_os_str(),
            OsStr::new(parent.as_str()),
        ],
        None,
    );
    let linked = GitRepository::open(linked).unwrap().info().unwrap();
    assert_ne!(linked.git_dir, linked.common_dir);
    assert_eq!(linked.common_dir, repo.info().unwrap().common_dir);
    assert!(matches!(linked.head, Head::Detached { id } if id == parent));

    let bare = f.root.path().join("bare.git");
    git(
        f.root.path(),
        [
            OsStr::new("clone"),
            OsStr::new("--bare"),
            f.repo.as_os_str(),
            bare.as_os_str(),
        ],
        None,
    );
    let bare = GitRepository::open(bare).unwrap();
    let bare_info = bare.info().unwrap();
    assert!(bare_info.is_bare && bare_info.work_tree.is_none());
    assert_eq!(
        bare.read_file("HEAD", b"a", 10).unwrap().content.as_slice(),
        b"b"
    );

    let shallow = f.root.path().join("shallow");
    git(
        f.root.path(),
        [
            OsStr::new("clone"),
            OsStr::new("--depth=1"),
            OsStr::new("--no-local"),
            OsStr::new("--branch=main"),
            f.repo.as_os_str(),
            shallow.as_os_str(),
        ],
        None,
    );
    let shallow = GitRepository::open(shallow).unwrap();
    assert!(shallow.info().unwrap().is_shallow);
    let graph = shallow.graph(&query(DefaultTips::All)).unwrap().graph;
    assert_eq!(graph.nodes().len(), 1);
    assert_eq!(graph.missing_parents(), std::slice::from_ref(&parent));
    assert_eq!(graph.parents(&tip), Some(std::slice::from_ref(&parent)));
    assert_eq!(graph.children(&parent), &[tip]);
}

#[test]
fn graph_retains_an_unavailable_parent_and_raw_commit_encoding() {
    let f = Fixture::new();
    let snapshot = tree(&f.repo, &[]);
    let missing: ObjectId = "a".repeat(snapshot.as_str().len()).parse().unwrap();
    let mut raw = format!("tree {snapshot}\nparent {missing}\nauthor Ren <r@x> 12 -0000\ncommitter Lin <l@x> 24 +0800\nencoding ISO-8859-1\n\n").into_bytes();
    raw.extend_from_slice(b"caf\xe9\n");
    let commit = id(git(
        &f.repo,
        [
            "hash-object",
            "-w",
            "--literally",
            "-t",
            "commit",
            "--stdin",
        ],
        Some(&raw),
    ));
    git(
        &f.repo,
        ["update-ref", "refs/heads/main", commit.as_str()],
        None,
    );
    let repo = GitRepository::open(&f.repo).unwrap();
    assert!(!repo.info().unwrap().is_shallow);
    let page = repo.commits(&query(DefaultTips::Head)).unwrap();
    assert_eq!(page.commits.len(), 1);
    let entry = &page.commits[0];
    assert_eq!(entry.id, commit);
    assert_eq!(entry.author_date.offset, "-0000");
    assert_eq!(entry.committer_date.unix_seconds, 24);
    assert_eq!(entry.encoding.as_ref().unwrap().as_slice(), b"ISO-8859-1");
    assert_eq!(entry.message.as_slice(), b"caf\xe9\n");
    let graph = repo.graph(&query(DefaultTips::All)).unwrap().graph;
    assert_eq!(graph.missing_parents(), std::slice::from_ref(&missing));
    assert_eq!(graph.children(&missing), &[commit]);
}

#[test]
fn raw_paths_binary_blobs_symlinks_and_submodules() {
    let f = Fixture::new();
    let commit = file_commit(&f.repo, "file", b"original", "first");
    let binary = blob(&f.repo, b"\x00\xff\xfe");
    let target = blob(&f.repo, b"../../outside");
    let name = b"with spaces\tnew\ncolon:\xff.txt";
    let sub = tree(&f.repo, &[(EntryKind::Blob, &binary, name)]);
    let snapshot = tree(
        &f.repo,
        &[
            (EntryKind::Tree, &sub, b"folder"),
            (EntryKind::SymbolicLink, &target, b"link"),
            (EntryKind::Submodule, &commit, b"module"),
        ],
    );
    let repo = GitRepository::open(&f.repo).unwrap();
    let listing = repo
        .tree(snapshot.as_str(), TreeOptions::default())
        .unwrap();
    assert_eq!(listing.entries.len(), 3);
    assert_eq!(
        listing
            .entries
            .iter()
            .map(|entry| entry.kind)
            .collect::<Vec<_>>(),
        [
            EntryKind::Tree,
            EntryKind::SymbolicLink,
            EntryKind::Submodule
        ]
    );
    let listing = repo
        .tree(snapshot.as_str(), TreeOptions { recursive: true })
        .unwrap();
    let path = [b"folder/".as_slice(), name].concat();
    assert_eq!(listing.entries.len(), 4);
    assert!(
        listing
            .entries
            .iter()
            .any(|entry| entry.path.as_slice() == path)
    );
    let tree_commit = id(git(
        &f.repo,
        ["commit-tree", snapshot.as_str(), "-m", "snapshot"],
        None,
    ));
    let subtree = repo
        .tree(&format!("{tree_commit}:folder"), TreeOptions::default())
        .unwrap();
    assert_eq!(subtree.id, sub);
    assert_eq!(subtree.entries[0].path.as_slice(), name);
    let file = repo.read_file(snapshot.as_str(), &path, 3).unwrap();
    assert_eq!(file.content.as_slice(), b"\x00\xff\xfe");
    assert_eq!(file.id, binary);
    assert!(matches!(
        repo.read_file(snapshot.as_str(), &path, 2),
        Err(Error::LimitExceeded { limit: 2, .. })
    ));
    let link = repo.read_file(snapshot.as_str(), b"link", 40).unwrap();
    assert_eq!(link.kind, EntryKind::SymbolicLink);
    assert_eq!(link.content.as_slice(), b"../../outside");
    assert!(matches!(
        repo.read_file(snapshot.as_str(), b"module", 100),
        Err(Error::NotFile(_))
    ));
    assert!(matches!(
        repo.read_file(snapshot.as_str(), b"link/outside", 100),
        Err(Error::PathNotFound(_))
    ));
    assert!(matches!(
        repo.read_file(snapshot.as_str(), b"../file", 100),
        Err(Error::InvalidInput(_))
    ));
}

#[test]
fn diff_with_rename_binary_type_change_and_statistics() {
    let f = Fixture::new();
    let same = blob(&f.repo, b"a b c\n");
    let old = blob(&f.repo, b"one\ntwo\n");
    let new = blob(&f.repo, b"one\nthree\nfour\n");
    let added = blob(&f.repo, b"wholly unrelated new contents\n");
    let binary_old = blob(&f.repo, b"x\x00\xff");
    let binary_new = blob(&f.repo, b"y\x00\xff");
    let link = blob(&f.repo, b"target");
    let old_name = b"old\tname\xff";
    let new_name = b"new\nname\xff";
    let before = tree(
        &f.repo,
        &[
            (EntryKind::Blob, &same, old_name),
            (EntryKind::Blob, &old, b"change.txt"),
            (EntryKind::Blob, &binary_old, b"binary"),
            (EntryKind::Blob, &old, b"deleted"),
            (EntryKind::Blob, &old, b"kind"),
        ],
    );
    let after = tree(
        &f.repo,
        &[
            (EntryKind::Blob, &same, new_name),
            (EntryKind::Blob, &new, b"change.txt"),
            (EntryKind::Blob, &binary_new, b"binary"),
            (EntryKind::Blob, &added, b"added"),
            (EntryKind::SymbolicLink, &link, b"kind"),
        ],
    );
    let repo = GitRepository::open(&f.repo).unwrap();
    let diff = repo
        .diff(before.as_str(), after.as_str(), DiffOptions::default())
        .unwrap();
    assert_eq!(diff.changes.len(), 6);
    let rename = diff
        .changes
        .iter()
        .find(|change| change.kind == ChangeKind::Renamed)
        .unwrap();
    assert_eq!(rename.old.as_ref().unwrap().path.as_slice(), old_name);
    assert_eq!(rename.new.as_ref().unwrap().path.as_slice(), new_name);
    assert_eq!(rename.similarity, Some(100));
    assert!(
        diff.changes
            .iter()
            .any(|change| change.kind == ChangeKind::Added && change.old.is_none())
    );
    assert!(
        diff.changes
            .iter()
            .any(|change| change.kind == ChangeKind::Deleted && change.new.is_none())
    );
    assert!(
        diff.changes
            .iter()
            .any(|change| change.kind == ChangeKind::TypeChanged
                && change.new.as_ref().unwrap().kind == EntryKind::SymbolicLink)
    );
    let text = diff
        .changes
        .iter()
        .find(|change| {
            change
                .new
                .as_ref()
                .is_some_and(|side| side.path.as_slice() == b"change.txt")
        })
        .unwrap();
    assert_eq!(
        (text.additions, text.deletions, text.binary),
        (Some(2), Some(1), false)
    );
    let binary = diff.changes.iter().find(|change| change.binary).unwrap();
    assert_eq!((binary.additions, binary.deletions), (None, None));
    let patch = String::from_utf8(diff.patch.unwrap().as_slice().to_vec()).unwrap();
    assert!(patch.contains("Binary files") && patch.contains("+three"));
    assert!(
        repo.diff(
            before.as_str(),
            after.as_str(),
            DiffOptions { patch: false }
        )
        .unwrap()
        .patch
        .is_none()
    );
    assert!(matches!(
        repo.diff(before.as_str(), "invalid", DiffOptions::default()),
        Err(Error::InvalidRevision(_))
    ));
}

#[test]
fn missing_promisor_blob_is_reported_without_lazy_fetch() {
    let f = Fixture::new();
    file_commit(
        &f.repo,
        "promised.txt",
        b"missing content",
        "partial commit",
    );
    let object = rev(&f.repo, "HEAD:promised.txt");
    let (directory, name) = object.as_str().split_at(2);
    fs::remove_file(f.repo.join(".git/objects").join(directory).join(name)).unwrap();
    for (key, value) in [
        ("core.repositoryformatversion", "1"),
        ("extensions.partialClone", "origin"),
        ("remote.origin.promisor", "true"),
        ("remote.origin.url", "file:///repoverse-fixture-unavailable"),
    ] {
        git(&f.repo, ["config", key, value], None);
    }
    let repo = GitRepository::open(&f.repo).unwrap();
    let entry = repo.tree("HEAD", TreeOptions::default()).unwrap();
    assert_eq!(entry.entries[0].id, object);
    assert!(matches!(
        repo.read_file("HEAD", b"promised.txt", 128),
        Err(Error::InvalidData(message)) if message == format!("object {object} is unavailable"),
    ));
}

#[test]
fn sha256_repository_uses_full_ids_in_history_and_tree_paths() {
    let f = Fixture::new();
    let sha = f.root.path().join("sha256");
    git(
        f.root.path(),
        ["init", "--object-format=sha256", "-b", "main", "sha256"],
        None,
    );
    let root = file_commit(&sha, "file", b"content", "one");
    let tip = file_commit(&sha, "file", b"second", "two");
    let repo = GitRepository::open(&sha).unwrap();
    assert_eq!(repo.info().unwrap().object_format, "sha256");
    assert_eq!(tip.as_str().len(), 64);
    assert_eq!(
        repo.graph(&query(DefaultTips::All))
            .unwrap()
            .graph
            .parents(&tip)
            .unwrap(),
        &[root]
    );
    assert_eq!(
        repo.read_file("HEAD", b"file", 64)
            .unwrap()
            .id
            .as_str()
            .len(),
        64
    );
}
