use std::collections::{HashMap, HashSet, VecDeque};

use serde::Serialize;

use crate::{Bytes, Error, ObjectId, Result};

/// A commit vertex with its original directed edges to parent commits.
#[derive(Clone, Debug, Serialize)]
pub struct GraphNode {
    pub id: ObjectId,
    pub parents: Vec<ObjectId>,
}

/// A named graph entry point. Its commit may lie outside the loaded page.
#[derive(Debug, Serialize)]
pub struct GraphReference {
    pub name: Bytes,
    pub tip: ObjectId,
}

/// The loaded portion of a DAG and the IDs of its boundary parents.
///
/// A boundary can represent a page cut, an excluded history, a shallow boundary
/// or an unavailable object.
#[derive(Debug, Serialize)]
pub struct CommitGraph {
    nodes: Vec<GraphNode>,
    refs: Vec<GraphReference>,
    missing_parents: Vec<ObjectId>,
    topological_order: Vec<ObjectId>,
    #[serde(skip)]
    positions: HashMap<ObjectId, usize>,
    #[serde(skip)]
    children: HashMap<ObjectId, Vec<ObjectId>>,
}

impl CommitGraph {
    /// Builds indexes and verifies the edges among loaded commits in linear time.
    pub fn new(nodes: Vec<GraphNode>, refs: Vec<GraphReference>) -> Result<Self> {
        Self::new_interruptible(nodes, refs, || Ok(()))
    }

    /// Builds a graph while checking for cancellation during indexing and topological traversal.
    pub fn new_interruptible(
        nodes: Vec<GraphNode>,
        refs: Vec<GraphReference>,
        check: impl Fn() -> Result<()>,
    ) -> Result<Self> {
        check()?;
        let mut positions = HashMap::with_capacity(nodes.len());
        let mut children = HashMap::<ObjectId, Vec<ObjectId>>::new();
        for (index, node) in nodes.iter().enumerate() {
            if index % 1024 == 0 {
                check()?;
            }
            if positions.insert(node.id.clone(), index).is_some() {
                return Err(Error::InvalidData(format!("duplicate commit {}", node.id)));
            }
        }

        let mut indegree = vec![0usize; nodes.len()];
        let mut missing_parents = Vec::new();
        for (row, node) in nodes.iter().enumerate() {
            if row % 1024 == 0 {
                check()?;
            }
            for (n, parent) in node.parents.iter().enumerate() {
                if n > 0 && n % 1024 == 0 {
                    check()?;
                }
                let siblings = children.entry(parent.clone()).or_default();
                // Duplicate parent headers carry the same graph edge.
                if siblings.last() == Some(&node.id) {
                    continue;
                }
                if let Some(&index) = positions.get(parent) {
                    indegree[index] += 1;
                } else if siblings.is_empty() {
                    missing_parents.push(parent.clone());
                }
                siblings.push(node.id.clone());
            }
        }

        let mut queue = VecDeque::new();
        for (index, &degree) in indegree.iter().enumerate() {
            if index % 1024 == 0 {
                check()?;
            }
            if degree == 0 {
                queue.push_back(index);
            }
        }
        let mut topological_order = Vec::with_capacity(nodes.len());
        while let Some(index) = queue.pop_front() {
            if topological_order.len() % 1024 == 0 {
                check()?;
            }
            let node = &nodes[index];
            topological_order.push(node.id.clone());
            // The index counts duplicate edges once, while nodes preserve the raw order.
            let mut seen = HashSet::new();
            for (n, parent) in node.parents.iter().enumerate() {
                if n > 0 && n % 1024 == 0 {
                    check()?;
                }
                if let Some(&parent_index) = positions.get(parent)
                    && (node.parents.len() == 1 || seen.insert(parent))
                {
                    indegree[parent_index] -= 1;
                    if indegree[parent_index] == 0 {
                        queue.push_back(parent_index);
                    }
                }
            }
        }
        if topological_order.len() != nodes.len() {
            return Err(Error::GraphCycle);
        }

        Ok(Self {
            nodes,
            refs,
            missing_parents,
            topological_order,
            positions,
            children,
        })
    }

    /// Vertices in input order.
    pub fn nodes(&self) -> &[GraphNode] {
        &self.nodes
    }

    /// Named entry points, even when their commits are outside the current page.
    pub fn refs(&self) -> &[GraphReference] {
        &self.refs
    }

    /// Boundary parent IDs, once each in discovery order.
    pub fn missing_parents(&self) -> &[ObjectId] {
        &self.missing_parents
    }

    /// Loaded vertices sorted child before parent.
    pub fn topological_order(&self) -> &[ObjectId] {
        &self.topological_order
    }

    /// Ordered parent IDs of a loaded commit, including boundary parents.
    pub fn parents(&self, id: &ObjectId) -> Option<&[ObjectId]> {
        self.positions
            .get(id)
            .map(|&index| self.nodes[index].parents.as_slice())
    }

    /// Loaded children of an ID, including children of a boundary parent.
    pub fn children(&self, id: &ObjectId) -> &[ObjectId] {
        self.children.get(id).map_or(&[], Vec::as_slice)
    }

    /// Iteratively walks loaded ancestors from one or more tips, including loaded tips.
    pub fn reachable_from<'graph>(
        &'graph self,
        tips: impl IntoIterator<Item = &'graph ObjectId>,
    ) -> HashSet<&'graph ObjectId> {
        let mut reachable = HashSet::new();
        let mut stack: Vec<_> = tips.into_iter().collect();
        while let Some(id) = stack.pop() {
            if let Some(parents) = self.parents(id)
                && reachable.insert(id)
            {
                stack.extend(parents);
            }
        }
        reachable
    }

    /// Gives the loaded reachable set for an exact reference name, or `None` for an unknown name.
    pub fn reachable_from_ref(&self, reference: &[u8]) -> Option<HashSet<&ObjectId>> {
        let entry = self
            .refs
            .iter()
            .find(|entry| entry.name.as_slice() == reference)?;
        Some(self.reachable_from([&entry.tip]))
    }
}

#[cfg(test)]
mod cancellation_tests {
    use super::*;
    use std::cell::Cell;

    #[test]
    fn cancellation_reaches_the_last_topological_pass() {
        let nodes: Vec<_> = (0..4200)
            .map(|row| GraphNode {
                id: format!("{row:040x}").parse().unwrap(),
                parents: vec![],
            })
            .collect();
        let checks = Cell::new(0);
        CommitGraph::new_interruptible(nodes.clone(), vec![], || {
            checks.set(checks.get() + 1);
            Ok(())
        })
        .unwrap();
        let last = checks.get();
        assert!(last > 1);
        checks.set(0);
        let result = CommitGraph::new_interruptible(nodes, vec![], || {
            checks.set(checks.get() + 1);
            if checks.get() == last {
                Err(Error::Canceled)
            } else {
                Ok(())
            }
        });
        assert!(matches!(result, Err(Error::Canceled)));
    }
}
