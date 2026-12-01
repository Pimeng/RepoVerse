use std::fmt;

use base64::{Engine, engine::general_purpose::STANDARD};
use serde::{Serialize, Serializer, ser::SerializeStruct};

/// A lossless Git byte string. JSON uses an encoding tag and a string payload.
#[derive(Clone, Debug, Default, Eq, PartialEq, Hash)]
pub struct Bytes(Vec<u8>);

impl Bytes {
    /// Takes ownership of bytes without interpreting their encoding.
    pub fn new(bytes: Vec<u8>) -> Self {
        Self(bytes)
    }

    /// The exact bytes stored in Git.
    pub fn as_slice(&self) -> &[u8] {
        &self.0
    }
}

impl From<&[u8]> for Bytes {
    fn from(bytes: &[u8]) -> Self {
        Self(bytes.to_vec())
    }
}

impl Serialize for Bytes {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut fields = serializer.serialize_struct("Bytes", 2)?;
        match std::str::from_utf8(&self.0) {
            Ok(text) => {
                fields.serialize_field("encoding", "utf8")?;
                fields.serialize_field("data", text)?;
            }
            Err(_) => {
                fields.serialize_field("encoding", "base64")?;
                fields.serialize_field("data", &STANDARD.encode(&self.0))?;
            }
        }
        fields.end()
    }
}

impl fmt::Display for Bytes {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("\"")?;
        for chunk in self.0.utf8_chunks() {
            for ch in chunk.valid().chars() {
                if ch == '\'' {
                    f.write_str("'")?;
                } else {
                    write!(f, "{}", ch.escape_debug())?;
                }
            }
            for byte in chunk.invalid() {
                write!(f, "\\x{byte:02x}")?;
            }
        }
        f.write_str("\"")
    }
}
