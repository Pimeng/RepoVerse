use godot::prelude::*;
use repoverse_application::code_world::{CITY_PAGE_SIZE, CodeFrame, CodePath, CodeSearch};
use repoverse_core::{ChangeKind, CodeEntry, EntryKind, ObjectId};

use crate::convert::plain;

fn oid(id: Option<&ObjectId>) -> GString {
    id.map_or_else(GString::new, |id| GString::from(id.as_str()))
}

fn kind(entry: &CodeEntry) -> &'static str {
    match entry.kind {
        EntryKind::Blob => "blob",
        EntryKind::SymbolicLink => "symlink",
        EntryKind::Tree => "tree",
        EntryKind::Submodule => "submodule",
    }
}

fn size(entry: Option<&CodeEntry>) -> i64 {
    entry
        .and_then(|e| e.size)
        .map_or(-1, |bytes| bytes.min(i64::MAX as u64) as i64)
}

fn label(bytes: &[u8]) -> GString {
    GString::from(&plain(bytes, false))
}

fn common(entry: &CodeEntry, path: &[u8]) -> VarDictionary {
    let mut row = VarDictionary::new();
    row.set("path", PackedByteArray::from(path));
    row.set(
        "label",
        label(path.rsplit(|b| *b == b'/').next().unwrap_or(path)),
    );
    row.set("path_label", label(path));
    row.set("kind", kind(entry));
    row.set("id", oid(Some(&entry.id)));
    row.set("size", size(Some(entry)));
    row.set("file_type", entry.file_type());
    row.set("mode", GString::from(entry.mode.as_str()));
    row
}

pub(crate) fn frame(frame: &CodeFrame) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("commit", oid(Some(&frame.snapshot.commit)));
    data.set("to", oid(Some(&frame.snapshot.commit)));
    data.set("parent", oid(frame.snapshot.parents.first()));
    data.set("root", oid(Some(&frame.snapshot.root_tree)));
    data.set("from", oid(frame.from.as_ref().map(|s| &s.commit)));
    data.set("old_root", oid(frame.from.as_ref().map(|s| &s.root_tree)));
    data.set("comparison", frame.comparison);
    data.set(
        "directory",
        PackedByteArray::from(frame.directory.as_slice()),
    );
    data.set("directory_label", label(frame.directory.as_slice()));
    data.set("offset", frame.offset as i64);
    data.set("total", frame.total as i64);
    data.set("page_size", CITY_PAGE_SIZE as i64);
    data.set("file_count", frame.files as i64);
    data.set("directory_count", frame.directories as i64);
    data.set("changed_files", frame.changed_files as i64);
    let rows: Array<VarDictionary> = frame
        .entries
        .iter()
        .map(|item| {
            let old = item.old.as_ref();
            let new = item.new.as_ref();
            let here = |e: &CodeEntry| {
                let path = e.path.as_slice();
                let pos = path.iter().rposition(|b| *b == b'/').unwrap_or(0);
                &path[..pos] == frame.directory.as_slice()
            };
            let new_here = new.is_some_and(here);
            let old_here = old.is_some_and(here);
            let visible = new.filter(|_| new_here).or(old).expect("city side");
            let mut row = common(visible, item.path.as_slice());
            row.set("old_here", old_here);
            row.set("new_here", new_here);
            row.set("id", oid(new.filter(|_| new_here).map(|e| &e.id)));
            row.set("new_id", oid(new.map(|e| &e.id)));
            row.set("old_id", oid(old.map(|e| &e.id)));
            row.set("old_kind", old.map_or("", kind));
            let old_path = old.map_or(&[][..], |e| e.path.as_slice());
            row.set(
                "old_label",
                label(old_path.rsplit(|b| *b == b'/').next().unwrap_or(old_path)),
            );
            row.set("old_path_label", label(old_path));
            row.set("old_size", size(old));
            row.set(
                "old_path",
                PackedByteArray::from(old.map_or(&[][..], |e| e.path.as_slice())),
            );
            row.set(
                "new_path",
                PackedByteArray::from(new.map_or(&[][..], |e| e.path.as_slice())),
            );
            row.set("old_height", item.old_height);
            row.set(
                "status",
                match item.change {
                    None => "unchanged",
                    Some(ChangeKind::Added) => "added",
                    Some(ChangeKind::Deleted) => "deleted",
                    Some(ChangeKind::Modified) => "modified",
                    Some(ChangeKind::TypeChanged) => "type_changed",
                    Some(ChangeKind::Renamed) => "renamed",
                    Some(ChangeKind::Copied) => "copied",
                },
            );
            row.set("changes", item.changes as i64);
            row.set("position", Vector3::new(item.lot.x, 0., item.lot.z));
            row.set(
                "extent",
                Vector3::new(item.lot.width, item.lot.height, item.lot.depth),
            );
            row
        })
        .collect();
    data.set("entries", rows);
    data
}

pub(crate) fn search(result: &CodeSearch) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set("commit", oid(Some(&result.snapshot.commit)));
    data.set("root", oid(Some(&result.snapshot.root_tree)));
    data.set("offset", result.offset as i64);
    data.set("total", result.total as i64);
    data.set("file_count", result.files as i64);
    data.set("full_tree", result.full_tree);
    data.set("directory_count", result.directories as i64);
    data.set(
        "more",
        result.offset.saturating_add(result.entries.len()) < result.total,
    );
    let rows: Array<VarDictionary> = result
        .entries
        .iter()
        .map(|hit| {
            let mut row = common(&hit.entry, hit.entry.path.as_slice());
            row.set("directory", PackedByteArray::from(hit.directory.as_slice()));
            row.set("offset", hit.page as i64);
            row
        })
        .collect();
    data.set("entries", rows);
    data
}

pub(crate) fn path(path: &CodePath) -> VarDictionary {
    let mut data = VarDictionary::new();
    data.set(
        "ids",
        path.ids
            .iter()
            .map(|id| oid(Some(id)))
            .collect::<PackedStringArray>(),
    );
    data.set("walked", path.walked as i64);
    data.set("stride", path.stride as i64);
    data.set("truncated", path.truncated);
    data
}
