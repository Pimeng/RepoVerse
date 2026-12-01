use serde::Serialize;

use crate::{Bytes, ChangeKind, DiffSide, EntryKind, ObjectId};

/// Identity of an immutable historical code world, independent of commit-graph rows.
#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
pub struct CodeSnapshot {
    /// Absolute Git directory bytes used by the workspace's repository identity.
    pub git_dir: Bytes,
    /// Git object storage format, such as `sha1` or `sha256`.
    pub object_format: String,
    /// Exact commit selected by the caller.
    pub commit: ObjectId,
    /// Actual parent IDs in recorded order, including unavailable shallow parents.
    pub parents: Vec<ObjectId>,
    /// Tree recorded in the selected commit.
    pub root_tree: ObjectId,
}

/// A path in a historical code world. Multiple paths may refer to the same object.
#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
pub struct CodeEntry {
    /// Repository-root-relative raw Git path, including the containing directories.
    pub path: Bytes,
    /// Full ID of the tree, blob (including symlinks), or gitlink target.
    pub id: ObjectId,
    /// Git's octal mode string, preserving executable bits.
    pub mode: String,
    /// Kind recorded by the containing Git tree.
    pub kind: EntryKind,
    /// Uncompressed blob bytes. Absent for unavailable blobs, trees and gitlinks.
    pub size: Option<u64>,
}

impl CodeEntry {
    /// Last filename suffix without the dot. A leading dot alone is not an extension.
    pub fn extension(&self) -> &[u8] {
        let name = self
            .path
            .as_slice()
            .rsplit(|&b| b == b'/')
            .next()
            .unwrap_or_default();
        name.iter()
            .rposition(|&b| b == b'.')
            .filter(|&dot| dot > 0)
            .map_or(&[], |dot| &name[dot + 1..])
    }

    /// Coarse filename-based category. It makes no assertion about a blob's encoding.
    pub fn file_type(&self) -> &'static str {
        match self.kind {
            EntryKind::Tree => return "directory",
            EntryKind::SymbolicLink => return "symlink",
            EntryKind::Submodule => return "submodule",
            EntryKind::Blob => {}
        }
        let suffix = self.extension();
        if suffix.len() > 8 {
            return "other";
        }
        match suffix.to_ascii_lowercase().as_slice() {
            b"rs" | b"c" | b"h" | b"cc" | b"cpp" | b"hpp" | b"go" | b"py" | b"js" | b"ts"
            | b"jsx" | b"tsx" | b"cs" | b"java" | b"kt" | b"swift" | b"rb" | b"gd" | b"sh"
            | b"ps1" | b"lua" | b"html" | b"css" | b"sql" => "source",
            b"md" | b"txt" | b"rst" | b"adoc" | b"pdf" => "document",
            b"toml" | b"json" | b"yaml" | b"yml" | b"xml" | b"ini" | b"cfg" => "config",
            b"png" | b"jpg" | b"jpeg" | b"gif" | b"svg" | b"webp" | b"mp4" | b"ogg" | b"wav"
            | b"mp3" => "media",
            _ => "other",
        }
    }
}

/// One page in Git tree order, relative to a caller-selected directory.
#[derive(Debug, Serialize)]
pub struct CodePage {
    /// Entries in the requested offset/limit interval.
    pub entries: Vec<CodeEntry>,
    /// Total entries in the same scope, including intermediate directories when recursive.
    pub total: usize,
}

/// Structural tree difference, with no line statistics or patch computation.
#[derive(Clone, Debug, Serialize)]
pub struct CodeChange {
    /// Git-reported delta, including directory and type changes.
    pub kind: ChangeKind,
    /// Original path and object for entries present before the change.
    pub old: Option<DiffSide>,
    /// New path and object for entries present after the change.
    pub new: Option<DiffSide>,
    /// Similarity percentage, only for a Git-detected rename.
    pub similarity: Option<u8>,
}
