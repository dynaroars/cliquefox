//! Compressed sparse row storage, exact k-core peeling, and sparse local search.
use crate::{Proof, Rng, Worker, graph::Graph};
use std::time::{Duration, Instant};

pub struct SparseBuilder {
    n: usize,
    edges: Vec<(u32, u32)>,
}

impl SparseBuilder {
    pub fn new(n: usize, declared: usize) -> Result<Self, &'static str> {
        if n > u32::MAX as usize {
            return Err("graph too large");
        }
        let mut edges = Vec::new();
        let cap = declared.min(1 << 20);
        edges.try_reserve(cap).map_err(|_| "graph too large")?;
        Ok(Self { n, edges })
    }

    #[inline]
    pub fn n(&self) -> usize {
        self.n
    }

    #[inline]
    pub fn add(&mut self, u: usize, v: usize) {
        if u != v {
            self.edges.push((u as u32, v as u32));
        }
    }

    pub fn finish(self) -> Result<SparseGraph, &'static str> {
        let n = self.n;
        let mut degree = Vec::new();
        degree.try_reserve_exact(n).map_err(|_| "graph too large")?;
        degree.resize(n, 0usize);
        for &(u, v) in &self.edges {
            degree[u as usize] += 1;
            degree[v as usize] += 1;
        }
        let mut head = Vec::new();
        head.try_reserve_exact(n + 1)
            .map_err(|_| "graph too large")?;
        head.push(0);
        let mut total = 0usize;
        for &d in &degree {
            total = total.checked_add(d).ok_or("graph too large")?;
            head.push(total);
        }
        let mut raw = Vec::new();
        raw.try_reserve_exact(total)
            .map_err(|_| "graph too large")?;
        raw.resize(total, 0u32);
        let mut cursor = head[..n].to_vec();
        for &(u, v) in &self.edges {
            let (ui, vi) = (u as usize, v as usize);
            raw[cursor[ui]] = v;
            cursor[ui] += 1;
            raw[cursor[vi]] = u;
            cursor[vi] += 1;
        }
        drop(self.edges);

        // Sort and deduplicate each adjacency list in place.
        let mut new_head = Vec::with_capacity(n + 1);
        new_head.push(0);
        let mut write = 0usize;
        for u in 0..n {
            let range = head[u]..head[u + 1];
            raw[range.clone()].sort_unstable();
            let mut prev = u32::MAX;
            for idx in range {
                let v = raw[idx];
                if v != prev {
                    raw[write] = v;
                    write += 1;
                    prev = v;
                }
            }
            degree[u] = write - new_head[u];
            new_head.push(write);
        }
        raw.truncate(write);
        debug_assert_eq!(write % 2, 0);
        Ok(SparseGraph {
            n,
            edges: write / 2,
            head: new_head,
            adj: raw,
            degree,
        })
    }
}

pub struct SparseGraph {
    pub n: usize,
    pub edges: usize,
    pub head: Vec<usize>,
    pub adj: Vec<u32>,
    pub degree: Vec<usize>,
}

impl SparseGraph {
    #[inline]
    pub fn neighbors(&self, u: usize) -> &[u32] {
        &self.adj[self.head[u]..self.head[u + 1]]
    }

    #[inline]
    pub fn adjacent(&self, u: usize, v: usize) -> bool {
        self.neighbors(u).binary_search(&(v as u32)).is_ok()
    }

    /// Return sorted original 0-based vertex IDs forming the maximum k-core with min residual degree >= k.
    pub fn peel_core(&self, min_deg: usize) -> Vec<usize> {
        let mut deg = self.degree.clone();
        let mut alive = vec![true; self.n];
        let mut queue = Vec::new();
        for u in 0..self.n {
            if deg[u] < min_deg {
                alive[u] = false;
                queue.push(u);
            }
        }
        let mut pos = 0;
        while pos < queue.len() {
            let u = queue[pos];
            pos += 1;
            for &v in self.neighbors(u) {
                let vi = v as usize;
                if alive[vi] {
                    deg[vi] -= 1;
                    if deg[vi] < min_deg {
                        alive[vi] = false;
                        queue.push(vi);
                    }
                }
            }
        }
        (0..self.n).filter(|&u| alive[u]).collect()
    }

    /// Build a compacted SparseGraph induced on `keep` (sorted ascending original vertex IDs).
    pub fn induced_sparse(&self, keep: &[usize]) -> Result<SparseGraph, &'static str> {
        let mut pos = vec![u32::MAX; self.n];
        for (i, &u) in keep.iter().enumerate() {
            pos[u] = i as u32;
        }
        let mut builder = SparseBuilder::new(keep.len(), 0)?;
        for (ni, &u) in keep.iter().enumerate() {
            for &v in self.neighbors(u) {
                let vi = v as usize;
                if vi > u {
                    let mv = pos[vi];
                    if mv != u32::MAX {
                        builder.add(ni, mv as usize);
                    }
                }
            }
        }
        builder.finish()
    }

    /// Build a dense bitset Graph induced on `keep` (sorted ascending original vertex IDs, len <= 4096).
    pub fn induced_dense(&self, keep: &[usize]) -> Result<Graph, &'static str> {
        let mut pos = vec![u32::MAX; self.n];
        for (i, &u) in keep.iter().enumerate() {
            pos[u] = i as u32;
        }
        let mut g = Graph::with_capacity(keep.len())?;
        for (ni, &u) in keep.iter().enumerate() {
            for &v in self.neighbors(u) {
                let vi = v as usize;
                if vi > u {
                    let mv = pos[vi];
                    if mv != u32::MAX {
                        g.add_edge(ni, mv as usize);
                    }
                }
            }
        }
        Ok(g)
    }

    /// Try a descending-degree start, then diversify among high-degree vertices.
    fn core_greedy_clique(&self, start_seed: usize, deadline: Instant, best: &mut Vec<usize>) {
        if self.n == 0 {
            return;
        }
        let mut order: Vec<usize> = (0..self.n).collect();
        order.sort_unstable_by_key(|&v| (std::cmp::Reverse(self.degree[v]), v));
        if best.is_empty() {
            best.push(order[0]);
        }
        let mut cand = Vec::with_capacity(self.degree[order[0]]);
        let mut next = Vec::with_capacity(self.degree[order[0]]);
        let mut clique = Vec::with_capacity(64);
        let mut rng = Rng::new(start_seed as u64);

        // Deterministic descending-degree pass from the top candidate, then bounded diversified starts.
        for attempt in 0..32usize {
            if attempt > 0 && Instant::now() >= deadline {
                break;
            }
            let u = if attempt == 0 {
                order[0]
            } else if attempt < 16 {
                order[attempt.min(order.len() - 1)]
            } else {
                order[rng.index((order.len() / 4).max(1).min(order.len()))]
            };
            if self.degree[u] < best.len() {
                continue;
            }
            clique.clear();
            clique.push(u);
            cand.clear();
            cand.extend_from_slice(self.neighbors(u));
            while !cand.is_empty() && clique.len() + cand.len() > best.len() {
                // Complete a short greedy pass even if reading exhausted the budget.
                if clique.len().is_multiple_of(32) && Instant::now() >= deadline {
                    break;
                }
                let pick = if attempt == 0 {
                    cand.iter()
                        .copied()
                        .max_by_key(|&v| (self.degree[v as usize], std::cmp::Reverse(v)))
                        .unwrap() as usize
                } else {
                    // Sample a small window and pick highest degree to stay fast on large CSR lists.
                    let mut chosen = cand[rng.index(cand.len())] as usize;
                    for _ in 0..7 {
                        let c = cand[rng.index(cand.len())] as usize;
                        if self.degree[c] > self.degree[chosen] {
                            chosen = c;
                        }
                    }
                    chosen
                };
                clique.push(pick);
                intersect_sorted(&cand, self.neighbors(pick), &mut next);
                std::mem::swap(&mut cand, &mut next);
            }
            if clique.len() > best.len() {
                best.clear();
                best.extend_from_slice(&clique);
            }
        }
    }
}

#[inline]
fn intersect_sorted(a: &[u32], b: &[u32], out: &mut Vec<u32>) {
    out.clear();
    if a.is_empty() || b.is_empty() {
        return;
    }
    let (a, b) = if a.len() <= b.len() { (a, b) } else { (b, a) };
    // Use binary search when one slice is much smaller than the other.
    if a.len() * 8 < b.len() {
        let mut lo = 0usize;
        for &x in a {
            let sub = &b[lo..];
            match sub.binary_search(&x) {
                Ok(idx) => {
                    out.push(x);
                    lo += idx + 1;
                }
                Err(idx) => {
                    lo += idx;
                }
            }
            if lo >= b.len() {
                break;
            }
        }
        return;
    }
    let (mut i, mut j) = (0usize, 0usize);
    while i < a.len() && j < b.len() {
        let (x, y) = (a[i], b[j]);
        if x == y {
            out.push(x);
            i += 1;
            j += 1;
        } else if x < y {
            i += 1;
        } else {
            j += 1;
        }
    }
}

pub fn initial_bound(g: &SparseGraph, end: Instant) -> Vec<usize> {
    let mut best = Vec::new();
    let now = Instant::now();
    let budget = end.saturating_duration_since(now);
    let cutoff = now + (budget / 8).min(Duration::from_millis(50));
    g.core_greedy_clique(1, cutoff, &mut best);
    best
}

/// Sparse multi-worker local search for peeled graphs that still have n > 4096 vertices.
pub fn local_search(g: &SparseGraph, w: &mut Worker, orig: Option<&[usize]>, seed_best: &[usize]) {
    let n = g.n;
    if n == 0 {
        w.prove(Proof::Empty);
        return;
    }
    if g.edges == 0 {
        w.consider(&[0]);
        w.prove(Proof::Edgeless);
        return;
    }
    if !seed_best.is_empty() {
        w.consider(seed_best);
    }
    if w.stopped() {
        return;
    }
    let mut order: Vec<usize> = (0..n).collect();
    order.sort_unstable_by_key(|&v| (std::cmp::Reverse(g.degree[v]), v));
    let map_id = |v: usize| orig.map_or(v, |m| m[v]);

    let mut clique = Vec::with_capacity(64);
    let mut in_clique = vec![false; n];
    let mut cand = Vec::with_capacity(g.degree[order[0]]);
    let mut next = Vec::with_capacity(g.degree[order[0]]);
    let mut c1: Vec<(usize, usize)> = Vec::new();
    let mut penalty = vec![0u32; n];
    let mut adj_count = vec![0u32; n];
    let mut touched = Vec::with_capacity(2048);
    let mut mapped = Vec::with_capacity(64);

    let max_deg = g.degree[order[0]];
    let mut last_check = w.best.len();

    let consider_clique = |w: &mut Worker, c: &[usize], mapped: &mut Vec<usize>| {
        if c.len() > w.best.len() {
            mapped.clear();
            mapped.extend(c.iter().map(|&v| map_id(v)));
            w.consider(mapped);
        }
    };

    for iter in 0usize.. {
        if w.stopped() {
            return;
        }
        if iter % 16 == 0 {
            let now = Instant::now();
            if w.best.len() > max_deg {
                w.prove(Proof::DegreeBound);
                return;
            }
            if w.best.len() > last_check {
                last_check = w.best.len();
                if g.peel_core(last_check).is_empty() {
                    w.prove(Proof::CorePeeling);
                    return;
                }
            }
            w.sample(now, "swap", || {
                let mut ids: Vec<_> = clique.iter().map(|&v| map_id(v) + 1).collect();
                ids.sort_unstable();
                ids
            });
        }

        // Clear and restart from a high-degree, low-penalty, or random vertex.
        for &u in &clique {
            in_clique[u] = false;
        }
        clique.clear();
        let mode = (iter + w.index) % 4;
        if w.adopt() {
            // Only improvements over the seed can be imported. Every such
            // clique survived peeling, even if the seed itself did not.
            let omit = w.rng.index(w.best.len());
            for (i, &id) in w.best.iter().enumerate() {
                if i != omit {
                    clique.push(orig.map_or(id, |map| map.binary_search(&id).unwrap()));
                }
            }
        } else {
            let start_v = match mode {
                0 => order[w.rng.index(n.min(256))],
                1 => {
                    let mut pick = order[w.rng.index(n.min(1024))];
                    for _ in 0..7 {
                        let c = order[w.rng.index(n.min(1024))];
                        if penalty[c] < penalty[pick] {
                            pick = c;
                        }
                    }
                    pick
                }
                _ => w.rng.index(n),
            };
            clique.push(start_v);
        }
        cand.clear();
        cand.extend_from_slice(g.neighbors(clique[0]));
        in_clique[clique[0]] = true;
        for &u in &clique[1..] {
            in_clique[u] = true;
            intersect_sorted(&cand, g.neighbors(u), &mut next);
            std::mem::swap(&mut cand, &mut next);
        }
        consider_clique(w, &clique, &mut mapped);

        // Grow greedily via sorted adjacency intersections.
        while !cand.is_empty() {
            if clique.len().is_multiple_of(32) && w.stopped() {
                return;
            }
            let pick = match mode {
                0 => {
                    let mut best_v = cand[w.rng.index(cand.len())] as usize;
                    let samples = cand.len().min(16);
                    for _ in 0..samples {
                        let c = cand[w.rng.index(cand.len())] as usize;
                        if g.degree[c] > g.degree[best_v] {
                            best_v = c;
                        }
                    }
                    best_v
                }
                1 => {
                    let mut best_v = cand[w.rng.index(cand.len())] as usize;
                    let samples = cand.len().min(16);
                    for _ in 0..samples {
                        let c = cand[w.rng.index(cand.len())] as usize;
                        if penalty[c] < penalty[best_v]
                            || (penalty[c] == penalty[best_v] && g.degree[c] > g.degree[best_v])
                        {
                            best_v = c;
                        }
                    }
                    best_v
                }
                _ => cand[w.rng.index(cand.len())] as usize,
            };
            clique.push(pick);
            in_clique[pick] = true;
            intersect_sorted(&cand, g.neighbors(pick), &mut next);
            std::mem::swap(&mut cand, &mut next);
            consider_clique(w, &clique, &mut mapped);
        }

        // Plateau 1-for-1 swaps using exact adjacency counts to the current clique.
        let k = clique.len();
        if (2..=256).contains(&k) {
            for _step in 0..16 {
                if Instant::now() >= w.deadline || w.solved() {
                    return;
                }
                let k = clique.len();
                touched.clear();
                for &u in &clique {
                    for &v in g.neighbors(u) {
                        let vi = v as usize;
                        if in_clique[vi] {
                            continue;
                        }
                        if adj_count[vi] == 0 {
                            touched.push(vi);
                        }
                        adj_count[vi] += 1;
                    }
                }
                c1.clear();
                let mut free_v = None;
                for &vi in &touched {
                    let cnt = adj_count[vi] as usize;
                    adj_count[vi] = 0;
                    if cnt == k {
                        free_v = Some(vi);
                    } else if cnt + 1 == k
                        && let Some(&u) = clique.iter().find(|&&u| !g.adjacent(u, vi))
                    {
                        c1.push((vi, u));
                    }
                }
                if let Some(v) = free_v {
                    clique.push(v);
                    in_clique[v] = true;
                    consider_clique(w, &clique, &mut mapped);
                    continue;
                }
                if c1.is_empty() {
                    break;
                }
                // Prefer adding a less-penalized vertex.
                let mut pick = c1[w.rng.index(c1.len())];
                let samples = c1.len().min(8);
                for _ in 0..samples {
                    let cand_pair = c1[w.rng.index(c1.len())];
                    if penalty[cand_pair.0] < penalty[pick.0] {
                        pick = cand_pair;
                    }
                }
                let (v_in, v_out) = pick;
                if let Some(pos) = clique.iter().position(|&x| x == v_out) {
                    clique.swap_remove(pos);
                    in_clique[v_out] = false;
                    clique.push(v_in);
                    in_clique[v_in] = true;
                    penalty[v_in] = penalty[v_in].saturating_add(1);
                }
            }
        }
        for &u in &clique {
            penalty[u] = penalty[u].saturating_add(1);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builder_dedups_and_sorts() {
        let mut b = SparseBuilder::new(5000, 4).unwrap();
        b.add(0, 4999);
        b.add(4999, 0);
        b.add(2, 2);
        b.add(0, 100);
        b.add(0, 50);
        let g = b.finish().unwrap();
        assert_eq!(g.edges, 3);
        assert_eq!(g.neighbors(0), &[50, 100, 4999]);
        assert_eq!(g.neighbors(4999), &[0]);
        assert!(g.adjacent(0, 4999));
        assert!(!g.adjacent(50, 100));
    }

    #[test]
    fn core_peeling_proves_sparse_planted_clique() {
        // 5000 vertices: clique on 0..10, plus a sparse path on 10..5000.
        let mut b = SparseBuilder::new(5000, 5050).unwrap();
        for u in 0..10 {
            for v in u + 1..10 {
                b.add(u, v);
            }
        }
        for u in 10..4999 {
            b.add(u, u + 1);
        }
        let g = b.finish().unwrap();
        let best = initial_bound(&g, Instant::now() + Duration::from_secs(1));
        assert_eq!(best.len(), 10);
        // Any clique strictly larger than 10 needs degree >= 10 -> core is empty!
        assert!(g.peel_core(best.len()).is_empty());
    }

    #[test]
    fn core_peeling_extracts_dense_core() {
        let mut b = SparseBuilder::new(5000, 6000).unwrap();
        // Dense core on vertices 4900..4920 (20 vertices with degree >= 15)
        for u in 4900..4920 {
            for v in u + 1..4920 {
                b.add(u, v);
            }
        }
        // Attach a sparse tree on 0..4900
        for u in 0..4899 {
            b.add(u, u + 1);
        }
        let g = b.finish().unwrap();
        let core = g.peel_core(5);
        assert_eq!(core.len(), 20);
        assert_eq!(core[0], 4900);
        assert_eq!(core[19], 4919);
        let dense = g.induced_dense(&core).unwrap();
        assert_eq!(dense.n, 20);
        assert!(dense.adjacent(0, 19));
    }
}
