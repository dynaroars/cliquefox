//! Search for a compatible assignment inside a small conflict neighborhood.
use super::{Assignment, Groups, Worker};
use crate::graph::bits;
const LIMIT: usize = 15;

#[derive(Clone, Copy, Default)]
struct Domain {
    g: usize,
    values: u64,
}

fn complete(
    sys: &Groups,
    domains: &mut [Domain],
    chosen: &mut [usize],
    budget: &mut usize,
) -> bool {
    if domains.is_empty() {
        return true;
    }
    let i = (0..domains.len())
        .min_by_key(|&i| domains[i].values.count_ones())
        .unwrap();
    domains.swap(0, i);
    let Domain { g, values } = domains[0];
    let row = &sys.groups[g];
    'next: for a in bits(values) {
        if *budget == 0 {
            return false;
        }
        *budget -= 1;
        let mut rest = [Domain::default(); LIMIT];
        let rest = &mut rest[..domains.len() - 1];
        rest.copy_from_slice(&domains[1..]);
        for item in rest.iter_mut() {
            if let Ok(j) = row.neighbors.binary_search(&item.g) {
                item.values &= !row.row(a)[j];
                if item.values == 0 {
                    continue 'next;
                }
            }
        }
        chosen[g] = a;
        if complete(sys, rest, chosen, budget) {
            return true;
        }
    }
    false
}

impl Assignment<'_> {
    pub(super) fn repair(&self, w: &mut Worker, width: usize) -> bool {
        let n = self.choice.len();
        let mut inside = 0u128;
        let mut domains = [Domain::default(); LIMIT];
        let mut used = 0;
        let width = width.min(n);
        for e in &self.conflicts {
            if inside & ((1u128 << e.a) | (1u128 << e.b)) != 0 {
                continue;
            }
            if used == width {
                return false;
            }
            let g = if self.deg[e.a] > self.deg[e.b]
                || (self.deg[e.a] == self.deg[e.b] && w.rng.index(2) == 0)
            {
                e.a
            } else {
                e.b
            };
            inside |= 1u128 << g;
            domains[used].g = g;
            used += 1;
        }
        // Include groups blocking a low-cost alternative in the neighborhood.
        for _ in 0..width * 2 {
            if used == width {
                break;
            }
            let g = domains[w.rng.index(used)].g;
            let group = &self.sys.groups[g];
            let m = self.evaluate(g);
            let a = crate::rng::nth_bit(m.ties, w.rng.index(m.ties.count_ones() as usize));
            let mut wanted = 0u128;
            for (&h, &mask) in group.neighbors.iter().zip(group.row(a)) {
                if mask >> self.choice[h] & 1 != 0 {
                    wanted |= 1u128 << h
                }
            }
            wanted &= !inside;
            if wanted == 0 {
                wanted = 1u128 << group.neighbors[w.rng.index(group.neighbors.len())];
                wanted &= !inside;
            }
            while wanted != 0 && used < width {
                let h = wanted.trailing_zeros() as usize;
                wanted &= wanted - 1;
                inside |= 1u128 << h;
                domains[used].g = h;
                used += 1;
            }
        }
        for d in &mut domains[..used] {
            let group = &self.sys.groups[d.g];
            let mut allowed = u64::MAX >> (64 - self.sys.d);
            for (&h, &j) in group.neighbors.iter().zip(&group.reverse) {
                if inside >> h & 1 == 0 {
                    allowed &= !self.sys.groups[h].row(self.choice[h])[j];
                }
            }
            if allowed == 0 {
                return false;
            }
            d.values = allowed;
        }
        let mut chosen = self.choice.clone();
        if !complete(self.sys, &mut domains[..used], &mut chosen, &mut 128) {
            return false;
        }
        w.best.clear();
        w.best.extend(
            chosen
                .into_iter()
                .enumerate()
                .map(|(g, v)| self.sys.id(g, v)),
        );
        w.publish();
        w.stop_all();
        true
    }
}
