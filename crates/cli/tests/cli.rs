#[path = "../../../tests/fixtures/mod.rs"]
mod fixtures;

use std::{
    ffi::OsStr,
    fs,
    path::Path,
    process::{Command, Output},
};

use base64::{Engine, engine::general_purpose::STANDARD};
use fixtures::{Fixture, git};
use serde_json::Value;

fn cli(repo: &Path, command: &str, args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_repoverse"))
        .arg(command)
        .arg(repo)
        .args(args)
        .output()
        .unwrap()
}

fn json(output: Output) -> Value {
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    assert!(output.stderr.is_empty());
    let result: Value = serde_json::from_slice(&output.stdout).unwrap();
    assert_eq!(result["schema_version"], 1);
    result["data"].clone()
}

#[test]
fn command_output_contract_and_exit_codes() {
    let f = Fixture::new();
    assert_eq!(
        json(cli(&f.repo, "info", &["--format", "json"]))["head"]["state"],
        "unborn"
    );
    fs::write(f.repo.join("README.md"), b"first\n").unwrap();
    git(&f.repo, ["add", "README.md"], None);
    git(&f.repo, ["commit", "-qm", "first"], None);
    fs::write(f.repo.join("README.md"), b"second\n").unwrap();
    git(&f.repo, ["commit", "-qam", "second"], None);
    git(&f.repo, ["tag", "v1", "HEAD~"], None);
    assert_eq!(
        json(cli(&f.repo, "refs", &["--format=json"]))
            .as_array()
            .unwrap()
            .len(),
        2
    );
    assert_eq!(
        json(cli(&f.repo, "branches", &["--format=json"]))[0]["kind"],
        "local_branch"
    );
    assert_eq!(
        json(cli(&f.repo, "tags", &["--format=json"]))[0]["kind"],
        "tag"
    );
    let commits = json(cli(&f.repo, "commits", &["--limit", "1", "--format=json"]));
    assert_eq!(commits["page"]["has_more"], true);
    assert_eq!(commits["commits"][0]["message"]["data"], "second\n");
    let graph = json(cli(&f.repo, "graph", &["--format=json"]));
    assert_eq!(graph["graph"]["nodes"].as_array().unwrap().len(), 2);
    let tree = json(cli(&f.repo, "tree", &["HEAD", "--format=json"]));
    assert_eq!(tree["entries"][0]["path"]["data"], "README.md");
    let show = cli(&f.repo, "show", &["HEAD:README.md"]);
    assert!(show.status.success());
    assert_eq!(show.stdout, b"second\n");
    let diff = json(cli(
        &f.repo,
        "diff",
        &["HEAD~", "HEAD", "--no-patch", "--format=json"],
    ));
    assert_eq!(diff["changes"][0]["additions"], 1);
    assert!(diff["patch"].is_null());
    let invalid = cli(&f.repo, "tree", &["unknown", "--format=json"]);
    assert_eq!(invalid.status.code(), Some(1));
    assert!(invalid.stdout.is_empty());
    assert!(String::from_utf8_lossy(&invalid.stderr).contains("invalid or unavailable revision"));
    let missing = cli(&f.root.path().join("missing"), "info", &[]);
    assert_eq!(missing.status.code(), Some(1));
    assert!(missing.stdout.is_empty() && !missing.stderr.is_empty());
    let logs = cli(&f.repo, "info", &["--format=json", "-v"]);
    assert!(logs.status.success() && !logs.stderr.is_empty());
    assert!(serde_json::from_slice::<Value>(&logs.stdout).is_ok());
    for option in ["--help", "--version"] {
        let output = Command::new(env!("CARGO_BIN_EXE_repoverse"))
            .arg(option)
            .output()
            .unwrap();
        assert!(output.status.success() && output.stderr.is_empty());
        assert!(String::from_utf8_lossy(&output.stdout).contains("repoverse"));
    }
    let usage_error = Command::new(env!("CARGO_BIN_EXE_repoverse"))
        .arg("unknown-command")
        .output()
        .unwrap();
    assert_eq!(usage_error.status.code(), Some(2));
    assert!(usage_error.stdout.is_empty());
}

#[test]
fn show_preserves_non_utf8_paths_and_binary_output() {
    let f = Fixture::new();
    let content = b"\xff\x00\x1bdata";
    let hash = git(&f.repo, ["hash-object", "-w", "--stdin"], Some(content));
    let name = b"space \t\n\xff";
    let mut entry = format!(
        "100644 blob {}\t",
        std::str::from_utf8(&hash).unwrap().trim_end()
    )
    .into_bytes();
    entry.extend_from_slice(name);
    entry.push(0);
    let tree = git(&f.repo, ["mktree", "-z"], Some(&entry));
    let revision = std::str::from_utf8(&tree).unwrap().trim_end();
    let encoded = STANDARD.encode(name);
    let output = cli(
        &f.repo,
        "show",
        &[revision, "--path-base64", &encoded, "--raw"],
    );
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(output.stdout, content);
    let output = json(cli(
        &f.repo,
        "show",
        &[revision, "--path-base64", &encoded, "--format=json"],
    ));
    assert_eq!(output["content"]["encoding"], "base64");
    assert_eq!(output["content"]["data"], STANDARD.encode(content));
    assert_eq!(output["path"]["data"], encoded);
    let limited = cli(
        &f.repo,
        "show",
        &[
            revision,
            "--path-base64",
            &encoded,
            "--max-bytes",
            "1",
            "--format=json",
        ],
    );
    assert_eq!(limited.status.code(), Some(1));
    assert!(limited.stdout.is_empty());
}

#[test]
fn diff_uses_committed_attributes_without_external_helpers_or_index_changes() {
    let f = Fixture::new();
    fs::write(f.repo.join(".gitattributes"), b"file.txt diff=fixture\n").unwrap();
    fs::write(f.repo.join("file.txt"), b"one\n").unwrap();
    git(&f.repo, ["add", "."], None);
    git(&f.repo, ["commit", "-qm", "first"], None);
    fs::write(f.repo.join("file.txt"), b"two\n").unwrap();
    git(&f.repo, ["commit", "-qam", "second"], None);
    fs::write(f.repo.join(".gitattributes"), b"file.txt -diff\n").unwrap();
    git(
        &f.repo,
        [
            "config",
            "diff.fixture.command",
            "repoverse-fixture-external-diff",
        ],
        None,
    );
    git(
        &f.repo,
        [
            "config",
            "diff.fixture.textconv",
            "repoverse-fixture-textconv",
        ],
        None,
    );
    git(
        &f.repo,
        ["config", "diff.fixture.cachetextconv", "true"],
        None,
    );
    git(
        &f.repo,
        ["config", "diff.external", "repoverse-fixture-external-diff"],
        None,
    );
    let index = f.repo.join(".git/index");
    let original = fs::read(&index).unwrap();
    let result = Command::new(env!("CARGO_BIN_EXE_repoverse"))
        .args([
            OsStr::new("diff"),
            f.repo.as_os_str(),
            OsStr::new("HEAD~"),
            OsStr::new("HEAD"),
            OsStr::new("--format=json"),
        ])
        .env("GIT_DIR", f.root.path().join("unrelated"))
        .env("GIT_EXTERNAL_DIFF", "repoverse-fixture-external-diff")
        .output()
        .unwrap();
    let data = json(result);
    assert_eq!(data["changes"][0]["binary"], false);
    assert_eq!(data["changes"][0]["additions"], 1);
    assert!(data["patch"]["data"].as_str().unwrap().contains("+two"));
    assert_eq!(fs::read(index).unwrap(), original);
    assert_eq!(
        fs::read(f.repo.join(".gitattributes")).unwrap(),
        b"file.txt -diff\n"
    );
}
