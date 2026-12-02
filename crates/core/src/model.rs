use std::{fmt, str::FromStr, sync::Arc};

use serde::Serialize;

use crate::{Bytes, Error, Result};

/// A full hexadecimal object ID supplied by the backend, independent of hash length.
#[derive(Clone, Debug, Eq, PartialEq, Hash, Ord, PartialOrd, Serialize)]
#[serde(transparent)]
pub struct ObjectId(Arc<str>);

impl ObjectId {
    /// Returns the canonical lowercase hexadecimal representation.
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl FromStr for ObjectId {
    type Err = Error;

    fn from_str(value: &str) -> Result<Self> {
        if value.is_empty() || !value.bytes().all(|byte| byte.is_ascii_hexdigit()) {
            return Err(Error::InvalidData("invalid hexadecimal object ID".into()));
        }
        let id = if value.bytes().any(|byte| byte.is_ascii_uppercase()) {
            Arc::from(value.to_ascii_lowercase())
        } else {
            Arc::from(value)
        };
        Ok(Self(id))
    }
}

impl fmt::Display for ObjectId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// HEAD in the selected worktree, including the target name of an unborn branch.
#[derive(Debug, Eq, PartialEq, Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum Head {
    Attached { reference: Bytes, id: ObjectId },
    Detached { id: ObjectId },
    Unborn { reference: Bytes },
}

impl Head {
    /// Current commit, when HEAD has one.
    pub fn id(&self) -> Option<&ObjectId> {
        match self {
            Self::Attached { id, .. } | Self::Detached { id } => Some(id),
            Self::Unborn { .. } => None,
        }
    }
}

/// Repository identity and configured remotes. Filesystem paths are absolute.
#[derive(Debug, Serialize)]
pub struct RepositoryInfo {
    pub git_dir: Bytes,
    pub common_dir: Bytes,
    pub work_tree: Option<Bytes>,
    pub is_bare: bool,
    pub is_shallow: bool,
    pub object_format: String,
    pub head: Head,
    pub remotes: Vec<Remote>,
}

/// Stored remote URLs. Reading these values performs no remote operation.
#[derive(Debug, Default, Serialize)]
pub struct Remote {
    pub name: Bytes,
    pub fetch_urls: Vec<Bytes>,
    pub push_urls: Vec<Bytes>,
}

/// Namespace of a fully qualified reference name.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum RefKind {
    LocalBranch,
    RemoteBranch,
    Tag,
    Other,
}

/// A Git reference and its direct object. Annotated tags can point to another tag.
#[derive(Debug, Eq, PartialEq, Serialize)]
pub struct Reference {
    pub name: Bytes,
    pub kind: RefKind,
    pub id: ObjectId,
    pub symbolic_target: Option<Bytes>,
    pub commit_id: Option<ObjectId>,
}

/// Identity as recorded in a commit, before mailmap or encoding conversion.
#[derive(Debug, Serialize)]
pub struct Identity {
    pub name: Bytes,
    pub email: Bytes,
}

/// Original Git timestamp and signed offset east of UTC, such as `+0530`.
#[derive(Debug, Serialize)]
pub struct GitDate {
    pub unix_seconds: i64,
    pub offset: String,
}

/// Raw commit semantics. Reference membership and layout are external to the commit.
#[derive(Debug, Serialize)]
pub struct Commit {
    pub id: ObjectId,
    pub parents: Vec<ObjectId>,
    pub tree: ObjectId,
    pub author: Identity,
    pub committer: Identity,
    pub author_date: GitDate,
    pub committer_date: GitDate,
    pub message: Bytes,
    pub encoding: Option<Bytes>,
}

/// Entry kind derived from the Git tree mode.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum EntryKind {
    Blob,
    Tree,
    SymbolicLink,
    Submodule,
}

impl EntryKind {
    /// Interprets the Git mode. It is passed as an octal value.
    pub fn from_mode(mode: u32) -> Result<Self> {
        match mode & 0o170000 {
            0o100000 => Ok(Self::Blob),
            0o040000 => Ok(Self::Tree),
            0o120000 => Ok(Self::SymbolicLink),
            0o160000 => Ok(Self::Submodule),
            _ => Err(Error::InvalidData(format!("unknown tree mode {mode:o}"))),
        }
    }
}

/// One path in a selected tree, relative to the selected tree root.
#[derive(Debug, Serialize)]
pub struct TreeEntry {
    pub path: Bytes,
    pub id: ObjectId,
    pub kind: EntryKind,
    pub mode: String,
}

/// A historical tree and the entries requested by the caller.
#[derive(Debug, Serialize)]
pub struct Tree {
    pub id: ObjectId,
    pub entries: Vec<TreeEntry>,
}

/// Exact bytes of a blob or symlink target.
#[derive(Debug, Serialize)]
pub struct FileContent {
    pub path: Bytes,
    pub id: ObjectId,
    pub kind: EntryKind,
    pub size: u64,
    pub content: Bytes,
}

/// Per-file change reported by Git's tree diff.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ChangeKind {
    Added,
    Deleted,
    Modified,
    Renamed,
    /// Git identified the new path as a possible copy of a previous path.
    Copied,
    TypeChanged,
}

/// Path and object metadata on one side of a diff.
#[derive(Clone, Debug, Serialize)]
pub struct DiffSide {
    pub path: Bytes,
    pub id: ObjectId,
    pub mode: String,
    pub kind: EntryKind,
}

/// Change metadata and Git numstat. Binary line counts are absent.
#[derive(Debug, Serialize)]
pub struct FileChange {
    pub kind: ChangeKind,
    pub old: Option<DiffSide>,
    pub new: Option<DiffSide>,
    pub similarity: Option<u8>,
    pub additions: Option<u64>,
    pub deletions: Option<u64>,
    pub binary: bool,
}

/// Comparison of two resolved trees. The optional patch preserves raw Git output.
#[derive(Debug, Serialize)]
pub struct Diff {
    pub from_tree: ObjectId,
    pub to_tree: ObjectId,
    pub changes: Vec<FileChange>,
    pub patch: Option<Bytes>,
}
