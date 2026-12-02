use std::{
    collections::BTreeMap,
    fs,
    path::{self, Path},
    sync::{Arc, OnceLock},
};

use repoverse_core::{
    Bytes, CodePage, CodeSnapshot, Commit, CommitPage, Diff, DiffOptions, Error, FileContent,
    GraphPage, Head, HistoryQuery, ObjectId, RefKind, Reference, Remote, Repository,
    RepositoryInfo, Result, Tree, TreeOptions,
};

use crate::{
    Cancellation, SnapshotHistory,
    analysis::ObjectView,
    batch, diff, history,
    process::{Git, METADATA_LIMIT, RECORD_LIMIT, oid, one_line, os_path, text},
    tree,
};

/// An opened Git directory and its worktree identity, if discovered from a worktree.
#[derive(Clone)]
pub struct GitRepository {
    pub(crate) git: Git,
    pub(crate) git_dir: Bytes,
    pub(crate) common_dir: Bytes,
    pub(crate) work_tree: Option<Bytes>,
    pub(crate) analysis_view: Arc<OnceLock<ObjectView>>,
    is_bare: bool,
    pub(crate) object_format: String,
}

impl GitRepository {
    /// Finds the enclosing repository for a directory. Accepts bare and linked worktrees.
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        Self::open_cancellable(path, Cancellation::default())
    }

    /// Opens a repository using a caller-controlled cancellation flag.
    pub fn open_cancellable(path: impl AsRef<Path>, cancel: Cancellation) -> Result<Self> {
        let path = path::absolute(path.as_ref())?;
        if !fs::metadata(&path).is_ok_and(|metadata| metadata.is_dir()) {
            return Err(Error::NotRepository {
                path,
                details: "directory is unavailable".into(),
            });
        }
        let git = Git::discover(path.clone())?.with_cancellation(cancel);
        let directory = git
            .capture(
                "discover repository",
                &["rev-parse", "--absolute-git-dir"],
                &[],
                RECORD_LIMIT,
            )
            .map_err(|error| match error {
                Error::Git { stderr, .. } => Error::NotRepository {
                    path,
                    details: stderr,
                },
                other => other,
            })?;
        let git_dir = one_line(&directory.value)?;
        let probe = git.capture(
            "inspect repository",
            &[
                "rev-parse",
                "--is-bare-repository",
                "--is-inside-work-tree",
                "--show-object-format",
                "--path-format=absolute",
                "--git-common-dir",
            ],
            &[],
            RECORD_LIMIT,
        )?;
        let mut fields = probe.value.splitn(4, |&byte| byte == b'\n');
        let is_bare = read_flag(fields.next())?;
        let inside_work_tree = read_flag(fields.next())?;
        let object_format = text(required(fields.next(), "object format")?)?.to_owned();
        let common_dir = one_line(required(fields.next(), "common directory")?)?;
        let work_tree = if inside_work_tree {
            let root = git.capture(
                "find worktree root",
                &["rev-parse", "--show-toplevel"],
                &[],
                RECORD_LIMIT,
            )?;
            Some(Bytes::from(one_line(&root.value)?))
        } else {
            None
        };
        let git = git.pin(os_path(git_dir)?);
        Ok(Self {
            git,
            git_dir: Bytes::from(git_dir),
            common_dir: Bytes::from(common_dir),
            work_tree,
            analysis_view: Arc::default(),
            is_bare,
            object_format,
        })
    }

    /// Returns an equivalent repository handle scoped to a new read task.
    pub fn with_cancellation(&self, cancel: Cancellation) -> Self {
        let mut copy = self.clone();
        copy.git = copy.git.with_cancellation(cancel);
        copy
    }

    /// Checks that the system Git supports the plumbing used by the backend.
    pub fn check_git(cancel: Cancellation) -> Result<String> {
        let git = Git::discover(std::env::current_dir()?)?.with_cancellation(cancel);
        let result = git.capture("check version", &["--version"], &[], 1024)?;
        let line = text(one_line(&result.value)?)?;
        let version = line.strip_prefix("git version ").unwrap_or(line);
        let mut components = version.split('.');
        let major = components
            .next()
            .and_then(|value| value.parse::<u32>().ok());
        let minor = components
            .next()
            .and_then(|value| value.parse::<u32>().ok());
        if major.zip(minor).is_none_or(|pair| pair < (2, 48)) {
            return Err(Error::GitVersion(version.into()));
        }
        Ok(version.into())
    }

    /// Reads a topological page from immutable, previously resolved commit IDs.
    pub fn snapshot_history(
        &self,
        tips: &[ObjectId],
        limit: usize,
        skip: usize,
    ) -> Result<SnapshotHistory> {
        history::snapshot_history(&self.git, tips, limit, skip)
    }

    /// Reads a single full commit by its object ID without walking its ancestry.
    pub fn commit(&self, id: &ObjectId) -> Result<Commit> {
        self.require_full_id(id)?;
        history::read_commit(&self.git, id)
    }

    /// Checks the types of up to 512 exact object IDs in a single cancellable Git batch.
    ///
    /// Values correspond to input order. Missing objects, non-commits and IDs
    /// in a different object format are reported as false.
    pub fn check_commit_objects(&self, ids: &[ObjectId]) -> Result<Vec<bool>> {
        crate::process::check_limit(ids.len() as u64, 512, "commit object checks")?;
        let mut found = vec![false; ids.len()];
        let (indices, expressions): (Vec<_>, Vec<_>) = ids
            .iter()
            .enumerate()
            .filter(|(_, id)| self.require_full_id(id).is_ok())
            .map(|(index, id)| (index, id.as_str().to_owned()))
            .unzip();
        let checked = batch::check_commits(&self.git, &expressions)?;
        for (index, result) in indices.into_iter().zip(checked) {
            found[index] = result.as_ref() == Some(&ids[index]);
        }
        Ok(found)
    }

    /// Finds one best common ancestor for two commits in the available history.
    pub fn merge_base(&self, left: &ObjectId, right: &ObjectId) -> Result<Option<ObjectId>> {
        self.require_full_id(left)?;
        self.require_full_id(right)?;
        let output = self.git.capture(
            "find common ancestor",
            &["merge-base", left.as_str(), right.as_str()],
            &[1],
            256,
        )?;
        if output.code == 1 {
            return Ok(None);
        }
        let id = oid(one_line(&output.value)?)?;
        self.require_full_id(&id)?;
        Ok(Some(id))
    }

    /// Reads the uncompressed size of a blob without requesting its contents.
    pub fn blob_size(&self, id: &ObjectId) -> Result<u64> {
        self.require_full_id(id)?;
        tree::blob_size(self, id)
    }

    /// Compares a root commit to the empty tree for the repository's hash format.
    pub fn diff_root(&self, to: &str, options: DiffOptions) -> Result<Diff> {
        self.diff_paths(None, to, options, &[])
    }

    /// Diffs immutable trees with literal paths, using the empty tree when no base is supplied.
    ///
    /// Pass both sides of a rename to retain Git's rename detection.
    pub fn diff_paths(
        &self,
        from: Option<&str>,
        to: &str,
        options: DiffOptions,
        paths: &[Bytes],
    ) -> Result<Diff> {
        if let Some(from) = from {
            return diff::compare(self, from, to, options, paths);
        }
        let empty = self.git.run(
            "resolve empty tree",
            &["hash-object", "-t", "tree", "--stdin"],
            crate::process::Input::Bytes(Vec::new()),
            &[],
            |mut pipes| crate::process::read_bounded(&mut pipes.output, 1024, "object ID"),
        )?;
        let id = oid(one_line(&empty.value)?)?;
        diff::compare(self, id.as_str(), to, options, paths)
    }

    pub(crate) fn require_full_id(&self, id: &ObjectId) -> Result<()> {
        let width = if self.object_format == "sha256" {
            64
        } else {
            40
        };
        if id.as_str().len() != width {
            return Err(Error::InvalidRevision(id.to_string()));
        }
        Ok(())
    }

    pub(crate) fn resolve_tree(&self, revision: &str) -> Result<ObjectId> {
        validate_revision(revision)?;
        // A colon can introduce a Git path or a message search. Appending a
        // peeling operator there could change the path or search expression.
        let tree = if revision.contains(':') {
            format!("{}^{{tree}}", self.resolve_object(revision, revision)?)
        } else {
            format!("{revision}^{{tree}}")
        };
        self.resolve_object(&tree, revision)
    }

    fn resolve_object(&self, expression: &str, revision: &str) -> Result<ObjectId> {
        let output = self.git.capture(
            "resolve revision",
            &[
                "rev-parse",
                "--verify",
                "--quiet",
                "--end-of-options",
                expression,
            ],
            &[1],
            RECORD_LIMIT,
        )?;
        if output.code == 1 {
            return Err(Error::InvalidRevision(revision.to_owned()));
        }
        oid(one_line(&output.value)?)
    }

    fn remotes(&self) -> Result<Vec<Remote>> {
        let output = self.git.capture(
            "read remotes",
            &[
                "config",
                "--no-includes",
                "--null",
                "--get-regexp",
                r"^remote\..*\.(url|pushurl)$",
            ],
            &[1],
            METADATA_LIMIT,
        )?;
        let mut remotes = BTreeMap::<&[u8], Remote>::new();
        for entry in nul_fields(&output.value)? {
            let (key, value) = split_once(entry, b'\n')
                .ok_or_else(|| Error::InvalidData("malformed remote configuration".into()))?;
            let (name, push) = key
                .strip_prefix(b"remote.")
                .and_then(|key| {
                    key.strip_suffix(b".pushurl")
                        .map(|name| (name, true))
                        .or_else(|| key.strip_suffix(b".url").map(|name| (name, false)))
                })
                .ok_or_else(|| Error::InvalidData("invalid remote configuration key".into()))?;
            let remote = remotes.entry(name).or_insert_with(|| Remote {
                name: Bytes::from(name),
                ..Remote::default()
            });
            if push {
                remote.push_urls.push(Bytes::from(value));
            } else {
                remote.fetch_urls.push(Bytes::from(value));
            }
        }
        Ok(remotes.into_values().collect())
    }
}

impl Repository for GitRepository {
    fn info(&self) -> Result<RepositoryInfo> {
        let shallow = self.git.capture(
            "check shallow history",
            &["rev-parse", "--is-shallow-repository"],
            &[],
            RECORD_LIMIT,
        )?;
        Ok(RepositoryInfo {
            git_dir: self.git_dir.clone(),
            common_dir: self.common_dir.clone(),
            work_tree: self.work_tree.clone(),
            is_bare: self.is_bare,
            is_shallow: read_flag(Some(one_line(&shallow.value)?))?,
            object_format: self.object_format.clone(),
            head: self.head()?,
            remotes: self.remotes()?,
        })
    }

    fn head(&self) -> Result<Head> {
        let symbolic = self.git.capture(
            "read symbolic HEAD",
            &["symbolic-ref", "--quiet", "HEAD"],
            &[1],
            RECORD_LIMIT,
        )?;
        let reference = if symbolic.code == 0 {
            Some(Bytes::from(one_line(&symbolic.value)?))
        } else {
            None
        };
        let target = self.git.capture(
            "read HEAD",
            &[
                "rev-parse",
                "--verify",
                "--quiet",
                "--end-of-options",
                "HEAD",
            ],
            &[1],
            RECORD_LIMIT,
        )?;
        match (target.code, reference) {
            (0, Some(reference)) => Ok(Head::Attached {
                reference,
                id: oid(one_line(&target.value)?)?,
            }),
            (0, None) => Ok(Head::Detached {
                id: oid(one_line(&target.value)?)?,
            }),
            (_, Some(reference)) => Ok(Head::Unborn { reference }),
            _ => Err(Error::InvalidData("detached HEAD has no object ID".into())),
        }
    }

    fn refs(&self) -> Result<Vec<Reference>> {
        let output = self.git.capture(
            "list references",
            &[
                "for-each-ref",
                "--sort=refname",
                "--format=%(objectname)%00%(refname)%00%(symref)",
            ],
            &[],
            METADATA_LIMIT,
        )?;
        let mut refs = Vec::new();
        if output.value.is_empty() {
            return Ok(Vec::new());
        }
        for line in one_line(&output.value)?.split(|&byte| byte == b'\n') {
            let mut fields = line.split(|&byte| byte == 0);
            let id = oid(required(fields.next(), "reference ID")?)?;
            let name = required(fields.next(), "reference name")?;
            let symbolic = required(fields.next(), "symbolic reference target")?;
            if fields.next().is_some() || name.is_empty() {
                return Err(Error::InvalidData("malformed reference".into()));
            }
            let kind = if name.starts_with(b"refs/heads/") {
                RefKind::LocalBranch
            } else if name.starts_with(b"refs/remotes/") {
                RefKind::RemoteBranch
            } else if name.starts_with(b"refs/tags/") {
                RefKind::Tag
            } else {
                RefKind::Other
            };
            refs.push(Reference {
                name: Bytes::from(name),
                kind,
                id,
                symbolic_target: (!symbolic.is_empty()).then(|| Bytes::from(symbolic)),
                commit_id: None,
            });
        }
        let ids: Vec<_> = refs
            .iter()
            .map(|reference| reference.id.to_string())
            .collect();
        for (reference, commit_id) in refs.iter_mut().zip(batch::check_commits(&self.git, &ids)?) {
            reference.commit_id = commit_id;
        }
        Ok(refs)
    }

    fn commits(&self, query: &HistoryQuery) -> Result<CommitPage> {
        history::commits(self, query)
    }

    fn graph(&self, query: &HistoryQuery) -> Result<GraphPage> {
        history::graph(self, query)
    }

    fn tree(&self, revision: &str, options: TreeOptions) -> Result<Tree> {
        tree::list(self, revision, options)
    }

    fn code_snapshot(&self, commit: &ObjectId) -> Result<CodeSnapshot> {
        let commit = self.commit(commit)?;
        Ok(CodeSnapshot {
            git_dir: self.git_dir.clone(),
            object_format: self.object_format.clone(),
            commit: commit.id,
            parents: commit.parents,
            root_tree: commit.tree,
        })
    }

    fn code_entries(
        &self,
        tree: &ObjectId,
        prefix: &[u8],
        recursive: bool,
        offset: usize,
        limit: usize,
    ) -> Result<CodePage> {
        crate::code::entries(self, tree, prefix, recursive, offset, limit)
    }

    fn read_file(&self, revision: &str, path: &[u8], max_bytes: u64) -> Result<FileContent> {
        tree::read(self, revision, path, max_bytes)
    }

    fn diff(&self, from: &str, to: &str, options: DiffOptions) -> Result<Diff> {
        diff::compare(self, from, to, options, &[])
    }
}

pub(crate) fn validate_revision(revision: &str) -> Result<()> {
    if revision.is_empty() || revision.contains('\0') || revision.len() > 4096 {
        return Err(Error::InvalidRevision(revision.to_owned()));
    }
    Ok(())
}

fn read_flag(value: Option<&[u8]>) -> Result<bool> {
    match value {
        Some(b"true") => Ok(true),
        Some(b"false") => Ok(false),
        _ => Err(Error::InvalidData("invalid repository flag".into())),
    }
}

pub(crate) fn required<'a>(value: Option<&'a [u8]>, field: &str) -> Result<&'a [u8]> {
    value.ok_or_else(|| Error::InvalidData(format!("missing {field}")))
}

pub(crate) fn split_once(bytes: &[u8], delimiter: u8) -> Option<(&[u8], &[u8])> {
    let offset = bytes.iter().position(|&byte| byte == delimiter)?;
    Some((&bytes[..offset], &bytes[offset + 1..]))
}

pub(crate) fn nul_fields(bytes: &[u8]) -> Result<impl Iterator<Item = &[u8]>> {
    if !bytes.is_empty() && !bytes.ends_with(&[0]) {
        return Err(Error::InvalidData(
            "unterminated NUL-delimited output".into(),
        ));
    }
    Ok(bytes
        .split_inclusive(|&byte| byte == 0)
        .map(|item| &item[..item.len() - 1]))
}
