use godot::prelude::*;
use repoverse_application::analysis::{
    AnalysisBoundary, AnalysisCoverage, AnalysisScope, AnalyticsEntry, AnalyticsPage,
    ContributorActivity, Lifecycle, LifecycleEvent, LifecycleKind, RevisionSide,
};
use repoverse_core::{Bytes, EntryKind, ObjectId};

use crate::convert::bytes;

fn oid(id: Option<&ObjectId>) -> GString {
    id.map_or_else(GString::new, |id| GString::from(id.as_str()))
}

fn ids(ids: &[ObjectId]) -> PackedStringArray {
    ids.iter().map(|id| oid(Some(id))).collect()
}

fn raw(path: &Bytes) -> PackedByteArray {
    PackedByteArray::from(path.as_slice())
}

fn number(value: Option<u64>) -> Variant {
    optional(value.map(|value| value.min(i64::MAX as u64) as i64))
}

fn optional<T: ToGodot>(value: Option<T>) -> Variant {
    value.map_or_else(Variant::nil, |value| value.to_variant())
}

fn coverage(scope: &AnalysisScope, coverage: &AnalysisCoverage) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("complete", coverage.complete());
    data.set(
        "boundary",
        match coverage.boundary {
            AnalysisBoundary::Root => "root",
            AnalysisBoundary::Shallow => "shallow",
            AnalysisBoundary::Missing => "missing",
            AnalysisBoundary::CommitLimit => "commit_limit",
            AnalysisBoundary::ChangeLimit => "change_limit",
            AnalysisBoundary::EventLimit => "event_limit",
        },
    );
    data.set("newest", oid(Some(&scope.commit)));
    data.set("oldest", oid(coverage.oldest.as_ref()));
    data.set("tree", oid(Some(&scope.tree)));
    data.set("snapshot_time", scope.snapshot_time);
    data.set("format", scope.object_format.as_str());
    data.set("start", optional(scope.start));
    data.set("end", optional(scope.end));
    data.set("time_field", "committer");
    data.set("traversal", "first_parent");
    data.set("merges", true);
    data.set("renames", scope.renames);
    data.set("copies", scope.renames);
    data.set("renames_limited", coverage.rename_detection_limited);
    data.set("scanned", coverage.scanned as i64);
    data.set("scanned_changes", coverage.scanned_changes as i64);
    data.set("cache_hits", coverage.cache_hits as i64);
    data.set("git_batches", coverage.git_batches as i64);
    data.set("cache_bytes", coverage.cache_bytes as i64);
    data.set("reused", coverage.reused);
    data
}

fn write_side(row: &mut VarDictionary, prefix: &str, side: Option<&RevisionSide>) {
    row.set(
        &format!("{prefix}_path")[..],
        side.map_or_else(PackedByteArray::new, |side| raw(&side.path)),
    );
    row.set(
        &format!("{prefix}_label")[..],
        side.map_or_else(GString::new, |side| bytes(&side.path)),
    );
    row.set(
        &format!("{prefix}_blob")[..],
        oid(side.map(|side| &side.object)),
    );
    row.set(
        &format!("{prefix}_size")[..],
        number(side.and_then(|side| side.size)),
    );
    row.set(
        &format!("{prefix}_kind")[..],
        side.map_or("", |side| match side.kind {
            EntryKind::Blob => "blob",
            EntryKind::Tree => "tree",
            EntryKind::SymbolicLink => "symlink",
            EntryKind::Submodule => "submodule",
        }),
    );
}

fn lifecycle_event(event: &LifecycleEvent) -> VarDictionary {
    let mut row = VarDictionary::new();
    row.set("commit", oid(Some(&event.commit)));
    row.set("parent", oid(event.parent.as_ref()));
    row.set("time", event.time);
    row.set("subject", bytes(&event.subject));
    row.set("author", bytes(&event.author.name));
    row.set("author_email", bytes(&event.author.email));
    row.set("committer", bytes(&event.committer.name));
    row.set("committer_email", bytes(&event.committer.email));
    row.set(
        "kind",
        match event.kind {
            LifecycleKind::Created => "created",
            LifecycleKind::Recreated => "recreated",
            LifecycleKind::Discontinuous => "discontinuous",
            LifecycleKind::Modified => "modified",
            LifecycleKind::Renamed => "renamed",
            LifecycleKind::Copied => "copied",
            LifecycleKind::Deleted => "deleted",
            LifecycleKind::TypeChanged => "type_changed",
        },
    );
    row.set("episode", event.episode as i64);
    row.set("added", number(event.added));
    row.set("deleted", number(event.deleted));
    row.set("similarity", optional(event.similarity.map(i64::from)));
    write_side(&mut row, "old", event.old.as_ref());
    write_side(&mut row, "new", event.new.as_ref());
    row
}

pub(crate) fn lifecycle(result: &Lifecycle) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("commit", oid(Some(&result.scope.commit)));
    data.set("path", raw(&result.selected.path));
    data.set("path_label", bytes(&result.selected.path));
    let mut selected = VarDictionary::new();
    write_side(&mut selected, "new", Some(&result.selected));
    data.set("selected", selected);
    data.set("coverage", coverage(&result.scope, &result.coverage));
    data.set(
        "events",
        result
            .events
            .iter()
            .map(lifecycle_event)
            .collect::<Array<VarDictionary>>(),
    );
    data
}

fn entry(entry: &AnalyticsEntry) -> VarDictionary {
    let mut row = VarDictionary::new();
    row.set("path", raw(&entry.path));
    row.set("path_label", bytes(&entry.path));
    row.set("directory", entry.directory);
    row.set("changes", number(entry.changes));
    row.set("recent", optional(entry.recent));
    row.set("added", number(entry.added));
    row.set("deleted", number(entry.deleted));
    row.set("authors", optional(entry.authors.map(|value| value as i64)));
    row.set("bytes", number(entry.bytes));
    row.set("created", optional(entry.created));
    row.set("files", entry.files as i64);
    row.set("average", optional(entry.average));
    row.set("commits", ids(&entry.commits));
    row.set(
        "contributor_ids",
        entry
            .contributor_ids
            .iter()
            .map(|id| GString::from(id.as_str()))
            .collect::<PackedStringArray>(),
    );
    row.set(
        "committer_ids",
        entry
            .committer_ids
            .iter()
            .map(|id| GString::from(id.as_str()))
            .collect::<PackedStringArray>(),
    );
    row.set("identities_limited", entry.identities_limited);
    row
}

fn person(person: &ContributorActivity) -> VarDictionary {
    let mut row = VarDictionary::new();
    row.set("id", person.id.as_str());
    row.set("name", bytes(&person.name));
    row.set("email", bytes(&person.email));
    row.set("commits", person.commits as i64);
    row.set("files", person.files as i64);
    row.set("added", number(person.added));
    row.set("deleted", number(person.deleted));
    row.set("examples", ids(&person.examples));
    row.set(
        "paths",
        person
            .paths
            .iter()
            .map(raw)
            .collect::<Array<PackedByteArray>>(),
    );
    row
}

pub(crate) fn analytics(page: &AnalyticsPage) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("commit", oid(Some(&page.scope.commit)));
    data.set("directory", raw(&page.directory));
    data.set("directory_label", bytes(&page.directory));
    data.set("offset", page.offset as i64);
    data.set("total", page.total as i64);
    data.set("author_count", page.author_count as i64);
    data.set("committer_count", page.committer_count as i64);
    let mut scope = coverage(&page.scope, &page.coverage);
    scope.set("rename_policy", "destination_path");
    data.set("coverage", scope);
    data.set(
        "entries",
        page.entries
            .iter()
            .map(entry)
            .collect::<Array<VarDictionary>>(),
    );
    data.set(
        "contributors",
        page.contributors
            .iter()
            .map(person)
            .collect::<Array<VarDictionary>>(),
    );
    data.set(
        "committers",
        page.committers
            .iter()
            .map(person)
            .collect::<Array<VarDictionary>>(),
    );
    data
}
