//! Feasible clique search. Each phase alternates growth, plateau swaps and perturbation.
use crate::{
    Graph, Proof, Rng, Worker,
    graph::{bits, intersection, vertices},
    rng::nth_bit,
};
use std::time::Instant;
#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Degree,
    Overlap,
    Penalty,
    Random,
}
use Mode::*;

fn pick(r: &mut Rng, words: usize, word: impl Fn(usize) -> u64) -> Option<usize> {
    let total = (0..words)
        .map(|w| word(w).count_ones() as usize)
        .sum::<usize>();
    if total == 0 {
        return None;
    }
    let mut skip = r.index(total);
    for i in 0..words {
        let b = word(i);
        let size = b.count_ones() as usize;
        if skip < size {
            return Some(64 * i + nth_bit(b, skip));
        }
        skip -= size;
    }
    unreachable!()
}

struct State<'a> {
    g: &'a Graph,
    clique: Vec<usize>,
    position: Vec<usize>,
    members: Vec<u64>,
    available: Vec<u64>,
    penalty: Vec<i32>,
    zero: Vec<u64>,
    penalized: Vec<usize>,
    visits: Vec<u64>,
    id: u64,
    ties: Vec<usize>,
    c1: Vec<(usize, usize)>,
    blockers: Vec<usize>,
}
const NONE: usize = usize::MAX;
impl State<'_> {
    fn clear(&mut self) {
        for v in self.clique.drain(..) {
            self.position[v] = NONE;
        }
        self.members.fill(0);
    }
    fn add(&mut self, w: &mut Worker, v: usize) {
        debug_assert_eq!(self.position[v], NONE);
        self.position[v] = self.clique.len();
        self.members[v / 64] |= 1 << (v % 64);
        self.clique.push(v);
        w.consider(&self.clique);
    }
    fn remove(&mut self, v: usize) {
        let i = self.position[v];
        self.clique.swap_remove(i);
        if i < self.clique.len() {
            self.position[self.clique[i]] = i;
        }
        self.position[v] = NONE;
        self.members[v / 64] &= !(1 << (v % 64));
    }
    fn rebuild(&mut self) {
        self.available.fill(!0);
        *self.available.last_mut().unwrap() = self.g.last;
        for &v in &self.clique {
            for (a, b) in self.available.iter_mut().zip(self.g.row(v)) {
                *a &= b;
            }
        }
    }
    fn select(&mut self, r: &mut Rng, mode: Mode, overlap: &[usize]) -> Option<usize> {
        let g = self.g;
        let avail = &self.available;
        let mut chosen = None;
        let mut best = i64::MIN;
        match mode {
            Overlap => {
                for v in vertices(avail) {
                    let score = r.index((g.n / 3).max(1)) as i64 - overlap[v] as i64;
                    if score > best {
                        best = score;
                        chosen = Some(v)
                    }
                }
            }
            Random => return pick(r, g.words, |i| avail[i]),
            Penalty => {
                if let Some(v) = pick(r, g.words, |i| avail[i] & self.zero[i]) {
                    return Some(v);
                }
                self.ties.clear();
                for v in vertices(avail) {
                    let score = -i64::from(self.penalty[v]);
                    if score > best {
                        best = score;
                        self.ties.clear()
                    }
                    if score == best {
                        self.ties.push(v)
                    }
                }
                return r.pick(&self.ties);
            }
            Degree => {
                self.ties.clear();
                self.ties.extend(vertices(avail));
                let size = self.ties.len();
                if size == 1 {
                    return Some(self.ties[0]);
                }
                let mut count = 0;
                for &v in &self.ties {
                    let score = if size > 64 {
                        g.degree[v] * 8 + r.index(32)
                    } else {
                        intersection(g.row(v), avail)
                    } as i64;
                    if score > best {
                        best = score;
                        chosen = Some(v);
                        count = 1;
                    } else if size <= 64 && score == best {
                        count += 1;
                        if r.index(count) == 0 {
                            chosen = Some(v)
                        }
                    }
                }
            }
        }
        chosen
    }
    fn grow(&mut self, w: &mut Worker, mode: Mode, overlap: &[usize], end: Instant) {
        for step in 1usize.. {
            if step % 16 == 0 && Instant::now() >= end {
                break;
            }
            let Some(v) = self.select(&mut w.rng, mode, overlap) else {
                break;
            };
            self.add(w, v);
            self.visits[v] = self.id;
            for (a, b) in self.available.iter_mut().zip(self.g.row(v)) {
                *a &= b;
            }
        }
    }

    // Exactly one incompatible clique member can be swapped out.
    fn collect(&mut self) {
        self.c1.clear();
        for i in 0..self.g.words {
            let mut zero = if i + 1 == self.g.words {
                self.g.last
            } else {
                !0
            };
            let mut one = zero;
            for &v in &self.clique {
                let row = self.g.row(v)[i];
                one = (one & row) | zero;
                zero &= row;
                if one == 0 {
                    break;
                }
            }
            for b in bits(one & !zero & !self.members[i]) {
                let v = 64 * i + b;
                if let Some(&u) = self.clique.iter().find(|&&u| !self.g.adjacent(u, v)) {
                    self.c1.push((v, u))
                }
            }
        }
    }
    fn double_swap(&mut self) -> Option<(usize, usize, usize)> {
        if !(2..=96).contains(&self.c1.len()) {
            return None;
        }
        for &(_, u) in &self.c1 {
            self.blockers[u] += 1;
        }
        let pair = self.c1.iter().enumerate().find_map(|(i, &(v, u))| {
            if self.blockers[u] < 2 {
                return None;
            }
            self.c1[i + 1..]
                .iter()
                .find(|&&(x, y)| u == y && self.g.adjacent(x, v))
                .map(|&(x, _)| (u, v, x))
        });
        for &(_, u) in &self.c1 {
            self.blockers[u] = 0;
        }
        pair
    }
    fn swap_choice(&mut self, r: &mut Rng, mode: Mode) -> Option<(usize, usize)> {
        self.ties.clear();
        let mut best = i64::MIN;
        for (i, &(v, u)) in self.c1.iter().enumerate() {
            if self.visits[v] == self.id {
                continue;
            }
            let score = match mode {
                Random => 0,
                Penalty | Overlap => -i64::from(self.penalty[v]),
                Degree => {
                    (self.g.degree[v] as i64 - self.g.degree[u] as i64) * 4 + r.index(64) as i64
                }
            };
            if score > best {
                best = score;
                self.ties.clear();
            }
            if score == best {
                self.ties.push(i);
            }
        }
        r.pick(&self.ties).map(|i| self.c1[i])
    }
    fn penalize(&mut self, decay: bool) {
        for &u in &self.clique {
            if self.penalty[u] == 0 {
                self.penalized.push(u);
                self.zero[u / 64] &= !(1 << (u % 64));
            }
            self.penalty[u] = (self.penalty[u] + 1).min(1_000_000);
        }
        if decay {
            for i in (0..self.penalized.len()).rev() {
                let v = self.penalized[i];
                self.penalty[v] -= 1;
                if self.penalty[v] == 0 {
                    self.penalized.swap_remove(i);
                    self.zero[v / 64] |= 1 << (v % 64);
                }
            }
        }
    }
}

pub fn search(w: &mut Worker, rank: &[usize], overlap: &[usize], end: Instant) -> bool {
    let g = w.graph;
    let n = g.n;
    let mut s = State {
        g,
        clique: Vec::with_capacity(n),
        position: vec![NONE; n],
        members: vec![0; g.words],
        available: g.full(),
        penalty: vec![0; n],
        zero: g.full(),
        penalized: vec![],
        visits: vec![0; n],
        id: 0,
        ties: vec![],
        c1: vec![],
        blockers: vec![0; n],
    };
    let schedule: &[(Mode, usize, usize)] = if overlap.is_empty() {
        &[
            (Degree, 2, 32),
            (Penalty, 10, 120),
            (Penalty, 25, 120),
            (Penalty, 50, 120),
            (Random, 5, 60),
        ]
    } else {
        &[
            (Overlap, 10, 120),
            (Degree, 2, 24),
            (Penalty, 10, 100),
            (Overlap, 25, 120),
            (Penalty, 35, 100),
            (Random, 5, 60),
        ]
    };
    let profile = w.index;
    let restart = [7, 3, 15, 7][profile % 4];
    let mut phase = if !overlap.is_empty() {
        profile % schedule.len()
    } else if profile == 0 {
        0
    } else {
        1 + profile % 4
    };
    let mut left = schedule[phase].2;
    let first = if profile == 0 {
        rank[0]
    } else {
        w.rng.index(n)
    };
    s.add(w, first);
    s.rebuild();
    let mut last = NONE;
    let bound = g.degree[rank[0]] + 1;
    for iteration in 1usize.. {
        if iteration % 32 == 0 {
            let now = Instant::now();
            if w.solved() || now >= end {
                break;
            }
            w.sample(now, "swap", || {
                vertices(&s.members).map(|v| v + 1).collect()
            })
        }
        let (mode, period, _) = schedule[phase];
        s.id += 1;
        s.grow(w, mode, overlap, end);
        if w.best.len() == bound {
            w.prove(Proof::DegreeBound);
            return true;
        }
        let mut steps = 0;
        let large = s.clique.len() > 64;
        let limit = 40.max(w.best.len() * 2);
        while steps < limit {
            if large || steps % 8 == 0 {
                let now = Instant::now();
                if now >= end || w.solved() {
                    break;
                }
                w.sample(now, "swap", || {
                    vertices(&s.members).map(|v| v + 1).collect()
                })
            }
            s.collect();
            if s.c1.is_empty() {
                break;
            }
            if let Some((u, v, x)) = s.double_swap() {
                s.remove(u);
                s.add(w, v);
                s.add(w, x);
                s.visits[v] = s.id;
                s.visits[x] = s.id;
                s.rebuild();
                s.grow(w, mode, overlap, end);
                steps = 0;
                continue;
            }
            let Some((v, u)) = s.swap_choice(&mut w.rng, mode) else {
                break;
            };
            s.visits[u] = s.id;
            s.visits[v] = s.id;
            s.remove(u);
            s.add(w, v);
            if s.c1.len() > 96 {
                s.rebuild();
                s.grow(w, mode, overlap, end)
            }
            steps += 1;
        }
        s.penalize(iteration % period == 0);
        left -= 1;
        if left == 0 {
            phase = (phase + 1) % schedule.len();
            left = schedule[phase].2
        }
        if !w.fresh && iteration % 64 == 0 && w.adopt() {
            s.clear();
            for i in 0..w.best.len() {
                s.add(w, w.best[i]);
            }
            s.rebuild();
            continue;
        }
        let mask = if matches!(mode, Degree | Overlap) {
            3
        } else {
            restart
        };
        let v = if s.clique.is_empty() || iteration & mask == 0 || steps == 0 {
            s.clear();
            if mode == Degree {
                rank[w.rng.index(64.min(n))]
            } else {
                pick(&mut w.rng, g.words, |i| s.zero[i]).unwrap_or_else(|| w.rng.index(n))
            }
        } else {
            let mut v = NONE;
            let mut best = i32::MAX;
            for _ in 0..8 {
                let c = w.rng.index(n);
                if s.position[c] == NONE && c != last && s.penalty[c] < best {
                    v = c;
                    best = s.penalty[c];
                    if best == 0 {
                        break;
                    }
                }
            }
            if v == NONE {
                s.clear();
                w.rng.index(n)
            } else {
                for i in (0..s.clique.len()).rev() {
                    let u = s.clique[i];
                    if !g.adjacent(u, v) {
                        s.remove(u);
                    }
                }
                v
            }
        };
        s.add(w, v);
        last = v;
        s.rebuild();
    }
    false
}
