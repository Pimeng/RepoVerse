use std::{
    env,
    ffi::OsStr,
    io::{self, BufRead, BufReader, Read, Write},
    path::{Path, PathBuf},
    process::{Child, ChildStdin, ChildStdout, Command, Stdio},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    thread,
    time::{Duration, Instant},
};

use repoverse_core::{Bytes, Error, Result};

const DEADLINE: Duration = Duration::from_secs(30);
const STDERR_LIMIT: u64 = 64 * 1024;
pub(crate) const METADATA_LIMIT: u64 = 64 * 1024 * 1024;
pub(crate) const RECORD_LIMIT: u64 = 1024 * 1024;

#[cfg(windows)]
pub(crate) const NULL_DEVICE: &str = "NUL";
#[cfg(not(windows))]
pub(crate) const NULL_DEVICE: &str = "/dev/null";

/// Shared cancellation flag scoped to one read operation.
#[derive(Clone, Default)]
pub struct Cancellation(Arc<AtomicBool>);

impl Cancellation {
    /// Requests cancellation of the operation and any active Git child.
    pub fn cancel(&self) {
        self.0.store(true, Ordering::Relaxed);
    }

    /// Returns whether cancellation was requested.
    pub fn is_canceled(&self) -> bool {
        self.0.load(Ordering::Relaxed)
    }

    /// Checks for cancellation between batches of work.
    pub fn check(&self) -> Result<()> {
        if self.is_canceled() {
            Err(Error::Canceled)
        } else {
            Ok(())
        }
    }
}

#[derive(Clone)]
enum Location {
    Discover(PathBuf),
    GitDir(PathBuf),
    ObjectView { git_dir: PathBuf, objects: PathBuf },
}

#[derive(Clone)]
pub(crate) struct Git {
    executable: PathBuf,
    location: Location,
    cancel: Cancellation,
}

pub(crate) enum Input {
    None,
    Bytes(Vec<u8>),
    Interactive,
}

pub(crate) struct Pipes {
    pub output: BufReader<ChildStdout>,
    pub input: Option<ChildStdin>,
}

pub(crate) struct Output<T> {
    pub value: T,
    pub code: i32,
    pub stderr: Vec<u8>,
}

impl Git {
    pub(crate) fn check_canceled(&self) -> Result<()> {
        self.cancel.check()
    }

    pub fn discover(path: PathBuf) -> Result<Self> {
        let path_var = env::var_os("PATH").ok_or(Error::GitUnavailable)?;
        let executable = env::split_paths(&path_var)
            .filter(|entry| entry.is_absolute())
            .map(|entry| entry.join(if cfg!(windows) { "git.exe" } else { "git" }))
            .find(|candidate| candidate.is_file())
            .ok_or(Error::GitUnavailable)?;
        Ok(Self {
            executable,
            location: Location::Discover(path),
            cancel: Cancellation::default(),
        })
    }

    pub fn with_cancellation(mut self, cancel: Cancellation) -> Self {
        self.cancel = cancel;
        self
    }

    pub fn pin(mut self, path: PathBuf) -> Self {
        self.location = Location::GitDir(path);
        self
    }

    pub fn object_view(mut self, git_dir: PathBuf, objects: PathBuf) -> Self {
        self.location = Location::ObjectView { git_dir, objects };
        self
    }

    fn command(&self) -> Command {
        let mut command = Command::new(&self.executable);
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            // GUI exports have no console to inherit.
            command.creation_flags(0x08000000); // CREATE_NO_WINDOW
        }
        for (key, _) in env::vars_os() {
            if key
                .to_string_lossy()
                .to_ascii_uppercase()
                .starts_with("GIT_")
            {
                command.env_remove(key);
            }
        }
        command
            .envs([
                ("LC_ALL", "C"),
                ("GIT_CONFIG_NOSYSTEM", "1"),
                ("GIT_CONFIG_GLOBAL", NULL_DEVICE),
                ("GIT_ATTR_NOSYSTEM", "1"),
                ("GIT_GRAFT_FILE", NULL_DEVICE),
                // A precomputed commit-graph can outlive a deleted object. The
                // desktop must validate reachability before consulting its own cache.
                ("GIT_COMMIT_GRAPH_PARANOIA", "1"),
                ("GIT_NO_LAZY_FETCH", "1"),
                ("GIT_ALLOW_PROTOCOL", ""),
                ("GIT_PROTOCOL_FROM_USER", "0"),
                ("GIT_TERMINAL_PROMPT", "0"),
                ("GIT_LITERAL_PATHSPECS", "1"),
            ])
            .args(["--no-pager", "--no-replace-objects", "--no-optional-locks"])
            .args([
                "-c",
                "core.fsmonitor=false",
                "-c",
                "submodule.recurse=false",
            ])
            .arg("-c")
            .arg(format!("core.attributesFile={NULL_DEVICE}"));
        match &self.location {
            Location::Discover(path) => {
                command.arg("-C").arg(path);
            }
            Location::GitDir(path) => {
                command.arg("--git-dir").arg(path);
            }
            Location::ObjectView { git_dir, objects } => {
                command
                    .arg("--git-dir")
                    .arg(git_dir)
                    .env("GIT_OBJECT_DIRECTORY", objects);
            }
        }
        command
    }

    pub fn capture(
        &self,
        operation: &'static str,
        args: &[impl AsRef<OsStr>],
        accepted: &[i32],
        limit: u64,
    ) -> Result<Output<Vec<u8>>> {
        self.run(operation, args, Input::None, accepted, move |mut pipes| {
            read_bounded(&mut pipes.output, limit, "Git output bytes")
        })
    }

    pub fn run<T: Send + 'static>(
        &self,
        operation: &'static str,
        args: &[impl AsRef<OsStr>],
        input: Input,
        accepted: &[i32],
        parse: impl FnOnce(Pipes) -> Result<T> + Send + 'static,
    ) -> Result<Output<T>> {
        self.cancel.check()?;
        tracing::debug!(operation, "starting Git plumbing command");
        let mut command = self.command();
        command
            .args(args)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        command.stdin(if matches!(input, Input::None) {
            Stdio::null()
        } else {
            Stdio::piped()
        });
        let mut child = RunningChild(command.spawn()?);
        let stdout = child.0.stdout.take().ok_or_else(pipe_error)?;
        let mut stderr = child.0.stderr.take().ok_or_else(pipe_error)?;
        let mut stdin = child.0.stdin.take();
        let diagnostics = thread::Builder::new().spawn(move || -> io::Result<Vec<u8>> {
            let mut preview = Vec::new();
            (&mut stderr).take(STDERR_LIMIT).read_to_end(&mut preview)?;
            io::copy(&mut stderr, &mut io::sink())?;
            Ok(preview)
        })?;
        let writer = match input {
            Input::Bytes(bytes) => {
                let mut pipe = stdin.take().ok_or_else(pipe_error)?;
                Some(thread::Builder::new().spawn(move || pipe.write_all(&bytes))?)
            }
            _ => None,
        };
        let reader = thread::Builder::new().spawn(move || {
            parse(Pipes {
                output: BufReader::new(stdout),
                input: stdin,
            })
        })?;

        // Both pipes must keep draining while Git runs. A bounded deadline also applies
        // when Git stalls opening objects or an inherited pipe remains open.
        let start = Instant::now();
        let status = loop {
            self.cancel.check()?;
            if let Some(status) = child.0.try_wait()?
                && reader.is_finished()
                && diagnostics.is_finished()
                && writer.as_ref().is_none_or(thread::JoinHandle::is_finished)
            {
                break status;
            }
            if start.elapsed() >= DEADLINE {
                return Err(Error::Timeout {
                    operation,
                    seconds: DEADLINE.as_secs(),
                });
            }
            thread::sleep(Duration::from_millis(3));
        };
        let parsed = reader.join().map_err(|_| pipe_error())?;
        let stderr = diagnostics.join().map_err(|_| pipe_error())??;
        let written = writer
            .map(|handle| handle.join().map_err(|_| pipe_error()))
            .transpose()?;
        let code = status.code();
        if !matches!(&parsed, Err(Error::LimitExceeded { .. }))
            && !status.success()
            && code.is_none_or(|value| !accepted.contains(&value))
        {
            return Err(Error::Git {
                operation,
                code,
                stderr: diagnostic_text(&stderr),
            });
        }
        let value = parsed?;
        if let Some(result) = written {
            result?;
        }
        if !stderr.is_empty() {
            tracing::debug!(operation, stderr = %diagnostic_text(&stderr), "Git diagnostic");
        }
        Ok(Output {
            value,
            code: code.unwrap_or(0),
            stderr,
        })
    }
}

struct RunningChild(Child);

impl Drop for RunningChild {
    fn drop(&mut self) {
        if matches!(self.0.try_wait(), Ok(Some(_))) {
            return;
        }
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn pipe_error() -> io::Error {
    io::Error::other("Git process pipe unavailable")
}

fn diagnostic_text(bytes: &[u8]) -> String {
    if bytes.is_empty() {
        return "no diagnostic output".into();
    }
    Bytes::from(bytes.strip_suffix(b"\n").unwrap_or(bytes)).to_string()
}

pub(crate) fn read_bounded(
    reader: &mut impl Read,
    limit: u64,
    resource: &'static str,
) -> Result<Vec<u8>> {
    let mut bytes = Vec::new();
    reader.take(limit + 1).read_to_end(&mut bytes)?;
    check_limit(bytes.len() as u64, limit, resource)?;
    Ok(bytes)
}

pub(crate) fn check_limit(size: u64, limit: u64, resource: &'static str) -> Result<()> {
    if size > limit {
        return Err(Error::LimitExceeded { resource, limit });
    }
    Ok(())
}

pub(crate) fn record(
    reader: &mut impl BufRead,
    delimiter: u8,
    limit: u64,
    resource: &'static str,
) -> Result<Option<Vec<u8>>> {
    let mut data = Vec::new();
    reader.take(limit + 1).read_until(delimiter, &mut data)?;
    check_limit(data.len() as u64, limit, resource)?;
    if data.is_empty() {
        return Ok(None);
    }
    if data.pop() != Some(delimiter) {
        return Err(Error::InvalidData(format!("unterminated {resource}")));
    }
    Ok(Some(data))
}

pub(crate) fn one_line(bytes: &[u8]) -> Result<&[u8]> {
    bytes
        .strip_suffix(b"\n")
        .ok_or_else(|| Error::InvalidData("unterminated Git output".into()))
}

pub(crate) fn text(bytes: &[u8]) -> Result<&str> {
    std::str::from_utf8(bytes).map_err(|_| Error::InvalidData("expected UTF-8 Git metadata".into()))
}

pub(crate) fn oid(bytes: &[u8]) -> Result<repoverse_core::ObjectId> {
    text(bytes)?.parse()
}

pub(crate) fn os_path(bytes: &[u8]) -> Result<PathBuf> {
    #[cfg(unix)]
    {
        use std::os::unix::ffi::OsStrExt;
        Ok(Path::new(OsStr::from_bytes(bytes)).to_owned())
    }
    #[cfg(not(unix))]
    {
        Ok(Path::new(OsStr::new(text(bytes)?)).to_owned())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::mpsc;

    use super::*;

    #[test]
    fn cancel_kills_an_active_git_child_with_open_input() {
        let path = tempfile::tempdir().unwrap();
        assert!(
            Command::new("git")
                .args(["init", "-q"])
                .arg(path.path())
                .status()
                .unwrap()
                .success()
        );
        let cancel = Cancellation::default();
        let git = Git::discover(path.path().into())
            .unwrap()
            .with_cancellation(cancel.clone());
        let (started, running) = mpsc::sync_channel(0);
        let (closed, eof) = mpsc::sync_channel(1);
        let worker = thread::spawn(move || {
            git.run(
                "test live cancellation",
                &["cat-file", "--batch-command"],
                Input::Interactive,
                &[],
                move |mut pipes| {
                    let _input = pipes.input.take().unwrap();
                    started.send(()).unwrap();
                    let mut raw = Vec::new();
                    pipes.output.read_to_end(&mut raw)?;
                    closed.send(()).unwrap();
                    Ok(raw)
                },
            )
        });
        running.recv_timeout(Duration::from_secs(5)).unwrap();
        let now = Instant::now();
        cancel.cancel();
        assert!(matches!(worker.join().unwrap(), Err(Error::Canceled)));
        eof.recv_timeout(Duration::from_secs(2)).unwrap();
        assert!(now.elapsed() < Duration::from_secs(2));
    }
}
