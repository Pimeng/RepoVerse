//! Main-thread Godot bridge for RepoVerse's native application.

mod code_world;
mod convert;
mod historical;
mod patch;
mod research;
mod spatial;
mod workspace_geometry;

use std::path::PathBuf;

use godot::prelude::*;
use repoverse_application::analysis::{AnalysisRange, AnalyticsQuery, LifecycleQuery};
use repoverse_application::{
    AppState, Payload, RelatedDirection, Request, TaskHub, TaskKind, View, Viewport,
};
use repoverse_application::{SearchFilters, SliceQuery, SpatialKind, SpatialOptions, TimeSpacing};
use repoverse_core::{Bytes, Error, ObjectId};

struct RepoVerse;

#[gdextension]
unsafe impl ExtensionLibrary for RepoVerse {}

#[derive(GodotClass)]
#[class(base=RefCounted)]
struct RepositoryBridge {
    hub: Option<TaskHub>,
    state: AppState,
    last_code: Option<(ObjectId, Bytes)>,
}

#[godot_api]
impl IRefCounted for RepositoryBridge {
    fn init(_base: Base<RefCounted>) -> Self {
        Self {
            hub: TaskHub::new()
                .map_err(|error| eprintln!("RepoVerse: {error}"))
                .ok(),
            state: AppState::default(),
            last_code: None,
        }
    }
}

#[godot_api]
impl RepositoryBridge {
    #[func]
    fn open(&mut self, path: GString, limit: i64) -> i64 {
        self.last_code = None;
        self.state = AppState::default();
        self.submit(Request::Open(
            PathBuf::from(path.to_string()),
            limit.clamp(1, 1_000_000) as usize,
        ))
    }

    #[func]
    fn load_more(&mut self, limit: i64) -> i64 {
        self.submit(Request::More(limit.clamp(1, 1_000_000) as usize))
    }

    #[func]
    fn close(&mut self) {
        self.last_code = None;
        if let Some(hub) = &mut self.hub {
            hub.clear();
        }
        self.state = AppState::default();
    }

    #[func]
    fn spatial(&mut self, kind: i64, real: bool, spacing: f32) -> i64 {
        self.submit(Request::Spatial(SpatialOptions {
            kind: match kind {
                1 => SpatialKind::BranchTree,
                2 => SpatialKind::Galaxy,
                _ => SpatialKind::River,
            },
            time_spacing: if real {
                TimeSpacing::Real
            } else {
                TimeSpacing::Compressed
            },
            spacing,
        }))
    }

    #[func]
    fn history_slice(&mut self, criteria: VarDictionary) -> i64 {
        let tip: GString = spatial::value(&criteria, "tip").unwrap_or_default();
        let Some(tip) = self.optional_revision(&tip) else {
            return 0;
        };
        let path: PackedByteArray = spatial::value(&criteria, "path").unwrap_or_default();
        self.submit(Request::Slice(SliceQuery {
            tip,
            author: spatial::value::<GString>(&criteria, "author")
                .unwrap_or_default()
                .to_string(),
            message: spatial::value::<GString>(&criteria, "message")
                .unwrap_or_default()
                .to_string(),
            start: spatial::value(&criteria, "start"),
            end: spatial::value(&criteria, "end"),
            merges_only: spatial::value(&criteria, "merges").unwrap_or_default(),
            path: (!path.is_empty()).then(|| Bytes::from(path.as_slice())),
        }))
    }

    #[func]
    fn spatial_candidates(
        &self,
        origin: Vector3,
        direction: Vector3,
        distance: f32,
        start_radius: f32,
        slope: f32,
    ) -> PackedInt32Array {
        self.hub
            .as_ref()
            .and_then(TaskHub::spatial_scene)
            .map_or_else(PackedInt32Array::new, |scene| {
                scene
                    .layout
                    .candidate_chunks(
                        [origin.x, origin.y, origin.z],
                        [direction.x, direction.y, direction.z],
                        distance,
                        start_radius,
                        slope,
                    )
                    .into_iter()
                    .map(|index| index as i32)
                    .collect()
            })
    }

    #[func]
    fn select_commit(&mut self, revision: GString) -> i64 {
        let Some(id) = self.resolve(&revision) else {
            return 0;
        };
        self.cancel_query(GString::from("changes"));
        self.state.commit = Some(id.clone());
        self.state.file = None;
        self.submit(Request::Commit(id))
    }

    #[func]
    fn changes(&mut self, from: GString, to: GString) -> i64 {
        let Some((from, to)) = self.comparison(&from, &to) else {
            return 0;
        };
        self.submit(Request::Changes(from, to))
    }

    #[func]
    fn inspection_changes(
        &mut self,
        from: GString,
        to: GString,
        directory: PackedByteArray,
        offset: i64,
    ) -> i64 {
        let Some((from, to)) = self.comparison(&from, &to) else {
            return 0;
        };
        let directory = Bytes::from(directory.as_slice());
        if offset < 0 {
            return self.submit(Request::InspectionFocus {
                from,
                to,
                path: directory,
            });
        }
        self.submit(Request::Inspection {
            from,
            to,
            directory,
            offset: offset.clamp(0, 20_000) as usize,
        })
    }

    #[func]
    fn compare_workspace(&mut self, from: GString, to: GString) -> i64 {
        let (Some(from), Some(to)) = (self.resolve(&from), self.resolve(&to)) else {
            return 0;
        };
        self.submit(Request::Comparison(from, to))
    }

    #[func]
    fn select_related(&mut self, revision: GString, direction: GString) -> i64 {
        let Some(seed) = self.resolve(&revision) else {
            return 0;
        };
        let direction = match direction.to_string().as_str() {
            "ancestors" => RelatedDirection::Ancestors,
            "descendants" => RelatedDirection::Descendants,
            _ => return 0,
        };
        self.submit(Request::Related(seed, direction, 10_000))
    }

    #[func]
    fn workspace_availability(&mut self, ids: PackedStringArray) -> i64 {
        if ids.is_empty() || ids.len() > 512 {
            return 0;
        }
        let Some(ids) = ids
            .as_slice()
            .iter()
            .map(|id| id.to_string().parse().ok())
            .collect()
        else {
            return 0;
        };
        self.submit(Request::WorkspaceAvailability(ids))
    }

    #[func]
    fn workspace_path_label(&self, path: PackedByteArray) -> GString {
        let raw = path.as_slice();
        let limit = raw.len().min(512);
        let mut label = convert::plain(&raw[..limit], false);
        if raw.len() > limit {
            label.push('…');
        }
        GString::from(&label)
    }

    #[func]
    fn compare(&mut self, from: GString, to: GString) -> i64 {
        let Some((from, to)) = self.comparison(&from, &to) else {
            return 0;
        };
        self.state.comparison = Some((from.clone(), to.clone()));
        self.submit(Request::Diff(from, to))
    }

    #[func]
    fn compare_path(
        &mut self,
        from: GString,
        to: GString,
        old: PackedByteArray,
        new: PackedByteArray,
    ) -> i64 {
        let Some((from, to)) = self.comparison(&from, &to) else {
            return 0;
        };
        self.state.comparison = Some((from.clone(), to.clone()));
        self.submit(Request::DiffPath {
            from,
            to,
            old: Bytes::from(old.as_slice()),
            new: Bytes::from(new.as_slice()),
        })
    }

    #[func]
    fn tree(&mut self, revision: GString) -> i64 {
        let Some(id) = self.resolve(&revision) else {
            return 0;
        };
        self.cancel_query(GString::from("preview"));
        self.submit(Request::Tree(id))
    }

    #[func]
    fn preview(&mut self, tree: GString, id: GString, path: PackedByteArray) -> i64 {
        let Some(tree) = self.resolve(&tree) else {
            return 0;
        };
        let Some(id) = self.resolve(&id) else {
            return 0;
        };
        let path = Bytes::from(path.as_slice());
        self.state.file = Some(path.clone());
        self.submit(Request::Preview { tree, id, path })
    }

    #[func]
    fn file_lifecycle(&mut self, commit: GString, path: PackedByteArray) -> i64 {
        let Some(commit) = self.resolve(&commit) else {
            return 0;
        };
        self.submit(Request::FileLifecycle(LifecycleQuery {
            commit,
            path: Bytes::from(path.as_slice()),
        }))
    }

    #[func]
    fn lifecycle_preview(&mut self, commit: GString, blob: GString, path: PackedByteArray) -> i64 {
        let (Some(tree), Some(id)) = (self.resolve(&commit), self.resolve(&blob)) else {
            return 0;
        };
        self.submit(Request::LifecyclePreview {
            tree,
            id,
            path: Bytes::from(path.as_slice()),
        })
    }

    #[func]
    #[allow(clippy::too_many_arguments)] // GDScript supplies one exact scope and page in one request.
    fn repository_analytics(
        &mut self,
        commit: GString,
        directory: PackedByteArray,
        offset: i64,
        limit: i64,
        days: i64,
        start: i64,
        end: i64,
    ) -> i64 {
        let Some(commit) = self.resolve(&commit) else {
            return 0;
        };
        let range = match days {
            -1 => AnalysisRange::Custom { start, end },
            0 => AnalysisRange::All,
            1..=365_000 => AnalysisRange::Days(days as u32),
            _ => return 0,
        };
        self.submit(Request::RepositoryAnalytics(AnalyticsQuery {
            commit,
            directory: Bytes::from(directory.as_slice()),
            offset: offset.max(0) as usize,
            limit: limit.clamp(1, repoverse_application::code_world::CITY_PAGE_SIZE as i64)
                as usize,
            range,
        }))
    }

    #[func]
    fn history(&mut self, text: GString, tip: GString, offset: i64) -> i64 {
        let Some(tip) = self.optional_revision(&tip) else {
            return 0;
        };
        self.submit(Request::History {
            text: text.to_string(),
            tip,
            offset: offset.max(0) as usize,
        })
    }

    #[func]
    fn search_history(
        &mut self,
        text: GString,
        tip: GString,
        offset: i64,
        criteria: VarDictionary,
    ) -> i64 {
        let Some(tip) = self.optional_revision(&tip) else {
            return 0;
        };
        let string = |key| {
            spatial::value::<GString>(&criteria, key)
                .unwrap_or_default()
                .to_string()
        };
        self.submit(Request::Search {
            text: text.to_string(),
            tip,
            offset: offset.max(0) as usize,
            filters: SearchFilters {
                author: string("author"),
                committer: string("committer"),
                message: string("message"),
                start: spatial::value(&criteria, "start"),
                end: spatial::value(&criteria, "end"),
                merges: spatial::value(&criteria, "merges").unwrap_or(false),
            },
        })
    }

    #[func]
    fn manage_cache(&mut self, action: GString) -> i64 {
        match action.to_string().as_str() {
            "clear" => self.submit(Request::ClearIndex(false)),
            "all" => self.submit(Request::ClearIndex(true)),
            _ => 0,
        }
    }

    #[func]
    fn highlight(&mut self, revision: GString) -> i64 {
        let Some(id) = self.resolve(&revision) else {
            return 0;
        };
        self.submit(Request::Highlight(id))
    }

    #[func]
    fn trace(&mut self, revision: GString) -> i64 {
        let Some(id) = self.resolve(&revision) else {
            return 0;
        };
        self.submit(Request::Trace(id))
    }

    #[func]
    fn descendants(&mut self, revision: GString) -> i64 {
        let Some(id) = self.resolve(&revision) else {
            return 0;
        };
        self.submit(Request::Descendants(id))
    }

    #[func]
    fn check_refs(&mut self) -> i64 {
        self.submit(Request::CheckRefs)
    }

    #[func]
    fn cancel(&self, id: i64) {
        if let Some(hub) = &self.hub {
            hub.cancel(id as u64);
        }
    }

    #[func]
    fn cancel_query(&mut self, kind: GString) {
        let kind = match kind.to_string().as_str() {
            "code_world" => TaskKind::CodeWorld,
            "code_search" => TaskKind::CodeSearch,
            "code_path" => TaskKind::CodePath,
            "file_lifecycle" => TaskKind::FileLifecycle,
            "lifecycle_preview" => TaskKind::LifecyclePreview,
            "repository_analytics" => TaskKind::RepositoryAnalytics,
            "changes" => TaskKind::Changes,
            "inspection" => TaskKind::Inspection,
            "tree" => TaskKind::Tree,
            "preview" => TaskKind::Preview,
            "diff" => TaskKind::Diff,
            "comparison" => TaskKind::Comparison,
            "related" => TaskKind::Related,
            "workspace_availability" => TaskKind::WorkspaceAvailability,
            "history" => TaskKind::History,
            "highlight" => TaskKind::Highlight,
            "spatial" => TaskKind::Spatial,
            "slice" => TaskKind::Slice,
            _ => return,
        };
        if let Some(hub) = &mut self.hub {
            hub.cancel_kind(kind);
        }
    }

    #[func]
    fn progress(&self, id: i64) -> i64 {
        self.hub
            .as_ref()
            .and_then(|hub| hub.progress(id as u64))
            .map_or(-1, i64::from)
    }

    #[func]
    fn poll(&mut self) -> VarDictionary {
        let Some(hub) = &mut self.hub else {
            return VarDictionary::new();
        };
        let Some(event) = hub.poll() else {
            return VarDictionary::new();
        };
        let mut reply = VarDictionary::new();
        reply.set("id", event.id as i64);
        reply.set("kind", convert::task_name(event.kind));
        match event.result {
            Ok(payload) => {
                if let Payload::CodeWorld(frame) = &payload {
                    self.last_code = Some((frame.snapshot.commit.clone(), frame.directory.clone()));
                }
                let started = std::time::Instant::now();
                let mut data = convert::payload(&payload, hub.snapshot());
                data.set("bridge_ms", started.elapsed().as_secs_f64() * 1000.0);
                reply.set("ok", true);
                reply.set("data", data);
                if let Payload::Highlight(rows) = payload {
                    reply.set(
                        "rows",
                        rows.iter()
                            .map(|&row| row as i32)
                            .collect::<PackedInt32Array>(),
                    );
                }
            }
            Err(error) => {
                if !matches!(error, Error::Canceled) {
                    eprintln!("RepoVerse: {error}");
                }
                reply.set("ok", false);
                reply.set("canceled", matches!(error, Error::Canceled));
                reply.set(
                    "error",
                    GString::from(&convert::plain(error.to_string().as_bytes(), false)),
                );
            }
        }
        reply
    }

    #[func]
    fn locate(&self, revision: GString) -> Vector2i {
        self.resolve(&revision)
            .and_then(|id| self.hub.as_ref()?.snapshot()?.layout.position(&id))
            .map_or(Vector2i::new(-1, -1), |pos| {
                Vector2i::new(pos.lane as i32, pos.row as i32)
            })
    }

    #[func]
    fn resolve_id(&self, revision: GString) -> GString {
        self.resolve(&revision)
            .map_or_else(GString::new, |id| GString::from(id.as_str()))
    }

    #[func]
    fn code_world(&mut self, revision: GString, directory: PackedByteArray, offset: i64) -> i64 {
        let Some(to) = self.resolve(&revision) else {
            return 0;
        };
        let directory = Bytes::from(directory.as_slice());
        // Only an accepted visible version is a valid playback baseline, even if
        // canceled work completed after the user chose another frame.
        let from = self
            .last_code
            .as_ref()
            .filter(|(id, path)| *id != to && *path == directory)
            .map(|(id, _)| id.clone());
        self.submit(Request::CodeWorld(
            repoverse_application::code_world::CodeWorldQuery {
                from,
                to,
                directory,
                offset: offset.max(0) as usize,
                comparison: false,
            },
        ))
    }

    #[func]
    fn code_layers(
        &mut self,
        from: GString,
        to: GString,
        directory: PackedByteArray,
        offset: i64,
    ) -> i64 {
        let (Some(from), Some(to)) = (self.resolve(&from), self.resolve(&to)) else {
            return 0;
        };
        self.submit(Request::CodeWorld(
            repoverse_application::code_world::CodeWorldQuery {
                from: Some(from),
                to,
                directory: Bytes::from(directory.as_slice()),
                offset: offset.max(0) as usize,
                comparison: true,
            },
        ))
    }

    #[func]
    fn code_search(
        &mut self,
        revision: GString,
        text: GString,
        extension: GString,
        min_bytes: i64,
        max_bytes: i64,
        offset: i64,
    ) -> i64 {
        let Some(commit) = self.resolve(&revision) else {
            return 0;
        };
        self.submit(Request::CodeSearch(
            repoverse_application::code_world::CodeSearchQuery {
                commit,
                text: text.to_string(),
                extension: extension.to_string(),
                min: min_bytes.try_into().ok(),
                max: max_bytes.try_into().ok(),
                offset: offset.max(0) as usize,
            },
        ))
    }

    #[func]
    fn code_locate(&mut self, revision: GString, path: PackedByteArray) -> i64 {
        let Some(commit) = self.resolve(&revision) else {
            return 0;
        };
        self.submit(Request::CodeLocate(commit, Bytes::from(path.as_slice())))
    }

    #[func]
    fn code_path(
        &mut self,
        tip: GString,
        explicit_oldest_first: PackedStringArray,
        limit: i64,
        stride: i64,
    ) -> i64 {
        let Some(tip) = self.resolve(&tip) else {
            return 0;
        };
        if explicit_oldest_first.len() > 100_000 {
            return 0;
        }
        let Some(explicit) = explicit_oldest_first
            .as_slice()
            .iter()
            .map(|id| self.resolve(id))
            .collect()
        else {
            return 0;
        };
        self.submit(Request::CodePath(
            repoverse_application::code_world::CodePathQuery {
                tip,
                explicit,
                limit: limit.clamp(1, 100_000) as usize,
                stride: stride.clamp(1, 100_000) as usize,
            },
        ))
    }

    #[func]
    fn graph_id(&self, row: i64) -> GString {
        self.hub
            .as_ref()
            .and_then(TaskHub::snapshot)
            .and_then(|snapshot| snapshot.layout.ids().get(row as usize))
            .map_or_else(GString::new, |id| GString::from(id.as_str()))
    }

    #[func]
    fn workspace_edges(&self, rows: PackedInt32Array, internal: bool) -> VarDictionary {
        self.hub.as_ref().map_or_else(VarDictionary::new, |hub| {
            workspace_geometry::edges(hub, rows.as_slice(), internal)
        })
    }

    #[func]
    fn graph_summary(&self, row: i64) -> VarDictionary {
        self.hub
            .as_ref()
            .and_then(TaskHub::snapshot)
            .and_then(|snapshot| convert::summary(snapshot, row as usize))
            .unwrap_or_default()
    }

    #[func]
    fn graph_window(&self, first: i64, last: i64, detail: bool) -> VarDictionary {
        let Some(snapshot) = self.hub.as_ref().and_then(TaskHub::snapshot) else {
            return VarDictionary::new();
        };
        convert::graph_window(snapshot, first, last, detail)
    }

    #[func]
    fn graph_marks(&self) -> PackedVector2Array {
        self.hub.as_ref().and_then(TaskHub::snapshot).map_or_else(
            PackedVector2Array::new,
            |snapshot| {
                snapshot
                    .overview
                    .marks
                    .iter()
                    .map(|&(row, lane)| {
                        Vector2::new(
                            (lane * snapshot.overview.lanes_per_bin) as f32,
                            (row * snapshot.overview.rows_per_bin) as f32,
                        )
                    })
                    .collect()
            },
        )
    }

    #[func]
    fn set_view(&mut self, view: i64) {
        self.state.view = match view {
            1 => View::History,
            2 => View::References,
            3 => View::Files,
            4 => View::Diff,
            5 => View::Spatial,
            6 => View::CodeWorld,
            _ => View::Graph,
        };
    }

    #[func]
    fn set_viewport(&mut self, x: f64, y: f64, zoom: f64) {
        self.state.viewport = Viewport { x, y, zoom };
    }
}

impl RepositoryBridge {
    fn submit(&mut self, request: Request) -> i64 {
        self.hub
            .as_mut()
            .map_or(0, |hub| hub.submit(request) as i64)
    }

    fn resolve(&self, revision: &GString) -> Option<ObjectId> {
        self.hub
            .as_ref()?
            .snapshot()?
            .resolve(&revision.to_string())
            .ok()
    }

    fn optional_revision(&self, revision: &GString) -> Option<Option<ObjectId>> {
        if revision.is_empty() {
            Some(None)
        } else {
            self.resolve(revision).map(Some)
        }
    }

    fn comparison(&self, from: &GString, to: &GString) -> Option<(Option<ObjectId>, ObjectId)> {
        Some((self.optional_revision(from)?, self.resolve(to)?))
    }
}
