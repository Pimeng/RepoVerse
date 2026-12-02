use std::path::{Path, PathBuf};

use godot::prelude::*;
use repoverse_application::research::ResearchExchange;
use repoverse_core::{Error, Result};
use serde_json::Value;

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
struct ResearchCodec;

#[godot_api]
impl ResearchCodec {
    #[func]
    fn normalize(&self, source: GString) -> VarDictionary {
        response(ResearchExchange::decode(source.to_string().as_bytes()).and_then(document))
    }

    #[func]
    fn read_exchange(&self, path: GString) -> VarDictionary {
        response(ResearchExchange::read(Path::new(&path.to_string())).and_then(document))
    }

    #[func]
    fn write_exchange(
        &self,
        path: GString,
        source: GString,
        roots: Array<PackedByteArray>,
    ) -> VarDictionary {
        response(
            write(&path.to_string(), &source.to_string(), &roots).map(|()| VarDictionary::new()),
        )
    }
}

fn write(path: &str, source: &str, roots: &Array<PackedByteArray>) -> Result<()> {
    if roots.is_empty() {
        return Err(Error::InvalidInput("no repository paths to protect".into()));
    }
    let roots = roots
        .iter_shared()
        .map(|raw| local_path(raw.as_slice()))
        .collect::<Result<Vec<_>>>()?;
    let roots: Vec<_> = roots.iter().map(PathBuf::as_path).collect();
    ResearchExchange::decode(source.as_bytes())?.write(Path::new(path), &roots)
}

fn local_path(raw: &[u8]) -> Result<PathBuf> {
    #[cfg(unix)]
    {
        use std::os::unix::ffi::OsStrExt;
        Ok(PathBuf::from(std::ffi::OsStr::from_bytes(raw)))
    }
    #[cfg(not(unix))]
    {
        std::str::from_utf8(raw).map(PathBuf::from).map_err(|_| {
            Error::InvalidInput("cannot protect an undecodable repository path".into())
        })
    }
}

fn response(result: Result<VarDictionary>) -> VarDictionary {
    match result {
        Ok(mut data) => {
            data.set("ok", true);
            data
        }
        Err(error) => {
            let mut data = VarDictionary::new();
            data.set("ok", false);
            data.set("error", GString::from(&error.to_string()));
            data
        }
    }
}

fn document(exchange: ResearchExchange) -> Result<VarDictionary> {
    let mut result = VarDictionary::new();
    result.set("data", variant(exchange.value()?));
    let ids: PackedStringArray = exchange
        .commits()
        .map(|id| GString::from(id.as_str()))
        .collect();
    result.set("commits", ids);
    Ok(result)
}

fn variant(value: Value) -> Variant {
    match value {
        Value::Null => Variant::nil(),
        Value::Bool(value) => value.to_variant(),
        Value::Number(value) => match value.as_i64() {
            Some(integer) => integer.to_variant(),
            None => value.as_f64().unwrap_or_default().to_variant(),
        },
        Value::String(value) => GString::from(&value).to_variant(),
        Value::Array(values) => values
            .into_iter()
            .map(variant)
            .collect::<VarArray>()
            .to_variant(),
        Value::Object(fields) => {
            let mut data = VarDictionary::new();
            for (key, value) in fields {
                data.set(GString::from(&key), variant(value));
            }
            data.to_variant()
        }
    }
}
