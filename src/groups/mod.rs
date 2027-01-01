//! A valid clique uses at most one vertex from each independent group.
//! All local values are translated back through vertex before publication.
mod cost;
use crate::{
    Graph, Worker,
    graph::{bits, intersection},
    rng::nth_bit,
};
use cost::{Block, Layout};
use std::time::Instant;
const NONE: usize = usize::MAX;

fn recover(g: &Graph, start: usize, deadline: Instant, vertex: &mut Vec<usize>) -> Option<usize> {
    let mut pool = g.full();
    let mut d = 0;
    while vertex.len() < g.n {
        if Instant::now() >= deadline {
            return None;
        }
        let mut candidates = pool.clone();
        let mut size = 0;
        loop {
            let mut best = None;
            let mut minimum = usize::MAX;
            'scan: for k in 0..g.words {
                let i = (start + k) % g.words;
                for b in bits(candidates[i]) {
                    let v = i * 64 + b;
                    let degree = if size == 0 {
                        0
                    } else {
                        intersection(g.row(v), &candidates)
                    };
                    if degree < minimum {
                        minimum = degree;
                        best = Some(v);
                    }
                    if degree == 0 {
                        break 'scan;
                    }
                }
            }
            let Some(v) = best else { break };
            size += 1;
            if size > if d == 0 { 64 } else { d } {
                return None;
            }
            vertex.push(v);
            pool[v / 64] &= !(1 << (v % 64));
            candidates[v / 64] &= !(1 << (v % 64));
            for (x, y) in candidates.iter_mut().zip(g.row(v)) {
                *x &= !y;
            }
        }
        if d == 0 {
            d = size
        }
        if d != size || d < 4 || !g.n.is_multiple_of(d) || !(8..=128).contains(&(g.n / d)) {
            return None;
        }
    }
    Some(d)
}

fn window(row: &[u64], base: usize, d: usize) -> u64 {
    let mut x = row[base / 64] >> (base % 64);
    if base % 64 + d > 64 {
        x |= row[base / 64 + 1] << (64 - base % 64);
    }
    x & (!0 >> (64 - d))
}
struct Group {
    neighbors: Vec<usize>,
    reverse: Vec<usize>,
    forbidden: Vec<u64>,
    rows: Vec<Block>,
}
impl Group {
    fn row(&self, v: usize) -> &[u64] {
        let degree = self.neighbors.len();
        &self.forbidden[v * degree..(v + 1) * degree]
    }
}
pub struct Groups {
    d: usize,
    vertex: Vec<usize>,
    groups: Vec<Group>,
    layout: Layout,
    masks: Vec<[Block; 2]>,
    indexed: bool,
    blocked: Vec<[u32; 64]>,
    adjacency: Vec<u64>,
}
impl Groups {
    pub fn detect(g: &Graph, deadline: Instant) -> Option<Self> {
        let n = g.n;
        if !(32..=4096).contains(&n) {
            return None;
        }
        let ordered = (4..=64.min(n / 8)).rev().find(|&d| {
            n.is_multiple_of(d)
                && n / d <= 128
                && (0..n).all(|v| window(g.row(v), v / d * d, d) == 0)
        });
        let mut vertex = Vec::with_capacity(n);
        let d = if let Some(d) = ordered {
            vertex.extend(0..n);
            d
        } else {
            let mut width = None;
            for i in 0..5 {
                vertex.clear();
                width = recover(g, i * g.words / 5, deadline, &mut vertex);
                if width.is_some() || vertex.len() < 32 || Instant::now() >= deadline {
                    break;
                }
            }
            width?
        };
        let count = n / d;
        let mut neighbors = vec![vec![]; count];
        let mut forbidden = vec![0; count * n];
        let mut links = 0;
        for (a, nbr) in neighbors.iter_mut().enumerate() {
            if Instant::now() >= deadline {
                return None;
            }
            for b in 0..count {
                if a == b {
                    continue;
                }
                let mut constrained = false;
                for v in b * d..(b + 1) * d {
                    let allowed = if ordered.is_some() {
                        window(g.row(v), a * d, d)
                    } else {
                        (0..d).fold(0, |m, i| {
                            m | (u64::from(g.adjacent(vertex[v], vertex[a * d + i])) << i)
                        })
                    };
                    let mask = !allowed & (!0 >> (64 - d));
                    forbidden[a * n + v] = mask;
                    constrained |= mask != 0;
                }
                if constrained {
                    links += 1;
                    nbr.push(b)
                }
            }
        }
        if links == 0 || 3 * links > 2 * count * (count - 1) {
            return None;
        }
        let degree = neighbors.iter().map(Vec::len).max()?;
        let layout = Layout::new(d, degree);
        let mut groups = Vec::with_capacity(count);
        for (a, nbr) in neighbors.iter().enumerate() {
            if Instant::now() >= deadline {
                return None;
            }
            let reverse = nbr
                .iter()
                .map(|&h| neighbors[h].binary_search(&a).unwrap())
                .collect();
            let mut masks = Vec::with_capacity(d * nbr.len());
            for v in a * d..(a + 1) * d {
                for &b in nbr {
                    masks.push(forbidden[b * n + v]);
                }
            }
            let rows = layout.encode(&masks);
            groups.push(Group {
                neighbors: nbr.clone(),
                reverse,
                forbidden: masks,
                rows,
            });
        }
        // Use one u32 per group to intersect a proposed value with all
        // current choices at once. Non-neighbors have empty forbidden sets.
        let mut blocked = vec![];
        let mut adjacency = vec![];
        if d <= 32
            && count <= 64
            && cfg!(all(
                target_arch = "x86_64",
                target_feature = "avx2",
                target_feature = "bmi2"
            ))
        {
            for group in &groups {
                adjacency.push(group.neighbors.iter().fold(0u64, |a, &v| a | (1 << v)));
                for a in 0..d {
                    let mut row = [0u32; 64];
                    for (&h, &mask) in group.neighbors.iter().zip(group.row(a)) {
                        row[h] = mask as u32;
                    }
                    blocked.push(row);
                }
            }
        }
        Some(Self {
            blocked,
            adjacency,
            d,
            vertex,
            groups,
            layout,
            masks: layout.exclusions(),
            indexed: degree <= 64,
        })
    }
    fn id(&self, g: usize, v: usize) -> usize {
        self.vertex[g * self.d + v]
    }
}

#[derive(Clone, Copy)]
struct Edge {
    a: usize,
    b: usize,
    ja: usize,
    jb: usize,
}
struct Move {
    group: usize,
    cost: usize,
    delta: i32,
    ties: u64,
}
struct Assignment<'a> {
    sys: &'a Groups,
    choice: Vec<usize>,
    deg: Vec<usize>,
    mask: Vec<u64>,
    active: [u32; 64],
    slots: Vec<[u16; 64]>,
    conflicts: Vec<Edge>,
    cost: Vec<[Block; 2]>,
}
impl<'a> Assignment<'a> {
    fn new(sys: &'a Groups) -> Self {
        let n = sys.groups.len();
        Self {
            sys,
            choice: vec![NONE; n],
            deg: vec![0; n],
            mask: vec![0; n],
            active: [0; 64],
            slots: vec![[0; 64]; n],
            conflicts: Vec::with_capacity(n * 2),
            cost: vec![[Block::default(); 2]; n],
        }
    }
    #[inline]
    fn evaluate(&self, g: usize) -> Move {
        let (cost, ties) = self
            .sys
            .layout
            .minimum(&self.cost[g], &self.sys.masks, self.choice[g]);
        Move {
            group: g,
            cost,
            delta: cost as i32 - self.deg[g] as i32,
            ties,
        }
    }
    #[inline]
    fn assign(&mut self, g: usize, v: usize, cost: usize) {
        let group = &self.sys.groups[g];
        let old = self.choice[g];
        if old != NONE && self.deg[g] > 0 {
            if self.sys.indexed {
                for j in bits(self.mask[g]) {
                    let slot = self.slots[g][j] as usize;
                    let h = group.neighbors[j];
                    self.mask[h] &= !(1 << group.reverse[j]);
                    self.deg[h] -= 1;
                    self.conflicts.swap_remove(slot);
                    if let Some(e) = self.conflicts.get(slot) {
                        self.slots[e.a][e.ja] = slot as u16;
                        self.slots[e.b][e.jb] = slot as u16;
                    }
                }
                self.mask[g] = 0;
            } else {
                let mut i = 0;
                while self.deg[g] != 0 {
                    let e = self.conflicts[i];
                    if e.a != g && e.b != g {
                        i += 1;
                        continue;
                    }
                    self.deg[e.a] -= 1;
                    self.deg[e.b] -= 1;
                    self.conflicts.swap_remove(i);
                }
            }
        }
        self.choice[g] = v;
        self.deg[g] = cost;
        self.sys
            .layout
            .update(&mut self.cost, &group.neighbors, &group.rows, old, v);
        if !self.sys.blocked.is_empty() {
            self.active[g] = 1 << v;
            if cost > 0 {
                let active = blocking(
                    &self.active,
                    &self.sys.blocked[g * self.sys.d + v],
                    self.sys.adjacency[g],
                );
                debug_assert_eq!(active.count_ones() as usize, cost);
                for j in bits(active) {
                    self.add_edge(g, j);
                }
            }
        } else if cost > 0 {
            let mut left = cost;
            for (j, (&h, &mask)) in group.neighbors.iter().zip(group.row(v)).enumerate() {
                if self.choice[h] != NONE && mask >> self.choice[h] & 1 != 0 {
                    self.add_edge(g, j);
                    left -= 1;
                    if left == 0 {
                        break;
                    }
                }
            }
            debug_assert_eq!(left, 0);
        }
    }
    #[inline]
    fn add_edge(&mut self, g: usize, j: usize) {
        let group = &self.sys.groups[g];
        let h = group.neighbors[j];
        let k = group.reverse[j];
        if self.sys.indexed {
            self.mask[g] |= 1 << j;
            self.mask[h] |= 1 << k;
            self.slots[g][j] = self.conflicts.len() as u16;
            self.slots[h][k] = self.conflicts.len() as u16;
        }
        self.conflicts.push(Edge {
            a: g,
            b: h,
            ja: j,
            jb: k,
        });
        self.deg[h] += 1;
    }
    fn rescue(&mut self) -> bool {
        let e = self.conflicts[0];
        for g in [e.a, e.b] {
            if self.conflicts.len() == 2 {
                let second = self.conflicts[1];
                if g != second.a && g != second.b {
                    continue;
                }
            }
            // One further change can cancel at most one new conflict.
            if self.evaluate(g).cost > 1 {
                continue;
            }
            let group = &self.sys.groups[g];
            for a in 0..self.sys.d {
                if a == self.choice[g] {
                    continue;
                }
                let mut blocked = group
                    .neighbors
                    .iter()
                    .zip(group.row(a))
                    .filter(|&(&h, &mask)| mask >> self.choice[h] & 1 != 0);
                let Some((&h, &mask)) = blocked.next() else {
                    self.assign(g, a, 0);
                    return true;
                };
                if blocked.next().is_some() {
                    continue;
                }
                let other = &self.sys.groups[h];
                for b in 0..self.sys.d {
                    if b == self.choice[h] || mask >> b & 1 != 0 {
                        continue;
                    }
                    if other
                        .neighbors
                        .iter()
                        .zip(other.row(b))
                        .all(|(&q, &m)| q == g || m >> self.choice[q] & 1 == 0)
                    {
                        self.assign(g, a, 1);
                        self.assign(h, b, 0);
                        return true;
                    }
                }
            }
        }
        false
    }
    fn extract(&self, w: &mut Worker) {
        let count = self.choice.len();
        let mut degree: Vec<_> = self.deg.iter().map(|&d| d as i32).collect();
        let mut dropped = vec![];
        if (1..=24).contains(&self.conflicts.len()) {
            let mut active = vec![];
            let mut map = [NONE; 128];
            let mut adjacency = [0u64; 48];
            for e in &self.conflicts {
                for g in [e.a, e.b] {
                    if map[g] == NONE {
                        map[g] = active.len();
                        active.push(g);
                    }
                }
                adjacency[map[e.a]] |= 1 << map[e.b];
                adjacency[map[e.b]] |= 1 << map[e.a];
            }
            let mut cover = u64::MAX;
            min_cover(&adjacency, (1 << active.len()) - 1, 0, &mut cover);
            for i in bits(cover) {
                degree[active[i]] = -1;
                dropped.push(active[i]);
            }
        } else {
            while let Some(u) = (0..count)
                .filter(|&g| degree[g] > 0)
                .min_by_key(|&g| -degree[g])
            {
                degree[u] = -1;
                dropped.push(u);
                for e in &self.conflicts {
                    if e.a == u && degree[e.b] > 0 {
                        degree[e.b] -= 1
                    }
                    if e.b == u && degree[e.a] > 0 {
                        degree[e.a] -= 1
                    }
                }
            }
        }
        let mut choice = self.choice.clone();
        for g in dropped {
            let group = &self.sys.groups[g];
            if let Some(a) = (0..self.sys.d).find(|&a| {
                group
                    .neighbors
                    .iter()
                    .zip(group.row(a))
                    .all(|(&h, &mask)| degree[h] < 0 || mask >> choice[h] & 1 == 0)
            }) {
                choice[g] = a;
                degree[g] = 0;
            }
        }
        if degree.iter().filter(|&&d| d >= 0).count() > w.best.len() {
            w.best.clear();
            w.best.extend(
                (0..count)
                    .filter(|&g| degree[g] >= 0)
                    .map(|g| self.sys.id(g, choice[g])),
            );
            w.publish();
        }
    }
}

// A cover either takes the highest-degree vertex or all its neighbors.
fn min_cover(adj: &[u64; 48], remaining: u64, cover: u64, best: &mut u64) {
    if cover.count_ones() >= best.count_ones() {
        return;
    }
    let mut pick = 0;
    let mut neighbors = 0u64;
    for i in bits(remaining) {
        let mask = adj[i] & remaining;
        if mask.count_ones() > neighbors.count_ones() {
            pick = 1 << i;
            neighbors = mask;
        }
    }
    if pick == 0 {
        *best = cover;
        return;
    }
    min_cover(adj, remaining & !pick, cover | pick, best);
    if neighbors.count_ones() > 1 {
        min_cover(
            adj,
            remaining & !(pick | neighbors),
            cover | neighbors,
            best,
        );
    }
}

#[derive(Clone, Copy, PartialEq)]
pub enum Perturb {
    Standard,
    Random,
    Offline,
}

// Frozen actions from research/perturb. The low bit (degree comparison)
// never changes the action in either member of any adjacent pair of states.
fn offline_reverse(dense: bool, conflicts: usize, age: usize) -> bool {
    if dense {
        conflicts <= 4 && age < 16
    } else {
        conflicts > 4
    }
}

impl Groups {
    pub fn search(&self, w: &mut Worker, policy: Perturb, dense: bool) -> bool {
        let count = self.groups.len();
        let mut s = Assignment::new(self);
        let mut order: Vec<_> = (0..count).collect();
        for i in (1..count).rev() {
            order.swap(i, w.rng.index(i + 1));
        }
        for g in order {
            let m = s.evaluate(g);
            let pick = nth_bit(m.ties, w.rng.index(m.ties.count_ones() as usize));
            s.assign(g, pick, m.cost);
        }
        let mut age = vec![0; count];
        let mut last = NONE;
        // Match the C++ control without consuming the search RNG.
        let mut coin = w.rng.clone();
        coin.next();
        let mut best = 0;
        let mut improved = 0;
        let mut low = s.conflicts.len() + 1;
        for step in 1usize.. {
            if policy != Perturb::Standard && w.best.len() > best {
                improved = step;
                best = w.best.len();
            }
            let len = s.conflicts.len();
            if len < low
                || (len <= 2 && w.best.len() < count - 1)
                || (step % 4096 == 0 && len <= low + 4)
            {
                low = low.min(len);
                s.extract(w);
            }
            if w.best.len() == count {
                w.stop_all();
                return true;
            }
            if step == 2048 && w.best.len() * 2 < count {
                return false;
            }
            if step % 1024 == 0 {
                let now = Instant::now();
                if now >= w.deadline || w.solved() || w.reached(count) {
                    return true;
                }
                w.sample(now, "repair", || {
                    let mut ids: Vec<_> = (0..count).map(|g| self.id(g, s.choice[g]) + 1).collect();
                    ids.sort_unstable();
                    ids
                });
            }
            if len <= 2 && s.rescue() {
                continue;
            }
            let Edge { mut a, mut b, .. } = s.conflicts[w.rng.index(len)];
            if a == last || (b != last && age[b] < age[a]) {
                std::mem::swap(&mut a, &mut b);
            }
            if policy != Perturb::Standard && step % 64 == 0 && step - improved >= 512 && b != last
            {
                let reverse = match policy {
                    Perturb::Random => coin.index(2) != 0,
                    Perturb::Offline => offline_reverse(dense, len, step - age[b]),
                    Perturb::Standard => false,
                };
                if reverse {
                    std::mem::swap(&mut a, &mut b);
                }
            }
            let mut m = s.evaluate(a);
            if m.delta > 0 && b != last {
                let other = s.evaluate(b);
                let x = m.ties.count_ones() as usize;
                let y = other.ties.count_ones() as usize;
                if other.delta < m.delta || (other.delta == m.delta && w.rng.index(x + y) < y) {
                    m = other
                }
            }
            let v = nth_bit(m.ties, w.rng.index(m.ties.count_ones() as usize));
            s.assign(m.group, v, m.cost);
            last = m.group;
            age[last] = step;
        }
        unreachable!()
    }
}

#[inline]
fn blocking(active: &[u32; 64], row: &[u32; 64], mask: u64) -> u64 {
    #[cfg(all(
        target_arch = "x86_64",
        target_feature = "avx2",
        target_feature = "bmi2"
    ))]
    // SAFETY: The eight loads per array cover exactly 64 initialized u32s.
    unsafe {
        use std::arch::x86_64::*;
        let block = |i: usize| {
            let x = _mm256_loadu_si256(row.as_ptr().add(i).cast());
            let y = _mm256_loadu_si256(active.as_ptr().add(i).cast());
            _mm256_movemask_ps(_mm256_castsi256_ps(_mm256_cmpeq_epi32(
                _mm256_and_si256(x, y),
                _mm256_setzero_si256(),
            ))) as u64
        };
        let mut b = 0;
        for i in 0..8 {
            b |= block(8 * i) << (8 * i);
        }
        // Compact the group bits in sorted neighbor order.
        _pext_u64(!b, mask)
    }
    #[cfg(not(all(
        target_arch = "x86_64",
        target_feature = "avx2",
        target_feature = "bmi2"
    )))]
    {
        bits(mask)
            .enumerate()
            .fold(0, |a, (j, k)| a | (((row[k] & active[k] != 0) as u64) << j))
    }
}

#[test]
fn compressed_conflicts_match_neighbor_order() {
    let mut rng = crate::Rng::new(12);
    for _ in 0..512 {
        let active = std::array::from_fn(|_| 1u32 << rng.index(32));
        let row = std::array::from_fn(|_| rng.next() as u32);
        let mask = rng.next();
        let mut expected = 0u64;
        let mut j = 0;
        for h in 0..64 {
            if mask & (1 << h) != 0 {
                if row[h] & active[h] != 0 {
                    expected |= 1 << j
                }
                j += 1;
            }
        }
        assert_eq!(blocking(&active, &row, mask), expected)
    }
}

#[test]
fn frozen_actions_match_training_table() {
    // State order in bench/perturb/training.csv at de121f7.
    let actions = [1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1];
    for (state, action) in actions.into_iter().enumerate() {
        let conflicts = if state & 4 != 0 { 4 } else { 5 };
        let age = if state & 2 != 0 { 15 } else { 16 };
        assert_eq!(offline_reverse(state & 8 != 0, conflicts, age), action == 1);
    }
}
