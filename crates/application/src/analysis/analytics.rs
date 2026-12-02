use std::collections::{BTreeMap, HashMap, HashSet};

use repoverse_core::{
    Bytes, ChangeKind, CodeEntry, EntryKind, Error, FileChange, Identity, ObjectId, Repository,
    Result,
};
use repoverse_git::AnalysisCommit;
use sha2::{Digest, Sha256};

use super::{AnalysisCoverage, AnalysisRange, AnalysisScope, Scan, scan};
use crate::{code_world::CITY_PAGE_SIZE, inspection::validate_path};

const EXAMPLES: usize = 12;
const PEOPLE_LIMIT: usize = 300;
const MAX_TREE_ENTRIES: usize = 1_000_000;

/// Analytics projection for an immediate directory page in a selected version.
pub struct AnalyticsQuery {
    /// Ending commit in the first-parent path.
    pub commit: ObjectId,
    /// Raw directory bytes or an empty repository root.
    pub directory: Bytes,
    /// First child in bytewise path order.
    pub offset: usize,
    /// Maximum number of child records, bounded by the city page size.
    pub limit: usize,
    /// Inclusive committer-time selection.
    pub range: AnalysisRange,
}

/// One snapshot file or an aggregate over the current files in a directory.
pub struct AnalyticsEntry {
    /// Root-relative Git path bytes.
    pub path: Bytes,
    /// Whether this summarizes descendants.
    pub directory: bool,
    /// Observed path changes, with no value when a zero would be ambiguous.
    pub changes: Option<u64>,
    /// Most recent observed committer time in the selected interval.
    pub recent: Option<i64>,
    /// Added lines, unknown when any contributing Git count is unavailable.
    pub added: Option<u64>,
    /// Deleted lines, unknown when any contributing Git count is unavailable.
    pub deleted: Option<u64>,
    /// Number of distinct recorded authors, deduplicated across descendants.
    pub authors: Option<usize>,
    /// Snapshot bytes of the file or sum of supported blobs in a directory.
    pub bytes: Option<u64>,
    /// Creation timestamp, only for a current episode traced to an addition.
    pub created: Option<i64>,
    /// Number of current files under the entry, including links.
    pub files: usize,
    /// Observed changes per current file.
    pub average: Option<f64>,
    /// Exact author identities, stable for the same raw name and email.
    pub contributor_ids: Vec<String>,
    /// Exact committer identities, separate from author records.
    pub committer_ids: Vec<String>,
    /// Whether a contributor list is smaller than its true computed count.
    pub identities_limited: bool,
    /// Bounded example commits, newest first by traversal.
    pub commits: Vec<ObjectId>,
}

/// Rollup for one raw Git signature in one role.
pub struct ContributorActivity {
    /// Stable ID derived from the exact raw name and email pair.
    pub id: String,
    /// Original Git name without mailmap.
    pub name: Bytes,
    /// Original Git email without mailmap.
    pub email: Bytes,
    /// Number of comparisons whose commit recorded this identity.
    pub commits: usize,
    /// Number of distinct paths touched in those comparisons.
    pub files: usize,
    /// Added lines, unknown if any contributing count is missing.
    pub added: Option<u64>,
    /// Deleted lines, unknown if any contributing count is missing.
    pub deleted: Option<u64>,
    /// Latest example commits by first-parent order.
    pub examples: Vec<ObjectId>,
    /// Small set of original Git paths touched by those commits.
    pub paths: Vec<Bytes>,
}

/// Bounded payload suitable for painting a city page or browsing contributors.
pub struct AnalyticsPage {
    /// Repository, snapshot and exact time bounds used for the measurement.
    pub scope: AnalysisScope,
    /// Scan coverage and cache activity.
    pub coverage: AnalysisCoverage,
    /// Queried directory, empty for the root.
    pub directory: Bytes,
    /// First projected child in bytewise order.
    pub offset: usize,
    /// Total immediate children at the snapshot, before paging.
    pub total: usize,
    /// Total distinct raw author signatures observed in range.
    pub author_count: usize,
    /// Total distinct raw committer signatures observed in range.
    pub committer_count: usize,
    /// File and directory metrics for this page.
    pub entries: Vec<AnalyticsEntry>,
    /// Rank-ordered authors across all observed paths, including removed files.
    pub contributors: Vec<ContributorActivity>,
    /// Rank-ordered committers across all observed paths.
    pub committers: Vec<ContributorActivity>,
}

#[derive(Default)]
pub(crate) struct AnalyticsCache(Option<Data>);

struct Data {
    scope: AnalysisScope,
    range: AnalysisRange,
    coverage: AnalysisCoverage,
    tree: BTreeMap<Vec<u8>, CodeEntry>,
    histories: HashMap<Bytes, PathHistory>,
    authors: People,
    committers: People,
}

impl AnalyticsCache {
    pub(crate) fn page(
        &mut self,
        scan: &Scan<'_>,
        query: &AnalyticsQuery,
    ) -> Result<AnalyticsPage> {
        if query.limit == 0 || query.limit > CITY_PAGE_SIZE {
            return Err(Error::InvalidInput("invalid analytics page size".into()));
        }
        if !query.directory.as_slice().is_empty() {
            validate_path(&query.directory)?;
        }
        let reused = self
            .0
            .as_ref()
            .is_some_and(|data| data.scope.commit == query.commit && data.range == query.range);
        if !reused {
            self.0 = Some(Data::build(scan, query)?);
        }
        let data = self.0.as_ref().expect("prepared analysis");
        (scan.progress)(90);
        data.project(scan, query, reused)
    }
}

impl Data {
    fn build(scan: &Scan<'_>, query: &AnalyticsQuery) -> Result<Self> {
        let scope = scan::scope(
            scan.snapshot,
            scan.repo,
            &query.commit,
            Some(query.range),
            true,
        )?;
        let end = scope.end.expect("analytics range has a snapshot ceiling");
        let page = scan
            .repo
            .code_entries(&scope.tree, &[], true, 0, MAX_TREE_ENTRIES)?;
        if page.total != page.entries.len() {
            return Err(Error::LimitExceeded {
                resource: "analyzed snapshot entries",
                limit: MAX_TREE_ENTRIES as u64,
            });
        }
        let mut tree = BTreeMap::new();
        for entry in page.entries {
            scan.cancel.check()?;
            tree.insert(entry.path.as_slice().to_vec(), entry);
        }
        let mut authors = People::default();
        let mut committers = People::default();
        let mut histories: HashMap<Bytes, PathHistory> = HashMap::new();
        let mut rank = 0;
        let coverage = scan.run(&scope, |commit, changes| {
            rank += 1;
            let time = commit.committer_unix_seconds;
            let included = scope.start.is_none_or(|start| time >= start) && time <= end;
            let people = included.then(|| {
                (
                    authors.record(&commit.author, &commit.id),
                    committers.record(&commit.committer, &commit.id),
                )
            });
            for change in changes {
                scan.cancel.check()?;
                let Some(side) = change.new.as_ref().or(change.old.as_ref()) else {
                    continue;
                };
                let path = &side.path;
                if let Some((author, committer)) = people {
                    authors.records[author].record(&change);
                    committers.records[committer].record(&change);
                }
                if !tree
                    .get(path.as_slice())
                    .is_some_and(|entry| entry.kind != EntryKind::Tree)
                {
                    continue;
                }
                let history = histories.entry(path.clone()).or_default();
                if history.birth == Birth::Unresolved {
                    history.birth = match change.kind {
                        ChangeKind::Added if time <= end => Birth::Added(time),
                        ChangeKind::Added => Birth::Unknown,
                        ChangeKind::Renamed
                        | ChangeKind::Copied
                        | ChangeKind::TypeChanged
                        | ChangeKind::Deleted => Birth::Unknown,
                        ChangeKind::Modified => Birth::Unresolved,
                    };
                }
                if let Some((author, committer)) = people {
                    history
                        .stats
                        .record(rank, commit, &change, author, committer);
                }
            }
            Ok(true)
        })?;
        Ok(Self {
            scope,
            range: query.range,
            coverage,
            tree,
            histories,
            authors,
            committers,
        })
    }

    fn project(
        &self,
        scan: &Scan<'_>,
        query: &AnalyticsQuery,
        reused: bool,
    ) -> Result<AnalyticsPage> {
        let directory = query.directory.as_slice();
        if !directory.is_empty()
            && !self
                .tree
                .get(directory)
                .is_some_and(|entry| entry.kind == EntryKind::Tree)
        {
            return Err(Error::PathNotFound(query.directory.clone()));
        }
        let prefix = if directory.is_empty() {
            Vec::new()
        } else {
            [directory, b"/"].concat()
        };
        let children = self
            .tree
            .range(prefix.clone()..)
            .take_while(|(path, _)| path.starts_with(&prefix))
            .filter(|(path, _)| !path[prefix.len()..].contains(&b'/'));
        let mut total = 0;
        let mut entries = Vec::new();
        for (_, child) in children {
            scan.cancel.check()?;
            if total >= query.offset && entries.len() < query.limit {
                entries.push(self.metrics(scan, child)?);
            }
            total += 1;
        }
        let mut coverage = self.coverage.clone();
        coverage.reused = reused;
        if reused {
            coverage.git_batches = 0;
            coverage.cache_hits = 0;
        }
        coverage.cache_bytes = scan.snapshot.index.analysis_bytes();
        Ok(AnalyticsPage {
            scope: self.scope.clone(),
            coverage,
            directory: query.directory.clone(),
            offset: query.offset,
            total,
            author_count: self.authors.records.len(),
            committer_count: self.committers.records.len(),
            entries,
            contributors: self.authors.top(),
            committers: self.committers.top(),
        })
    }

    fn metrics(&self, scan: &Scan<'_>, child: &CodeEntry) -> Result<AnalyticsEntry> {
        let directory = child.kind == EntryKind::Tree;
        let complete = self.coverage.complete();
        let mut files = 1;
        let mut bytes = child.size;
        let mut stats = Stats::default();
        let mut created = None;
        if directory {
            files = 0;
            bytes = Some(0);
            let prefix = [child.path.as_slice(), b"/"].concat();
            for (_, file) in self
                .tree
                .range(prefix.clone()..)
                .take_while(|(path, _)| path.starts_with(&prefix))
            {
                scan.cancel.check()?;
                if file.kind != EntryKind::Tree {
                    files += 1;
                    bytes = bytes.zip(file.size).map(|(total, size)| total + size);
                    if let Some(history) = self.histories.get(&file.path) {
                        stats.combine(&history.stats);
                    }
                }
            }
        } else if let Some(history) = self.histories.get(&child.path) {
            stats = history.stats.clone();
            if let Birth::Added(time) = history.birth
                && !self.coverage.rename_detection_limited
            {
                created = Some(time);
            }
        }
        let counts_known = complete || stats.changes > 0;
        let changes = counts_known.then_some(stats.changes);
        let identities_limited =
            stats.authors.len() > PEOPLE_LIMIT || stats.committers.len() > PEOPLE_LIMIT;
        Ok(AnalyticsEntry {
            path: child.path.clone(),
            directory,
            changes,
            recent: stats.recent,
            added: counts_known.then(|| stats.lines.added()).flatten(),
            deleted: counts_known.then(|| stats.lines.deleted()).flatten(),
            authors: counts_known.then_some(stats.authors.len()),
            bytes,
            created,
            files,
            average: changes
                .filter(|_| files > 0)
                .map(|total| total as f64 / files as f64),
            contributor_ids: self.authors.ids(&stats.authors),
            committer_ids: self.committers.ids(&stats.committers),
            identities_limited,
            commits: stats.examples.into_iter().map(|(_, id)| id).collect(),
        })
    }
}

#[derive(Default)]
struct PathHistory {
    birth: Birth,
    stats: Stats,
}

#[derive(Default, PartialEq, Eq)]
enum Birth {
    #[default]
    Unresolved,
    Unknown,
    Added(i64),
}

#[derive(Clone, Default)]
struct Stats {
    changes: u64,
    recent: Option<i64>,
    lines: Lines,
    authors: HashSet<usize>,
    committers: HashSet<usize>,
    examples: Vec<(usize, ObjectId)>,
}

impl Stats {
    fn record(
        &mut self,
        rank: usize,
        commit: &AnalysisCommit,
        change: &FileChange,
        author: usize,
        committer: usize,
    ) {
        self.changes += 1;
        self.recent = self.recent.max(Some(commit.committer_unix_seconds));
        self.lines.record(change);
        self.authors.insert(author);
        self.committers.insert(committer);
        if self.examples.len() < EXAMPLES {
            self.examples.push((rank, commit.id.clone()));
        }
    }

    fn combine(&mut self, stats: &Self) {
        self.changes += stats.changes;
        self.recent = self.recent.max(stats.recent);
        self.lines.combine(stats.lines);
        self.authors.extend(&stats.authors);
        self.committers.extend(&stats.committers);
        self.examples.extend(stats.examples.iter().cloned());
        self.examples.sort_unstable_by_key(|(rank, _)| *rank);
        self.examples.dedup_by_key(|(rank, _)| *rank);
        self.examples.truncate(EXAMPLES);
    }
}

#[derive(Clone, Copy, Default)]
struct Lines {
    insertions: u64,
    removals: u64,
    unknown: bool,
}

impl Lines {
    fn record(&mut self, change: &FileChange) {
        self.unknown |= change.additions.is_none() || change.deletions.is_none();
        self.insertions = self
            .insertions
            .saturating_add(change.additions.unwrap_or_default());
        self.removals = self
            .removals
            .saturating_add(change.deletions.unwrap_or_default());
    }

    fn combine(&mut self, other: Self) {
        self.unknown |= other.unknown;
        self.insertions = self.insertions.saturating_add(other.insertions);
        self.removals = self.removals.saturating_add(other.removals);
    }

    fn added(self) -> Option<u64> {
        (!self.unknown).then_some(self.insertions)
    }
    fn deleted(self) -> Option<u64> {
        (!self.unknown).then_some(self.removals)
    }
}

#[derive(Default)]
struct People {
    index: HashMap<(Bytes, Bytes), usize>,
    records: Vec<Person>,
}

impl People {
    fn record(&mut self, identity: &Identity, commit: &ObjectId) -> usize {
        let key = (identity.name.clone(), identity.email.clone());
        let index = *self.index.entry(key).or_insert_with(|| {
            let mut hash = Sha256::new();
            hash.update((identity.name.as_slice().len() as u64).to_le_bytes());
            hash.update(identity.name.as_slice());
            hash.update(identity.email.as_slice());
            let index = self.records.len();
            self.records.push(Person {
                id: format!("{:x}", hash.finalize()),
                name: identity.name.clone(),
                email: identity.email.clone(),
                commits: 0,
                lines: Lines::default(),
                files: HashSet::new(),
                examples: Vec::new(),
                paths: Vec::new(),
            });
            index
        });
        let person = &mut self.records[index];
        person.commits += 1;
        example(&mut person.examples, commit);
        index
    }

    fn ids(&self, members: &HashSet<usize>) -> Vec<String> {
        let mut members: Vec<_> = members.iter().copied().collect();
        members.sort_unstable();
        members
            .into_iter()
            .take(PEOPLE_LIMIT)
            .map(|member| self.records[member].id.clone())
            .collect()
    }

    fn top(&self) -> Vec<ContributorActivity> {
        let mut people: Vec<_> = self.records.iter().collect();
        people.sort_unstable_by(|a, b| b.commits.cmp(&a.commits).then_with(|| a.id.cmp(&b.id)));
        people
            .into_iter()
            .take(PEOPLE_LIMIT)
            .map(Person::activity)
            .collect()
    }
}

struct Person {
    id: String,
    name: Bytes,
    email: Bytes,
    commits: usize,
    lines: Lines,
    files: HashSet<Bytes>,
    examples: Vec<ObjectId>,
    paths: Vec<Bytes>,
}

impl Person {
    fn record(&mut self, change: &FileChange) {
        self.lines.record(change);
        let old = change
            .old
            .as_ref()
            .filter(|_| change.kind != ChangeKind::Copied);
        for side in old.into_iter().chain(change.new.iter()) {
            if self.files.insert(side.path.clone()) && self.paths.len() < EXAMPLES {
                self.paths.push(side.path.clone());
            }
        }
    }

    fn activity(&self) -> ContributorActivity {
        ContributorActivity {
            id: self.id.clone(),
            name: self.name.clone(),
            email: self.email.clone(),
            commits: self.commits,
            files: self.files.len(),
            added: self.lines.added(),
            deleted: self.lines.deleted(),
            examples: self.examples.clone(),
            paths: self.paths.clone(),
        }
    }
}

fn example(examples: &mut Vec<ObjectId>, id: &ObjectId) {
    if examples.len() < EXAMPLES && !examples.contains(id) {
        examples.push(id.clone());
    }
}
