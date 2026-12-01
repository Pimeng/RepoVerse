//! A shallow boundary can hide a real edge even when its parent is reachable
//! through another captured reference. Git can then list the parent first.

use std::{
    cmp::Reverse,
    collections::{BinaryHeap, HashMap, HashSet},
};

use repoverse_core::{Error, ObjectId, Result};

use crate::{GitRepository, HistoryOrder, commit};

impl GitRepository {
    pub(crate) fn normalize_shallow_order(&self, order: &mut HistoryOrder) -> Result<()> {
        let roots: Vec<_> = order.shallow_roots.iter().cloned().collect();
        let mut hidden = HashMap::new();
        let mut candidates = HashSet::new();
        for batch in roots.chunks(4096) {
            for (id, raw) in batch.iter().zip(self.raw_commits(batch.to_vec())?) {
                let parents = commit::graph_node(id.clone(), &raw)?.parents;
                if !parents.is_empty() {
                    candidates.extend(parents.iter().cloned());
                    hidden.insert(id.clone(), parents);
                }
            }
        }
        if candidates.is_empty() {
            return Ok(());
        }
        let mut seen = HashSet::new();
        let mut end = 0;
        for batch in order.batches(8192) {
            let (start, ids) = batch?;
            self.git.check_canceled()?;
            for (i, id) in ids.iter().enumerate() {
                if candidates.contains(id) {
                    seen.insert(id.clone());
                }
                if hidden
                    .get(id)
                    .is_some_and(|parents| parents.iter().any(|p| seen.contains(p)))
                {
                    end = start + i + 1;
                }
            }
        }
        if end == 0 {
            return Ok(());
        }
        // Every edge touching a later row already points forward. Only this prefix
        // needs a stable topological sort to make search, expansion and layout agree.
        let mut ids = Vec::with_capacity(end);
        for batch in order.batches(8192) {
            let (_, part) = batch?;
            let take = part.len().min(end - ids.len());
            ids.extend_from_slice(&part[..take]);
            if ids.len() == end {
                break;
            }
        }
        let rows: HashMap<_, _> = ids
            .iter()
            .enumerate()
            .map(|(r, id)| (id, r as u32))
            .collect();
        let mut incoming = vec![0usize; end];
        let mut parents = Vec::<u32>::new();
        let mut offsets = Vec::with_capacity(end + 1);
        for batch in ids.chunks(8192) {
            for (id, raw) in batch.iter().zip(self.raw_commits(batch.to_vec())?) {
                self.git.check_canceled()?;
                offsets.push(parents.len());
                for parent in commit::graph_node(id.clone(), &raw)?.parents {
                    if let Some(&row) = rows.get(&parent) {
                        incoming[row as usize] += 1;
                        parents.push(row);
                    }
                }
            }
        }
        offsets.push(parents.len());
        let mut ready: BinaryHeap<_> = incoming
            .iter()
            .enumerate()
            .filter_map(|(r, &n)| (n == 0).then_some(Reverse(r)))
            .collect();
        let mut corrected = Vec::<ObjectId>::with_capacity(end);
        while let Some(Reverse(row)) = ready.pop() {
            if corrected.len() % 1024 == 0 {
                self.git.check_canceled()?;
            }
            corrected.push(ids[row].clone());
            for &p in &parents[offsets[row]..offsets[row + 1]] {
                let p = p as usize;
                incoming[p] -= 1;
                if incoming[p] == 0 {
                    ready.push(Reverse(p));
                }
            }
        }
        if corrected.len() != end {
            return Err(Error::GraphCycle);
        }
        order.replace_prefix(&corrected)
    }
}
