//! Backend-independent Git data and commit topology.

mod backend;
mod bytes;
mod code;
mod error;
mod graph;
mod model;

pub use backend::*;
pub use bytes::Bytes;
pub use code::*;
pub use error::{Error, Result};
pub use graph::*;
pub use model::*;
