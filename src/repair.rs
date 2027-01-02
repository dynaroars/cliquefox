//! Weighted conflict repair on the complement in compressed sparse row order.
use crate::{Proof, Worker, graph::bits};
use std::{sync::OnceLock, time::Instant};
const NONE: usize = usize::MAX;
const IN: u32 = 1 << 31;
const UNCHANGED: u32 = 1 << 30;
const COST: u32 = UNCHANGED - 1;

pub struct SharedComplement {
    graph: OnceLock<Option<Complement>>,
    bipartite: OnceLock<bool>,
}
impl SharedComplement {
    pub fn new() -> Self {
        Self {
            graph: OnceLock::new(),
            bipartite: OnceLock::new(),
        }
    }
}

struct Complement {
    head: Vec<usize>,
    neighbor: Vec<u16>,
    edge: Vec<u32>,
    ends: Vec<[u16; 2]>,
}
impl Complement {
    fn build(w: &Worker) -> Option<Self> {
        let g = w.graph;
        let n = g.n;
        let mut head = vec![0; n + 1];
        for u in 0..n {
            head[u + 1] = head[u] + n - 1 - g.degree[u];
        }
        let mut cursor = head[..n].to_vec();
        let mut neighbor = vec![0; head[n]];
        let mut edge = vec![0; head[n]];
        let mut ends = Vec::with_capacity(head[n] / 2);
        for u in 0..n {
            if u % 64 == 0 && w.stopped() {
                return None;
            }
            for (i, &word) in g.row(u)[..=u / 64].iter().enumerate() {
                let mask = if i == u / 64 {
                    (1u64 << (u % 64)) - 1
                } else {
                    !0
                };
                for bit in bits(!word & mask) {
                    let v = 64 * i + bit;
                    for (a, b) in [(u, v), (v, u)] {
                        neighbor[cursor[a]] = b as u16;
                        edge[cursor[a]] = ends.len() as u32;
                        cursor[a] += 1;
                    }
                    ends.push([u as u16, v as u16]);
                }
            }
        }
        Some(Self {
            head,
            neighbor,
            edge,
            ends,
        })
    }
    fn range(&self, u: usize) -> std::ops::Range<usize> {
        self.head[u]..self.head[u + 1]
    }
    fn neighbors(&self, u: usize) -> impl Iterator<Item = usize> + '_ {
        self.neighbor[self.range(u)].iter().map(|&v| v as usize)
    }
    // Augment a greedy matching. Reachable left and unreachable right vertices
    // form a maximum independent set when no augmenting path remains.
    fn bipartite(&self, w: &mut Worker) -> bool {
        let n = w.graph.n;
        let mut side = vec![NONE; n];
        let mut queue = Vec::with_capacity(n);
        for root in 0..n {
            if side[root] != NONE {
                continue;
            }
            side[root] = 0;
            queue.clear();
            queue.push(root);
            let mut pos = 0;
            while pos < queue.len() {
                let u = queue[pos];
                pos += 1;
                for v in self.neighbors(u) {
                    if side[v] == side[u] {
                        return false;
                    }
                    if side[v] == NONE {
                        side[v] = 1 - side[u];
                        queue.push(v);
                    }
                }
            }
        }
        let mut mate = vec![NONE; n];
        let mut parent = vec![NONE; n];
        for u in 0..n {
            if side[u] == 0
                && let Some(v) = self.neighbors(u).find(|&v| mate[v] == NONE)
            {
                mate[v] = u;
                mate[u] = v;
            }
        }
        loop {
            parent.fill(NONE);
            queue.clear();
            for u in 0..n {
                if side[u] == 0 && mate[u] == NONE {
                    parent[u] = u;
                    queue.push(u);
                }
            }
            let mut end = NONE;
            let mut pos = 0;
            while pos < queue.len() && end == NONE {
                let u = queue[pos];
                pos += 1;
                for v in self.neighbors(u) {
                    if parent[v] != NONE {
                        continue;
                    }
                    parent[v] = u;
                    if mate[v] == NONE {
                        end = v;
                        break;
                    }
                    parent[mate[v]] = v;
                    queue.push(mate[v]);
                }
            }
            if end == NONE {
                w.best = (0..n)
                    .filter(|&v| (side[v] == 1) == (parent[v] == NONE))
                    .collect();
                w.prove(Proof::Bipartite);
                return true;
            }
            while end != NONE {
                let u = parent[end];
                mate[end] = u;
                std::mem::swap(&mut end, &mut mate[u]);
            }
            if w.stopped() {
                let left = side.iter().filter(|&&x| x == 0).count();
                let which = usize::from(left < n - left);
                w.consider(&(0..n).filter(|&v| side[v] == which).collect::<Vec<_>>());
                return true;
            }
        }
    }
}

#[derive(Clone, Copy)]
struct Vertex {
    conflicts: u16,
    selected: bool,
    changed: bool,
}
struct State<'a> {
    graph: &'a Complement,
    vertices: Vec<Vertex>,
    cost: Vec<u32>,
    age: Vec<u32>,
    weight: Vec<u32>,
    active: Vec<usize>,
    slot: Vec<usize>,
    unchanged: u32,
    affected: Vec<u64>,
    dirty: u64,
    minima: Vec<u32>,
}
impl State<'_> {
    fn flip(&mut self, u: usize, step: u32) {
        let add = !self.vertices[u].selected;
        self.vertices[u].selected = add;
        self.vertices[u].changed = false;
        self.cost[u] = (self.cost[u] ^ IN) | self.unchanged;
        self.age[u] = step;
        if !self.affected.is_empty() {
            self.dirty |= self.affected[u];
        }
        let range = self.graph.range(u);
        for (&v, &eid) in self.graph.neighbor[range.clone()]
            .iter()
            .zip(&self.graph.edge[range])
        {
            let v = v as usize;
            let id = eid as usize;
            let state = &mut self.vertices[v];
            state.changed = true;
            if add {
                self.cost[v] = self.cost[v].wrapping_add(self.weight[id]) & !UNCHANGED;
                state.conflicts += 1;
                if state.selected {
                    self.slot[id] = self.active.len();
                    self.active.push(id);
                }
            } else {
                self.cost[v] = self.cost[v].wrapping_sub(self.weight[id]) & !UNCHANGED;
                state.conflicts -= 1;
                if state.selected {
                    let slot = self.slot[id];
                    self.active.swap_remove(slot);
                    if slot < self.active.len() {
                        self.slot[self.active[slot]] = slot
                    }
                    self.slot[id] = NONE;
                }
            }
        }
    }
    fn load(&mut self, best: &[usize], step: u32) {
        for v in 0..self.vertices.len() {
            if self.vertices[v].selected {
                self.flip(v, step)
            }
        }
        for &v in best {
            self.flip(v, step)
        }
    }
    fn rescue(&self, dropped: usize) -> Option<(usize, usize)> {
        for center in self.graph.ends[self.active[0]].map(usize::from) {
            if self.vertices[center].conflicts as usize != self.active.len() {
                continue;
            }
            if let Some(v) = self
                .graph
                .neighbors(center)
                .filter(|&v| {
                    v != dropped && !self.vertices[v].selected && self.vertices[v].conflicts == 1
                })
                .min_by_key(|&v| self.age[v])
            {
                return Some((center, v));
            }
        }
        None
    }
    fn select(&mut self, dropped: usize) -> Option<usize> {
        let sparse = !self.minima.is_empty();
        if dropped != NONE {
            self.cost[dropped] |= IN;
            if sparse {
                self.dirty |= 1 << (dropped / 64);
            }
        }
        let result = if sparse {
            for block in bits(self.dirty) {
                self.minima[block] = self.cost[block * 64..block * 64 + 64]
                    .iter()
                    .copied()
                    .min()
                    .unwrap();
            }
            self.dirty = if dropped == NONE {
                0
            } else {
                1 << (dropped / 64)
            };
            let min = self.minima.iter().copied().min().unwrap();
            if min >= IN {
                None
            } else {
                self.minima
                    .iter()
                    .enumerate()
                    .filter(|&(_, &x)| x == min)
                    .flat_map(|(b, _)| b * 64..b * 64 + 64)
                    .filter(|&v| self.cost[v] == min)
                    .min_by_key(|&v| self.age[v])
            }
        } else {
            cheapest(&self.cost, &self.age)
        };
        if dropped != NONE {
            self.cost[dropped] &= !IN
        }
        result
    }
    fn reweight(&mut self, minimum: u32) -> usize {
        let mut total = 0;
        for wt in &mut self.weight {
            *wt = minimum.max((u64::from(*wt) * 3 / 10) as u32);
            total += *wt as usize;
        }
        for (cost, v) in self.cost.iter_mut().zip(&self.vertices) {
            *cost = if v.selected { IN } else { 0 } | if v.changed { 0 } else { self.unchanged };
        }
        for (v, s) in self.vertices.iter().enumerate() {
            if s.selected {
                for k in self.graph.range(v) {
                    self.cost[self.graph.neighbor[k] as usize] +=
                        self.weight[self.graph.edge[k] as usize];
                }
            }
        }
        if !self.minima.is_empty() {
            self.dirty = u64::MAX >> (64 - self.minima.len());
        }
        total / self.weight.len()
    }
}

// Reduce values, not references, so LLVM can use unsigned SIMD minima.
// The second pass preserves vertex order for ties in both cost and age.
fn cheapest(cost: &[u32], age: &[u32]) -> Option<usize> {
    let minimum = cost.iter().copied().min()?;
    if minimum >= IN {
        return None;
    }
    let mut best = None;
    let mut consider = |v: usize| {
        if best.is_none_or(|u| age[v] < age[u]) {
            best = Some(v);
        }
    };
    let mut i = 0;
    #[cfg(all(target_arch = "x86_64", target_feature = "avx2"))]
    {
        use std::arch::x86_64::*;
        for chunk in cost.as_chunks::<8>().0 {
            // SAFETY: AVX2 is enabled, and chunk contains eight initialized u32s.
            let mask = unsafe {
                let row = _mm256_loadu_si256(chunk.as_ptr().cast());
                let eq = _mm256_cmpeq_epi32(row, _mm256_set1_epi32(minimum as i32));
                _mm256_movemask_ps(_mm256_castsi256_ps(eq))
            };
            for bit in bits(mask as u64) {
                consider(i + bit)
            }
            i += 8;
        }
    }
    while i < cost.len() {
        if cost[i] == minimum {
            consider(i)
        }
        i += 1;
    }
    best
}
pub fn search(w: &mut Worker, shared: &SharedComplement, interval: usize) {
    let n = w.graph.n;
    let profile = w.index % 4;
    if w.graph.degree.iter().all(|d| *d == n - 1) {
        w.best = (0..n).collect();
        w.prove(Proof::Complete);
        return;
    }
    let Some(graph) = shared.graph.get_or_init(|| Complement::build(w)).as_ref() else {
        return;
    };
    let m = graph.ends.len();
    let age = (0..n).map(|_| w.rng.index(n) as u32).collect();
    if m <= 6 * n && *shared.bipartite.get_or_init(|| graph.bipartite(w)) {
        return;
    }
    let sparse = n >= 512 && m <= 6 * n;
    let blocks = if sparse { w.graph.words } else { 0 };
    let affected = if sparse {
        (0..n)
            .map(|v| {
                graph
                    .neighbors(v)
                    .fold(1u64 << (v / 64), |a, u| a | 1 << (u / 64))
            })
            .collect()
    } else {
        vec![]
    };
    let mut cost = vec![0; n];
    if sparse {
        cost.resize(blocks * 64, IN);
    }
    let mut s = State {
        graph,
        age,
        affected,
        cost,
        vertices: vec![
            Vertex {
                conflicts: 0,
                selected: false,
                changed: true
            };
            n
        ],
        weight: vec![1; m],
        active: Vec::with_capacity(m.min(4096)),
        slot: vec![NONE; m],
        unchanged: if profile == 2 { UNCHANGED } else { 0 },
        dirty: if sparse { u64::MAX >> (64 - blocks) } else { 0 },
        minima: vec![IN; blocks],
    };
    if !sparse && w.best.len() <= 2 {
        // Greedy independent set in the complement, choosing minimum residual degree.
        let mut rem_deg: Vec<usize> = (0..n)
            .map(|v| s.graph.head[v + 1] - s.graph.head[v])
            .collect();
        let mut alive = vec![true; n];
        let mut left = n;
        w.best.clear();
        while left > 0 {
            let mut pick = None;
            let mut best_d = usize::MAX;
            let mut best_a = u32::MAX;
            for v in 0..n {
                if !alive[v] {
                    continue;
                }
                let d = rem_deg[v];
                if d < best_d || (d == best_d && s.age[v] < best_a) {
                    best_d = d;
                    best_a = s.age[v];
                    pick = Some(v);
                }
            }
            let Some(u) = pick else { break };
            s.flip(u, 0);
            w.best.push(u);
            alive[u] = false;
            left -= 1;
            let range = s.graph.range(u);
            for &v in &s.graph.neighbor[range] {
                let v = v as usize;
                if alive[v] {
                    alive[v] = false;
                    left -= 1;
                    let r2 = s.graph.range(v);
                    for &z in &s.graph.neighbor[r2] {
                        rem_deg[z as usize] = rem_deg[z as usize].saturating_sub(1);
                    }
                }
            }
        }
    } else {
        s.load(&w.best, 0);
    }
    w.publish();
    let threshold = (n / if profile == 2 { 3 } else { 2 }).max(1);
    let mut delta = 0;
    let mut avg = 1;
    let mut dropped = NONE;
    let mut restart = n + interval;
    for iteration in n.. {
        let step = iteration as u32;
        let expand = s.active.is_empty();
        if expand {
            if iteration > n {
                w.best.clear();
                w.best.extend((0..n).filter(|&v| s.vertices[v].selected));
                w.publish();
            }
            if w.best.len() == n {
                w.prove(Proof::Complete);
                return;
            }
            dropped = NONE;
            restart = iteration + interval;
        }
        if iteration % 256 == 0 {
            let now = Instant::now();
            if w.solved() || now >= w.deadline {
                break;
            }
            w.sample(now, "repair", || {
                (0..n)
                    .filter(|&v| s.vertices[v].selected)
                    .map(|v| v + 1)
                    .collect()
            });
        }
        if iteration % 4096 == 0 && w.adopt() {
            s.load(&w.best, step);
            dropped = NONE;
            continue;
        }
        if !expand && interval > 0 && iteration >= restart {
            s.load(&w.best, step);
            let mut extra = w.rng.index(n);
            while s.vertices[extra].selected {
                extra = (extra + 1) % n;
            }
            s.flip(extra, step);
            dropped = NONE;
            restart = iteration + interval;
            continue;
        }
        if !sparse {
            if !expand {
                if let Some((u, v)) = s.rescue(dropped) {
                    s.flip(u, step);
                    s.flip(v, step);
                    dropped = u;
                    continue;
                }
            } else if let Some(v) = (0..n)
                .filter(|&v| !s.vertices[v].selected && s.vertices[v].conflicts == 0)
                .min_by_key(|&v| s.age[v])
            {
                s.flip(v, step);
                continue;
            }
        }
        let Some(v) = s.select(dropped) else { return };
        s.flip(v, step);
        if expand || s.active.is_empty() {
            continue;
        }
        let id = s.active[w.rng.index(s.active.len())];
        let [u, v] = s.graph.ends[id].map(usize::from);
        dropped = if !s.vertices[u].changed {
            v
        } else if !s.vertices[v].changed
            || (s.cost[u] & COST, std::cmp::Reverse(s.age[u]))
                > (s.cost[v] & COST, std::cmp::Reverse(s.age[v]))
        {
            u
        } else {
            v
        };
        s.flip(dropped, step);
        for &id in &s.active {
            s.weight[id] += 1;
            for v in s.graph.ends[id].map(usize::from) {
                s.cost[v] += 1;
                if sparse {
                    s.dirty |= 1 << (v / 64)
                }
            }
        }
        delta += s.active.len();
        if delta >= m {
            avg += delta / m;
            delta %= m;
            if avg >= threshold {
                avg = s.reweight(u32::from(profile != 1))
            }
        }
    }
}

#[test]
fn cheapest_matches_scalar_order() {
    let mut rng = crate::Rng::new(42);
    for n in 0..=129 {
        let mut cost = vec![IN; n];
        let age: Vec<_> = (0..n).map(|_| rng.index(5) as u32).collect();
        assert_eq!(cheapest(&cost, &age), None);
        for _ in 0..32 {
            for c in &mut cost {
                *c = [0, UNCHANGED, IN][rng.index(3)] | rng.index(7) as u32;
            }
            let expected = (0..n)
                .filter(|&i| cost[i] < IN)
                .min_by_key(|&i| (cost[i], age[i]));
            assert_eq!(cheapest(&cost, &age), expected);
        }
    }
}
