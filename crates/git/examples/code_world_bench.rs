//! Measure production Git plumbing for a pinned snapshot. Output is raw CSV in milliseconds.

use std::{collections::HashSet, env, error::Error, hint::black_box, time::Instant};

use repoverse_core::{EntryKind, ObjectId, Repository, TreeOptions};
use repoverse_git::GitRepository;

fn elapsed<T>(
    read: impl FnOnce() -> repoverse_core::Result<T>,
) -> repoverse_core::Result<(T, f64)> {
    let start = Instant::now();
    let value = read()?;
    Ok((black_box(value), start.elapsed().as_secs_f64() * 1000.0))
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<_> = env::args_os().skip(1).collect();
    let [path, commit, samples] = args.as_slice() else {
        return Err("usage: code_world_bench REPOSITORY FULL_COMMIT SAMPLES".into());
    };
    let commit: ObjectId = commit.to_str().ok_or("invalid commit")?.parse()?;
    let samples: usize = samples.to_str().ok_or("invalid samples")?.parse()?;
    if !(1..=1000).contains(&samples) {
        return Err("choose 1 to 1000 samples".into());
    }
    let repository = GitRepository::open(path)?;
    println!(
        "commit,sample,files,directories,unique_blobs,root_entries,drill_total,drill_rows,delta_rows,snapshot_ms,root_page_ms,tree_ms,blob_sizes_ms,full_page_ms,drill_page_ms,first_parent_ms,delta_ms"
    );
    for sample in 1..=samples {
        let (snapshot, snapshot_ms) = elapsed(|| repository.code_snapshot(&commit))?;
        let (root, root_ms) =
            elapsed(|| repository.code_entries(&snapshot.root_tree, b"", false, 0, 1024))?;
        let (tree, tree_ms) = elapsed(|| {
            repository.tree(snapshot.root_tree.as_str(), TreeOptions { recursive: true })
        })?;
        let dirs = tree
            .entries
            .iter()
            .filter(|e| e.kind == EntryKind::Tree)
            .count();
        let files = tree.entries.len() - dirs;
        let blobs: Vec<_> = tree
            .entries
            .iter()
            .filter(|e| matches!(e.kind, EntryKind::Blob | EntryKind::SymbolicLink))
            .map(|e| e.id.clone())
            .collect();
        let unique = blobs.iter().collect::<HashSet<_>>().len();
        let (_, sizes_ms) = elapsed(|| repository.blob_sizes(&blobs))?;
        drop(blobs);
        drop(tree);
        let (all, full_ms) =
            elapsed(|| repository.code_entries(&snapshot.root_tree, b"", true, 0, 1_000_000))?;
        assert_eq!(all.total, dirs + files);
        drop(all);
        // Repositories without a catalog drill into their first root directory in Git order.
        let drill = root
            .entries
            .iter()
            .find(|e| e.path.as_slice() == b"catalog")
            .or_else(|| root.entries.iter().find(|e| e.kind == EntryKind::Tree));
        let (drill_total, drill_rows, drill_ms) = match drill {
            Some(entry) => {
                let (page, ms) = elapsed(|| {
                    repository.code_entries(&entry.id, entry.path.as_slice(), false, 0, 1024)
                })?;
                (page.total, page.entries.len(), ms)
            }
            None => (0, 0, 0.0),
        };
        let (_, first_parent_ms) = elapsed(|| repository.first_parent_path(&commit, 128))?;
        let (delta_rows, delta_ms) = match snapshot.parents.first() {
            Some(parent) => {
                let (changes, ms) = elapsed(|| repository.code_changes(parent, &commit))?;
                (changes.len().to_string(), format!("{ms:.3}"))
            }
            None => (String::new(), String::new()),
        };
        println!(
            "{commit},{sample},{files},{dirs},{unique},{},{drill_total},{drill_rows},{delta_rows},{snapshot_ms:.3},{root_ms:.3},{tree_ms:.3},{sizes_ms:.3},{full_ms:.3},{drill_ms:.3},{first_parent_ms:.3},{delta_ms}",
            root.total
        );
    }
    Ok(())
}
