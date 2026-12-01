mod args;
mod view;

use std::{
    ffi::OsStr,
    io::{self, Write},
    path::PathBuf,
    process::ExitCode,
};

use anyhow::{Context, Result, bail};
use base64::{Engine, engine::general_purpose::STANDARD};
use clap::Parser;
use repoverse_core::{DiffOptions, RefKind, Repository, TreeOptions};
use repoverse_git::GitRepository;
use tracing::Level;

use crate::args::{Cli, Command, Format, ShowArgs};

fn main() -> ExitCode {
    let Cli {
        command,
        format,
        verbose,
    } = Cli::parse();
    let level = match verbose {
        0 => Level::WARN,
        1 => Level::DEBUG,
        _ => Level::TRACE,
    };
    tracing_subscriber::fmt()
        .with_writer(io::stderr)
        .with_ansi(false)
        .with_max_level(level)
        .init();
    let stdout = io::stdout();
    let mut output = io::BufWriter::new(stdout.lock());
    match run(command, format, &mut output).and_then(|()| output.flush().context("write stdout")) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) if broken_pipe(&error) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("error: {error:#}");
            ExitCode::FAILURE
        }
    }
}

fn broken_pipe(error: &anyhow::Error) -> bool {
    // Git subprocess I/O is wrapped in the core error type, independently of stdout.
    error
        .downcast_ref::<io::Error>()
        .is_some_and(|err| err.kind() == io::ErrorKind::BrokenPipe)
        || error
            .downcast_ref::<serde_json::Error>()
            .is_some_and(|err| err.io_error_kind() == Some(io::ErrorKind::BrokenPipe))
}

fn run(command: Command, format: Format, output: &mut impl Write) -> Result<()> {
    match command {
        Command::Info(args) => {
            view::write(output, format, &GitRepository::open(args.repo)?.info()?)
        }
        Command::Refs(args) => list_refs(args.repo, format, output, |_| true),
        Command::Branches(args) => list_refs(args.repo, format, output, |kind| {
            matches!(kind, RefKind::LocalBranch | RefKind::RemoteBranch)
        }),
        Command::Tags(args) => list_refs(args.repo, format, output, |kind| kind == RefKind::Tag),
        Command::Commits(args) => {
            let repo = GitRepository::open(&args.path.repo)?;
            view::write(output, format, &repo.commits(&args.query(false))?)
        }
        Command::Graph(args) => {
            let repo = GitRepository::open(&args.path.repo)?;
            view::write(output, format, &repo.graph(&args.query(true))?)
        }
        Command::Tree(args) => {
            let tree = GitRepository::open(args.repo)?.tree(
                &args.revision,
                TreeOptions {
                    recursive: args.recursive,
                },
            )?;
            view::write(output, format, &tree)
        }
        Command::Show(args) => show(args, format, output),
        Command::Diff(args) => {
            let diff = GitRepository::open(args.repo)?.diff(
                &args.from,
                &args.to,
                DiffOptions {
                    patch: !args.no_patch,
                },
            )?;
            view::write(output, format, &diff)
        }
    }
}

fn list_refs(
    path: PathBuf,
    format: Format,
    output: &mut impl Write,
    filter: impl Fn(RefKind) -> bool,
) -> Result<()> {
    let mut refs = GitRepository::open(path)?.refs()?;
    refs.retain(|reference| filter(reference.kind));
    view::write(output, format, &refs)
}

fn show(args: ShowArgs, format: Format, output: &mut impl Write) -> Result<()> {
    if args.raw && format == Format::Json {
        bail!("--raw requires text output");
    }
    let spec = os_bytes(&args.spec)?;
    let (revision, path) = match (args.path.as_deref(), args.path_base64) {
        (Some(path), _) => (spec, os_bytes(path)?.to_vec()),
        (_, Some(encoded)) => (
            spec,
            STANDARD
                .decode(encoded)
                .context("invalid Base64 Git path")?,
        ),
        (None, None) => {
            let offset = spec
                .iter()
                .position(|&byte| byte == b':')
                .context("expected REV:PATH or a separate --path option")?;
            (&spec[..offset], spec[offset + 1..].to_vec())
        }
    };
    let revision = std::str::from_utf8(revision).context("revision must be UTF-8")?;
    let file = GitRepository::open(args.repo)?.read_file(revision, &path, args.max_bytes)?;
    if args.raw {
        output.write_all(file.content.as_slice())?;
        Ok(())
    } else {
        view::write(output, format, &file)
    }
}

#[cfg(unix)]
fn os_bytes(value: &OsStr) -> Result<&[u8]> {
    use std::os::unix::ffi::OsStrExt;
    Ok(value.as_bytes())
}

#[cfg(not(unix))]
fn os_bytes(value: &OsStr) -> Result<&[u8]> {
    Ok(value
        .to_str()
        .context("path cannot be represented as UTF-8, use --path-base64")?
        .as_bytes())
}
