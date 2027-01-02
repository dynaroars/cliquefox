//! Optional time-bounded branch and bound with greedy coloring.
use crate::{Proof, Worker, sparse::SparseGraph};
use std::{cmp::Reverse, time::Instant};

/// Worker zero spends half its remaining time on the heuristic. The other
/// workers keep searching and can raise the lower bound during enumeration.
pub fn after_heuristic(w: &mut Worker, enabled: bool, search: impl FnOnce(&mut Worker)) -> bool {
    if !enabled || w.index != 0 {
        search(w);
        return false;
    }
    let end = w.deadline;
    let now = Instant::now();
    w.deadline = now + end.saturating_duration_since(now) / 2;
    search(w);
    w.deadline = end;
    !w.stopped()
}

pub fn dense(w: &mut Worker) {
    let g = w.graph;
    let k = w.lower_bound();
    let mut candidates: Vec<_> = (0..g.n).filter(|&v| g.degree[v] >= k).collect();
    candidates.sort_unstable_by_key(|&v| (Reverse(g.degree[v]), v));
    if expand(w, vec![], candidates, |u, v| g.adjacent(u, v), None) {
        w.prove(Proof::BranchBound);
    }
}

pub fn sparse(w: &mut Worker, g: &SparseGraph, orig: Option<&[usize]>) {
    // Partition cliques by their first vertex. Only the later neighbors
    // need coloring, so we never allocate a matrix for the entire core.
    let mut core = g.peel_core(w.lower_bound());
    core.sort_unstable_by_key(|&v| (g.degree[v], v));
    let mut later = vec![false; g.n];
    for &v in &core {
        later[v] = true;
    }
    for u in core {
        if w.stopped() {
            return;
        }
        later[u] = false;
        let mut candidates: Vec<_> = g
            .neighbors(u)
            .iter()
            .map(|&v| v as usize)
            .filter(|&v| later[v])
            .collect();
        if candidates.len() < w.lower_bound() {
            continue;
        }
        candidates.sort_unstable_by_key(|&v| (Reverse(g.degree[v]), v));
        if !expand(w, vec![u], candidates, |u, v| g.adjacent(u, v), orig) {
            return;
        }
    }
    if !w.stopped() {
        w.prove(Proof::BranchBound);
    }
}

// Each color class is independent. Grouping by color bounds every prefix
// of the returned order by the color number of its last vertex.
fn color(
    w: &Worker,
    mut pending: Vec<usize>,
    adjacent: &impl Fn(usize, usize) -> bool,
) -> Option<Vec<(usize, usize)>> {
    let mut order = Vec::with_capacity(pending.len());
    let mut bound = 0;
    while !pending.is_empty() {
        bound += 1;
        let first = order.len();
        let mut left = 0;
        for i in 0..pending.len() {
            if i % 64 == 0 && w.stopped() {
                return None;
            }
            let v = pending[i];
            if order[first..].iter().any(|&(u, _)| adjacent(u, v)) {
                pending[left] = v;
                left += 1;
            } else {
                order.push((v, bound));
            }
        }
        pending.truncate(left);
    }
    Some(order)
}

fn expand(
    w: &mut Worker,
    mut clique: Vec<usize>,
    candidates: Vec<usize>,
    adjacent: impl Fn(usize, usize) -> bool,
    orig: Option<&[usize]>,
) -> bool {
    // An explicit stack avoids exhausting the thread stack on deep cliques.
    // Bound the combined capacity of the candidate lists to 64 MiB.
    const MAX_PAIRS: usize = (64 << 20) / size_of::<(usize, usize)>();
    if candidates.len() > MAX_PAIRS {
        return false;
    }
    let Some(root) = color(w, candidates, &adjacent) else {
        return false;
    };
    let mut allocated = root.capacity();
    let mut stack = vec![root];
    while let Some(order) = stack.last_mut() {
        if w.stopped() {
            return false;
        }
        let k = w.lower_bound();
        if order
            .last()
            .is_none_or(|&(_, bound)| clique.len() + bound <= k)
        {
            allocated -= order.capacity();
            stack.pop();
            clique.pop();
            continue;
        }
        // Later vertices have already been explored. Intersecting the
        // remaining prefix with N(v) enumerates each clique only once.
        let (v, _) = order.pop().unwrap();
        clique.push(v);
        if clique.len() > k {
            if let Some(map) = orig {
                w.consider(&clique.iter().map(|&u| map[u]).collect::<Vec<_>>());
            } else {
                w.consider(&clique);
            }
        }
        let next: Vec<_> = order
            .iter()
            .filter_map(|&(u, _)| adjacent(u, v).then_some(u))
            .collect();
        if clique.len() + next.len() <= w.lower_bound() {
            clique.pop();
            continue;
        }
        if allocated + next.len() > MAX_PAIRS {
            return false;
        }
        let Some(child) = color(w, next, &adjacent) else {
            return false;
        };
        allocated += child.capacity();
        stack.push(child);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Graph, Options, parallel::portfolio_mapped, sparse::SparseBuilder};

    #[test]
    fn interruption_preserves_witness_without_proof() {
        let opts = Options::parse(["test", "0", "--exact"].map(String::from).into_iter()).unwrap();
        let mut g = Graph::with_capacity(3).unwrap();
        g.add_edge(0, 1);
        g.add_edge(1, 2);
        let start = Instant::now();
        let (best, proof) = portfolio_mapped(&g, &opts, start, start, None, &[], |w| {
            w.consider(&[1]);
            dense(w);
        });
        assert_eq!(best, [1]);
        assert_eq!(proof, Proof::None);
    }

    #[test]
    fn every_five_vertex_graph() {
        let opts = Options::parse(["test", "10", "--exact"].map(String::from).into_iter()).unwrap();
        for mask in 0..1024 {
            let mut g = Graph::with_capacity(5).unwrap();
            let mut edge = 1;
            for u in 0..5 {
                for v in u + 1..5 {
                    if mask & edge != 0 {
                        g.add_edge(u, v);
                    }
                    edge <<= 1;
                }
            }
            let clique = |set: &Vec<usize>| {
                set.iter()
                    .all(|&u| set.iter().all(|&v| u == v || g.adjacent(u, v)))
            };
            let expected = (1..32)
                .map(|subset| (0..5).filter(|i| subset & (1 << i) != 0).collect())
                .filter(clique)
                .map(|set| set.len())
                .max()
                .unwrap();
            let start = Instant::now();
            let (best, proof) =
                portfolio_mapped(&g, &opts, start, start + opts.budget, None, &[], dense);
            assert!(clique(&best));
            assert_eq!(
                (proof, best.len()),
                (Proof::BranchBound, expected),
                "mask={mask}"
            );
        }
    }

    #[test]
    fn sparse_improvements_use_original_ids() {
        let mut builder = SparseBuilder::new(5, 6).unwrap();
        for (u, v) in [(0, 1), (1, 2), (2, 3), (3, 4), (4, 0), (1, 3)] {
            builder.add(u, v);
        }
        let g = builder.finish().unwrap();
        let opts = Options::parse(["test", "5", "--exact"].map(String::from).into_iter()).unwrap();
        let start = Instant::now();
        let map = [9, 15, 50, 82, 123];
        let seed = [1, 2];
        let (mut best, proof) = portfolio_mapped(
            &Graph::empty(),
            &opts,
            start,
            start + opts.budget,
            None,
            &seed,
            |w| {
                w.consider(&seed);
                sparse(w, &g, Some(&map));
            },
        );
        best.sort_unstable();
        assert_eq!(best, vec![15, 50, 82]);
        assert_eq!(proof, Proof::BranchBound);
    }
}
