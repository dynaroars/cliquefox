//! Pheromone memory for CliqueFox diversification. One colony per solver invocation.
use std::sync::Mutex;

#[derive(Default, Clone, Copy)]
struct Trail {
    quality: i32,
    failures: i32,
}

impl Trail {
    fn decay(&mut self) {
        self.quality /= 2;
        self.failures /= 2;
    }

    fn score(self, role: usize) -> i32 {
        match role {
            1 => -self.failures, // scout
            2 => self.quality,   // exploit
            _ => self.quality - self.failures,
        }
    }
}

// Direct-mapped cache. A collision evicts a pair, never credits the wrong one.
#[derive(Default, Clone, Copy)]
struct Pair {
    key: u64,
    weight: i32,
}

fn pair_key(a: u32, b: u32) -> u64 {
    (u64::from(a.min(b)) << 32) | u64::from(a.max(b))
}

fn slot(key: u64, len: usize) -> usize {
    let hash = key.wrapping_mul(0x9e3779b97f4a7c15);
    (hash >> (64 - len.trailing_zeros())) as usize
}

struct Trails {
    vertices: Vec<Trail>,
    pairs: Vec<Pair>,
    samples: usize,
    best: usize,
    last_improvement: usize,
    changed: usize,
    pair_changes: usize,
    evaporations: usize,
}

impl Trails {
    fn new(n: usize, mode: u32) -> Self {
        let capacity = if mode >= 6 {
            (n * 4).clamp(64, 65536).next_power_of_two()
        } else {
            0
        };
        Self {
            vertices: vec![Trail::default(); n],
            pairs: vec![Pair::default(); capacity],
            samples: 0,
            best: 0,
            last_improvement: 0,
            changed: 0,
            pair_changes: 0,
            evaporations: 0,
        }
    }

    fn record(&mut self, clique: &[u32], best: usize, mode: u32) {
        self.samples += 1;
        if best > self.best {
            self.best = best;
            self.last_improvement = self.samples;
        }
        let stale = self.samples - self.last_improvement >= 256;
        let period = if mode == 7 && stale { 32 } else { 128 };
        if self.samples.is_multiple_of(period) {
            self.evaporations += 1;
            for t in &mut self.vertices {
                t.decay();
            }
            for p in &mut self.pairs {
                p.weight /= 2;
            }
        }
        let gap = self.best - clique.len();
        let reward = match gap {
            0 => 4,
            1 => 1,
            _ => 0,
        };
        for &u in clique {
            let trail = &mut self.vertices[u as usize];
            trail.quality += reward;
            if mode >= 2 && reward == 0 {
                trail.failures += 1;
            }
        }
        // Deposit a star around a rotating member, keeping deposits linear.
        if reward > 0 && !self.pairs.is_empty() && clique.len() > 1 {
            let anchor = clique[self.samples % clique.len()];
            for &u in clique {
                if u == anchor {
                    continue;
                }
                let key = pair_key(anchor, u);
                let idx = slot(key, self.pairs.len());
                let p = &mut self.pairs[idx];
                if p.key != key {
                    *p = Pair { key, weight: 0 };
                }
                p.weight += reward;
            }
        }
    }

    fn affinity(&self, v: u32, clique: &[u32]) -> i32 {
        clique
            .iter()
            .map(|&u| {
                let key = pair_key(u, v);
                let entry = self.pairs[slot(key, self.pairs.len())];
                if entry.key == key { entry.weight } else { 0 }
            })
            .sum()
    }

    fn choose(&mut self, input: &Decision, clique: &[u32], role: usize) -> u32 {
        let a = input.original;
        let b = input.alternative;
        let mut delta =
            self.vertices[b as usize].score(role) - self.vertices[a as usize].score(role);
        if !self.pairs.is_empty() && !input.restart && role != 1 {
            let previous = delta > 0;
            delta += self.affinity(b, clique) - self.affinity(a, clique);
            self.pair_changes += usize::from(previous != (delta > 0));
        }
        if delta > 0 {
            self.changed += 1;
            b
        } else {
            a
        }
    }
}

pub struct Colony {
    mode: u32,
    workers: usize,
    tables: Vec<Mutex<Trails>>,
}

#[repr(C)]
pub struct Decision {
    worker: u32,
    original: u32,
    alternative: u32,
    best: u32,
    restart: bool,
}

impl Colony {
    fn decide(&self, input: &Decision, clique: &[u32]) -> u32 {
        let worker = input.worker as usize;
        let mut t = self.tables[worker % self.tables.len()].lock().unwrap();
        // Keep worker zero independent. Rotate roles on smaller teams.
        let role = if self.mode < 5 {
            3
        } else if self.workers == 1 {
            (t.samples / 32) % 4
        } else if worker == 0 {
            0
        } else if self.workers < 4 {
            1 + (worker + t.samples / 32) % 3
        } else {
            worker % 4
        };
        let choice = if role == 0 || (self.mode < 3 && input.restart) {
            input.original
        } else {
            t.choose(input, clique, role)
        };
        t.record(clique, input.best as usize, self.mode);
        choice
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn ant_new(n: u32, workers: u32, mode: u32, share: bool) -> *mut Colony {
    let count = if mode < 4 || !share { workers } else { 1 };
    Box::into_raw(Box::new(Colony {
        mode,
        workers: workers as usize,
        tables: (0..count)
            .map(|_| Mutex::new(Trails::new(n as usize, mode)))
            .collect(),
    }))
}

/// # Safety
/// Colony lives until all workers join. The decision and clique stay valid for this call.
/// Vertex IDs and worker index must be in range, and best must bound clique length.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ant_choose(
    colony: &Colony,
    input: &Decision,
    vertices: *const u32,
    len: usize,
) -> u32 {
    let clique = if len == 0 {
        &[]
    } else {
        unsafe { std::slice::from_raw_parts(vertices, len) }
    };
    colony.decide(input, clique)
}

/// # Safety
/// Called exactly once on the result of ant_new, after all workers join.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ant_free(ptr: *mut Colony, report: bool) {
    let colony = unsafe { Box::from_raw(ptr) };
    if report {
        let mut totals = [0usize; 4];
        for table in colony.tables {
            let t = table.into_inner().unwrap();
            totals[0] += t.samples;
            totals[1] += t.changed;
            totals[2] += t.pair_changes;
            totals[3] += t.evaporations;
        }
        eprintln!(
            "ant_samples={} changed={} pair_changes={} evaporations={}",
            totals[0], totals[1], totals[2], totals[3]
        );
    }
}

#[cfg(test)]
mod tests;
