use std::{
    collections::{HashMap, VecDeque},
    path::PathBuf,
    sync::{
        Arc, Mutex, Weak,
        atomic::{AtomicU8, Ordering},
        mpsc::{self, Receiver, Sender, SyncSender, TrySendError},
    },
    thread,
};

use repoverse_core::{
    Bytes, Commit, Diff, DiffOptions, Error, FileContent, ObjectId, Repository, Result, Tree,
    TreeOptions,
};
use repoverse_git::Cancellation;

use crate::code_world::{
    self, CodeCache, CodeFrame, CodePath, CodePathQuery, CodeSearch, CodeSearchQuery,
    CodeWorldQuery,
};
use crate::{
    CommitComparison, RelatedCommits, RelatedDirection, SliceQuery, SliceResult, Snapshot,
    SpatialOptions, SpatialScene, Timeline,
    analysis::{
        self, AnalyticsCache, AnalyticsPage, AnalyticsQuery, Lifecycle, LifecycleQuery, Scan,
    },
    comparison::compare_commits,
    index::IndexStatus,
    inspection::{InspectionCache, InspectionKey, InspectionPage, validate_path},
    related::select_related,
    search::{SearchFilters, SearchHit, search},
    slice::run_slice,
};

/// Monotonic identifier for one background task within an application instance.
pub type TaskId = u64;

/// Work slots. New requests cancel their predecessor in the same slot.
#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub enum TaskKind {
    Snapshot,
    /// A paged code city, including its temporal comparison.
    CodeWorld,
    /// A historical file search or exact raw path lookup.
    CodeSearch,
    /// A verified path for software evolution playback.
    CodePath,
    /// First-parent history of one exact file.
    FileLifecycle,
    /// Independently browsable version of a lifecycle event.
    LifecyclePreview,
    /// Directory and contributor analytics for a pinned version.
    RepositoryAnalytics,
    Inspector,
    Changes,
    /// Reads a bounded page from a selected commit's change hierarchy.
    Inspection,
    Tree,
    Preview,
    Diff,
    /// Compares two workspace commits without reading a patch.
    Comparison,
    /// Selects near ancestors or descendants in the loaded snapshot.
    Related,
    /// Checks exact workspace object IDs outside the loaded graph.
    WorkspaceAvailability,
    Refs,
    History,
    /// Clears disposable local indexes.
    Cache,
    Highlight,
    /// Builds a spatial scene from the active snapshot.
    Spatial,
    /// Evaluates a history slice over the active snapshot.
    Slice,
}

#[derive(Clone, Copy)]
enum Lane {
    Inspect,
    History,
    Layout,
    Code,
    FileSearch,
    Analysis,
}

impl TaskKind {
    fn lane(self) -> Lane {
        match self {
            Self::Snapshot | Self::History | Self::Cache | Self::CodePath => Lane::History,
            Self::CodeWorld => Lane::Code,
            Self::CodeSearch => Lane::FileSearch,
            Self::FileLifecycle | Self::RepositoryAnalytics => Lane::Analysis,
            Self::Spatial | Self::Slice | Self::Highlight | Self::Related => Lane::Layout,
            _ => Lane::Inspect,
        }
    }
}

/// Structured worker requests. Git paths and object IDs retain their original representation.
pub enum Request {
    Open(PathBuf, usize),
    /// Opens one exact code snapshot or compares two versions.
    CodeWorld(CodeWorldQuery),
    /// Finds historical files by path, extension and known size.
    CodeSearch(CodeSearchQuery),
    /// Locates an exact raw path and its directory page.
    CodeLocate(ObjectId, Bytes),
    /// Builds a sampled first-parent or explicit ancestor path.
    CodePath(CodePathQuery),
    /// Follows one path through first-parent history with Git rename detection.
    FileLifecycle(LifecycleQuery),
    /// Reads one event's bounded source preview without replacing the Files preview.
    LifecyclePreview {
        /// Full commit ID for this side of the event.
        tree: ObjectId,
        /// Full object ID of the historical blob or symlink.
        id: ObjectId,
        /// Raw path at the selected revision.
        path: Bytes,
    },
    /// Projects a bounded set of analytics for an exact Code World snapshot.
    RepositoryAnalytics(AnalyticsQuery),
    More(usize),
    Commit(ObjectId),
    Changes(Option<ObjectId>, ObjectId),
    /// Reads a page of immediate children under a raw Git path.
    Inspection {
        from: Option<ObjectId>,
        to: ObjectId,
        directory: Bytes,
        offset: usize,
    },
    /// Finds one exact byte path within the bounded inspection hierarchy.
    InspectionFocus {
        from: Option<ObjectId>,
        to: ObjectId,
        path: Bytes,
    },
    Tree(ObjectId),
    Preview {
        tree: ObjectId,
        id: ObjectId,
        path: Bytes,
    },
    Diff(Option<ObjectId>, ObjectId),
    /// Text comparison for the original old and new paths of a selected change.
    DiffPath {
        from: Option<ObjectId>,
        to: ObjectId,
        old: Bytes,
        new: Bytes,
    },
    /// Compares two fixed commit IDs, including their topological relationship.
    Comparison(ObjectId, ObjectId),
    /// Selects near ancestors or descendants within the given size limit.
    Related(ObjectId, RelatedDirection, usize),
    /// Checks whether workspace commit objects remain available in Git.
    WorkspaceAvailability(Vec<ObjectId>),
    CheckRefs,
    History {
        text: String,
        tip: Option<ObjectId>,
        offset: usize,
    },
    /// Fixed-snapshot search with optional author, committer, message, date and merge filters.
    Search {
        text: String,
        tip: Option<ObjectId>,
        offset: usize,
        filters: SearchFilters,
    },
    /// Clears this repository index, or every application index when true.
    ClearIndex(bool),
    Highlight(ObjectId),
    Trace(ObjectId),
    /// Walk loaded child links from one commit, including the starting commit.
    Descendants(ObjectId),
    /// Rebuilds the spatial layout using fixed repository data.
    Spatial(SpatialOptions),
    /// Evaluates combined history conditions in the worker.
    Slice(SliceQuery),
}

impl Request {
    /// Returns the cancellation slot for this query.
    pub fn kind(&self) -> TaskKind {
        match self {
            Self::CodeWorld(_) => TaskKind::CodeWorld,
            Self::CodeSearch(_) | Self::CodeLocate(..) => TaskKind::CodeSearch,
            Self::CodePath(_) => TaskKind::CodePath,
            Self::FileLifecycle(_) => TaskKind::FileLifecycle,
            Self::LifecyclePreview { .. } => TaskKind::LifecyclePreview,
            Self::RepositoryAnalytics(_) => TaskKind::RepositoryAnalytics,
            Self::Open(..) | Self::More(_) => TaskKind::Snapshot,
            Self::Commit(_) => TaskKind::Inspector,
            Self::Changes(..) => TaskKind::Changes,
            Self::Inspection { .. } | Self::InspectionFocus { .. } => TaskKind::Inspection,
            Self::Tree(_) => TaskKind::Tree,
            Self::Preview { .. } => TaskKind::Preview,
            Self::Diff(..) | Self::DiffPath { .. } => TaskKind::Diff,
            Self::Comparison(..) => TaskKind::Comparison,
            Self::Related(..) => TaskKind::Related,
            Self::WorkspaceAvailability(_) => TaskKind::WorkspaceAvailability,
            Self::CheckRefs => TaskKind::Refs,
            Self::History { .. } | Self::Search { .. } => TaskKind::History,
            Self::ClearIndex(_) => TaskKind::Cache,
            Self::Highlight(_) | Self::Trace(_) | Self::Descendants(_) => TaskKind::Highlight,
            Self::Spatial(_) => TaskKind::Spatial,
            Self::Slice(_) => TaskKind::Slice,
        }
    }
}

/// File size and optional content, after applying the preview limit.
pub struct Preview {
    /// Raw uncompressed blob length.
    pub size: u64,
    /// Historical bytes, present only within the preview limit.
    pub content: Option<FileContent>,
    /// LF-delimited lines in valid UTF-8 text without NUL, including a final unterminated line.
    pub text_lines: Option<usize>,
}

/// Data returned on the main thread from a completed request.
pub enum Payload {
    Snapshot(Arc<Snapshot>),
    /// One directory page with spatial lots and exact comparison metadata.
    CodeWorld(Box<CodeFrame>),
    /// A page of matching historical paths and their city coordinates.
    CodeSearch(CodeSearch),
    /// Verified and optionally sampled ancestry in playback order.
    CodePath(CodePath),
    /// Actual file changes, including their full raw sides.
    FileLifecycle(Box<Lifecycle>),
    /// Directory and contributor aggregates with explicit history coverage.
    RepositoryAnalytics(Box<AnalyticsPage>),
    Commit(Arc<Commit>),
    Diff(Arc<Diff>),
    /// Only the files and directory descriptors needed for the visible page.
    Inspection(InspectionPage),
    /// Comparison metadata and a bounded Git change preview.
    Comparison(Box<CommitComparison>),
    /// Nearest loaded commits within the selection limit.
    Related(RelatedCommits),
    /// Checked full IDs and corresponding availability, in input order.
    WorkspaceAvailability(Vec<(ObjectId, bool)>),
    Tree(Arc<Tree>),
    Preview(Arc<Preview>),
    RefsChanged(bool),
    History {
        entries: Vec<SearchHit>,
        has_more: bool,
    },
    /// Index management action completed.
    Cache(IndexStatus),
    Highlight(Vec<usize>),
    /// Spatial scene and shared timeline indexes.
    Spatial(Arc<SpatialScene>),
    /// Rows that match the current history slice, with statistics.
    Slice(SliceResult),
}

/// Result from a still-current request. Superseded results are discarded.
pub struct Event {
    pub id: TaskId,
    pub kind: TaskKind,
    pub result: Result<Payload>,
}

struct Job {
    reply: Sender<Finished>,
    index_root: Option<PathBuf>,
    id: TaskId,
    epoch: u64,
    request: Request,
    snapshot: Option<Arc<Snapshot>>,
    cancel: Cancellation,
    progress: Arc<AtomicU8>,
    cache: Arc<Mutex<Cache>>,
}

struct Finished {
    id: TaskId,
    epoch: u64,
    kind: TaskKind,
    result: Result<Payload>,
}

struct Running {
    id: TaskId,
    cancel: Cancellation,
    progress: Arc<AtomicU8>,
}

/// Bounded history, inspection, and layout workers with latest-request tracking.
pub struct TaskHub {
    index_root: Option<PathBuf>,
    senders: Vec<SyncSender<Job>>,
    workers: Vec<thread::JoinHandle<()>>,
    reply: Sender<Finished>,
    receive: Receiver<Finished>,
    running: HashMap<TaskKind, Running>,
    next_id: TaskId,
    epoch: u64,
    snapshot: Option<Arc<Snapshot>>,
    scene: Option<Arc<SpatialScene>>,
    backlog: VecDeque<Job>,
    caches: [Arc<Mutex<Cache>>; 6],
    reclaimer: Reclaimer,
}

impl TaskHub {
    /// Starts the query workers. They exchange Rust data with the main thread.
    pub fn new() -> Result<Self> {
        Self::with_index_directory(crate::index::default_root())
    }

    /// Starts a worker with its own dedicated cache directory, or in memory-only mode.
    pub fn with_index_directory(index_root: Option<PathBuf>) -> Result<Self> {
        let (reply, receive) = mpsc::channel();
        let mut senders = Vec::new();
        let mut workers = Vec::new();
        for name in [
            "repoverse-inspect",
            "repoverse-history",
            "repoverse-layout",
            "repoverse-code",
            "repoverse-file-search",
            "repoverse-analysis",
        ] {
            let (send, jobs) = mpsc::sync_channel::<Job>(1);
            let worker = thread::Builder::new().name(name.into()).spawn(move || {
                while let Ok(job) = jobs.recv() {
                    let kind = job.request.kind();
                    // Caches belong to one lane and epoch. A large layout or
                    // index search cannot hold the inspector's cache lock.
                    let result = job
                        .cache
                        .lock()
                        .map_err(|_| {
                            Error::InvalidData("repository query cache is unavailable".into())
                        })
                        .and_then(|mut cache| execute(&job, &mut cache));
                    // A closed epoch has its own abandoned result channel.
                    // A late result is destroyed here if the receiver has gone.
                    let _ = job.reply.send(Finished {
                        id: job.id,
                        epoch: job.epoch,
                        kind,
                        result,
                    });
                }
            })?;
            senders.push(send);
            workers.push(worker);
        }
        Ok(Self {
            index_root,
            senders,
            workers,
            reply,
            receive,
            running: HashMap::new(),
            next_id: 1,
            epoch: 0,
            snapshot: None,
            scene: None,
            backlog: VecDeque::new(),
            caches: Default::default(),
            reclaimer: Reclaimer::new()?,
        })
    }

    /// Enqueues work without blocking. Opening a repository invalidates every prior request.
    pub fn submit(&mut self, request: Request) -> TaskId {
        if matches!(request, Request::Open(..)) {
            self.clear();
        }
        if matches!(request, Request::ClearIndex(_)) {
            self.cancel_kind(TaskKind::FileLifecycle);
            self.cancel_kind(TaskKind::RepositoryAnalytics);
            self.reclaimer
                .retire(std::mem::take(&mut self.caches[Lane::Analysis as usize]));
        }
        let kind = request.kind();
        self.cancel_kind(kind);
        let id = self.next_id;
        self.next_id += 1;
        let cancel = Cancellation::default();
        let progress = Arc::new(AtomicU8::new(0));
        self.running.insert(
            kind,
            Running {
                id,
                cancel: cancel.clone(),
                progress: progress.clone(),
            },
        );
        self.backlog.push_back(Job {
            reply: self.reply.clone(),
            index_root: self.index_root.clone(),
            id,
            epoch: self.epoch,
            request,
            snapshot: self.snapshot.clone(),
            cancel,
            progress,
            cache: self.caches[kind.lane() as usize].clone(),
        });
        self.flush();
        id
    }

    /// Requests cancellation by task ID. The still-current task reports cancellation.
    pub fn cancel(&self, id: TaskId) {
        if let Some(task) = self.running.values().find(|task| task.id == id) {
            task.cancel.cancel();
        }
    }

    /// Invalidates a slot when its associated view or arguments change.
    pub fn cancel_kind(&mut self, kind: TaskKind) {
        if let Some(task) = self.running.remove(&kind) {
            task.cancel.cancel();
            if let Some(index) = self.backlog.iter().position(|job| job.id == task.id) {
                self.reclaimer.retire(self.backlog.remove(index));
            }
        }
    }

    /// Cancels all work and releases the current repository.
    pub fn clear(&mut self) {
        for task in self.running.drain().map(|(_, task)| task) {
            task.cancel.cancel();
        }
        let (reply, receive) = mpsc::channel();
        self.reply = reply;
        // Taking the old receiver also releases completed results if the UI
        // closes the repository and never polls the old epoch again.
        self.reclaimer.retire((
            std::mem::replace(&mut self.receive, receive),
            std::mem::take(&mut self.backlog),
            self.snapshot.take(),
            self.scene.take(),
            std::mem::take(&mut self.caches),
        ));
        self.epoch += 1;
    }

    /// Polls the worker and installs any current snapshot result.
    pub fn poll(&mut self) -> Option<Event> {
        self.flush();
        while let Ok(finished) = self.receive.try_recv() {
            if finished.epoch != self.epoch
                || self
                    .running
                    .get(&finished.kind)
                    .is_none_or(|task| task.id != finished.id)
            {
                self.reclaimer.retire(finished);
                continue;
            }
            let canceled = self
                .running
                .remove(&finished.kind)
                .is_some_and(|task| task.cancel.is_canceled());
            let result = if canceled {
                self.reclaimer.retire(finished.result);
                Err(Error::Canceled)
            } else {
                finished.result
            };
            match &result {
                Ok(Payload::Snapshot(snapshot)) => {
                    self.reclaimer
                        .retire((self.snapshot.replace(snapshot.clone()), self.scene.take()));
                    self.cancel_kind(TaskKind::Spatial);
                    self.cancel_kind(TaskKind::Slice);
                }
                Ok(Payload::Spatial(scene)) => {
                    self.reclaimer.retire(self.scene.replace(scene.clone()))
                }
                _ => (),
            }
            return Some(Event {
                id: finished.id,
                kind: finished.kind,
                result,
            });
        }
        None
    }

    /// The last completed snapshot for the active repository.
    pub fn snapshot(&self) -> Option<&Snapshot> {
        self.snapshot.as_deref()
    }

    /// Spatial index matching the last installed layout of the current snapshot.
    pub fn spatial_scene(&self) -> Option<&SpatialScene> {
        self.scene.as_deref()
    }

    /// Last published progress milestone, from 0 to 100.
    pub fn progress(&self, id: TaskId) -> Option<u8> {
        self.running
            .values()
            .find(|task| task.id == id)
            .map(|task| task.progress.load(Ordering::Relaxed))
    }

    fn flush(&mut self) {
        // A full history lane must not hold an inspector or pointer-driven
        // selection behind it. Try every pending slot at most once per poll.
        for _ in 0..self.backlog.len() {
            let job = self.backlog.pop_front().expect("pending slot");
            let lane = job.request.kind().lane();
            match self.senders[lane as usize].try_send(job) {
                Ok(()) => (),
                Err(TrySendError::Full(job)) => {
                    self.backlog.push_back(job);
                }
                Err(TrySendError::Disconnected(job)) => {
                    self.running.remove(&job.request.kind());
                    self.reclaimer.retire(job);
                }
            }
        }
    }
}

// Dropping a million-row graph frees many individually allocated records.
// Only send Rust-owned values here; scene tree objects stay on the main thread.
struct Reclaimer {
    send: Option<Sender<Box<dyn Send>>>,
    worker: Option<thread::JoinHandle<()>>,
}

impl Reclaimer {
    fn new() -> Result<Self> {
        let (send, items) = mpsc::channel::<Box<dyn Send>>();
        let worker = thread::Builder::new()
            .name("repoverse-release".into())
            .spawn(move || {
                for item in items {
                    drop(item);
                }
            })?;
        Ok(Self {
            send: Some(send),
            worker: Some(worker),
        })
    }

    fn retire(&self, item: impl Send + 'static) {
        if let Some(send) = &self.send {
            let _ = send.send(Box::new(item));
        }
    }
}

impl Drop for Reclaimer {
    fn drop(&mut self) {
        self.send.take();
        if self
            .worker
            .take()
            .is_some_and(|worker| worker.join().is_err())
        {
            eprintln!("RepoVerse background release worker stopped unexpectedly");
        }
    }
}

impl Drop for TaskHub {
    fn drop(&mut self) {
        self.clear();
        self.senders.clear();
        // GDExtension can be unloaded immediately after the last bridge drops.
        for worker in self.workers.drain(..) {
            if worker.join().is_err() {
                eprintln!("RepoVerse query worker stopped unexpectedly");
            }
        }
    }
}

#[derive(Default)]
struct Cache {
    code: CodeCache,
    analytics: AnalyticsCache,
    commits: VecDeque<(ObjectId, Arc<Commit>)>,
    inspection: InspectionCache,
    timeline: Option<(Weak<Snapshot>, Arc<Timeline>)>,
}

fn execute(job: &Job, cache: &mut Cache) -> Result<Payload> {
    let progress = |value| job.progress.store(value, Ordering::Relaxed);
    let cancel = &job.cancel;
    cancel.check()?;
    if let Request::Open(path, limit) = &job.request {
        return Snapshot::open(
            path,
            job.index_root.as_deref(),
            *limit,
            cancel.clone(),
            &progress,
        )
        .map(|snapshot| Payload::Snapshot(Arc::new(snapshot)));
    }
    let snapshot = job
        .snapshot
        .as_ref()
        .ok_or_else(|| Error::InvalidInput("open a repository first".into()))?;
    let repository = snapshot.repository(cancel.clone());
    progress(12);
    let result = match &job.request {
        Request::Open(..) => unreachable!(),
        Request::CodeWorld(q) => Payload::CodeWorld(Box::new(cache.code.frame(
            &repository,
            q,
            &snapshot.index,
            cancel,
            &progress,
        )?)),
        Request::CodeSearch(q) => Payload::CodeSearch(cache.code.search(&repository, q, cancel)?),
        Request::CodeLocate(id, path) => {
            Payload::CodeSearch(cache.code.locate(&repository, id, path, cancel)?)
        }
        Request::CodePath(q) => {
            Payload::CodePath(code_world::build_path(snapshot, &repository, q, cancel)?)
        }
        Request::FileLifecycle(q) => Payload::FileLifecycle(Box::new(analysis::trace(
            &Scan {
                snapshot,
                repo: &repository,
                cancel,
                progress: &progress,
            },
            q,
        )?)),
        Request::RepositoryAnalytics(q) => {
            Payload::RepositoryAnalytics(Box::new(cache.analytics.page(
                &Scan {
                    snapshot,
                    repo: &repository,
                    cancel,
                    progress: &progress,
                },
                q,
            )?))
        }
        Request::More(limit) => Payload::Snapshot(Arc::new(snapshot.more(
            *limit,
            cancel.clone(),
            &progress,
        )?)),
        Request::Commit(id) => {
            let commit = if let Some(index) = cache.commits.iter().position(|(key, _)| key == id) {
                cache.commits.remove(index).expect("cached commit").1
            } else {
                Arc::new(repository.commit(id)?)
            };
            if commit.message.as_slice().len() <= 64 * 1024
                && commit.author.name.as_slice().len() <= 1024
                && commit.committer.name.as_slice().len() <= 1024
                && commit.author.email.as_slice().len() <= 1024
                && commit.committer.email.as_slice().len() <= 1024
                && commit.parents.len() <= 128
                && commit
                    .encoding
                    .as_ref()
                    .is_none_or(|encoding| encoding.as_slice().len() <= 128)
            {
                cache.commits.push_back((id.clone(), commit.clone()));
                if cache.commits.len() > 32 {
                    cache.commits.pop_front();
                }
            }
            Payload::Commit(commit)
        }
        Request::Changes(from, to) => Payload::Diff(cache.inspection.regular_summary(
            InspectionKey(from.clone(), to.clone()),
            || {
                repository.diff_paths(
                    from.as_ref().map(ObjectId::as_str),
                    to.as_str(),
                    DiffOptions { patch: false },
                    &[],
                )
            },
        )?),
        Request::Inspection {
            from,
            to,
            directory,
            ..
        }
        | Request::InspectionFocus {
            from,
            to,
            path: directory,
        } => {
            let key = InspectionKey(from.clone(), to.clone());
            if !cache.inspection.contains(&key) {
                let commit = match cache.commits.iter().find(|(id, _)| id == to) {
                    Some((_, commit)) => commit.clone(),
                    None => Arc::new(repository.commit(to)?),
                };
                if match from {
                    Some(parent) => !commit.parents.contains(parent),
                    None => !commit.parents.is_empty(),
                } {
                    return Err(Error::InvalidInput("choose a parent of this commit".into()));
                }
            }
            let offset = match job.request {
                Request::Inspection { offset, .. } => Some(offset),
                _ => None,
            };
            Payload::Inspection(cache.inspection.page(
                key,
                directory.clone(),
                offset,
                || {
                    repository.diff_paths(
                        from.as_ref().map(ObjectId::as_str),
                        to.as_str(),
                        DiffOptions { patch: false },
                        &[],
                    )
                },
                cancel,
                progress,
            )?)
        }
        Request::Diff(from, to) => Payload::Diff(Arc::new(repository.diff_paths(
            from.as_ref().map(ObjectId::as_str),
            to.as_str(),
            DiffOptions { patch: true },
            &[],
        )?)),
        Request::DiffPath { from, to, old, new } => {
            let mut paths = vec![old.clone(), new.clone()];
            paths.retain(|path| !path.as_slice().is_empty());
            paths.dedup();
            for path in &paths {
                validate_path(path)?;
            }
            if paths.is_empty() {
                return Err(Error::InvalidInput("select a file change first".into()));
            }
            // Git for Windows receives arguments through UTF-16. The full
            // comparison can still be matched against original byte paths.
            if cfg!(windows)
                && paths.iter().any(|path| {
                    path.as_slice().len() > 8192
                        || path.as_slice().contains(&b'\\')
                        || std::str::from_utf8(path.as_slice()).is_err()
                })
            {
                paths.clear();
            }
            Payload::Diff(Arc::new(repository.diff_paths(
                from.as_ref().map(ObjectId::as_str),
                to.as_str(),
                DiffOptions { patch: true },
                &paths,
            )?))
        }
        Request::Tree(id) => Payload::Tree(Arc::new(
            repository.tree(id.as_str(), TreeOptions::default())?,
        )),
        Request::Comparison(from, to) => Payload::Comparison(Box::new(compare_commits(
            &repository,
            from,
            to,
            snapshot.info.is_shallow,
            cancel,
            &progress,
        )?)),
        Request::Related(seed, direction, limit) => {
            Payload::Related(select_related(snapshot, seed, *direction, *limit, cancel)?)
        }
        Request::WorkspaceAvailability(ids) => {
            let available = repository.check_commit_objects(ids)?;
            Payload::WorkspaceAvailability(ids.iter().cloned().zip(available).collect())
        }
        Request::Preview { tree, id, path } | Request::LifecyclePreview { tree, id, path } => {
            let size = repository.blob_size(id)?;
            progress(45);
            let content = (size <= 512 * 1024)
                .then(|| repository.read_file(tree.as_str(), path.as_slice(), 512 * 1024))
                .transpose()?;
            if content.as_ref().is_some_and(|file| file.id != *id) {
                return Err(Error::InvalidInput(
                    "preview object does not match the historical path".into(),
                ));
            }
            let text_lines = content.as_ref().and_then(|file| {
                let raw = file.content.as_slice();
                if raw.contains(&0) {
                    return None;
                }
                std::str::from_utf8(raw)
                    .ok()
                    .map(|text| text.lines().count())
            });
            Payload::Preview(Arc::new(Preview {
                size,
                content,
                text_lines,
            }))
        }
        Request::CheckRefs => Payload::RefsChanged(snapshot.refs_changed(&repository)?),
        Request::History { text, tip, offset } => {
            let (entries, has_more) = search(
                snapshot,
                text,
                tip.as_ref(),
                *offset,
                &SearchFilters::default(),
                cancel,
            )?;
            Payload::History { entries, has_more }
        }
        Request::Search {
            text,
            tip,
            offset,
            filters,
        } => {
            let (entries, has_more) =
                search(snapshot, text, tip.as_ref(), *offset, filters, cancel)?;
            Payload::History { entries, has_more }
        }
        Request::ClearIndex(all) => Payload::Cache(snapshot.index.clear(*all)?),
        Request::Highlight(tip) => Payload::Highlight(
            reachable(snapshot, tip, cancel)?
                .into_iter()
                .enumerate()
                .filter_map(|(row, selected)| selected.then_some(row))
                .collect(),
        ),
        Request::Trace(tip) | Request::Descendants(tip) => {
            let mut marks = if matches!(job.request, Request::Trace(_)) {
                reachable(snapshot, tip, cancel)?
            } else {
                vec![false; snapshot.layout.ids().len()]
            };
            if let Some(position) = snapshot.layout.position(tip) {
                marks[position.row] = true;
            }
            let mut pending = snapshot.graph.children(tip).to_vec();
            while let Some(id) = pending.pop() {
                cancel.check()?;
                // A shallow root has no traversable edge to its raw parent,
                // even when a separate reference makes both objects available.
                if snapshot.order.shallow_roots.contains(&id) {
                    continue;
                }
                if let Some(position) = snapshot.layout.position(&id)
                    && !marks[position.row]
                {
                    marks[position.row] = true;
                    pending.extend_from_slice(snapshot.graph.children(&id));
                }
            }
            Payload::Highlight(
                marks
                    .into_iter()
                    .enumerate()
                    .filter_map(|(row, selected)| selected.then_some(row))
                    .collect(),
            )
        }
        Request::Spatial(options) => {
            let timeline = match &cache.timeline {
                Some((source, timeline)) if source.ptr_eq(&Arc::downgrade(snapshot)) => {
                    timeline.clone()
                }
                _ => {
                    let timeline = Arc::new(Timeline::build(snapshot, cancel)?);
                    cache.timeline = Some((Arc::downgrade(snapshot), timeline.clone()));
                    timeline
                }
            };
            progress(45);
            Payload::Spatial(Arc::new(SpatialScene::build(
                snapshot, *options, timeline, cancel,
            )?))
        }
        Request::Slice(query) => Payload::Slice(run_slice(snapshot, query, cancel)?),
    };
    cancel.check()?;
    progress(100);
    Ok(result)
}

pub(crate) fn reachable(
    snapshot: &Snapshot,
    tip: &ObjectId,
    cancel: &Cancellation,
) -> Result<Vec<bool>> {
    let mut marks = vec![false; snapshot.layout.ids().len()];
    let mut stack = vec![tip];
    while let Some(id) = stack.pop() {
        cancel.check()?;
        if let Some(pos) = snapshot.layout.position(id)
            && !marks[pos.row]
        {
            marks[pos.row] = true;
            if !snapshot.order.shallow_roots.contains(id) {
                stack.extend(snapshot.graph.parents(id).unwrap_or_default());
            }
        }
    }
    Ok(marks)
}

#[cfg(test)]
mod release_tests {
    use super::*;
    use std::time::Duration;

    struct ThreadProbe(Sender<Option<String>>);
    impl Drop for ThreadProbe {
        fn drop(&mut self) {
            self.0
                .send(thread::current().name().map(str::to_owned))
                .unwrap();
        }
    }

    #[test]
    fn close_discards_unpolled_and_late_results_without_another_ui_poll() {
        let mut hub = TaskHub::with_index_directory(None).unwrap();
        let old_reply = hub.reply.clone();
        let tree = Arc::new(Tree {
            id: "0123456789abcdef0123456789abcdef01234567".parse().unwrap(),
            entries: vec![],
        });
        let weak = Arc::downgrade(&tree);
        old_reply
            .send(Finished {
                id: 1,
                epoch: hub.epoch,
                kind: TaskKind::Tree,
                result: Ok(Payload::Tree(tree)),
            })
            .ok()
            .unwrap();
        hub.clear();
        let (send, receive) = mpsc::channel();
        // A sentinel behind the old receiver observes its destruction, even if
        // a previous worker still owns a sender for that epoch.
        hub.reclaimer.retire(ThreadProbe(send));
        assert_eq!(
            receive
                .recv_timeout(Duration::from_secs(5))
                .unwrap()
                .as_deref(),
            Some("repoverse-release")
        );
        assert!(weak.upgrade().is_none());
        assert!(
            old_reply
                .send(Finished {
                    id: 2,
                    epoch: 0,
                    kind: TaskKind::Tree,
                    result: Err(Error::Canceled)
                })
                .is_err()
        );
    }
}
