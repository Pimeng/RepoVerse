use std::{
    env,
    fs::{self, File, OpenOptions},
    io,
    path::{Path, PathBuf},
    time::{Duration, Instant},
};

use repoverse_core::{Error, ObjectId, Reference, RepositoryInfo, Result};
use repoverse_git::{Cancellation, GitRepository};
use rusqlite::{Connection, OptionalExtension, limits::Limit, params};
use sha2::{Digest, Sha256};

const DATABASE_LIMIT: u64 = 512 * 1024 * 1024;
const TOTAL_LIMIT: u64 = 2 * 1024 * 1024 * 1024;
const OBJECT_LIMIT: usize = 4 * 1024 * 1024;
const BATCH_LIMIT: usize = 512 * 1024 * 1024;
pub(crate) const BATCH: usize = 65_536;
pub(crate) const SEARCH_BATCH: usize = 4096;

/// Statistics for the most recent indexed operation on a repository.
#[derive(Clone, Debug, Default)]
pub struct IndexStatus {
    /// SQLite main-file size in bytes.
    pub bytes: u64,
    /// Objects successfully authenticated against their requested Git ID.
    pub hits: usize,
    /// Objects read from Git.
    pub misses: usize,
    /// User-visible index condition.
    pub status: String,
    /// SQLite lookup and authentication wall time.
    pub lookup_time: Duration,
    /// Batched raw Git object read wall time.
    pub git_time: Duration,
    /// SQLite insertion and transaction commit wall time.
    pub write_time: Duration,
    /// Number of cat-file batches.
    pub batches: usize,
}

pub(crate) fn default_root() -> Option<PathBuf> {
    #[cfg(windows)]
    let base = env::var_os("LOCALAPPDATA").map(PathBuf::from);
    #[cfg(target_os = "macos")]
    let base = env::var_os("HOME").map(|p| PathBuf::from(p).join("Library/Caches"));
    #[cfg(all(unix, not(target_os = "macos")))]
    let base = env::var_os("XDG_CACHE_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .or_else(|| env::var_os("HOME").map(|p| PathBuf::from(p).join(".cache")));
    base.filter(|p| p.is_absolute())
        .map(|p| p.join("RepoVerse").join("indexes-v1"))
}

#[derive(Clone)]
pub(crate) struct IndexLocation {
    file: Option<PathBuf>,
}

impl IndexLocation {
    pub fn new(root: Option<&Path>, info: &RepositoryInfo) -> Self {
        let file = root.filter(|root| safe_location(root, info)).map(|root| {
            root.join(format!(
                "{:x}.sqlite3",
                Sha256::digest(info.common_dir.as_slice())
            ))
        });
        Self { file }
    }

    pub fn open(&self) -> Index {
        let opened = self
            .file
            .as_deref()
            .ok_or_else(|| io::Error::other("cache directory unavailable"))
            .and_then(|file| Database::open(file).map_err(io::Error::other));
        let status = opened
            .as_ref()
            .map_or_else(|error| format!("Using Git · {error}"), |_| "Ready".into());
        Index {
            db: opened.ok(),
            file: self.file.clone(),
            stats: IndexStatus {
                status,
                ..Default::default()
            },
        }
    }

    pub fn clear(&self, all: bool) -> Result<IndexStatus> {
        let file = self
            .file
            .as_ref()
            .ok_or_else(|| Error::InvalidInput("index directory unavailable".into()))?;
        let root = file.parent().expect("index parent");
        let _lock = lease(root)?;
        let mut files = vec![file.clone()];
        if all {
            files.clear();
            for entry in fs::read_dir(root)? {
                let entry = entry?;
                let path = entry.path();
                if entry.file_type()?.is_file() && owned_database(&path) {
                    files.push(path);
                }
            }
        }
        for file in files {
            // All RepoVerse SQLite connections hold the same OS lease. Removing an
            // interrupted rollback journal is safe when its entire database is cleared.
            for item in [file.clone(), file.with_extension("sqlite3-journal")] {
                match fs::symlink_metadata(&item) {
                    Ok(meta) if meta.is_file() && !meta.file_type().is_symlink() => {
                        fs::remove_file(item)?
                    }
                    Ok(_) => {
                        return Err(Error::InvalidInput(
                            "unexpected file in the index directory".into(),
                        ));
                    }
                    Err(error) if error.kind() == io::ErrorKind::NotFound => (),
                    Err(error) => return Err(error.into()),
                }
            }
        }
        Ok(IndexStatus {
            status: "Cleared".into(),
            ..Default::default()
        })
    }
}

fn safe_location(root: &Path, info: &RepositoryInfo) -> bool {
    if !root.is_absolute() {
        return false;
    }
    // Resolve existing ancestors before creating anything, including through a linked home folder.
    let Some((ancestor, resolved)) = root
        .ancestors()
        .find_map(|p| fs::canonicalize(p).ok().map(|resolved| (p, resolved)))
    else {
        return false;
    };
    let destination = resolved.join(root.strip_prefix(ancestor).expect("ancestor"));
    [&info.common_dir, &info.git_dir]
        .into_iter()
        .chain(info.work_tree.as_ref())
        .all(|dir| {
            #[cfg(windows)]
            let path = std::str::from_utf8(dir.as_slice()).ok().map(PathBuf::from);
            #[cfg(unix)]
            let path = Some(PathBuf::from(
                <std::ffi::OsStr as std::os::unix::ffi::OsStrExt>::from_bytes(dir.as_slice()),
            ));
            path.and_then(|p| fs::canonicalize(p).ok())
                .is_some_and(|p| !destination.starts_with(p))
        })
}

fn owned_database(path: &Path) -> bool {
    path.extension().is_some_and(|ext| ext == "sqlite3")
        && path
            .file_stem()
            .and_then(|s| s.to_str())
            .is_some_and(|s| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit()))
}

fn lease(root: &Path) -> io::Result<File> {
    fs::create_dir_all(root)?;
    let lock = OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .read(true)
        .open(root.join("index.lock"))?;
    fs2::FileExt::try_lock_exclusive(&lock).map_err(|_| io::Error::other("index is busy"))?;
    Ok(lock)
}

struct Database {
    connection: Connection,
    // Release after SQLite closes, including rollback journal cleanup.
    _lock: File,
}

impl Database {
    fn open(file: &Path) -> std::result::Result<Self, Box<dyn std::error::Error + Send + Sync>> {
        let root = file.parent().expect("index parent");
        let lock = lease(root)?;
        if fs::symlink_metadata(file).is_ok_and(|m| !m.is_file() || m.file_type().is_symlink()) {
            return Err("unexpected index file type".into());
        }
        let mut other_bytes: u64 = 0;
        for entry in fs::read_dir(root)? {
            let entry = entry?;
            if entry.path() != file && owned_database(&entry.path()) {
                other_bytes = other_bytes.saturating_add(entry.metadata()?.len());
            }
        }
        let budget = DATABASE_LIMIT.min(TOTAL_LIMIT.saturating_sub(other_bytes));
        if budget < 65536 {
            return Err("cache capacity reached".into());
        }
        let conn = Connection::open(file)?;
        conn.busy_timeout(Duration::from_millis(50))?;
        conn.set_limit(Limit::SQLITE_LIMIT_LENGTH, (OBJECT_LIMIT + 8192) as i32)?;
        conn.execute_batch("PRAGMA trusted_schema=OFF; PRAGMA journal_mode=DELETE; PRAGMA synchronous=NORMAL; PRAGMA cache_size=-65536; PRAGMA mmap_size=134217728;")?;
        let page_size: u64 = conn.query_row("PRAGMA page_size", [], |row| row.get(0))?;
        conn.pragma_update(None, "max_page_count", budget / page_size)?;
        let version: u32 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        if version == 0 {
            conn.execute_batch(
                "BEGIN IMMEDIATE;
                CREATE TABLE objects(oid BLOB PRIMARY KEY, raw BLOB NOT NULL);
                CREATE TABLE capture(name BLOB PRIMARY KEY, oid TEXT NOT NULL);
                PRAGMA user_version=1; COMMIT;",
            )?;
        } else if version != 1 {
            return Err("unknown index version; clear to rebuild".into());
        }
        Ok(Self {
            connection: conn,
            _lock: lock,
        })
    }

    fn lookup(&self, ids: &[ObjectId], cancel: &Cancellation) -> Result<Vec<Option<Vec<u8>>>> {
        let tx = self
            .connection
            .unchecked_transaction()
            .map_err(cache_error)?;
        let mut lookup = tx
            .prepare_cached("SELECT raw FROM objects WHERE oid=?")
            .map_err(cache_error)?;
        let mut found = Vec::with_capacity(ids.len());
        let mut bytes = 0;
        for id in ids {
            cancel.check()?;
            let raw: Option<Vec<u8>> = lookup
                .query_row([binary_id(id).as_slice()], |r| r.get(0))
                .optional()
                .map_err(cache_error)?;
            if let Some(raw) = &raw {
                bytes += raw.len();
                if raw.len() > OBJECT_LIMIT || bytes > BATCH_LIMIT || !authentic(id, raw) {
                    return Err(Error::InvalidData(
                        "index integrity check failed; clear to rebuild".into(),
                    ));
                }
            }
            found.push(raw);
        }
        Ok(found)
    }

    fn insert(
        &mut self,
        ids: &[ObjectId],
        contents: &[Vec<u8>],
        cancel: &Cancellation,
    ) -> Result<()> {
        let tx = self.connection.transaction().map_err(cache_error)?;
        {
            let mut put = tx
                .prepare_cached("INSERT OR IGNORE INTO objects VALUES(?,?)")
                .map_err(cache_error)?;
            for (id, raw) in ids.iter().zip(contents) {
                cancel.check()?;
                put.execute(params![binary_id(id).as_slice(), raw])
                    .map_err(cache_error)?;
            }
        }
        tx.commit().map_err(cache_error)
    }
}

fn cache_error(error: rusqlite::Error) -> Error {
    Error::Io(io::Error::other(error))
}

fn binary_id(id: &ObjectId) -> Vec<u8> {
    let digit = |b| if b <= b'9' { b - b'0' } else { b - b'a' + 10 };
    id.as_str()
        .as_bytes()
        .chunks_exact(2)
        .map(|p| digit(p[0]) << 4 | digit(p[1]))
        .collect()
}

fn authentic(id: &ObjectId, raw: &[u8]) -> bool {
    fn matches<D: Digest>(id: &ObjectId, bytes: &[u8]) -> bool {
        let mut hash = D::new();
        hash.update(format!("commit {}\0", bytes.len()));
        hash.update(bytes);
        const HEX: &[u8] = b"0123456789abcdef";
        hash.finalize()
            .iter()
            .zip(id.as_str().as_bytes().chunks_exact(2))
            .all(|(&byte, pair)| pair == [HEX[(byte >> 4) as usize], HEX[(byte & 15) as usize]])
    }
    match id.as_str().len() {
        40 => matches::<sha1::Sha1>(id, raw),
        64 => matches::<Sha256>(id, raw),
        _ => false,
    }
}

pub(crate) struct Index {
    db: Option<Database>,
    file: Option<PathBuf>,
    stats: IndexStatus,
}

impl Index {
    pub fn status(&self) -> IndexStatus {
        let mut stats = self.stats.clone();
        stats.bytes = self
            .file
            .as_ref()
            .and_then(|p| fs::metadata(p).ok())
            .map_or(0, |m| m.len());
        stats
    }

    fn fallback(&mut self, error: Error) -> Result<()> {
        if matches!(error, Error::Canceled) {
            return Err(error);
        }
        self.stats.status = format!("Using Git · {error}");
        self.db = None;
        Ok(())
    }

    pub fn note_refs(
        &mut self,
        refs: &[Reference],
        head: Option<&ObjectId>,
        cancel: &Cancellation,
    ) -> Result<()> {
        let Some(db) = self.db.as_mut() else {
            return Ok(());
        };
        let update = (|| -> Result<()> {
            let tx = db.connection.transaction().map_err(cache_error)?;
            tx.execute("DELETE FROM capture", []).map_err(cache_error)?;
            {
                let mut put = tx
                    .prepare_cached("INSERT INTO capture VALUES(?,?)")
                    .map_err(cache_error)?;
                if let Some(head) = head {
                    put.execute(params![b"HEAD".as_slice(), head.as_str()])
                        .map_err(cache_error)?;
                }
                for item in refs {
                    cancel.check()?;
                    put.execute(params![item.name.as_slice(), item.id.as_str()])
                        .map_err(cache_error)?;
                }
            }
            tx.commit().map_err(cache_error)
        })();
        if let Err(error) = update {
            self.fallback(error)?;
        }
        Ok(())
    }

    pub fn read(
        &mut self,
        repo: &GitRepository,
        ids: &[ObjectId],
        cancel: &Cancellation,
    ) -> Result<Vec<Vec<u8>>> {
        cancel.check()?;
        let started = Instant::now();
        let mut found = match self.db.as_ref().map(|db| db.lookup(ids, cancel)) {
            Some(Ok(found)) => found,
            Some(Err(error)) => {
                self.fallback(error)?;
                vec![None; ids.len()]
            }
            None => vec![None; ids.len()],
        };
        self.stats.lookup_time += started.elapsed();
        let missing: Vec<_> = ids
            .iter()
            .zip(&found)
            .filter(|(_, v)| v.is_none())
            .map(|(id, _)| id.clone())
            .collect();
        self.stats.hits += ids.len() - missing.len();
        self.stats.misses += missing.len();
        if !missing.is_empty() {
            let started = Instant::now();
            let contents = repo.raw_commits(missing.clone())?;
            self.stats.git_time += started.elapsed();
            self.stats.batches += 1;
            let started = Instant::now();
            if let Some(db) = &mut self.db
                && let Err(error) = db.insert(&missing, &contents, cancel)
            {
                self.fallback(error)?;
            }
            self.stats.write_time += started.elapsed();
            let mut items = contents.into_iter();
            for entry in &mut found {
                if entry.is_none() {
                    *entry = items.next();
                }
            }
        }
        Ok(found
            .into_iter()
            .map(|v| v.expect("validated Git batch length"))
            .collect())
    }
}
impl IndexLocation {
    pub(crate) fn analysis_bytes(&self) -> u64 {
        self.file
            .as_ref()
            .and_then(|file| fs::metadata(file).ok())
            .map_or(0, |meta| meta.len())
    }

    pub(crate) fn read_analysis(&self, key: &[u8; 32]) -> Option<Vec<u8>> {
        let index = self.open();
        let db = index.db.as_ref()?;
        let (raw, hash): (Vec<u8>, Vec<u8>) = db
            .connection
            .query_row(
                "SELECT raw, checksum FROM analysis_batches WHERE key=?",
                [key.as_slice()],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .ok()?;
        (Sha256::digest(&raw)[..] == hash).then_some(raw)
    }

    pub(crate) fn save_analysis(&self, key: &[u8; 32], raw: &[u8], cancel: &Cancellation) {
        const MAX_CACHED_BATCH: usize = 4 * 1024 * 1024;
        if raw.len() > MAX_CACHED_BATCH || cancel.is_canceled() {
            return;
        }
        let index = self.open();
        let Some(db) = index.db.as_ref() else { return };
        // Check again under the lease so a canceled scan cannot write an old
        // batch after another worker successfully clears the database.
        if cancel.is_canceled() {
            return;
        }
        let _ = db.connection.execute_batch(
            "CREATE TABLE IF NOT EXISTS analysis_batches(
                key BLOB PRIMARY KEY, raw BLOB NOT NULL, checksum BLOB NOT NULL
            ) WITHOUT ROWID",
        );
        let hash = Sha256::digest(raw);
        let _ = db.connection.execute(
            "INSERT OR REPLACE INTO analysis_batches VALUES(?,?,?)",
            params![key.as_slice(), raw, &hash[..]],
        );
    }

    /// Immutable length metadata for changed blob sides. An unavailable cache always falls back to Git.
    pub(crate) fn blob_metrics(
        &self,
        repo: &GitRepository,
        format: &str,
        ids: &[ObjectId],
        cancel: &Cancellation,
    ) -> Result<Vec<Option<u64>>> {
        let mut index = self.open();
        let Some(db) = index.db.as_mut() else {
            return repo.blob_sizes(ids);
        };
        let lookup = || -> std::result::Result<Vec<Option<u64>>, rusqlite::Error> {
            db.connection.execute_batch("CREATE TABLE IF NOT EXISTS blob_sizes(format TEXT NOT NULL, oid BLOB NOT NULL, bytes INTEGER NOT NULL CHECK(bytes >= 0), PRIMARY KEY(format,oid)) WITHOUT ROWID")?;
            let mut stmt = db
                .connection
                .prepare_cached("SELECT bytes FROM blob_sizes WHERE format=? AND oid=?")?;
            let mut found = Vec::with_capacity(ids.len());
            for id in ids {
                if cancel.is_canceled() {
                    break;
                }
                found.push(
                    stmt.query_row(params![format, binary_id(id)], |row| row.get(0))
                        .optional()?,
                );
            }
            Ok(found)
        };
        let found = lookup();
        cancel.check()?;
        let Ok(mut sizes) = found else {
            return repo.blob_sizes(ids);
        };
        let missing: Vec<_> = ids
            .iter()
            .zip(&sizes)
            .filter(|(_, size)| size.is_none())
            .map(|(id, _)| id.clone())
            .collect();
        if missing.is_empty() {
            return Ok(sizes);
        }
        let fresh = repo.blob_sizes(&missing)?;
        // Cache writes are optional; the independently verified preview checks the object's size again.
        if let Ok(tx) = db.connection.transaction() {
            let saved = (|| -> rusqlite::Result<()> {
                let mut stmt =
                    tx.prepare_cached("INSERT OR REPLACE INTO blob_sizes VALUES(?,?,?)")?;
                for (id, size) in missing.iter().zip(&fresh) {
                    if cancel.is_canceled() {
                        break;
                    }
                    if let Some(bytes) = size {
                        stmt.execute(params![format, binary_id(id), bytes])?;
                    }
                }
                Ok(())
            })();
            cancel.check()?;
            if saved.is_ok() {
                let _ = tx.commit();
            }
        }
        let mut iter = fresh.into_iter();
        for size in &mut sizes {
            if size.is_none() {
                *size = iter.next().expect("missing blob result");
            }
        }
        Ok(sizes)
    }
}

#[cfg(test)]
#[path = "../../../tests/fixtures/mod.rs"]
mod fixtures;

#[cfg(test)]
mod tests {
    use super::*;
    use repoverse_core::Repository;

    #[test]
    fn sqlite_full_rolls_back_and_the_git_result_remains_available() {
        let f = fixtures::Fixture::new();
        let tree = String::from_utf8(fixtures::git(&f.repo, ["mktree"], Some(b""))).unwrap();
        let raw = format!(
            "tree {}\nauthor Index <index@fixture> 1700000000 +0000\ncommitter Index <index@fixture> 1700000000 +0000\n\n{}\n",
            tree.trim(),
            "data".repeat(32 * 1024)
        );
        let oid = String::from_utf8(fixtures::git(
            &f.repo,
            ["hash-object", "-t", "commit", "-w", "--stdin"],
            Some(raw.as_bytes()),
        ))
        .unwrap();
        let oid: ObjectId = oid.trim().parse().unwrap();
        fixtures::git(
            &f.repo,
            ["update-ref", "refs/heads/main", oid.as_str()],
            None,
        );
        let repo = GitRepository::open(&f.repo).unwrap();
        let location =
            IndexLocation::new(Some(&f.root.path().join("index")), &repo.info().unwrap());
        let mut index = location.open();
        // Force the real SQLite allocator to exhaust this database's page quota.
        // Other processes and the filesystem's free space are unaffected.
        let db = &index.db.as_ref().unwrap().connection;
        let pages: u32 = db.query_row("PRAGMA page_count", [], |r| r.get(0)).unwrap();
        db.pragma_update(None, "max_page_count", pages).unwrap();
        let read = |index: &mut Index| {
            index
                .read(&repo, std::slice::from_ref(&oid), &Cancellation::default())
                .unwrap()
        };
        assert_eq!(read(&mut index), [raw.as_bytes()]);
        assert!(index.status().status.contains("database or disk is full"));
        assert!(index.db.is_none());
        assert_eq!(read(&mut index), [raw.as_bytes()]);
        drop(index);
        let mut reopened = location.open();
        assert_eq!(read(&mut reopened), [raw.as_bytes()]);
        assert_eq!((reopened.status().misses, reopened.status().hits), (1, 0));
        assert_eq!(read(&mut reopened), [raw.as_bytes()]);
        assert_eq!(reopened.status().hits, 1);
        assert_eq!(repo.head().unwrap().id(), Some(&oid));
    }
}
