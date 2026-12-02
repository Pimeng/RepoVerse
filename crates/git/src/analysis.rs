use std::{collections::HashSet, fs, io::Write, path::PathBuf};

use repoverse_core::{Bytes, Error, FileChange, Identity, ObjectId, Result};
use tempfile::TempDir;

use crate::{
    GitRepository,
    code::valid_path,
    commit, diff, history,
    process::{Git, Input, METADATA_LIMIT, NULL_DEVICE, check_limit, os_path, read_bounded},
    repository::{nul_fields, required},
};

const BATCH_LIMIT: u64 = 65_536;
const PATH_LIMIT: u64 = 64 * 1024;
const RENAME_WARNING: &[u8] = b"rename detection was skipped";

/// Exact commit metadata used for history analysis, without loading file contents.
#[derive(Debug)]
pub struct AnalysisCommit {
    /// Full ID of the underlying Git object.
    pub id: ObjectId,
    /// Root tree recorded in the commit.
    pub tree: ObjectId,
    /// Recorded parent IDs, in order, including unavailable objects.
    pub parents: Vec<ObjectId>,
    /// Short raw commit subject, clipped to the desktop display budget.
    pub subject: Bytes,
    /// Raw author identity. Mailmap and display-name grouping are not applied.
    pub author: Identity,
    /// Raw committer identity, independent of the author.
    pub committer: Identity,
    /// Recorded author timestamp in seconds since the Unix epoch.
    pub author_unix_seconds: i64,
    /// Recorded committer timestamp in seconds since the Unix epoch.
    pub committer_unix_seconds: i64,
}

/// Fixed commit and explicit comparison base, as validated by the ancestry caller.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct HistoryComparison {
    /// Full ID of a commit at the newer endpoint of a comparison.
    pub commit: ObjectId,
    /// A recorded parent, or `None` for an actual Git root. Omit comparisons whose
    /// parent falls outside the captured boundary or is unavailable.
    pub parent: Option<ObjectId>,
}

/// Bounded Git changes and their original cacheable representation.
pub struct HistoryChanges {
    /// Git file changes for every comparison, in request order. Empty changes are explicit.
    pub comparisons: Vec<Vec<FileChange>>,
    /// Raw `diff-tree` output for storage under the exact batch and policy identity.
    pub raw: Vec<u8>,
    /// Git retained cheap rename matches and skipped exhaustive similarity detection in
    /// at least one comparison because its candidate limit was reached.
    pub rename_detection_limited: bool,
}

impl GitRepository {
    /// Reads original author, committer, tree and parent metadata in one bounded Git batch.
    pub fn analysis_commits(&self, ids: Vec<ObjectId>) -> Result<Vec<AnalysisCommit>> {
        self.git.check_canceled()?;
        check_limit(ids.len() as u64, BATCH_LIMIT, "analysis commit batch")?;
        for id in &ids {
            self.require_full_id(id)?;
        }
        history::load(&self.git, ids, |id, raw| {
            let commit = commit::parse(id, raw)?;
            Ok(AnalysisCommit {
                id: commit.id,
                tree: commit.tree,
                parents: commit.parents,
                subject: commit::subject(commit.message.as_slice()),
                author: commit.author,
                committer: commit.committer,
                author_unix_seconds: commit.author_date.unix_seconds,
                committer_unix_seconds: commit.committer_date.unix_seconds,
            })
        })
    }

    /// Reads Git's path changes and numstat for exact commit/parent pairs in one process.
    ///
    /// The caller selects recorded parents within its fixed ancestry scope. Each child
    /// may appear only once in a batch. `None` is checked to be a real root, so a cut edge
    /// cannot silently become a comparison against the empty tree. Attributes are read
    /// from the selected `attribute_source` commit. The command uses a private metadata
    /// view of the same object store so worktree files and local Git configuration do
    /// not affect the result. A rename policy requests bounded Git similarity detection
    /// for renames and copies from eligible changed sources. Binary line counts remain
    /// unknown when Git reports a dash.
    pub fn history_changes(
        &self,
        attribute_source: &ObjectId,
        comparisons: Vec<HistoryComparison>,
        renames: bool,
    ) -> Result<HistoryChanges> {
        self.git.check_canceled()?;
        self.require_full_id(attribute_source)?;
        check_limit(
            comparisons.len() as u64,
            BATCH_LIMIT,
            "analysis comparison batch",
        )?;
        if comparisons.is_empty() {
            return Ok(HistoryChanges {
                comparisons: Vec::new(),
                raw: Vec::new(),
                rename_detection_limited: false,
            });
        }

        let mut seen = HashSet::with_capacity(comparisons.len());
        let mut roots = Vec::new();
        let mut input = Vec::new();
        for comparison in &comparisons {
            self.require_full_id(&comparison.commit)?;
            if !seen.insert(&comparison.commit) {
                return Err(Error::InvalidInput(
                    "duplicate analysis comparison commit".into(),
                ));
            }
            if let Some(parent) = &comparison.parent {
                self.require_full_id(parent)?;
                if parent == &comparison.commit {
                    return Err(Error::InvalidInput(
                        "analysis comparison points to itself".into(),
                    ));
                }
                writeln!(input, "{} {parent}", comparison.commit)?;
            } else {
                roots.push(comparison.commit.clone());
                writeln!(input, "{}", comparison.commit)?;
            }
        }

        history::load(&self.git, roots, |id, raw| {
            if !commit::graph_node(id, raw)?.parents.is_empty() {
                return Err(Error::InvalidInput(
                    "only a real Git root can omit its comparison base".into(),
                ));
            }
            Ok(())
        })?;

        let attributes = format!("--attr-source={attribute_source}");
        let order_file = format!("diff.orderFile={NULL_DEVICE}");
        let rename_policy = if renames {
            "--find-copies=50%"
        } else {
            "--no-renames"
        };
        let output = self.object_view()?.git(&self.git).run(
            "read historical changes",
            &[
                attributes.as_str(),
                "-c",
                &order_file,
                "-c",
                "core.bigFileThreshold=16m",
                "diff-tree",
                "--stdin",
                "--root",
                "--always",
                "-m",
                "-r",
                "--raw",
                "--numstat",
                "--no-abbrev",
                "-z",
                "--no-ext-diff",
                "--no-textconv",
                "--no-color",
                "--no-relative",
                "--ignore-submodules=none",
                "--submodule=short",
                "--diff-algorithm=myers",
                "--no-indent-heuristic",
                rename_policy,
                "-l1000",
                "--",
            ],
            Input::Bytes(input),
            &[],
            |mut pipes| {
                read_bounded(
                    &mut pipes.output,
                    METADATA_LIMIT,
                    "analysis diff output bytes",
                )
            },
        )?;
        let parsed = decode(&comparisons, &output.value, || self.git.check_canceled())?;
        Ok(HistoryChanges {
            comparisons: parsed,
            raw: output.value,
            rename_detection_limited: renames
                && output
                    .stderr
                    .windows(RENAME_WARNING.len())
                    .any(|line| line == RENAME_WARNING),
        })
    }

    fn object_view(&self) -> Result<&ObjectView> {
        if let Some(view) = self.analysis_view.get() {
            return Ok(view);
        }
        let _ = self.analysis_view.set(ObjectView::new(self)?);
        self.analysis_view
            .get()
            .ok_or_else(|| Error::InvalidData("analysis object view initialization failed".into()))
    }
}

/// Decodes cached Git changes and checks that every comparison matches the request order.
pub fn decode_history_changes(
    comparisons: &[HistoryComparison],
    raw: &[u8],
) -> Result<Vec<Vec<FileChange>>> {
    decode(comparisons, raw, || Ok(()))
}

fn decode(
    comparisons: &[HistoryComparison],
    raw: &[u8],
    check_canceled: impl Fn() -> Result<()>,
) -> Result<Vec<Vec<FileChange>>> {
    check_limit(
        comparisons.len() as u64,
        BATCH_LIMIT,
        "analysis comparison batch",
    )?;
    check_limit(
        raw.len() as u64,
        METADATA_LIMIT,
        "analysis diff output bytes",
    )?;
    let mut fields = nul_fields(raw)?.peekable();
    let mut results = Vec::with_capacity(comparisons.len());
    for comparison in comparisons {
        check_canceled()?;
        let child = required(fields.next(), "analysis comparison commit")?;
        if child != comparison.commit.as_str().as_bytes() || !matches!(child.len(), 40 | 64) {
            return Err(Error::InvalidData(
                "unexpected analysis comparison commit".into(),
            ));
        }
        let changes = diff::parse_summary_fields(&mut fields)?;
        for change in &changes {
            for side in [&change.old, &change.new].into_iter().flatten() {
                let path = side.path.as_slice();
                check_limit(path.len() as u64, PATH_LIMIT, "analysis path bytes")?;
                if side.id.as_str().len() != child.len() || !valid_path(path) {
                    return Err(Error::InvalidData(
                        "invalid analysis path or object ID".into(),
                    ));
                }
            }
        }
        results.push(changes);
    }
    if fields.next().is_some() {
        return Err(Error::InvalidData(
            "unexpected trailing analysis records".into(),
        ));
    }
    Ok(results)
}

pub(crate) struct ObjectView {
    git_dir: TempDir,
    objects: PathBuf,
}

impl ObjectView {
    fn new(repo: &GitRepository) -> Result<Self> {
        let temp = std::env::temp_dir();
        let resolved_temp = temp.canonicalize()?;
        for directory in [&repo.git_dir, &repo.common_dir]
            .into_iter()
            .chain(repo.work_tree.as_ref())
        {
            if resolved_temp.starts_with(os_path(directory.as_slice())?.canonicalize()?) {
                return Err(Error::InvalidInput(
                    "analysis requires a temporary directory outside the repository".into(),
                ));
            }
        }
        let objects = os_path(repo.common_dir.as_slice())?.join("objects");
        let git_dir = tempfile::Builder::new()
            .prefix("repoverse-analysis-")
            .tempdir_in(temp)?;
        fs::create_dir(git_dir.path().join("refs"))?;
        fs::write(git_dir.path().join("HEAD"), b"ref: refs/heads/empty\n")?;
        let config = match repo.object_format.as_str() {
            "sha1" => "[core]\nrepositoryformatversion=0\nbare=true\n",
            "sha256" => {
                "[core]\nrepositoryformatversion=1\nbare=true\n[extensions]\nobjectFormat=sha256\n"
            }
            _ => return Err(Error::InvalidData("unknown analysis object format".into())),
        };
        fs::write(git_dir.path().join("config"), config)?;
        Ok(Self { git_dir, objects })
    }

    fn git(&self, git: &Git) -> Git {
        git.clone()
            .object_view(self.git_dir.path().to_path_buf(), self.objects.clone())
    }
}
