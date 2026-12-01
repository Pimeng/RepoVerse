use std::collections::HashSet;

use repoverse_core::{Bytes, Error, ObjectId, Result};
use repoverse_git::{Cancellation, CommitSummary, decode_commit};

use crate::{Snapshot, index::SEARCH_BATCH};

/// Optional exact filters for a fixed-snapshot search. Text matches literal substrings.
#[derive(Clone, Default)]
pub struct SearchFilters {
    /// Recorded author name or email.
    pub author: String,
    /// Recorded committer name or email.
    pub committer: String,
    /// Full original commit message, including its body.
    pub message: String,
    /// Inclusive lower bound on the recorded committer time, in Unix seconds.
    pub start: Option<i64>,
    /// Inclusive upper bound on the recorded committer time, in Unix seconds.
    pub end: Option<i64>,
    /// Only commits with at least two recorded parents.
    pub merges: bool,
}

/// Search result with a stable row independent of the displayed prefix.
pub struct SearchHit {
    /// Fixed-snapshot row used to expand the 2D or 3D window.
    pub row: usize,
    /// Original object ID.
    pub id: ObjectId,
    /// Display fields for this commit.
    pub summary: CommitSummary,
}

const PAGE: usize = 200;

pub(crate) fn search(
    snapshot: &Snapshot,
    text: &str,
    tip: Option<&ObjectId>,
    offset: usize,
    filters: &SearchFilters,
    cancel: &Cancellation,
) -> Result<(Vec<SearchHit>, bool)> {
    if filters.start.zip(filters.end).is_some_and(|(a, b)| a > b) {
        return Err(Error::InvalidInput(
            "search start must precede its end".into(),
        ));
    }
    let text = text.to_lowercase();
    let hash = text.len() >= 4 && text.bytes().all(|b| b.is_ascii_hexdigit());
    let author = filters.author.to_lowercase();
    let committer = filters.committer.to_lowercase();
    let message = filters.message.to_lowercase();
    if tip.is_none()
        && (text.is_empty() || hash)
        && !filters.merges
        && filters.start.is_none()
        && filters.end.is_none()
        && author.is_empty()
        && committer.is_empty()
        && message.is_empty()
    {
        let mut page = Vec::with_capacity(PAGE + 1);
        let mut skipped = 0;
        'blocks: for batch in snapshot.order.batches(SEARCH_BATCH) {
            let (start, ids) = batch?;
            cancel.check()?;
            for (i, id) in ids.iter().enumerate() {
                if text.is_empty() || id.as_str().starts_with(&text) {
                    if skipped < offset {
                        skipped += 1;
                        continue;
                    }
                    page.push((start + i, id.clone()));
                    if page.len() > PAGE {
                        break 'blocks;
                    }
                }
            }
        }
        let more = page.len() > PAGE;
        page.truncate(PAGE);
        let absent: Vec<_> = page
            .iter()
            .filter(|(_, id)| snapshot.summary(id).is_none())
            .map(|(_, id)| (*id).clone())
            .collect();
        let original = if absent.is_empty() {
            Vec::new()
        } else {
            snapshot
                .index
                .open()
                .read(&snapshot.repository(cancel.clone()), &absent, cancel)?
        };
        let mut raw = original.into_iter();
        let mut results = Vec::with_capacity(page.len());
        for (row, id) in page {
            let summary = match snapshot.summary(&id) {
                Some(loaded) => loaded.clone(),
                None => {
                    CommitSummary::from_raw(
                        id.clone(),
                        &raw.next().expect("unloaded search result"),
                    )?
                    .1
                }
            };
            results.push(SearchHit {
                row,
                id: id.clone(),
                summary,
            });
        }
        return Ok((results, more));
    }
    let mut pending = tip.map(|id| HashSet::from([id.clone()]));
    let repo = snapshot.repository(cancel.clone());
    let mut index = snapshot.index.open();
    let mut results = Vec::with_capacity(PAGE);
    let mut skipped = 0;
    for batch in snapshot.order.batches(SEARCH_BATCH) {
        let (start, ids) = batch?;
        let contents = index.read(&repo, &ids, cancel)?;
        for (i, (id, raw)) in ids.iter().zip(contents).enumerate() {
            cancel.check()?;
            if let Some(reach) = &mut pending
                && !reach.remove(id)
            {
                continue;
            }
            let commit = decode_commit(id.clone(), &raw)?;
            if let Some(reach) = &mut pending
                && !snapshot.order.shallow_roots.contains(id)
            {
                reach.extend(commit.parents.iter().cloned());
            }
            if filters.merges && commit.parents.len() < 2
                || filters
                    .start
                    .is_some_and(|start| commit.committer_date.unix_seconds < start)
                || filters
                    .end
                    .is_some_and(|end| commit.committer_date.unix_seconds > end)
                || !identity_matches(&commit.author.name, &commit.author.email, &author)
                || !identity_matches(&commit.committer.name, &commit.committer.email, &committer)
                || !contains(&commit.message, &message)
            {
                continue;
            }
            let matches = text.is_empty()
                || (hash && id.as_str().starts_with(&text))
                || (!hash
                    && (contains(&commit.message, &text)
                        || identity_matches(&commit.author.name, &commit.author.email, &text)
                        || identity_matches(
                            &commit.committer.name,
                            &commit.committer.email,
                            &text,
                        )));
            if !matches {
                continue;
            }
            if skipped < offset {
                skipped += 1;
                continue;
            }
            if results.len() == PAGE {
                return Ok((results, true));
            }
            let row = start + i;
            let summary = match snapshot.summary(id) {
                Some(loaded) => loaded.clone(),
                None => CommitSummary::from_raw(id.clone(), &raw)?.1,
            };
            results.push(SearchHit {
                row,
                id: id.clone(),
                summary,
            });
        }
        if pending.as_ref().is_some_and(HashSet::is_empty) {
            break;
        }
    }
    Ok((results, false))
}

fn contains(value: &Bytes, lower: &str) -> bool {
    lower.is_empty()
        || String::from_utf8_lossy(value.as_slice())
            .to_lowercase()
            .contains(lower)
}

fn identity_matches(name: &Bytes, email: &Bytes, term: &str) -> bool {
    contains(name, term) || contains(email, term)
}
