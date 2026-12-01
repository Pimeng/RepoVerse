use std::{ffi::OsString, path::PathBuf};

use clap::{Args, Parser, Subcommand, ValueEnum};
use repoverse_core::{DefaultTips, HistoryQuery};

#[derive(Parser)]
#[command(name = "repoverse", version, about = "Explore local Git history")]
pub(crate) struct Cli {
    #[arg(long, global = true, value_enum, default_value_t = Format::Text)]
    pub format: Format,
    /// Include Git diagnostics on stderr. Repeat for trace logging.
    #[arg(short, long, global = true, action = clap::ArgAction::Count)]
    pub verbose: u8,
    #[command(subcommand)]
    pub command: Command,
}

#[derive(Clone, Copy, Eq, PartialEq, ValueEnum)]
pub(crate) enum Format {
    Text,
    Json,
}

#[derive(Subcommand)]
pub(crate) enum Command {
    /// Show repository, HEAD and remote information.
    Info(RepoPath),
    /// List all stored references.
    Refs(RepoPath),
    /// List local and remote-tracking branches.
    Branches(RepoPath),
    /// List lightweight and annotated tags.
    Tags(RepoPath),
    /// Read a page of commits (100 by default, starting at HEAD).
    Commits(HistoryArgs),
    /// Build a page of the commit graph (10,000 by default, starting at all refs and HEAD).
    Graph(HistoryArgs),
    /// List the files and directories at a revision.
    Tree(TreeArgs),
    /// Read a file or symbolic link target at a revision.
    Show(ShowArgs),
    /// Compare the snapshots at two revisions.
    Diff(DiffArgs),
}

#[derive(Args)]
pub(crate) struct RepoPath {
    /// Repository directory or a directory inside its worktree.
    #[arg(default_value = ".")]
    pub repo: PathBuf,
}

#[derive(Args)]
pub(crate) struct HistoryArgs {
    #[command(flatten)]
    pub path: RepoPath,
    /// Number of commits to return.
    #[arg(long)]
    limit: Option<usize>,
    /// Number of commits to skip.
    #[arg(long, default_value_t = 0)]
    skip: usize,
    /// Start at a commit-ish revision. Repeat for multiple tips.
    #[arg(long = "rev")]
    revisions: Vec<String>,
    /// Omit all commits reachable from this revision. Repeat to exclude multiple tips.
    #[arg(long)]
    exclude: Vec<String>,
    /// Start at every commit reference and HEAD.
    #[arg(long, conflicts_with = "revisions")]
    all: bool,
}

impl HistoryArgs {
    pub fn query(self, graph: bool) -> HistoryQuery {
        HistoryQuery {
            include: self.revisions,
            exclude: self.exclude,
            default_tips: if self.all || graph {
                DefaultTips::All
            } else {
                DefaultTips::Head
            },
            limit: self.limit.unwrap_or(if graph { 10_000 } else { 100 }),
            skip: self.skip,
        }
    }
}

#[derive(Args)]
pub(crate) struct TreeArgs {
    pub repo: PathBuf,
    pub revision: String,
    /// Include intermediate directories and their descendants.
    #[arg(short, long)]
    pub recursive: bool,
}

#[derive(Args)]
pub(crate) struct ShowArgs {
    pub repo: PathBuf,
    /// REV:PATH, or just REV when a separate path option is supplied.
    pub spec: OsString,
    /// Repository-relative path.
    #[arg(long, conflicts_with = "path_base64")]
    pub path: Option<OsString>,
    /// Exact repository-relative path in standard Base64.
    #[arg(long)]
    pub path_base64: Option<String>,
    /// Maximum uncompressed file size in bytes.
    #[arg(long, default_value_t = 8 * 1024 * 1024)]
    pub max_bytes: u64,
    /// Write the exact file bytes to stdout.
    #[arg(long)]
    pub raw: bool,
}

#[derive(Args)]
pub(crate) struct DiffArgs {
    pub repo: PathBuf,
    pub from: String,
    pub to: String,
    /// Only report change metadata and line counts.
    #[arg(long)]
    pub no_patch: bool,
}
