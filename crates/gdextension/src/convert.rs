use godot::prelude::*;
use repoverse_application::{
    CommitComparison, CommitRelation, IndexStatus, InspectionEntry, InspectionPage, Payload,
    Snapshot, TaskKind,
};
use repoverse_core::{
    Bytes, ChangeKind, Commit, Diff, EntryKind, FileChange, GitDate, Head, Identity, ObjectId,
    RefKind, Tree,
};

pub(crate) fn task_name(kind: TaskKind) -> &'static str {
    match kind {
        TaskKind::CodeWorld => "code_world",
        TaskKind::CodeSearch => "code_search",
        TaskKind::CodePath => "code_path",
        TaskKind::FileLifecycle => "file_lifecycle",
        TaskKind::LifecyclePreview => "lifecycle_preview",
        TaskKind::RepositoryAnalytics => "repository_analytics",
        TaskKind::Snapshot => "snapshot",
        TaskKind::Inspector => "inspector",
        TaskKind::Changes => "changes",
        TaskKind::Inspection => "inspection",
        TaskKind::Tree => "tree",
        TaskKind::Preview => "preview",
        TaskKind::Diff => "diff",
        TaskKind::Comparison => "comparison",
        TaskKind::Related => "related",
        TaskKind::WorkspaceAvailability => "workspace_availability",
        TaskKind::Refs => "refs",
        TaskKind::History => "history",
        TaskKind::Cache => "cache",
        TaskKind::Highlight => "highlight",
        TaskKind::Spatial => "spatial",
        TaskKind::Slice => "slice",
    }
}

pub(crate) fn payload(payload: &Payload, session: Option<&Snapshot>) -> VarDictionary {
    match payload {
        Payload::CodeWorld(frame) => crate::code_world::frame(frame),
        Payload::CodeSearch(result) => crate::code_world::search(result),
        Payload::CodePath(path) => crate::code_world::path(path),
        Payload::FileLifecycle(result) => crate::historical::lifecycle(result),
        Payload::RepositoryAnalytics(page) => crate::historical::analytics(page),
        Payload::Snapshot(data) => snapshot(data),
        Payload::Commit(commit) => commit_data(commit, session),
        Payload::Diff(diff) => diff_data(diff),
        Payload::Inspection(page) => inspection_data(page),
        Payload::Comparison(comparison) => comparison_data(comparison),
        Payload::WorkspaceAvailability(availability) => {
            let mut data = VarDictionary::new();
            for (id, available) in availability {
                data.set(id_string(id), *available);
            }
            data
        }
        Payload::Related(related) => {
            let mut data = VarDictionary::new();
            data.set(
                "rows",
                related
                    .rows
                    .iter()
                    .map(|&row| row as i32)
                    .collect::<PackedInt32Array>(),
            );
            data.set(
                "ids",
                related
                    .ids
                    .iter()
                    .map(id_string)
                    .collect::<PackedStringArray>(),
            );
            data.set("limited", related.limited);
            data
        }
        Payload::Tree(tree) => tree_data(tree),
        Payload::Preview(preview) => {
            let mut data = VarDictionary::new();
            data.set("size", preview.size as i64);
            if let Some(content) = &preview.content {
                let raw = content.content.as_slice();
                data.set("binary", preview.text_lines.is_none());
                if let Some(lines) = preview.text_lines {
                    data.set("lines", lines as i64);
                    data.set("text", GString::from(&plain(raw, true)));
                }
            } else {
                data.set("limited", true);
            }
            data
        }
        Payload::RefsChanged(changed) => {
            let mut data = VarDictionary::new();
            data.set("changed", *changed);
            data
        }
        Payload::History { entries, has_more } => {
            let mut data = VarDictionary::new();
            let items: Array<VarDictionary> = entries
                .iter()
                .map(|hit| {
                    let mut item = VarDictionary::new();
                    item.set("row", hit.row as i64);
                    item.set("id", id_string(&hit.id));
                    item.set("title", bytes(&hit.summary.subject));
                    item.set("author", bytes(&hit.summary.author));
                    item.set("when", hit.summary.unix_seconds);
                    item
                })
                .collect();
            data.set("entries", items);
            data.set("more", *has_more);
            if let Some(session) = session {
                data.set("covered", session.covered() as i64);
                data.set("complete", session.complete());
            }
            data
        }
        Payload::Cache(stats) => {
            let mut data = VarDictionary::new();
            index_status(&mut data, stats);
            data
        }
        Payload::Highlight(_) => VarDictionary::new(),
        Payload::Spatial(scene) => crate::spatial::scene(scene),
        Payload::Slice(results) => crate::spatial::slice(results),
    }
}

fn index_status(data: &mut VarDictionary, stats: &IndexStatus) {
    data.set("cache_bytes", stats.bytes as i64);
    data.set("cache_hits", stats.hits as i64);
    data.set("cache_misses", stats.misses as i64);
    data.set("cache_status", GString::from(stats.status.as_str()));
}

fn comparison_data(comparison: &CommitComparison) -> VarDictionary {
    fn endpoint(commit: &Commit) -> VarDictionary {
        let mut data = VarDictionary::new();
        let message = commit.message.as_slice();
        let subject = message
            .split(|&byte| byte == b'\n')
            .next()
            .unwrap_or_default();
        let clipped = &subject[..subject.len().min(1024)];
        data.set("id", id_string(&commit.id));
        data.set("title", GString::from(&plain(clipped, false)));
        let name = commit.author.name.as_slice();
        data.set(
            "author",
            GString::from(&plain(&name[..name.len().min(512)], false)),
        );
        data.set("when", commit.committer_date.unix_seconds);
        data.set("parents", commit.parents.len() as i64);
        data
    }

    let mut data = VarDictionary::new();
    data.set("from", endpoint(&comparison.from));
    data.set("to", endpoint(&comparison.to));
    let seconds = comparison
        .to
        .committer_date
        .unix_seconds
        .saturating_sub(comparison.from.committer_date.unix_seconds)
        .max(-i64::MAX);
    data.set("seconds", seconds);
    data.set(
        "relation",
        match comparison.relation {
            CommitRelation::Same => "same",
            CommitRelation::FromParent => "from_parent",
            CommitRelation::ToParent => "to_parent",
            CommitRelation::FromAncestor => "from_ancestor",
            CommitRelation::ToAncestor => "to_ancestor",
            CommitRelation::Diverged => "diverged",
            CommitRelation::NoCommonAncestor => "no_common_ancestor",
        },
    );
    data.set("shallow", comparison.shallow);
    let stats = &comparison.stats;
    data.set("count", stats.files as i64);
    data.set("added", stats.added as i64);
    data.set("modified", stats.modified as i64);
    data.set("deleted", stats.deleted as i64);
    data.set("renamed", stats.renamed as i64);
    data.set("type_changed", stats.type_changed as i64);
    data.set("binary", stats.binary as i64);
    data.set("lines_added", stats.added_lines.min(i64::MAX as u64) as i64);
    data.set(
        "lines_deleted",
        stats.deleted_lines.min(i64::MAX as u64) as i64,
    );
    let rows: Array<VarDictionary> = comparison
        .changes
        .iter()
        .map(|change| change_data(change, None))
        .collect();
    data.set("changes", rows);
    data
}

fn snapshot(snapshot: &Snapshot) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set(
        "git_directory_key",
        PackedByteArray::from(snapshot.info.git_dir.as_slice()),
    );
    data.set(
        "research_roots",
        std::iter::once(&snapshot.info.git_dir)
            .chain(std::iter::once(&snapshot.info.common_dir))
            .chain(snapshot.info.work_tree.iter())
            .map(|path| PackedByteArray::from(path.as_slice()))
            .collect::<Array<PackedByteArray>>(),
    );
    data.set(
        "path",
        GString::from(snapshot.path.to_string_lossy().as_ref()),
    );
    let name = snapshot
        .info
        .work_tree
        .as_ref()
        .unwrap_or(&snapshot.info.git_dir);
    data.set(
        "name",
        GString::from(
            plain(name.as_slice(), false)
                .rsplit(['/', '\\'])
                .next()
                .unwrap_or_default(),
        ),
    );
    data.set("bare", snapshot.info.is_bare);
    data.set("shallow", snapshot.info.is_shallow);
    data.set(
        "format",
        GString::from(snapshot.info.object_format.as_str()),
    );
    data.set("git", GString::from(snapshot.git_version.as_str()));
    data.set("count", snapshot.layout.ids().len() as i64);
    data.set("lanes", snapshot.layout.lanes() as i64);
    data.set("missing", snapshot.graph.missing_parents().len() as i64);
    data.set("more", snapshot.has_more);
    data.set("covered", snapshot.covered() as i64);
    data.set("complete", snapshot.complete());
    index_status(&mut data, &snapshot.index_status);
    data.set("moved", snapshot.moved_during_load);
    data.set("open_ms", snapshot.timings.open.as_secs_f64() * 1000.0);
    data.set(
        "history_ms",
        snapshot.timings.history.as_secs_f64() * 1000.0,
    );
    data.set(
        "topology_ms",
        snapshot.timings.topology.as_secs_f64() * 1000.0,
    );
    data.set("layout_ms", snapshot.timings.layout.as_secs_f64() * 1000.0);
    let (state, current) = match &snapshot.info.head {
        Head::Attached { reference, .. } => ("attached", label(reference)),
        Head::Detached { .. } => ("detached", GString::new()),
        Head::Unborn { reference } => ("unborn", label(reference)),
    };
    data.set("head_state", state);
    data.set("head_ref", current);
    data.set(
        "head",
        snapshot.info.head.id().map_or_else(GString::new, id_string),
    );
    let refs: Array<VarDictionary> = snapshot.refs.iter().map(|reference| {
        let mut item = VarDictionary::new();
        item.set("name", label(&reference.name));
        item.set("full", bytes(&reference.name));
        item.set("head", matches!(&snapshot.info.head, Head::Attached { reference: current, .. } if current == &reference.name));
        item.set("target", reference.commit_id.as_ref().map_or_else(GString::new, id_string));
        item.set("object", id_string(&reference.id));
        item.set("type", match reference.kind {
            RefKind::LocalBranch => "local",
            RefKind::RemoteBranch => "remote",
            RefKind::Tag => "tag",
            RefKind::Other => "other",
        });
        item
    }).collect();
    data.set("refs", refs);
    data
}

pub(crate) fn graph_window(
    snapshot: &Snapshot,
    first: i64,
    last: i64,
    detail: bool,
) -> VarDictionary {
    let count = snapshot.layout.ids().len();
    let start = (first.max(0) as usize).min(count);
    let end = (last.max(first).max(0) as usize)
        .min(count)
        .min(start + 1500);
    let mut data = VarDictionary::new();
    let mut packed = Vec::with_capacity((end - start) * 2);
    for (row, id) in snapshot.layout.ids()[start..end].iter().enumerate() {
        if let Some(position) = snapshot.layout.position(id) {
            packed.extend([(row + start) as i32, position.lane as i32]);
        }
    }
    data.set("nodes", PackedInt32Array::from(packed.as_slice()));
    let mut edges = Vec::new();
    for edge in snapshot.layout.visible_edges(start..end).take(12000) {
        edges.extend([
            edge.child.row as i32,
            edge.child.lane as i32,
            edge.parent.row as i32,
            edge.parent.lane as i32,
            i32::from(edge.boundary),
        ]);
    }
    data.set("edges", PackedInt32Array::from(edges.as_slice()));
    let labels: Array<VarDictionary> = (start..end)
        .filter_map(|row| {
            if detail {
                return summary(snapshot, row);
            }
            let id = &snapshot.layout.ids()[row];
            let names = snapshot.labels(id)?;
            let mut data = VarDictionary::new();
            data.set("refs", ref_labels(names));
            data.set("row", row as i64);
            Some(data)
        })
        .collect();
    data.set("labels", labels);
    data
}

pub(crate) fn summary(snapshot: &Snapshot, row: usize) -> Option<VarDictionary> {
    let id = snapshot.layout.ids().get(row)?;
    let entry = snapshot.summary(id)?;
    let mut data = VarDictionary::new();
    data.set("row", row as i64);
    data.set("lane", snapshot.layout.position(id)?.lane as i64);
    data.set("id", id_string(id));
    data.set("title", bytes(&entry.subject));
    data.set("author", bytes(&entry.author));
    data.set("when", entry.unix_seconds);
    if let Some(names) = snapshot.labels(id) {
        data.set("refs", ref_labels(names));
    }
    Some(data)
}

fn ref_labels(names: &[Bytes]) -> PackedStringArray {
    names.iter().take(3).map(label).collect()
}

fn commit_data(commit: &Commit, session: Option<&Snapshot>) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("id", id_string(&commit.id));
    data.set(
        "message",
        GString::from(&plain(commit.message.as_slice(), true)),
    );
    data.set("author", identity(&commit.author));
    data.set("committer", identity(&commit.committer));
    data.set("author_date", date(&commit.author_date));
    data.set("committer_date", date(&commit.committer_date));
    data.set("tree", id_string(&commit.tree));
    data.set(
        "parents",
        commit
            .parents
            .iter()
            .map(id_string)
            .collect::<PackedStringArray>(),
    );
    if let Some(snapshot) = session {
        data.set(
            "children",
            snapshot
                .graph
                .children(&commit.id)
                .iter()
                .map(id_string)
                .collect::<PackedStringArray>(),
        );
        if let Some(names) = snapshot.labels(&commit.id) {
            data.set(
                "refs",
                names.iter().map(label).collect::<PackedStringArray>(),
            );
        }
        data.set(
            "row",
            snapshot
                .layout
                .position(&commit.id)
                .map_or(-1, |position| position.row as i64),
        );
    }
    data
}

fn date(date: &GitDate) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("time", date.unix_seconds);
    data.set("offset", GString::from(date.offset.as_str()));
    data
}

fn identity(identity: &Identity) -> GString {
    GString::from(format!("{} <{}>", bytes(&identity.name), bytes(&identity.email)).as_str())
}

fn tree_data(tree: &Tree) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("id", id_string(&tree.id));
    let entries: Array<VarDictionary> = tree
        .entries
        .iter()
        .take(10000)
        .map(|entry| {
            let mut item = VarDictionary::new();
            item.set("name", bytes(&entry.path));
            item.set("path", PackedByteArray::from(entry.path.as_slice()));
            item.set("id", id_string(&entry.id));
            item.set(
                "type",
                match entry.kind {
                    EntryKind::Tree => "tree",
                    EntryKind::Blob => "file",
                    EntryKind::SymbolicLink => "symlink",
                    EntryKind::Submodule => "submodule",
                },
            );
            item
        })
        .collect();
    data.set("count", tree.entries.len() as i64);
    data.set("entries", entries);
    data
}

fn diff_data(diff: &Diff) -> VarDictionary {
    let mut data = VarDictionary::new();
    let patch = diff.patch.as_ref().map(|patch| {
        let raw = patch.as_slice();
        let size = raw.len().min(512 * 1024);
        let end = if size < raw.len() {
            raw[..size]
                .iter()
                .rposition(|byte| *byte == b'\n')
                .unwrap_or(0)
        } else {
            size
        };
        (&raw[..end], end < raw.len())
    });
    let lines = patch.map(|(raw, _)| crate::patch::file_lines(raw, &diff.changes));
    let changes: Array<VarDictionary> = diff
        .changes
        .iter()
        .take(10000)
        .enumerate()
        .map(|(index, change)| {
            change_data(change, lines.as_ref().and_then(|entries| entries[index]))
        })
        .collect();
    data.set("count", diff.changes.len() as i64);
    data.set(
        "added",
        diff.changes
            .iter()
            .filter_map(|change| change.additions)
            .fold(0u64, u64::saturating_add)
            .min(i64::MAX as u64) as i64,
    );
    data.set(
        "deleted",
        diff.changes
            .iter()
            .filter_map(|change| change.deletions)
            .fold(0u64, u64::saturating_add)
            .min(i64::MAX as u64) as i64,
    );
    data.set("changes", changes);
    if let Some((raw, limited)) = patch {
        data.set("patch", GString::from(&plain(raw, true)));
        data.set("patch_limited", limited);
    }
    data
}

fn inspection_data(page: &InspectionPage) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set(
        "from",
        page.from.as_ref().map_or_else(GString::new, id_string),
    );
    data.set("to", id_string(&page.to));
    data.set(
        "directory",
        PackedByteArray::from(page.directory.as_slice()),
    );
    data.set("offset", page.offset.map_or(-1, |offset| offset as i64));
    data.set("child_count", page.child_count as i64);
    data.set("count", page.file_count() as i64);
    data.set("retained", page.retained_files() as i64);
    let (added, deleted, binary) = page.stats();
    data.set("added", added.min(i64::MAX as u64) as i64);
    data.set("deleted", deleted.min(i64::MAX as u64) as i64);
    data.set("binary", binary as i64);
    let entries: Array<VarDictionary> = page
        .children
        .iter()
        .filter_map(|entry| {
            let (path, mut item) = match entry {
                InspectionEntry::Directory { path, files } => {
                    let mut item = VarDictionary::new();
                    item.set("directory", true);
                    item.set("files", *files as i64);
                    (path, item)
                }
                InspectionEntry::File(index) => {
                    let change = page.change(*index)?;
                    let path = &change.new.as_ref().or(change.old.as_ref())?.path;
                    let mut item = change_data(change, None);
                    item.set("index", *index as i64);
                    (path, item)
                }
            };
            item.set("path", PackedByteArray::from(path.as_slice()));
            let name = path
                .as_slice()
                .rsplit(|byte| *byte == b'/')
                .next()
                .unwrap_or_default();
            item.set("name", GString::from(&plain(name, false)));
            Some(item)
        })
        .collect();
    data.set("entries", entries);
    data
}

pub(crate) fn change_data(change: &FileChange, line: Option<usize>) -> VarDictionary {
    let mut item = VarDictionary::new();
    if let Some(old) = &change.old {
        item.set("old", bytes(&old.path));
        item.set("old_bytes", PackedByteArray::from(old.path.as_slice()));
        item.set("old_id", id_string(&old.id));
    }
    if let Some(new) = &change.new {
        item.set("new", bytes(&new.path));
        item.set("new_bytes", PackedByteArray::from(new.path.as_slice()));
        item.set("new_id", id_string(&new.id));
    }
    item.set(
        "status",
        match change.kind {
            ChangeKind::Added => "A",
            ChangeKind::Deleted => "D",
            ChangeKind::Modified => "M",
            ChangeKind::Renamed => "R",
            ChangeKind::Copied => "C",
            ChangeKind::TypeChanged => "T",
        },
    );
    if let Some(similarity) = change.similarity {
        item.set("similarity", i64::from(similarity));
    }
    item.set(
        "add",
        change.additions.unwrap_or_default().min(i64::MAX as u64) as i64,
    );
    item.set(
        "del",
        change.deletions.unwrap_or_default().min(i64::MAX as u64) as i64,
    );
    item.set("binary", change.binary);
    if let Some(line) = line {
        item.set("line", line as i64);
    }
    item
}

fn id_string(id: &ObjectId) -> GString {
    GString::from(id.as_str())
}

fn label(name: &Bytes) -> GString {
    let raw = name.as_slice();
    let short = [b"refs/heads/".as_slice(), b"refs/remotes/", b"refs/tags/"]
        .iter()
        .find_map(|prefix| raw.strip_prefix(*prefix))
        .unwrap_or(raw);
    GString::from(&plain(short, false))
}

pub(crate) fn bytes(bytes: &Bytes) -> GString {
    GString::from(&plain(bytes.as_slice(), false))
}

pub(crate) use repoverse_application::display_text as plain;
