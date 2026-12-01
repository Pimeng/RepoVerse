use serde::Serialize;

use crate::{
    CodePage, CodeSnapshot, Commit, CommitGraph, Diff, FileContent, Head, ObjectId, Reference,
    RepositoryInfo, Result, Tree,
};

/// Which tips to walk when no explicit revisions are supplied.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum DefaultTips {
    Head,
    All,
}

/// A topological page. Exclusion tips remove all their reachable commits.
#[derive(Debug)]
pub struct HistoryQuery {
    pub include: Vec<String>,
    pub exclude: Vec<String>,
    pub default_tips: DefaultTips,
    pub limit: usize,
    pub skip: usize,
}

/// Pagination information applies to the history of the selected tips.
#[derive(Debug, Serialize)]
pub struct Page {
    pub skip: usize,
    pub limit: usize,
    pub has_more: bool,
}

/// A resolved selection and its commits in child-before-parent order.
#[derive(Debug, Serialize)]
pub struct CommitPage {
    pub page: Page,
    pub tips: Vec<ObjectId>,
    pub commits: Vec<Commit>,
}

/// A topological page with named references and its resolved traversal tips.
#[derive(Debug, Serialize)]
pub struct GraphPage {
    pub page: Page,
    pub tips: Vec<ObjectId>,
    pub graph: CommitGraph,
}

/// File listing options.
#[derive(Clone, Copy, Debug, Default)]
pub struct TreeOptions {
    /// Include both intermediate trees and their descendants.
    pub recursive: bool,
}

/// Tree diff options.
#[derive(Clone, Copy, Debug)]
pub struct DiffOptions {
    /// Request a textual unified patch in addition to change metadata.
    pub patch: bool,
}

impl Default for DiffOptions {
    fn default() -> Self {
        Self { patch: true }
    }
}

/// Read-only operations on an opened Git repository.
///
/// Implementations accept Git revision expressions separate from raw repository-relative paths.
pub trait Repository {
    /// Report repository and worktree metadata.
    fn info(&self) -> Result<RepositoryInfo>;
    /// Read the selected worktree's HEAD.
    fn head(&self) -> Result<Head>;
    /// List fully qualified reference names and their targets.
    fn refs(&self) -> Result<Vec<Reference>>;
    /// Read commit data for the requested history page.
    fn commits(&self, query: &HistoryQuery) -> Result<CommitPage>;
    /// Build a graph from the raw parent edges in the requested history page.
    fn graph(&self, query: &HistoryQuery) -> Result<GraphPage>;
    /// Read the tree resolved by a commit, tag or tree revision.
    fn tree(&self, revision: &str, options: TreeOptions) -> Result<Tree>;
    /// Pins a historical code world to the exact commit and root tree.
    fn code_snapshot(&self, commit: &ObjectId) -> Result<CodeSnapshot>;
    /// Lists a known directory tree and sizes only the requested page's blobs.
    ///
    /// Supply the matching repository-relative directory prefix from the parent entry,
    /// or an empty prefix for the root. Recursive mode includes directory records.
    fn code_entries(
        &self,
        tree: &ObjectId,
        prefix: &[u8],
        recursive: bool,
        offset: usize,
        limit: usize,
    ) -> Result<CodePage>;
    /// Read a blob or symlink within a caller-set maximum size in bytes.
    fn read_file(&self, revision: &str, path: &[u8], max_bytes: u64) -> Result<FileContent>;
    /// Compare any two revisions that resolve to trees.
    fn diff(&self, from: &str, to: &str, options: DiffOptions) -> Result<Diff>;
}
