use std::{
    collections::{BTreeSet, HashMap, HashSet},
    path::{Path, PathBuf},
    sync::Arc,
    time::{Duration, Instant},
};

use crate::index::{BATCH, IndexLocation, IndexStatus};
use repoverse_core::{
    Bytes, CommitGraph, Error, GraphReference, ObjectId, Reference, Repository, RepositoryInfo,
    Result,
};
use repoverse_git::{Cancellation, CommitSummary, GitRepository, HistoryOrder};
use repoverse_layout::{Layout, Position};

/// Open, history, topology and layout timing, measured on the worker.
#[derive(Clone, Debug, Default)]
pub struct Timings {
    /// Git version check, repository discovery and reference capture.
    pub open: Duration,
    /// Fixed-tip walk and batched reading of commit summaries.
    pub history: Duration,
    /// Time spent enumerating the fixed row order (zero on expansion).
    pub order: Duration,
    /// Construction and validation of the in-memory DAG.
    pub topology: Duration,
    /// Lane assignment, edge indexing and overview sampling.
    pub layout: Duration,
}

/// Sampled occupancy for overview rendering at extreme zoom-out.
pub struct Overview {
    /// Number of source rows represented by one vertical bin.
    pub rows_per_bin: usize,
    /// Number of lanes represented by one horizontal bin.
    pub lanes_per_bin: usize,
    /// Occupied bins in ascending row and lane order.
    pub marks: Vec<(usize, usize)>,
}

/// Immutable reference selection, loaded topology and navigation indexes.
pub struct Snapshot {
    /// Metadata of the selected worktree or bare repository.
    pub info: Arc<RepositoryInfo>,
    /// Fully resolved references at the time this session opened.
    pub refs: Arc<[Reference]>,
    /// Immutable traversal starting points in source order.
    pub tips: Arc<[ObjectId]>,
    /// Topology of the currently loaded history.
    pub graph: CommitGraph,
    /// Layout of the loaded graph.
    pub layout: Layout,
    /// Overview marks derived from the layout.
    pub overview: Overview,
    /// Durations of the stages that built this state.
    pub timings: Timings,
    /// Whether the fixed tips lead to additional history.
    pub has_more: bool,
    /// Folder through which the repository was opened.
    pub path: PathBuf,
    /// Version string reported by the system Git.
    pub git_version: String,
    /// Whether live references differ from this snapshot after the load.
    pub moved_during_load: bool,
    repository: GitRepository,
    summaries: HashMap<ObjectId, Arc<CommitSummary>>,
    pub(crate) order: Arc<HistoryOrder>,
    pub(crate) index: IndexLocation,
    /// Object index activity during this open or expansion.
    pub index_status: IndexStatus,
    labels: HashMap<ObjectId, Vec<Bytes>>,
}

impl Snapshot {
    pub(crate) fn open(
        path: &Path,
        index_root: Option<&Path>,
        limit: usize,
        cancel: Cancellation,
        progress: &impl Fn(u8),
    ) -> Result<Self> {
        progress(5);
        let started = Instant::now();
        let version = GitRepository::check_git(cancel.clone())?;
        let repository = GitRepository::open_cancellable(path, cancel.clone())?;
        let info = Arc::new(repository.info()?);
        let refs: Arc<[Reference]> = repository.refs()?.into();
        let mut seen = HashSet::new();
        let tips: Arc<[ObjectId]> = info
            .head
            .id()
            .into_iter()
            .chain(
                refs.iter()
                    .filter_map(|reference| reference.commit_id.as_ref()),
            )
            .filter(|id| seen.insert(*id))
            .cloned()
            .collect::<Vec<_>>()
            .into();
        let open = started.elapsed();
        let started = Instant::now();
        let order = Arc::new(repository.history_order(&tips, info.is_shallow)?);
        let order_time = started.elapsed();
        let index = IndexLocation::new(index_root, &info);
        let mut snapshot = Seed {
            index,
            order,
            order_time,
            info,
            refs,
            tips,
            path: path.to_owned(),
            version,
            open,
        }
        .load(repository, limit, None, cancel, progress)?;
        snapshot.moved_during_load = snapshot.refs_changed(&snapshot.repository)?;
        Ok(snapshot)
    }

    pub(crate) fn more(
        &self,
        limit: usize,
        cancel: Cancellation,
        progress: &impl Fn(u8),
    ) -> Result<Self> {
        if limit < self.graph.nodes().len() {
            return Err(Error::InvalidInput(
                "history expansion must keep existing rows".into(),
            ));
        }
        let mut next = Seed {
            order: self.order.clone(),
            index: self.index.clone(),
            order_time: Duration::ZERO,
            info: self.info.clone(),
            refs: self.refs.clone(),
            tips: self.tips.clone(),
            path: self.path.clone(),
            version: self.git_version.clone(),
            open: Duration::ZERO,
        }
        .load(
            self.repository.with_cancellation(cancel.clone()),
            limit,
            Some(self),
            cancel,
            progress,
        )?;
        if !next.layout.ids().starts_with(self.layout.ids()) {
            return Err(Error::InvalidData(
                "history prefix changed while loading more; refresh the repository".into(),
            ));
        }
        next.moved_during_load = next.refs_changed(&next.repository)?;
        Ok(next)
    }

    pub(crate) fn repository(&self, cancel: Cancellation) -> GitRepository {
        self.repository.with_cancellation(cancel)
    }

    pub(crate) fn refs_changed(&self, repository: &GitRepository) -> Result<bool> {
        Ok(repository.head()? != self.info.head || repository.refs()?.as_slice() != &*self.refs)
    }

    /// Number of searchable rows captured from the fixed tips.
    pub fn covered(&self) -> usize {
        self.order.covered
    }

    /// Whether the captured order covers every reachable commit.
    pub fn complete(&self) -> bool {
        !self.order.truncated
    }

    /// Looks up the bounded summary associated with a graph node.
    pub fn summary(&self, id: &ObjectId) -> Option<&CommitSummary> {
        self.summaries.get(id).map(Arc::as_ref)
    }

    /// Display names of references pointing directly to a commit.
    pub fn labels(&self, id: &ObjectId) -> Option<&[Bytes]> {
        self.labels.get(id).map(Vec::as_slice)
    }

    /// Resolves a full object ID, unique loaded SHA prefix, HEAD or reference name in this snapshot.
    pub fn resolve(&self, revision: &str) -> Result<ObjectId> {
        if revision == "HEAD" {
            return self
                .info
                .head
                .id()
                .cloned()
                .ok_or_else(|| Error::InvalidRevision(revision.into()));
        }
        let width = if self.info.object_format == "sha256" {
            64
        } else {
            40
        };
        if revision.len() == width && revision.bytes().all(|byte| byte.is_ascii_hexdigit()) {
            return revision.parse();
        }
        let reference = self
            .refs
            .iter()
            .filter(|entry| {
                let name = entry.name.as_slice();
                let short = [b"refs/heads/".as_slice(), b"refs/remotes/", b"refs/tags/"]
                    .iter()
                    .find_map(|prefix| name.strip_prefix(*prefix));
                name == revision.as_bytes() || short == Some(revision.as_bytes())
            })
            .filter_map(|entry| entry.commit_id.as_ref());
        let candidates: Vec<_> = reference.take(2).collect();
        if let [id] = candidates.as_slice() {
            return Ok((*id).clone());
        }
        if candidates.is_empty()
            && revision.len() >= 4
            && revision.bytes().all(|byte| byte.is_ascii_hexdigit())
        {
            let lower = revision.to_ascii_lowercase();
            let mut matches = self
                .layout
                .ids()
                .iter()
                .filter(|id| id.as_str().starts_with(&lower));
            if let Some(id) = matches.next()
                && matches.next().is_none()
            {
                return Ok(id.clone());
            }
        }
        Err(Error::InvalidRevision(revision.into()))
    }
}

struct Seed {
    order: Arc<HistoryOrder>,
    index: IndexLocation,
    order_time: Duration,
    info: Arc<RepositoryInfo>,
    refs: Arc<[Reference]>,
    tips: Arc<[ObjectId]>,
    path: PathBuf,
    version: String,
    open: Duration,
}

impl Seed {
    fn load(
        self,
        repository: GitRepository,
        limit: usize,
        previous: Option<&Snapshot>,
        cancel: Cancellation,
        progress: &impl Fn(u8),
    ) -> Result<Snapshot> {
        progress(18);
        let started = Instant::now();
        if !(1..=1_000_000).contains(&limit) {
            return Err(Error::InvalidInput(
                "history window must be between 1 and 1,000,000".into(),
            ));
        }
        let end = self.order.ids.len().min(limit);
        let has_more = end < self.order.ids.len();
        let mut nodes = Vec::with_capacity(end);
        let mut summaries = HashMap::with_capacity(end);
        if let Some(prior) = previous {
            for (i, node) in prior.graph.nodes().iter().enumerate() {
                if i % 1024 == 0 {
                    cancel.check()?;
                }
                nodes.push(node.clone());
                summaries.insert(node.id.clone(), prior.summaries[&node.id].clone());
            }
        }
        let mut index = self.index.open();
        if previous.is_none() {
            index.note_refs(&self.refs, self.info.head.id(), &cancel)?;
        }
        let start = nodes.len();
        for chunk in self.order.ids[start..end].chunks(BATCH) {
            let objects = index.read(&repository, chunk, &cancel)?;
            for (id, raw) in chunk.iter().zip(objects) {
                cancel.check()?;
                let (node, summary) = CommitSummary::from_raw(id.clone(), &raw)?;
                summaries.insert(id.clone(), Arc::new(summary));
                nodes.push(node);
            }
            progress(18 + (50 * (nodes.len() - start) / (end - start)) as u8);
        }
        let index_status = index.status();
        drop(index);
        let history_time = started.elapsed() + self.order_time;
        progress(68);
        let started = Instant::now();
        let mut refs: Vec<_> = self
            .refs
            .iter()
            .filter_map(|entry| {
                Some(GraphReference {
                    name: entry.name.clone(),
                    tip: entry.commit_id.as_ref()?.clone(),
                })
            })
            .collect();
        if let Some(id) = self.info.head.id() {
            refs.insert(
                0,
                GraphReference {
                    name: Bytes::from(b"HEAD".as_slice()),
                    tip: id.clone(),
                },
            );
        }
        let mut labels = HashMap::<_, Vec<_>>::new();
        for entry in &refs {
            labels
                .entry(entry.tip.clone())
                .or_default()
                .push(entry.name.clone());
        }
        let graph = CommitGraph::new_interruptible(nodes, refs, || cancel.check())?;
        let topology = started.elapsed();
        progress(83);
        let started = Instant::now();
        let layout =
            Layout::build_interruptible(&graph, || cancel.is_canceled()).ok_or(Error::Canceled)?;
        let overview = build_overview(&layout, &cancel)?;
        let layout_time = started.elapsed();
        progress(94);
        Ok(Snapshot {
            info: self.info,
            refs: self.refs,
            tips: self.tips,
            graph,
            layout,
            overview,
            summaries,
            labels,
            order: self.order,
            index: self.index,
            index_status,
            repository,
            path: self.path,
            git_version: self.version,
            has_more,
            moved_during_load: false,
            timings: Timings {
                open: self.open,
                history: history_time,
                order: self.order_time,
                topology,
                layout: layout_time,
            },
        })
    }
}

fn build_overview(layout: &Layout, cancel: &Cancellation) -> Result<Overview> {
    let rows_per_bin = layout.ids().len().div_ceil(220).max(1);
    let lanes_per_bin = layout.lanes().div_ceil(28).max(1);
    let mut marks = BTreeSet::new();
    for (row, id) in layout.ids().iter().enumerate() {
        if row % 1024 == 0 {
            cancel.check()?;
        }
        if let Some(Position { lane, .. }) = layout.position(id) {
            marks.insert((row / rows_per_bin, lane / lanes_per_bin));
        }
    }
    Ok(Overview {
        rows_per_bin,
        lanes_per_bin,
        marks: marks.into_iter().collect(),
    })
}
