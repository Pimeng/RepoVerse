//! Measures real fixed-snapshot analysis without emitting repository paths or identities.

use std::{
    env,
    path::Path,
    thread,
    time::{Duration, Instant},
};

use repoverse_application::{
    Payload, Request, TaskHub, TaskId,
    analysis::{AnalysisCoverage, AnalysisRange, AnalyticsQuery, LifecycleQuery},
};
use repoverse_core::{Bytes, Error, ObjectId, Result};
use repoverse_git::{GitRepository, HistoryComparison};
use serde_json::{Value, json};

const OPEN_WINDOW: usize = 256;
const BACKEND_BATCH: usize = 4096;
const MILLION: usize = 1_000_000;
const DEADLINE: Duration = Duration::from_secs(300);

fn ms(duration: Duration) -> f64 {
    (duration.as_secs_f64() * 1_000_000.0).round() / 1000.0
}

fn wait(hub: &mut TaskHub, id: TaskId) -> Result<Payload> {
    let start = Instant::now();
    loop {
        if let Some(event) = hub.poll() {
            assert_eq!(event.id, id);
            return event.result;
        }
        if start.elapsed() > DEADLINE {
            hub.cancel(id);
            return Err(Error::Timeout {
                operation: "analysis profile task",
                seconds: DEADLINE.as_secs(),
            });
        }
        thread::sleep(Duration::from_millis(1));
    }
}

fn timed(hub: &mut TaskHub, request: Request) -> Result<(Payload, f64)> {
    let start = Instant::now();
    let id = hub.submit(request);
    let payload = wait(hub, id)?;
    Ok((payload, ms(start.elapsed())))
}

fn coverage(value: &AnalysisCoverage) -> Value {
    json!({
        "boundary": format!("{:?}", value.boundary),
        "complete": value.complete(),
        "oldest": value.oldest,
        "comparisons": value.scanned,
        "changes": value.scanned_changes,
        "rename_detection_limited": value.rename_detection_limited,
        "git_diff_batches": value.git_batches,
        "sqlite_hits": value.cache_hits,
        "sqlite_file_bytes": value.cache_bytes,
        "aggregation_reused": value.reused,
    })
}

fn backend(path: &Path, commit: &ObjectId) -> Result<Value> {
    let repo = GitRepository::open(path)?;
    let start = Instant::now();
    let commits = repo.analysis_first_parent_path(commit, MILLION)?;
    let walk = start.elapsed();
    let mut metadata = Duration::ZERO;
    let mut diffs = Duration::ZERO;
    let mut raw_bytes = 0;
    let mut changes = 0;
    let mut comparisons = 0;
    let mut diff_batches = 0;
    let mut root_checks = 0;
    let mut rename_detection_limited = false;
    let mut reached_root = false;
    for (batch, ids) in commits.chunks(BACKEND_BATCH).enumerate() {
        let stage = Instant::now();
        let records = repo.analysis_commits(ids.to_vec())?;
        metadata += stage.elapsed();
        let mut edges = Vec::with_capacity(records.len());
        for (position, record) in records.into_iter().enumerate() {
            let parent = record.parents.first().cloned();
            if parent.as_ref() != commits.get(batch * BACKEND_BATCH + position + 1) {
                break;
            }
            reached_root |= parent.is_none();
            root_checks += usize::from(parent.is_none());
            edges.push(HistoryComparison {
                commit: record.id,
                parent,
            });
        }
        if edges.is_empty() {
            continue;
        }
        let stage = Instant::now();
        comparisons += edges.len();
        let result = repo.history_changes(commit, edges, true)?;
        diffs += stage.elapsed();
        diff_batches += 1;
        rename_detection_limited |= result.rename_detection_limited;
        raw_bytes += result.raw.len();
        changes += result.comparisons.iter().map(Vec::len).sum::<usize>();
    }
    let metadata_batches = commits.len().div_ceil(BACKEND_BATCH);
    let wall = start.elapsed();
    Ok(json!({
        "anchor": commit, "batch_commits": BACKEND_BATCH,
        "path_commits": commits.len(), "compared_commits": comparisons,
        "reached_root": reached_root, "rename_detection_limited": rename_detection_limited,
        "file_changes": changes, "raw_diff_bytes": raw_bytes,
        "commands": {
            "rev_list": 1, "cat_file": metadata_batches + root_checks, "diff_tree": diff_batches,
            "total_after_open": 1 + metadata_batches + root_checks + diff_batches,
        },
        "timings_ms": {"walk": ms(walk), "metadata": ms(metadata), "diffs": ms(diffs), "total": ms(wall)},
        "comparisons_per_second": comparisons as f64 / wall.as_secs_f64(),
    }))
}

fn analytics(hub: &mut TaskHub, commit: &ObjectId, directory: &[u8]) -> Result<Value> {
    let (payload, elapsed) = timed(hub, query(commit, directory))?;
    let Payload::RepositoryAnalytics(page) = payload else {
        unreachable!()
    };
    Ok(json!({
        "ms": elapsed, "entries": page.entries.len(), "total_entries": page.total,
        "authors": page.author_count, "committers": page.committer_count,
        "coverage": coverage(&page.coverage),
    }))
}

fn query(commit: &ObjectId, directory: &[u8]) -> Request {
    Request::RepositoryAnalytics(AnalyticsQuery {
        commit: commit.clone(),
        directory: Bytes::from(directory),
        offset: 0,
        limit: 1024,
        range: AnalysisRange::All,
    })
}

fn open(hub: &mut TaskHub, repo: &Path) -> Result<(usize, f64, u64)> {
    let (payload, elapsed) = timed(hub, Request::Open(repo.into(), OPEN_WINDOW))?;
    let Payload::Snapshot(snapshot) = payload else {
        unreachable!()
    };
    Ok((snapshot.covered(), elapsed, snapshot.index_status.bytes))
}

fn lifecycle(hub: &mut TaskHub, commit: &ObjectId, file: &[u8]) -> Result<Value> {
    let (payload, elapsed) = timed(
        hub,
        Request::FileLifecycle(LifecycleQuery {
            commit: commit.clone(),
            path: Bytes::from(file),
        }),
    )?;
    let Payload::FileLifecycle(trace) = payload else {
        unreachable!()
    };
    Ok(json!({
        "ms": elapsed, "events": trace.events.len(),
        "selected_size_bytes": trace.selected.size, "coverage": coverage(&trace.coverage),
    }))
}

fn cancel(hub: &mut TaskHub, commit: &ObjectId) -> Result<Value> {
    let id = hub.submit(query(commit, &[]));
    let start = Instant::now();
    let mut latest = 0;
    while start.elapsed() < DEADLINE {
        if let Some(progress) = hub.progress(id) {
            latest = latest.max(progress);
        }
        if let Some(event) = hub.poll() {
            assert_eq!(event.id, id);
            event.result?;
            return Ok(json!({"finished_before_cancel": true, "latest_progress": latest}));
        }
        // The route and snapshot are prepared. The worker has entered history scanning,
        // so this measures a live cancellation rather than an unstarted queue item.
        if latest >= 20 {
            let request = Instant::now();
            hub.cancel(id);
            return match wait(hub, id) {
                Err(Error::Canceled) => Ok(json!({
                    "finished_before_cancel": false, "latest_progress": latest,
                    "time_to_request_ms": ms(request.duration_since(start)),
                    "ack_ms": ms(request.elapsed()),
                })),
                Err(error) => Err(error),
                Ok(_) => Err(Error::InvalidData(
                    "analysis returned success after cancellation".into(),
                )),
            };
        }
        thread::sleep(Duration::from_millis(1));
    }
    Err(Error::Timeout {
        operation: "analysis cancellation profile",
        seconds: DEADLINE.as_secs(),
    })
}

fn worker(repo: &Path, commit: &ObjectId, file: &[u8], directory: &[u8]) -> Result<Value> {
    let index = tempfile::tempdir()?;
    let lifecycle_index = tempfile::tempdir()?;
    let mut lifecycle_hub = TaskHub::with_index_directory(Some(lifecycle_index.path().into()))?;
    open(&mut lifecycle_hub, repo)?;
    let lifecycle_cold = lifecycle(&mut lifecycle_hub, commit, file)?;
    drop(lifecycle_hub);

    let mut hub = TaskHub::with_index_directory(Some(index.path().into()))?;
    let (captured, open_cold, original_bytes) = open(&mut hub, repo)?;
    let analytics_cold = analytics(&mut hub, commit, &[])?;
    let same_scope = analytics(&mut hub, commit, directory)?;
    let close = Instant::now();
    hub.clear();
    drop(hub);
    let close_cold = ms(close.elapsed());

    let mut hub = TaskHub::with_index_directory(Some(index.path().into()))?;
    let (_, open_warm, _) = open(&mut hub, repo)?;
    let analytics_warm = analytics(&mut hub, commit, &[])?;
    let (clear, clear_ms) = timed(&mut hub, Request::ClearIndex(false))?;
    drop(clear);
    let live_cancel = cancel(&mut hub, commit)?;
    let close = Instant::now();
    hub.clear();
    drop(hub);

    Ok(json!({
        "anchor": commit, "captured_commits": captured, "loaded_rows": OPEN_WINDOW.min(captured),
        "sqlite_before_analysis_bytes": original_bytes,
        "open_cold_ms": open_cold, "open_warm_ms": open_warm,
        "lifecycle_cold": lifecycle_cold, "analytics_cold": analytics_cold,
        "in_memory_projection": same_scope, "sqlite_warm": analytics_warm,
        "cache_clear_ms": clear_ms, "live_cancel": live_cancel,
        "close_cold_ms": close_cold, "close_after_cancel_ms": ms(close.elapsed()),
    }))
}

fn main() -> std::result::Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = env::args_os().skip(1).collect();
    let result =
        match args.as_slice() {
            [mode, path, commit] if mode == "backend" => backend(
                Path::new(path),
                &commit.to_str().ok_or("expected a full commit")?.parse()?,
            )?,
            [mode, path, commit, file, directory] if mode == "worker" => worker(
                Path::new(path),
                &commit.to_str().ok_or("expected a full commit")?.parse()?,
                file.to_str().ok_or("expected a fixture path")?.as_bytes(),
                directory
                    .to_str()
                    .ok_or("expected a fixture directory")?
                    .as_bytes(),
            )?,
            _ => return Err(
                "usage: analysis_profile backend REPO COMMIT | worker REPO COMMIT FILE DIRECTORY"
                    .into(),
            ),
        };
    println!("{}", serde_json::to_string(&result)?);
    if env::var_os("REPOVERSE_ANALYSIS_PROFILE_HOLD").is_some() {
        // The external sampler observes quiescent process memory after the worker joins.
        thread::sleep(Duration::from_secs(2));
    }
    Ok(())
}
