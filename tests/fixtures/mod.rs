use std::{
    io::Write,
    path::{Path, PathBuf},
    process::{Command, Output, Stdio},
};

use tempfile::TempDir;

pub struct Fixture {
    pub root: TempDir,
    pub repo: PathBuf,
}

impl Fixture {
    pub fn new() -> Self {
        let root = tempfile::tempdir().expect("create test directory");
        let repo = root.path().join("test repository");
        git(
            root.path(),
            ["init", "-q", "-b", "main", "test repository"],
            None,
        );
        Self { root, repo }
    }
}

pub fn git(
    dir: &Path,
    args: impl IntoIterator<Item = impl AsRef<std::ffi::OsStr>>,
    input: Option<&[u8]>,
) -> Vec<u8> {
    let mut command = Command::new("git");
    for (key, _) in std::env::vars_os() {
        if key
            .to_string_lossy()
            .to_ascii_uppercase()
            .starts_with("GIT_")
        {
            command.env_remove(key);
        }
    }
    command
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env(
            "GIT_CONFIG_GLOBAL",
            if cfg!(windows) { "NUL" } else { "/dev/null" },
        )
        .env("GIT_AUTHOR_DATE", "2024-01-02T12:00:00+05:30")
        .env("GIT_COMMITTER_DATE", "2024-01-02T10:00:00-02:00")
        .current_dir(dir)
        .args([
            "-c",
            "user.name=RepoVerse Fixture",
            "-c",
            "user.email=fixture@example.test",
            "-c",
            "commit.gpgsign=false",
            "-c",
            "init.templateDir=",
            "-c",
            "core.autocrlf=false",
        ])
        .args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    let output = if let Some(input) = input {
        let mut child = command
            .stdin(Stdio::piped())
            .spawn()
            .expect("start Git fixture command");
        child
            .stdin
            .take()
            .expect("Git stdin")
            .write_all(input)
            .expect("write fixture data");
        child.wait_with_output().expect("wait for Git fixture")
    } else {
        command
            .stdin(Stdio::null())
            .output()
            .expect("run Git fixture command")
    };
    checked(output)
}

fn checked(output: Output) -> Vec<u8> {
    assert!(
        output.status.success(),
        "Git fixture command failed: {}\n{}",
        output.status,
        String::from_utf8_lossy(&output.stderr),
    );
    output.stdout
}
