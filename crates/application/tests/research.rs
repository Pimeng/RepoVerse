use std::{fs, path::Path, process::Command};

use repoverse_application::research::{MAX_BYTES, ResearchExchange};
use repoverse_git::GitRepository;
use serde_json::{Value, json};

const A: &str = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
const B: &str = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

fn document() -> Value {
    json!({
        "format": "repoverse-research",
        "schema_version": 1,
        "object_format": "sha1",
        "anchor": A,
        "bookmarks": [{
            "id": "view-1", "title": "Historical file", "category": "Refactor",
            "state": {
                "commit": A, "view": 6, "workbench": "Study",
                "observation": {
                    "layout": 2, "spacing": 1.25, "real": true,
                    "camera": {"pivot": [1.0, 2.0, 3.0], "distance": 8.0,
                        "heading": 0.5, "pitch": 0.1, "flight": false},
                    "timeline": {"basis": 1, "cursor": 19, "clock": i64::MAX, "window": [0.0, 0.5],
                        "loop_start": 0, "loop_end": 19, "looping": true, "direction": 1,
                        "rate": 2.0, "future": 1}
                },
                "code": {"commit": A, "offset": 200, "directory": "ZGly", "selected": "ZGlyL/9u"},
                "lifecycle": {"commit": A, "event": B, "path": "ZGlyL/9u", "cursor": 4,
                    "filter": "renamed", "days": -1, "start": -50, "end": 100, "source": true}
            }
        }],
        "notes": [{
            "id": "note-1", "title": "Finding", "body": "Read [this](https://example.invalid).\n\n**Locally**.",
            "created": 1, "modified": 2, "tags": ["history"], "links": [
                {"kind": "file", "commit": A, "path": "ZGlyL/9u"},
                {"kind": "commit", "commit": B},
                {"kind": "bookmark", "id": "view-1"},
                {"kind": "workbench", "name": "Study"},
                {"kind": "analysis", "id": "filters-1"}
            ]
        }],
        "analyses": [{
            "id": "filters-1", "title": "History before snapshot", "state": {
                "commit": B, "directory": "ZGly", "days": -1, "start": -1, "end": 100,
                "metric": "changes", "mapping": "log"
            }
        }],
        "workbenches": [{
            "name": "Study", "members": {A: 3, B: 8}, "selection": [A],
            "offsets": {"river": {A: [-12.0, 0.0, 13.5]}},
            "groups": {"Changes": {"color": [1.0, 0.5, 0.0, 1.0], "ids": [A], "hidden": false}},
            "markers": {A: {"title": "Refactor", "notes": "Follow-up"}},
            "changes": [{"commit": B, "base": A, "path": "ZGlyL/9u", "kind": "file"}],
            "visibility": {"mode": "dim", "ids": [B]}
        }]
    })
}

fn decode(value: &Value) -> repoverse_core::Result<ResearchExchange> {
    ResearchExchange::decode(&serde_json::to_vec(value).unwrap())
}

#[test]
fn round_trip_research_bookmarks_workbench_and_raw_paths() {
    let exchange = decode(&document()).unwrap();
    assert_eq!(
        exchange.commits().map(|id| id.as_str()).collect::<Vec<_>>(),
        [A, B]
    );
    let canonical = exchange.encode().unwrap();
    assert_eq!(
        ResearchExchange::decode(&canonical)
            .unwrap()
            .encode()
            .unwrap(),
        canonical
    );
    let result = exchange.value().unwrap();
    assert_eq!(
        result["bookmarks"][0]["state"]["code"]["selected"],
        "ZGlyL/9u"
    );
    assert_eq!(
        result["bookmarks"][0]["state"]["observation"]["timeline"]["clock"],
        i64::MAX
    );
    assert_eq!(result["workbenches"][0]["members"][B], 8);
    assert_eq!(
        result["bookmarks"][0]["state"]["lifecycle"]["filter"],
        "renamed"
    );
    assert_eq!(result["bookmarks"][0]["state"]["lifecycle"]["start"], -50);
    assert_eq!(result["bookmarks"][0]["state"]["lifecycle"]["source"], true);
    assert_eq!(
        result["workbenches"][0]["offsets"]["river"][A],
        json!([-12.0, 0.0, 13.5])
    );
    assert_eq!(result["notes"][0]["links"].as_array().unwrap().len(), 5);
}

#[test]
fn restores_version_one_record_with_fields_added_by_later_producers() {
    let exchange = decode(&json!({
        "format": "repoverse-research", "schema_version": 1, "object_format": "sha1",
        "bookmarks": [{"id": "old-bookmark", "title": "Original", "state": {"commit": A, "view": 0}}]
    }))
    .unwrap();
    let result = exchange.value().unwrap();
    assert_eq!(result["bookmarks"][0]["state"]["workbench"], "");
    assert_eq!(result["notes"], json!([]));
    assert_eq!(result["workbenches"], json!([]));
}

#[test]
fn rejects_bad_version_data_size_ranges_and_untrusted_exchange_fields() {
    let mut source = document();
    for (pointer, bad) in [
        ("/schema_version", json!(99)),
        ("/bookmarks/0/state/code/commit", json!("HEAD")),
        ("/bookmarks/0/state/code/selected", json!("Li4vZmlsZQ==")),
        ("/bookmarks/0/state/code/selected", json!("L2Fic29sdXRl")),
        ("/bookmarks/0/state/code/selected", json!("YXNzZXRzLwA=")),
        (
            "/bookmarks/0/state/observation/camera/pivot",
            json!([1e18, 0.0, 0.0]),
        ),
        (
            "/bookmarks/0/state/observation/timeline/window",
            json!([0.75, 0.25]),
        ),
        ("/analyses/0/id", json!("view-1")),
        ("/analyses/0/state/start", json!(101)),
        ("/bookmarks/0/state/lifecycle/filter", json!("unsupported")),
        ("/bookmarks/0/state/lifecycle/start", json!(101)),
        ("/workbenches/0/members", json!({A: 5, B: 5})),
    ] {
        let previous = std::mem::replace(source.pointer_mut(pointer).unwrap(), bad);
        assert!(decode(&source).is_err(), "accepted {pointer}");
        *source.pointer_mut(pointer).unwrap() = previous;
    }
    source["bookmarks"][0]["state"]["repo_path"] = json!("C:\\someone\\repository");
    assert!(decode(&source).is_err());
    assert!(ResearchExchange::decode(b"{broken").is_err());
    assert!(ResearchExchange::decode(&vec![b' '; MAX_BYTES + 1]).is_err());
}

#[test]
fn exchange_writes_a_new_artifact_outside_the_worktree_and_reports_missing_commits() {
    let temp = tempfile::tempdir().unwrap();
    let repo = temp.path().join("repo");
    fs::create_dir(&repo).unwrap();
    git(&repo, &["init", "--quiet", "--object-format=sha1"]);
    git(
        &repo,
        &[
            "-c",
            "user.name=Research Test",
            "-c",
            "user.email=test@example.invalid",
            "commit",
            "--quiet",
            "--allow-empty",
            "-m",
            "initial",
        ],
    );
    let id = git(&repo, &["rev-parse", "HEAD"]);
    let exchange = decode(&json!({
        "format": "repoverse-research", "schema_version": 1, "object_format": "sha1",
        "anchor": id, "bookmarks": [{"id": "missing", "title": "Missing", "state": {"commit": B, "view": 0}}]
    }))
    .unwrap();
    assert!(
        exchange
            .write(&repo.join("study.repoview"), &[&repo])
            .is_err()
    );
    let portable = temp.path().join("study.repoview");
    exchange.write(&portable, &[&repo]).unwrap();
    assert!(exchange.write(&portable, &[&repo]).is_err());
    let restored = ResearchExchange::read(&portable).unwrap();
    let git_repo = GitRepository::open(&repo).unwrap();
    let ids: Vec<_> = restored.commits().cloned().collect();
    let available = git_repo.check_commit_objects(&ids).unwrap();
    assert!(
        ids.iter()
            .zip(available)
            .all(|(oid, present)| present == (oid.as_str() == id))
    );
    assert!(restored.commits().any(|oid| oid.as_str() == B));
}

fn git(dir: &Path, args: &[&str]) -> String {
    let result = Command::new("git")
        .current_dir(dir)
        .args(args)
        .output()
        .unwrap();
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    String::from_utf8(result.stdout)
        .unwrap()
        .trim_end()
        .to_owned()
}
