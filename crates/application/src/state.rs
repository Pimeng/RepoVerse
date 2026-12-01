use repoverse_core::{Bytes, ObjectId};

/// The active repository view, shared by presentation layers.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum View {
    #[default]
    Graph,
    History,
    References,
    Files,
    Diff,
    /// Three-dimensional workspace using the same repository snapshot.
    Spatial,
    /// Historical files and directories at a pinned commit.
    CodeWorld,
}

/// Renderer-independent graph camera state.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Viewport {
    /// Horizontal pan in layout units.
    pub x: f64,
    /// Vertical pan in layout units.
    pub y: f64,
    /// Camera scale relative to the default view.
    pub zoom: f64,
}

impl Default for Viewport {
    fn default() -> Self {
        Self {
            x: 0.0,
            y: 0.0,
            zoom: 1.0,
        }
    }
}

/// Selection and navigation state for the current repository session.
#[derive(Default)]
pub struct AppState {
    /// Commit selected by graph, list or reference navigation.
    pub commit: Option<ObjectId>,
    /// Exact path bytes for the selected historical file.
    pub file: Option<Bytes>,
    /// Base (or empty tree) and target of the current comparison.
    pub comparison: Option<(Option<ObjectId>, ObjectId)>,
    /// Currently shown view.
    pub view: View,
    /// Renderer camera state.
    pub viewport: Viewport,
}
