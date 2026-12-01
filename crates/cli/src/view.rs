use std::io::{self, Write};

use anyhow::Result;
use repoverse_core::{
    Bytes, CommitPage, Diff, FileContent, GraphPage, Head, Reference, RepositoryInfo, Tree,
};
use serde::Serialize;

use crate::args::Format;

#[derive(Serialize)]
struct Envelope<'a, T> {
    schema_version: u32,
    data: &'a T,
}

pub(crate) fn write<T: TextView + Serialize>(
    output: &mut impl Write,
    format: Format,
    data: &T,
) -> Result<()> {
    match format {
        Format::Json => {
            serde_json::to_writer(
                &mut *output,
                &Envelope {
                    schema_version: 1,
                    data,
                },
            )?;
            writeln!(output)?;
        }
        Format::Text => data.write_text(output)?,
    }
    Ok(())
}

pub(crate) trait TextView {
    fn write_text(&self, output: &mut impl Write) -> io::Result<()>;
}

impl TextView for RepositoryInfo {
    fn write_text(&self, output: &mut impl Write) -> io::Result<()> {
        writeln!(output, "Git directory  {}", self.git_dir)?;
        writeln!(output, "Common directory  {}", self.common_dir)?;
        if let Some(path) = &self.work_tree {
            writeln!(output, "Worktree  {path}")?;
        }
        writeln!(
            output,
            "Bare  {}    Shallow  {}    Object format  {}",
            self.is_bare, self.is_shallow, self.object_format
        )?;
        match &self.head {
            Head::Attached { reference, id } => writeln!(output, "HEAD  {reference}  {id}")?,
            Head::Detached { id } => writeln!(output, "HEAD  {id}  (detached)")?,
            Head::Unborn { reference } => writeln!(output, "HEAD  {reference}  (unborn)")?,
        }
        for remote in &self.remotes {
            for url in &remote.fetch_urls {
                writeln!(output, "Remote {}  {url}  (fetch)", remote.name)?;
            }
            for url in &remote.push_urls {
                writeln!(output, "Remote {}  {url}  (push)", remote.name)?;
            }
        }
        Ok(())
    }
}

impl TextView for Vec<Reference> {
    fn write_text(&self, output: &mut impl Write) -> io::Result<()> {
        for reference in self {
            write!(
                output,
                "{}  {:?}  {}",
                reference.id, reference.kind, reference.name
            )?;
            if let Some(target) = &reference.symbolic_target {
                write!(output, " -> {target}")?;
            }
            writeln!(output)?;
        }
        Ok(())
    }
}

impl TextView for CommitPage {
    fn write_text(&self, output: &mut impl Write) -> io::Result<()> {
        for commit in &self.commits {
            let subject = commit
                .message
                .as_slice()
                .split(|&byte| byte == b'\n')
                .next()
                .unwrap_or_default();
            writeln!(
                output,
                "{}  {}  {}",
                commit.id,
                commit.author.name,
                Bytes::from(subject)
            )?;
        }
        if self.page.has_more {
            writeln!(
                output,
                "More commits available with --skip {}",
                self.page.skip + self.commits.len()
            )?;
        }
        Ok(())
    }
}

impl TextView for GraphPage {
    fn write_text(&self, output: &mut impl Write) -> io::Result<()> {
        for reference in self.graph.refs() {
            writeln!(output, "Ref {} -> {}", reference.name, reference.tip)?;
        }
        for id in self.graph.topological_order() {
            write!(output, "{id}")?;
            if let Some(parents) = self.graph.parents(id).filter(|parents| !parents.is_empty()) {
                write!(output, " ->")?;
                for parent in parents {
                    write!(output, " {parent}")?;
                }
            }
            writeln!(output)?;
        }
        for id in self.graph.missing_parents() {
            writeln!(output, "Boundary {id}")?;
        }
        if self.page.has_more {
            writeln!(
                output,
                "More commits available with --skip {}",
                self.page.skip + self.graph.nodes().len()
            )?;
        }
        Ok(())
    }
}

impl TextView for Tree {
    fn write_text(&self, output: &mut impl Write) -> io::Result<()> {
        for entry in &self.entries {
            writeln!(
                output,
                "{}  {:<12?}  {}  {}",
                entry.mode, entry.kind, entry.id, entry.path
            )?;
        }
        Ok(())
    }
}

impl TextView for FileContent {
    fn write_text(&self, output: &mut impl Write) -> io::Result<()> {
        if std::str::from_utf8(self.content.as_slice()).is_err()
            || self.content.as_slice().contains(&0)
        {
            writeln!(
                output,
                "{}  ({} bytes, use --raw or --format json)",
                self.path, self.size
            )
        } else {
            write_body(output, self.content.as_slice())
        }
    }
}

impl TextView for Diff {
    fn write_text(&self, output: &mut impl Write) -> io::Result<()> {
        for change in &self.changes {
            write!(output, "{:?}  ", change.kind)?;
            match (&change.old, &change.new) {
                (Some(old), Some(new)) if old.path != new.path => {
                    write!(output, "{} -> {}", old.path, new.path)?
                }
                (Some(side), _) | (_, Some(side)) => write!(output, "{}", side.path)?,
                _ => {}
            }
            if let (Some(additions), Some(deletions)) = (change.additions, change.deletions) {
                writeln!(output, "  +{additions} -{deletions}")?;
            } else {
                writeln!(output, "  binary")?;
            }
        }
        if let Some(patch) = &self.patch
            && !patch.as_slice().is_empty()
        {
            writeln!(output)?;
            write_body(output, patch.as_slice())?;
        }
        Ok(())
    }
}

fn write_body(output: &mut impl Write, bytes: &[u8]) -> io::Result<()> {
    for chunk in bytes.utf8_chunks() {
        // Keep the text layout while preventing control sequences from reaching a terminal.
        for ch in chunk.valid().chars() {
            if ch.is_control() && !matches!(ch, '\n' | '\t') {
                write!(output, "{}", ch.escape_debug())?;
            } else {
                write!(output, "{ch}")?;
            }
        }
        for byte in chunk.invalid() {
            write!(output, "\\x{byte:02x}")?;
        }
    }
    Ok(())
}
