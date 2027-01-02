use crate::sparse::{SparseBuilder, SparseGraph};
use std::{io::Read, time::Instant};

// Repair uses a 64-bit mask of 64-vertex blocks. Bitset swaps have no such limit.
pub const REPAIR_LIMIT: usize = 4096;

fn use_bitsets(n: usize, declared: usize) -> bool {
    // One u64 per word vs two u32 adjacency entries per edge. Bound the
    // allocation even if the header greatly overstates the number of edges.
    const MAX_WORDS: usize = (128 << 20) / size_of::<u64>();
    n <= REPAIR_LIMIT || n.saturating_mul(n.div_ceil(64)) <= declared.min(MAX_WORDS)
}

pub enum InputGraph {
    Dense(Graph),
    Sparse(SparseGraph),
}

enum InputBuilder {
    Dense(Graph),
    Sparse(SparseBuilder),
}

impl InputBuilder {
    fn n(&self) -> usize {
        match self {
            Self::Dense(g) => g.n,
            Self::Sparse(s) => s.n(),
        }
    }
    #[inline]
    fn add(&mut self, u: usize, v: usize) {
        match self {
            Self::Dense(g) => g.add(u, v),
            Self::Sparse(s) => s.add(u, v),
        }
    }
}

pub struct Graph {
    pub n: usize,
    pub words: usize,
    pub last: u64,
    pub degree: Vec<usize>,
    edges: Vec<u64>,
}

#[inline]
pub fn bits(mut mask: u64) -> impl Iterator<Item = usize> {
    std::iter::from_fn(move || {
        if mask == 0 {
            return None;
        }
        let v = mask.trailing_zeros() as usize;
        mask &= mask - 1;
        Some(v)
    })
}

#[inline]
pub fn vertices(words: &[u64]) -> impl Iterator<Item = usize> + '_ {
    words
        .iter()
        .enumerate()
        .flat_map(|(i, &word)| bits(word).map(move |v| 64 * i + v))
}

#[inline]
pub fn intersection(a: &[u64], b: &[u64]) -> usize {
    a.iter()
        .zip(b)
        .map(|(a, b)| (a & b).count_ones() as usize)
        .sum()
}

impl Graph {
    pub fn empty() -> Self {
        Self {
            n: 0,
            words: 0,
            last: 0,
            edges: Vec::new(),
            degree: Vec::new(),
        }
    }
    pub fn with_capacity(n: usize) -> Result<Self, &'static str> {
        Self::new(n)
    }
    #[inline]
    pub fn add_edge(&mut self, u: usize, v: usize) {
        self.add(u, v)
    }
    fn new(n: usize) -> Result<Self, &'static str> {
        let words = n.div_ceil(64);
        let mut edges = Vec::new();
        let len = n.checked_mul(words).ok_or("graph too large")?;
        edges
            .try_reserve_exact(len)
            .map_err(|_| "graph too large")?;
        edges.resize(len, 0);
        Ok(Self {
            n,
            words,
            last: u64::MAX >> ((64 - n % 64) % 64),
            edges,
            degree: vec![0; n],
        })
    }
    #[inline]
    #[cfg(feature = "cuda")]
    pub fn bitsets(&self) -> &[u64] {
        &self.edges
    }
    #[inline]
    pub fn row(&self, v: usize) -> &[u64] {
        &self.edges[v * self.words..(v + 1) * self.words]
    }
    #[inline]
    pub fn adjacent(&self, u: usize, v: usize) -> bool {
        (self.edges[u * self.words + v / 64] >> (v % 64)) & 1 != 0
    }
    fn add(&mut self, u: usize, v: usize) {
        if u == v || self.adjacent(u, v) {
            return;
        }
        self.edges[u * self.words + v / 64] |= 1 << (v % 64);
        self.edges[v * self.words + u / 64] |= 1 << (u % 64);
        self.degree[u] += 1;
        self.degree[v] += 1;
    }
    pub fn full(&self) -> Vec<u64> {
        let mut all = vec![!0; self.words];
        if let Some(x) = all.last_mut() {
            *x = self.last
        }
        all
    }

    // Reuse a bounded input buffer, retaining a partial record across reads.
    // A FIFO may have a single writer, so never reopen the input.
    #[cfg(test)]
    pub fn read(file: impl Read) -> Result<Self, &'static str> {
        match InputGraph::read(file)?.0 {
            InputGraph::Dense(g) => Ok(g),
            InputGraph::Sparse(_) => unreachable!(),
        }
    }

    pub fn overlap(&self, cutoff: Instant) -> Vec<usize> {
        let mut score = vec![0.; self.n];
        for (u, s) in score.iter_mut().enumerate() {
            if u % 16 == 0 && Instant::now() >= cutoff {
                return Vec::new();
            }
            let row = self.row(u);
            let (mut common, mut degrees) = (0, 0);
            for v in vertices(row) {
                common += intersection(row, self.row(v));
                degrees += self.degree[v];
            }
            *s = common as f64 / self.degree[u].max(1) as f64 - degrees as f64 / self.n as f64;
        }
        if score.iter().sum::<f64>() > 0. {
            return Vec::new();
        }
        let mut order: Vec<_> = (0..self.n).collect();
        rank_ties(&mut order, |u, v| score[u] < score[v]);
        let mut rank = vec![0; self.n];
        for (i, v) in order.into_iter().enumerate() {
            rank[v] = i;
        }
        rank
    }
}

impl InputGraph {
    pub fn read(mut file: impl Read) -> Result<(Self, bool), &'static str> {
        let mut buf = vec![0u8; 128 * 1024];
        let mut used = 0;
        let mut result = None;
        let (mut declared, mut count) = (0, 0);
        loop {
            if used == buf.len() {
                buf.resize(used * 2, 0);
            }
            let n = match file.read(&mut buf[used..]) {
                Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(_) => return Err("cannot read graph"),
                Ok(n) => n,
            };
            used += n;
            let end = if n == 0 {
                used
            } else if let Some(i) = buf[used - n..used].iter().rposition(|&b| b == b'\n') {
                used - n + i + 1
            } else {
                continue;
            };
            Self::records(&buf[..end], &mut result, &mut declared, &mut count)?;
            if n == 0 {
                break;
            }
            buf.copy_within(end..used, 0);
            used -= end;
        }
        if count != declared {
            eprintln!("warning: DIMACS header declares {declared} edges, read {count}")
        }
        let graph = match result.ok_or("missing DIMACS header")? {
            InputBuilder::Dense(g) => Self::Dense(g),
            InputBuilder::Sparse(s) => Self::Sparse(s.finish()?),
        };
        Ok((graph, count == declared))
    }

    fn records(
        mut data: &[u8],
        result: &mut Option<InputBuilder>,
        declared: &mut usize,
        count: &mut usize,
    ) -> Result<(), &'static str> {
        loop {
            while data.first().is_some_and(|&x| x <= b' ') {
                data = &data[1..]
            }
            let Some((&kind, rest)) = data.split_first() else {
                break;
            };
            data = rest;
            if matches!(kind, b'c' | b'%') {
                data = &data[data.iter().position(|&b| b == b'\n').unwrap_or(data.len())..];
                continue;
            }
            if data.first().is_some_and(|&b| b > b' ') {
                return Err("unexpected DIMACS record");
            }
            let error = match kind {
                b'p' if result.is_none() => {
                    horizontal(&mut data);
                    data = data
                        .strip_prefix(b"edge")
                        .or_else(|| data.strip_prefix(b"col"))
                        .ok_or("invalid DIMACS header")?;
                    if !matches!(data.first(), Some(b' ' | b'\t')) {
                        return Err("invalid DIMACS header");
                    }
                    let n = number(&mut data)?;
                    *declared = number(&mut data)?;
                    *result = Some(if use_bitsets(n, *declared) {
                        InputBuilder::Dense(Graph::new(n)?)
                    } else {
                        InputBuilder::Sparse(SparseBuilder::new(n, *declared)?)
                    });
                    "invalid DIMACS header"
                }
                b'e' => {
                    let g = result.as_mut().ok_or("invalid DIMACS edge")?;
                    loop {
                        let u = number(&mut data)?.wrapping_sub(1);
                        let v = number(&mut data)?.wrapping_sub(1);
                        if u >= g.n() || v >= g.n() {
                            return Err("invalid DIMACS edge");
                        }
                        g.add(u, v);
                        *count += 1;
                        // Consecutive edge records share the same graph.
                        if !matches!(data, [b'\n', b'e', b' ', ..]) {
                            break;
                        }
                        data = &data[2..];
                    }
                    "invalid DIMACS edge"
                }
                _ => return Err("unexpected DIMACS record"),
            };
            horizontal(&mut data);
            if !matches!(data.first(), None | Some(b'\n' | b'\r')) {
                return Err(error);
            }
        }
        Ok(())
    }
}

#[inline]
fn horizontal(data: &mut &[u8]) {
    while matches!(data.first(), Some(b' ' | b'\t')) {
        *data = &data[1..];
    }
}
#[inline]
fn number(data: &mut &[u8]) -> Result<usize, &'static str> {
    // Most edges use a single space and at most four digits per vertex.
    if let [b' ', rest @ ..] = *data
        && rest.len() >= 5
    {
        let mut x = 0;
        for i in 0..=4 {
            let d = rest[i].wrapping_sub(b'0');
            if d > 9 {
                if i != 0 && rest[i] <= b' ' {
                    *data = &rest[i..];
                    return Ok(x);
                }
                break;
            }
            x = x * 10 + d as usize;
        }
    }
    horizontal(data);
    if data.first() == Some(&b'+') {
        *data = &data[1..]
    }
    let len = data.len();
    let mut x = 0usize;
    while let Some(&c @ b'0'..=b'9') = data.first() {
        x = x * 10 + (c - b'0') as usize;
        if x > i32::MAX as usize {
            return Err("DIMACS integer overflow");
        }
        *data = &data[1..];
    }
    if data.len() == len || data.first().is_some_and(|&c| c > b' ') {
        return Err("invalid DIMACS integer");
    }
    Ok(x)
}

// The order of equal scores changes the subsequent seeded walk. Match the
// GCC reference's median-of-three partition order for these two rankings.
// Small partitions retain their tie order under Rust's stable sort.
pub fn rank_ties(order: &mut [usize], less: impl Fn(usize, usize) -> bool + Copy) {
    fn partition(a: &mut [usize], depth: u32, lt: impl Fn(usize, usize) -> bool + Copy) {
        if a.len() <= 16 || depth == 0 {
            return;
        }
        let (x, y, z) = (1, a.len() / 2, a.len() - 1);
        let before = |i: usize, j: usize| lt(a[i], a[j]);
        let pivot = if before(x, y) {
            if before(y, z) {
                y
            } else if before(x, z) {
                z
            } else {
                x
            }
        } else if before(x, z) {
            x
        } else if before(y, z) {
            z
        } else {
            y
        };
        a.swap(0, pivot);
        let (mut l, mut r) = (1, z);
        loop {
            while lt(a[l], a[0]) {
                l += 1
            }
            while lt(a[0], a[r]) {
                r -= 1
            }
            if l >= r {
                break;
            }
            a.swap(l, r);
            l += 1;
            r -= 1;
        }
        let (left, right) = a.split_at_mut(l);
        partition(left, depth - 1, lt);
        partition(right, depth - 1, lt);
    }
    partition(order, 2 * order.len().max(1).ilog2(), less);
    order.sort_by(|&a, &b| less(b, a).cmp(&less(a, b)));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn storage_depends_on_size_and_adjacency_cost() {
        assert!(use_bitsets(4096, 0));
        assert!(!use_bitsets(4097, 4097));
        assert!(use_bitsets(4097, 4097 * 4096 / 2));
        assert!(use_bitsets(8192, 8192 * 128));
        assert!(!use_bitsets(8192, 8192 * 128 - 1));
        assert!(!use_bitsets(100_000, i32::MAX as usize));
    }

    #[test]
    fn partial_records_and_eof() {
        let input = b"% test\np col 65 4\r\ne +1 65\ne 65 1\ne 2 2\ne 64 65";
        for i in 1..input.len() {
            let g = Graph::read(input[..i].chain(&input[i..])).unwrap();
            assert_eq!(g.degree.iter().sum::<usize>(), 4);
            assert_eq!(vertices(g.row(64)).collect::<Vec<_>>(), [0, 63]);
            assert_eq!(g.full(), [u64::MAX, 1]);
        }
        let input = format!("c {}\np edge 1 0", "x".repeat(150000));
        assert_eq!(Graph::read(input.as_bytes()).unwrap().n, 1);
    }

    #[test]
    fn consecutive_edges_and_integer_boundaries() {
        for (digits, expected) in [
            ("1", 1),
            ("001", 1),
            ("9999", 9999),
            ("10000", 10000),
            ("+84", 84),
            ("2147483647", i32::MAX as usize),
        ] {
            let input = format!(" {digits} 42\n");
            let mut data = input.as_bytes();
            assert_eq!(number(&mut data), Ok(expected));
            assert_eq!(data, b" 42\n");
        }
        let input = b"p edge 4 4\ne 1 2\ne 2 3\ne 3 4\nc test\ne 4 1";
        let g = Graph::read(&input[..]).unwrap();
        assert_eq!(g.degree, [2, 2, 2, 2]);
        for bad in ["e 1x 2", "e 1 2x", "e 0 1", "e 1 2 3", "e 2147483648 1"] {
            let input = format!("p edge 2 2\ne 1 2\n{bad}\n");
            assert!(Graph::read(input.as_bytes()).is_err());
        }
    }

    #[test]
    fn invalid_records() {
        for text in [
            "",
            "p edge 2 0\np edge 2 0",
            "e 1 2",
            "p col 2 1\ne 1",
            "p edge 2 1\ne 3 1",
            "p edge 2147483648 0",
        ] {
            assert!(Graph::read(text.as_bytes()).is_err());
        }
    }
}
