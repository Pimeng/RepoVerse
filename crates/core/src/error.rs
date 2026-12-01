use std::{io, path::PathBuf};

use thiserror::Error;

use crate::Bytes;

/// Errors shared by Git backends and graph consumers.
#[derive(Debug, Error)]
pub enum Error {
    #[error("I/O error: {0}")]
    Io(#[from] io::Error),
    #[error("Git executable was not found on PATH")]
    GitUnavailable,
    #[error("Git 2.48 or later is required; found {0}")]
    GitVersion(String),
    #[error("operation canceled")]
    Canceled,
    #[error("cannot open Git repository at {path:?}: {details}")]
    NotRepository { path: PathBuf, details: String },
    #[error("invalid or unavailable revision {0:?}")]
    InvalidRevision(String),
    #[error("historical path {0} was not found")]
    PathNotFound(Bytes),
    #[error("historical path {0} is not a blob or symbolic link")]
    NotFile(Bytes),
    #[error("Git {operation} failed (exit {code:?}): {stderr}")]
    Git {
        operation: &'static str,
        code: Option<i32>,
        stderr: String,
    },
    #[error("invalid Git data: {0}")]
    InvalidData(String),
    #[error("invalid input: {0}")]
    InvalidInput(String),
    #[error("{resource} exceeds the limit of {limit}")]
    LimitExceeded { resource: &'static str, limit: u64 },
    #[error("Git {operation} exceeded its {seconds}-second deadline")]
    Timeout {
        operation: &'static str,
        seconds: u64,
    },
    #[error("commit graph contains a cycle")]
    GraphCycle,
}

/// Fallible operations in RepoVerse's data layer.
pub type Result<T> = std::result::Result<T, Error>;
