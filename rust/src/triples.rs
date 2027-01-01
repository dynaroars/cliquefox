//! Detect disjoint complement triangles attached to an independent core.
//! A core subset is extendible by one leaf per triangle iff it contains no full triple.
use crate::{Graph, Worker};
struct Triangle {
    leaf: [usize; 3],
    anchor: [usize; 3],
}
pub struct Triples {
    core: Vec<usize>,
    triangles: Vec<Triangle>,
    opposite: Vec<Vec<(usize, usize)>>,
}
impl Triples {
    pub fn detect(g: &Graph) -> Option<Self> {
        let core: Vec<_> = (0..g.n).filter(|&v| g.n - 1 - g.degree[v] != 3).collect();
        if !(3..=256).contains(&core.len()) || core.len() == g.n {
            return None;
        }
        let mut is_core = vec![false; g.n];
        for &u in &core {
            if core.iter().any(|&v| u < v && !g.adjacent(u, v)) {
                return None;
            }
            is_core[u] = true;
        }
        let mut opposite = vec![vec![]; core.len()];
        let mut seen = vec![false; g.n];
        let mut triangles = vec![];
        for v in 0..g.n {
            if is_core[v] || seen[v] {
                continue;
            }
            let mut others = (v + 1..g.n).filter(|&u| !is_core[u] && !g.adjacent(u, v));
            let leaf = [v, others.next()?, others.next()?];
            if others.next().is_some() || g.adjacent(leaf[1], leaf[2]) {
                return None;
            }
            let mut anchor = [0; 3];
            for (i, &u) in leaf.iter().enumerate() {
                if seen[u] {
                    return None;
                }
                seen[u] = true;
                let a = core.iter().position(|&w| !g.adjacent(u, w))?;
                if anchor[..i].contains(&a) {
                    return None;
                }
                anchor[i] = a;
            }
            for i in 0..3 {
                opposite[anchor[i]].push((anchor[(i + 1) % 3], anchor[(i + 2) % 3]));
            }
            triangles.push(Triangle { leaf, anchor });
        }
        Some(Self {
            core,
            opposite,
            triangles,
        })
    }
    pub fn search(&self, w: &mut Worker) {
        let n = self.core.len();
        let mut chosen = vec![false; n];
        let mut blocked = vec![0i32; n];
        let mut tabu = vec![0; n];
        let flip = |v: usize, chosen: &mut [bool], blocked: &mut [i32]| {
            chosen[v] = !chosen[v];
            let diff = if chosen[v] { 1 } else { -1 };
            for &(x, y) in &self.opposite[v] {
                if chosen[x] {
                    blocked[y] += diff
                }
                if chosen[y] {
                    blocked[x] += diff
                }
            }
        };
        let mut size = 0;
        for step in 1usize.. {
            if step % 256 == 0 && w.stopped() {
                return;
            }
            let (mut add, mut best, mut ties) = (None, i32::MAX, 0);
            for i in 0..n {
                if chosen[i] || (blocked[i] != 0 && tabu[i] > step) {
                    continue;
                }
                if blocked[i] < best {
                    best = blocked[i];
                    ties = 0
                }
                if blocked[i] == best {
                    ties += 1;
                    if w.rng.index(ties) == 0 {
                        add = Some(i)
                    }
                }
            }
            let Some(add) = add else {
                if size == n {
                    return;
                }
                tabu.fill(0);
                continue;
            };
            for &(x, y) in &self.opposite[add] {
                if chosen[x] && chosen[y] {
                    let drop = if w.rng.index(2) != 0 { x } else { y };
                    flip(drop, &mut chosen, &mut blocked);
                    size -= 1;
                    tabu[drop] = step + 3 + w.rng.index(5);
                }
            }
            flip(add, &mut chosen, &mut blocked);
            size += 1;
            if size + self.triangles.len() <= w.best.len() {
                continue;
            }
            w.best.clear();
            w.best
                .extend((0..n).filter(|&i| chosen[i]).map(|i| self.core[i]));
            for t in &self.triangles {
                let i = t.anchor.iter().position(|&i| !chosen[i]).unwrap();
                w.best.push(t.leaf[i]);
            }
            w.publish();
        }
    }
}
