//! Validation and portable serialization for offline exploration records.

mod validate;

use std::{
    collections::{BTreeMap, BTreeSet},
    fs::File,
    io::{Read, Write},
    path::Path,
};

use repoverse_core::{Error, ObjectId, Result};
use serde::{Deserialize, Serialize};

/// Current version of the portable research document.
pub const VERSION: u32 = 1;
/// Maximum size in bytes of a serialized research document.
pub const MAX_BYTES: usize = 8 * 1024 * 1024;
const FORMAT: &str = "repoverse-research";

/// A validated, path-independent study that can be rebound to a local repository.
pub struct ResearchExchange {
    document: Document,
    commits: BTreeSet<ObjectId>,
}

impl ResearchExchange {
    /// Validates an exchange document before any local records or views can change.
    pub fn decode(bytes: &[u8]) -> Result<Self> {
        check_size(bytes.len())?;
        #[derive(Deserialize)]
        struct Header {
            format: String,
            schema_version: u32,
        }
        let header: Header = serde_json::from_slice(bytes).map_err(invalid_json)?;
        if header.format != FORMAT || header.schema_version != VERSION {
            return Err(invalid("unsupported research format or version"));
        }
        let document: Document = serde_json::from_slice(bytes).map_err(invalid_json)?;
        let commits = validate::validate(&document)?;
        Ok(Self { document, commits })
    }

    /// Reads an exchange file with the same hard size limit as in-memory input.
    pub fn read(path: &Path) -> Result<Self> {
        if !path.metadata()?.is_file() {
            return Err(invalid("research input must be a regular file"));
        }
        let input = File::open(path)?;
        let mut bytes = Vec::new();
        input.take(MAX_BYTES as u64 + 1).read_to_end(&mut bytes)?;
        Self::decode(&bytes)
    }

    /// Returns the canonical plain JSON data for a caller that owns local persistence.
    pub fn value(&self) -> Result<serde_json::Value> {
        serde_json::to_value(&self.document).map_err(invalid_json)
    }

    /// Returns the full commit IDs a portable import should check in the selected repository.
    pub fn commits(&self) -> impl Iterator<Item = &ObjectId> {
        self.commits.iter()
    }

    /// Returns the portable UTF-8 JSON bytes, including a final newline.
    pub fn encode(&self) -> Result<Vec<u8>> {
        let mut bytes = serde_json::to_vec(&self.document).map_err(invalid_json)?;
        bytes.push(b'\n');
        check_size(bytes.len())?;
        Ok(bytes)
    }

    /// Creates an exchange file outside the protected Git and working-tree directories.
    ///
    /// The destination has to be new. A failed write removes the incomplete output.
    pub fn write(&self, path: &Path, protected: &[&Path]) -> Result<()> {
        let name = path
            .file_name()
            .filter(|_| {
                path.extension()
                    .is_some_and(|extension| extension == "repoview")
            })
            .ok_or_else(|| invalid("expected a .repoview filename"))?;
        let parent = path
            .parent()
            .ok_or_else(|| invalid("expected a research destination folder"))?
            .canonicalize()?;
        for root in protected {
            if parent.starts_with(root.canonicalize()?) {
                return Err(invalid("select a destination outside the open repository"));
            }
        }
        let destination = parent.join(name);
        let bytes = self.encode()?;
        let mut output = File::create_new(&destination)?;
        let result = output.write_all(&bytes).and_then(|_| output.sync_all());
        drop(output);
        if let Err(error) = result {
            let _ = std::fs::remove_file(destination);
            return Err(error.into());
        }
        Ok(())
    }
}

fn check_size(size: usize) -> Result<()> {
    if size > MAX_BYTES {
        return Err(Error::LimitExceeded {
            resource: "research exchange bytes",
            limit: MAX_BYTES as u64,
        });
    }
    Ok(())
}

fn invalid(message: impl Into<String>) -> Error {
    Error::InvalidInput(message.into())
}

fn invalid_json(error: serde_json::Error) -> Error {
    invalid(format!("research JSON: {error}"))
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Document {
    format: String,
    schema_version: u32,
    object_format: ObjectFormat,
    #[serde(default)]
    anchor: String,
    #[serde(default)]
    bookmarks: Vec<Bookmark>,
    #[serde(default)]
    notes: Vec<Note>,
    #[serde(default)]
    analyses: Vec<SavedAnalysis>,
    #[serde(default)]
    workbenches: Vec<Workbench>,
}

#[derive(Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
enum ObjectFormat {
    Sha1,
    Sha256,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Bookmark {
    id: String,
    title: String,
    #[serde(default)]
    category: String,
    state: Place,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Note {
    id: String,
    title: String,
    #[serde(default)]
    body: String,
    #[serde(default)]
    tags: Vec<String>,
    created: i64,
    modified: i64,
    #[serde(default)]
    links: Vec<NoteLink>,
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum NoteLink {
    Commit { commit: String },
    File { commit: String, path: String },
    Bookmark { id: String },
    Workbench { name: String },
    Analysis { id: String },
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct SavedAnalysis {
    id: String,
    title: String,
    state: Analysis,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Place {
    commit: String,
    view: u8,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    graph: Option<[f64; 3]>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    observation: Option<Observation>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    search: Option<Search>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    code: Option<Code>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    file: Option<HistoricalFile>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    diff: Option<Diff>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    lifecycle: Option<Lifecycle>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    analysis: Option<Analysis>,
    #[serde(default)]
    workbench: String,
    #[serde(default)]
    compare: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Observation {
    layout: u8,
    spacing: f64,
    real: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    camera: Option<Camera>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    timeline: Option<Timeline>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    slice: Option<Slice>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Camera {
    pivot: [f64; 3],
    distance: f64,
    heading: f64,
    pitch: f64,
    flight: bool,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Timeline {
    basis: u8,
    cursor: u32,
    clock: i64,
    window: [f64; 2],
    loop_start: i64,
    loop_end: i64,
    looping: bool,
    direction: i8,
    rate: f64,
    future: u8,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Slice {
    #[serde(default)]
    tip: String,
    #[serde(default)]
    author: String,
    #[serde(default)]
    message: String,
    #[serde(default)]
    merges: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    start: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    end: Option<i64>,
    #[serde(default)]
    path: String,
    hide: bool,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Search {
    #[serde(default)]
    text: String,
    #[serde(default)]
    tip: String,
    #[serde(default)]
    terms: BTreeMap<String, String>,
    #[serde(default)]
    merges: bool,
    #[serde(default)]
    offset: u32,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Code {
    commit: String,
    #[serde(default)]
    from: String,
    #[serde(default)]
    directory: String,
    #[serde(default)]
    offset: u32,
    #[serde(default)]
    selected: String,
    #[serde(default)]
    old_side: bool,
    #[serde(default)]
    side_by_side: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    camera: Option<Camera>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct HistoricalFile {
    commit: String,
    path: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Diff {
    #[serde(default)]
    from: String,
    to: String,
    #[serde(default)]
    old_path: String,
    #[serde(default)]
    new_path: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Lifecycle {
    commit: String,
    path: String,
    #[serde(default)]
    event: String,
    #[serde(default)]
    cursor: u32,
    #[serde(default)]
    filter: String,
    #[serde(default)]
    days: i16,
    #[serde(default)]
    start: i64,
    #[serde(default)]
    end: i64,
    #[serde(default)]
    source: bool,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Analysis {
    commit: String,
    #[serde(default)]
    directory: String,
    #[serde(default)]
    offset: u32,
    days: i16,
    #[serde(default)]
    start: i64,
    #[serde(default)]
    end: i64,
    metric: String,
    mapping: String,
    #[serde(default)]
    contributors: Vec<String>,
    #[serde(default)]
    minimum: String,
    #[serde(default = "enabled")]
    panel: bool,
    #[serde(default = "enabled")]
    city: bool,
    #[serde(default)]
    committer: bool,
}

fn enabled() -> bool {
    true
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Workbench {
    name: String,
    #[serde(default)]
    members: BTreeMap<String, u16>,
    #[serde(default)]
    selection: Vec<String>,
    #[serde(default)]
    pins: Vec<String>,
    #[serde(default)]
    offsets: BTreeMap<String, BTreeMap<String, [f64; 3]>>,
    #[serde(default)]
    groups: BTreeMap<String, Group>,
    #[serde(default)]
    markers: BTreeMap<String, Marker>,
    #[serde(default)]
    changes: Vec<WorkspaceChange>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    visibility: Option<Visibility>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    observation: Option<Observation>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Group {
    color: [f64; 4],
    ids: Vec<String>,
    hidden: bool,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Marker {
    title: String,
    notes: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct WorkspaceChange {
    commit: String,
    #[serde(default)]
    base: String,
    #[serde(default)]
    path: String,
    kind: String,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Visibility {
    mode: String,
    ids: Vec<String>,
}
