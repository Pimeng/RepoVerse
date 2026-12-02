use std::collections::{BTreeSet, HashSet};

use base64::{Engine, engine::general_purpose::STANDARD};
use repoverse_core::{Bytes, Error, ObjectId, Result};

use super::{
    Analysis, Camera, Document, NoteLink, ObjectFormat, Observation, Place, Workbench, invalid,
};
use crate::inspection::validate_path;

const MAX_RECORDS: usize = 256;
const MAX_OBJECTS: usize = 20_000;
const MAX_COORDINATE: f64 = 1_000_000_000_000.0;
const MAX_OFFSET: f64 = 1_000_000.0;
const MAX_PAGE: u32 = 20_000_000;
const MAX_EVENT: u32 = 1_000_000;

pub(super) fn validate(document: &Document) -> Result<BTreeSet<ObjectId>> {
    let mut state = Validator {
        length: match document.object_format {
            ObjectFormat::Sha1 => 40,
            ObjectFormat::Sha256 => 64,
        },
        commits: BTreeSet::new(),
    };
    let mut ids = HashSet::new();
    let mut workbenches = HashSet::new();
    count(
        document.bookmarks.len() + document.notes.len() + document.analyses.len(),
        MAX_RECORDS,
        "research records",
    )?;
    count(document.workbenches.len(), 6, "research workbenches")?;
    state.optional_commit(&document.anchor)?;
    for workbench in &document.workbenches {
        state.workbench(workbench)?;
        if !workbenches.insert(&workbench.name) {
            return Err(invalid("duplicate workbench name"));
        }
    }
    for bookmark in &document.bookmarks {
        identity(&bookmark.id, &mut ids)?;
        label(&bookmark.title, 96, false)?;
        label(&bookmark.category, 64, true)?;
        state.place(&bookmark.state)?;
    }
    for analysis in &document.analyses {
        identity(&analysis.id, &mut ids)?;
        label(&analysis.title, 96, false)?;
        state.analysis(&analysis.state)?;
    }
    let bookmark_ids: HashSet<_> = document.bookmarks.iter().map(|item| &item.id).collect();
    let analysis_ids: HashSet<_> = document.analyses.iter().map(|item| &item.id).collect();
    for note in &document.notes {
        identity(&note.id, &mut ids)?;
    }
    for note in &document.notes {
        label(&note.title, 96, false)?;
        count(note.body.len(), 32 * 1024, "research note bytes")?;
        if note.body.contains('\0') || note.created < 0 || note.modified < note.created {
            return Err(invalid("invalid research note body or timestamps"));
        }
        timestamp(note.modified)?;
        count(note.tags.len(), 16, "research note tags")?;
        for tag in &note.tags {
            label(tag, 48, false)?;
        }
        count(note.links.len(), 64, "research note links")?;
        for link in &note.links {
            match link {
                NoteLink::Commit { commit } => state.commit(commit)?,
                NoteLink::File { commit, path } => {
                    state.commit(commit)?;
                    git_path(path, false)?;
                }
                NoteLink::Bookmark { id } => {
                    identifier(id)?;
                    if ids.contains(id.as_str()) && !bookmark_ids.contains(id) {
                        return Err(invalid("note link has the wrong record kind"));
                    }
                }
                NoteLink::Workbench { name } => label(name, 64, false)?,
                NoteLink::Analysis { id } => {
                    identifier(id)?;
                    if ids.contains(id.as_str()) && !analysis_ids.contains(id) {
                        return Err(invalid("note link has the wrong record kind"));
                    }
                }
            }
        }
    }
    Ok(state.commits)
}

struct Validator {
    length: usize,
    commits: BTreeSet<ObjectId>,
}

impl Validator {
    fn commit(&mut self, value: &str) -> Result<()> {
        if value.len() != self.length
            || !value
                .bytes()
                .all(|byte| byte.is_ascii_digit() || matches!(byte, b'a'..=b'f'))
        {
            return Err(invalid("expected a full lowercase Git commit ID"));
        }
        self.commits.insert(value.parse()?);
        count(
            self.commits.len(),
            MAX_OBJECTS,
            "research commit references",
        )
    }

    fn optional_commit(&mut self, value: &str) -> Result<()> {
        if !value.is_empty() {
            self.commit(value)?;
        }
        Ok(())
    }

    fn place(&mut self, place: &Place) -> Result<()> {
        self.commit(&place.commit)?;
        self.optional_commit(&place.compare)?;
        label(&place.workbench, 64, true)?;
        if place.view > 6 {
            return Err(invalid("invalid exploration view"));
        }
        if let Some([left, top, zoom]) = place.graph {
            bounded(left.abs().max(top.abs()), 0.0, MAX_COORDINATE)?;
            bounded(zoom, 0.000_001, 1_000.0)?;
        }
        if let Some(observation) = &place.observation {
            self.observation(observation)?;
        }
        if let Some(search) = &place.search {
            self.optional_commit(&search.tip)?;
            label(&search.text, 2048, true)?;
            page(search.offset)?;
            for (key, value) in &search.terms {
                if !matches!(
                    key.as_str(),
                    "author" | "committer" | "message" | "start" | "end"
                ) {
                    return Err(invalid("unknown saved history filter"));
                }
                label(value, 2048, true)?;
            }
        }
        if let Some(code) = &place.code {
            self.commit(&code.commit)?;
            self.optional_commit(&code.from)?;
            git_path(&code.directory, true)?;
            git_path(&code.selected, true)?;
            page(code.offset)?;
            if let Some(camera) = &code.camera {
                validate_camera(camera)?;
            }
        }
        if let Some(file) = &place.file {
            self.commit(&file.commit)?;
            git_path(&file.path, false)?;
        }
        if let Some(diff) = &place.diff {
            self.optional_commit(&diff.from)?;
            self.commit(&diff.to)?;
            git_path(&diff.old_path, true)?;
            git_path(&diff.new_path, true)?;
        }
        if let Some(lifecycle) = &place.lifecycle {
            self.commit(&lifecycle.commit)?;
            self.optional_commit(&lifecycle.event)?;
            git_path(&lifecycle.path, false)?;
            count(
                lifecycle.cursor as usize,
                MAX_EVENT as usize,
                "lifecycle position",
            )?;
            if !matches!(
                lifecycle.filter.as_str(),
                "" | "created"
                    | "modified"
                    | "renamed"
                    | "deleted"
                    | "recreated"
                    | "type_changed"
                    | "copied"
                    | "discontinuous"
            ) || !matches!(lifecycle.days, -1 | 0 | 30 | 90 | 365)
            {
                return Err(invalid("invalid lifecycle filter"));
            }
            if lifecycle.days == -1 {
                time_range(Some(lifecycle.start), Some(lifecycle.end))?;
            }
        }
        if let Some(analysis) = &place.analysis {
            self.analysis(analysis)?;
        }
        Ok(())
    }

    fn observation(&mut self, observation: &Observation) -> Result<()> {
        if observation.layout > 2 {
            return Err(invalid("invalid research layout"));
        }
        bounded(observation.spacing, 0.34, 3.01)?;
        if let Some(camera) = &observation.camera {
            validate_camera(camera)?;
        }
        if let Some(timeline) = &observation.timeline {
            if timeline.basis > 2
                || timeline.cursor > MAX_EVENT
                || !matches!(timeline.direction, -1 | 1)
                || timeline.future > 3
                || timeline.loop_start < -1
                || timeline.loop_end < -1
                || timeline.loop_start > i64::from(MAX_EVENT)
                || timeline.loop_end > i64::from(MAX_EVENT)
            {
                return Err(invalid("invalid research timeline position"));
            }
            bounded(timeline.rate, 0.01, 1_000.0)?;
            bounded(timeline.window[0], 0.0, 1.0)?;
            bounded(timeline.window[1], timeline.window[0], 1.0)?;
        }
        if let Some(slice) = &observation.slice {
            self.optional_commit(&slice.tip)?;
            label(&slice.author, 2048, true)?;
            label(&slice.message, 2048, true)?;
            time_range(slice.start, slice.end)?;
            git_path(&slice.path, true)?;
        }
        Ok(())
    }

    fn analysis(&mut self, analysis: &Analysis) -> Result<()> {
        self.commit(&analysis.commit)?;
        git_path(&analysis.directory, true)?;
        page(analysis.offset)?;
        if !matches!(analysis.days, -1 | 0 | 30 | 90 | 365)
            || !matches!(analysis.mapping.as_str(), "linear" | "log")
            || !matches!(
                analysis.metric.as_str(),
                "type"
                    | "changes"
                    | "recent"
                    | "added"
                    | "deleted"
                    | "authors"
                    | "bytes"
                    | "created"
                    | "files"
                    | "average"
                    | "contributors"
            )
        {
            return Err(invalid("invalid research analysis settings"));
        }
        if analysis.days == -1 {
            time_range(Some(analysis.start), Some(analysis.end))?;
        }
        count(
            analysis.contributors.len(),
            64,
            "saved contributor identities",
        )?;
        label(&analysis.minimum, 64, true)?;
        for contributor in &analysis.contributors {
            label(contributor, 4096, false)?;
        }
        Ok(())
    }

    fn commit_list(&mut self, ids: &[String]) -> Result<()> {
        count(ids.len(), 10_000, "workbench commit IDs")?;
        let mut unique = HashSet::new();
        for id in ids {
            if !unique.insert(id) {
                return Err(invalid("duplicate workbench commit ID"));
            }
            self.commit(id)?;
        }
        Ok(())
    }

    fn workbench(&mut self, workbench: &Workbench) -> Result<()> {
        label(&workbench.name, 64, false)?;
        count(workbench.members.len(), 10_000, "workbench members")?;
        let mut slots = HashSet::new();
        for (id, slot) in &workbench.members {
            self.commit(id)?;
            if *slot >= 10_000 || !slots.insert(slot) {
                return Err(invalid("invalid or duplicate workbench member slot"));
            }
        }
        self.commit_list(&workbench.selection)?;
        if workbench
            .selection
            .iter()
            .any(|id| !workbench.members.contains_key(id))
        {
            return Err(invalid(
                "workbench selection contains an object outside its membership",
            ));
        }
        self.commit_list(&workbench.pins)?;
        count(workbench.offsets.len(), 8, "workbench layouts")?;
        count(
            workbench
                .offsets
                .values()
                .map(|offsets| offsets.len())
                .sum(),
            20_000,
            "workbench offsets",
        )?;
        for (layout, offsets) in &workbench.offsets {
            label(layout, 64, false)?;
            count(offsets.len(), 10_000, "workbench layout offsets")?;
            for (id, xyz) in offsets {
                self.commit(id)?;
                coordinates(xyz, MAX_OFFSET)?;
            }
        }
        count(workbench.groups.len(), 32, "workbench groups")?;
        count(
            workbench.groups.values().map(|group| group.ids.len()).sum(),
            20_000,
            "workbench group memberships",
        )?;
        for (name, group) in &workbench.groups {
            label(name, 64, false)?;
            self.commit_list(&group.ids)?;
            coordinates(&group.color, 1.0)?;
            if group.color.iter().any(|color| *color < 0.0) {
                return Err(invalid("invalid workbench color"));
            }
        }
        count(workbench.markers.len(), 160, "workbench markers")?;
        for (id, marker) in &workbench.markers {
            self.commit(id)?;
            label(&marker.title, 64, true)?;
            count(marker.notes.chars().count(), 2048, "workbench marker notes")?;
            if marker.notes.contains('\0') {
                return Err(invalid("invalid workbench marker notes"));
            }
        }
        count(workbench.changes.len(), 160, "workbench inspection entries")?;
        let mut change_bytes = 0;
        let mut changes = HashSet::new();
        for change in &workbench.changes {
            self.commit(&change.commit)?;
            self.optional_commit(&change.base)?;
            let tree = change.kind == "structure";
            if (!tree && change.kind != "file") || (tree && !change.path.is_empty()) {
                return Err(invalid("invalid workbench inspection entry kind"));
            }
            if !changes.insert((&change.commit, &change.base, &change.path)) {
                return Err(invalid("duplicate workbench inspection entry"));
            }
            change_bytes += git_path(&change.path, tree)?;
        }
        count(change_bytes, 512 * 1024, "workbench path bytes")?;
        if let Some(visibility) = &workbench.visibility {
            if !matches!(visibility.mode.as_str(), "all" | "only" | "dim" | "exclude") {
                return Err(invalid("invalid workbench visibility mode"));
            }
            self.commit_list(&visibility.ids)?;
        }
        if let Some(observation) = &workbench.observation {
            self.observation(observation)?;
        }
        Ok(())
    }
}

fn count(value: usize, limit: usize, resource: &'static str) -> Result<()> {
    if value > limit {
        return Err(Error::LimitExceeded {
            resource,
            limit: limit as u64,
        });
    }
    Ok(())
}

fn page(offset: u32) -> Result<()> {
    count(offset as usize, MAX_PAGE as usize, "research page offset")
}

fn label(value: &str, limit: usize, empty: bool) -> Result<()> {
    count(value.chars().count(), limit, "research label characters")?;
    if (!empty && value.trim().is_empty()) || value.chars().any(char::is_control) {
        return Err(invalid("invalid research label"));
    }
    Ok(())
}

fn identifier(value: &str) -> Result<()> {
    if value.is_empty()
        || value.len() > 64
        || !value
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
    {
        return Err(invalid("invalid research record identifier"));
    }
    Ok(())
}

fn identity<'a>(value: &'a str, ids: &mut HashSet<&'a str>) -> Result<()> {
    identifier(value)?;
    if !ids.insert(value) {
        return Err(invalid("duplicate research record identifier"));
    }
    Ok(())
}

fn git_path(value: &str, empty: bool) -> Result<usize> {
    if value.is_empty() && empty {
        return Ok(0);
    }
    count(
        value.len(),
        (64 * 1024_usize).div_ceil(3) * 4,
        "encoded research path bytes",
    )?;
    let raw = STANDARD
        .decode(value)
        .map_err(|_| invalid("invalid base64 Git path"))?;
    let length = raw.len();
    validate_path(&Bytes::new(raw))?;
    Ok(length)
}

fn timestamp(value: i64) -> Result<()> {
    if !(-62_135_596_800..=253_402_300_799).contains(&value) {
        return Err(invalid("research timestamp is outside the display range"));
    }
    Ok(())
}

fn time_range(start: Option<i64>, end: Option<i64>) -> Result<()> {
    for value in start.into_iter().chain(end) {
        timestamp(value)?;
    }
    if start.zip(end).is_some_and(|(start, end)| start > end) {
        return Err(invalid("research start is later than its end"));
    }
    Ok(())
}

fn bounded(value: f64, low: f64, high: f64) -> Result<()> {
    if !value.is_finite() || !(low..=high).contains(&value) {
        return Err(invalid("invalid or out-of-range research spatial value"));
    }
    Ok(())
}

fn coordinates(values: &[f64], bound: f64) -> Result<()> {
    for &value in values {
        bounded(value, -bound, bound)?;
    }
    Ok(())
}

fn validate_camera(camera: &Camera) -> Result<()> {
    coordinates(&camera.pivot, MAX_COORDINATE)?;
    bounded(camera.distance, 0.0001, MAX_COORDINATE)?;
    bounded(
        camera.heading,
        -std::f64::consts::TAU,
        std::f64::consts::TAU,
    )?;
    bounded(camera.pitch, -1.6, 1.6)
}
