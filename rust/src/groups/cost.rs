use crate::graph::bits;

// A group has <=127 neighbors, so byte counters cannot carry into the
// next counter. Six-bit counters are only used at degree <=62. In both
// cases adding the new row before subtracting the old one is safe.
#[repr(align(32))]
#[derive(Clone, Copy, Default)]
pub(super) struct Block([u64; 4]);

impl Block {
    #[inline]
    fn update(&mut self, a: &Self, b: &Self) {
        for j in 0..4 {
            self.0[j] = self.0[j].wrapping_add(a.0[j]).wrapping_sub(b.0[j]);
        }
    }
}

#[derive(Clone, Copy)]
pub(super) struct Layout {
    width: usize,
    packed: bool,
    stride: usize,
}
impl Layout {
    pub fn new(width: usize, degree: usize) -> Self {
        let packed = cfg!(all(
            target_arch = "x86_64",
            target_feature = "avx2",
            target_feature = "bmi2"
        )) && (33..=40).contains(&width)
            && degree <= 62;
        Self {
            width,
            packed,
            stride: if width <= 32 || packed { 1 } else { 2 },
        }
    }
    pub fn encode(&self, forbidden: &[u64]) -> Vec<Block> {
        let mut blocks = vec![Block::default(); forbidden.len() * self.stride];
        let (per, step) = if self.packed { (10, 6) } else { (8, 8) };
        for (i, &mask) in forbidden.iter().enumerate() {
            for v in bits(mask) {
                blocks[i * self.stride + v / per / 4].0[v / per % 4] |= 1 << ((v % per) * step);
            }
        }
        blocks
    }
    pub fn update(
        &self,
        cost: &mut [[Block; 2]],
        neighbors: &[usize],
        rows: &[Block],
        old: usize,
        new: usize,
    ) {
        let width = neighbors.len() * self.stride;
        let added = &rows[new * width..(new + 1) * width];
        if self.stride == 1 && old != usize::MAX {
            let removed = &rows[old * width..(old + 1) * width];
            for ((&h, a), b) in neighbors.iter().zip(added).zip(removed) {
                let block = &mut cost[h][0];
                block.update(a, b);
            }
        } else {
            for (i, &h) in neighbors.iter().enumerate() {
                for (k, block) in cost[h][..self.stride].iter_mut().enumerate() {
                    let offset = i * self.stride + k;
                    let a = &added[offset];
                    let b = if old == usize::MAX {
                        Block::default()
                    } else {
                        rows[old * width + offset]
                    };
                    block.update(a, &b);
                }
            }
        }
    }
    pub fn exclusions(&self) -> Vec<[Block; 2]> {
        (0..=self.width)
            .map(|v| {
                let mut row = [Block::default(); 2];
                if self.packed {
                    if v < self.width {
                        row[0].0[v / 10] |= 31 << ((v % 10) * 6);
                    }
                } else {
                    for i in 0..32 * self.stride {
                        if i >= self.width || i == v {
                            row[i / 32].0[i / 8 % 4] |= 255 << (i % 8 * 8);
                        }
                    }
                }
                row
            })
            .collect()
    }
    #[inline]
    pub fn minimum(&self, row: &[Block; 2], masks: &[[Block; 2]], old: usize) -> (usize, u64) {
        let excluded = old.min(self.width);
        #[cfg(all(target_arch = "x86_64", target_feature = "avx2"))]
        {
            let mask = &masks[excluded];
            if !self.packed {
                return byte_min(row, mask, self.stride == 2);
            }
            #[cfg(target_feature = "bmi2")]
            if let Some(result) = packed_min(&row[0], &mask[0], self.width, excluded) {
                return result;
            }
        }
        let _ = masks;
        let (per, step) = if self.packed { (10, 6) } else { (8, 8) };
        let (mut min, mut ties) = (255, 0);
        for v in 0..self.width {
            if v == excluded {
                continue;
            }
            let x = ((row[v / per / 4].0[v / per % 4] >> ((v % per) * step)) & ((1 << step) - 1))
                as usize;
            if x < min {
                min = x;
                ties = 0;
            }
            if x == min {
                ties |= 1 << v;
            }
        }
        (min, ties)
    }
}

#[cfg(all(target_arch = "x86_64", target_feature = "avx2"))]
use std::arch::x86_64::*;

#[cfg(all(target_arch = "x86_64", target_feature = "avx2"))]
#[inline]
fn byte_min(row: &[Block; 2], mask: &[Block; 2], wide: bool) -> (usize, u64) {
    // SAFETY: Each initialized block is exactly one aligned AVX2 register.
    unsafe {
        let load = |i: usize| {
            _mm256_or_si256(
                _mm256_load_si256(row[i].0.as_ptr().cast()),
                _mm256_load_si256(mask[i].0.as_ptr().cast()),
            )
        };
        let a = load(0);
        let b = if wide { load(1) } else { a };
        let pair = _mm256_min_epu8(a, b);
        let mut m = _mm_min_epu8(
            _mm256_castsi256_si128(pair),
            _mm256_extracti128_si256::<1>(pair),
        );
        m = _mm_min_epu8(m, _mm_srli_si128::<8>(m));
        m = _mm_min_epu8(m, _mm_srli_si128::<4>(m));
        m = _mm_min_epu8(m, _mm_srli_si128::<2>(m));
        m = _mm_min_epu8(m, _mm_srli_si128::<1>(m));
        let min = _mm_cvtsi128_si32(m) as u8;
        let eq = |v| {
            _mm256_movemask_epi8(_mm256_cmpeq_epi8(v, _mm256_set1_epi8(min as i8))) as u32 as u64
        };
        (min as usize, eq(a) | if wide { eq(b) << 32 } else { 0 })
    }
}

#[cfg(all(
    target_arch = "x86_64",
    target_feature = "avx2",
    target_feature = "bmi2"
))]
#[inline]
fn packed_min(row: &Block, mask: &Block, width: usize, excluded: usize) -> Option<(usize, u64)> {
    const HIGH: u64 = 0x0820820820820820;
    // SAFETY: AVX2 and BMI2 are enabled, and both inputs are aligned Blocks.
    unsafe {
        let load = |r: &Block| _mm256_load_si256(r.0.as_ptr().cast());
        let value = load(row);
        let high = _mm256_set1_epi64x(HIGH as i64);
        if _mm256_testz_si256(value, high) == 0 {
            return None;
        }
        // Unused positions in the final lane must not win the minimum.
        let valid = ((1u64 << width) - 1) & !(1 << excluded);
        let mut threshold = high;
        let costs = _mm256_or_si256(value, load(mask));
        for min in 0..32 {
            let diff = _mm256_sub_epi64(threshold, costs);
            let lanes: [u64; 4] = std::mem::transmute(diff);
            let mut ties = 0;
            for (i, x) in lanes.into_iter().enumerate() {
                ties |= _pext_u64(x, HIGH) << (i * 10);
            }
            if ties & valid != 0 {
                return Some((min, ties & valid));
            }
            threshold = _mm256_add_epi64(threshold, _mm256_set1_epi64x((HIGH >> 5) as i64));
        }
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn packed_counts_and_ties_match_scalar_costs() {
        let mut rng = crate::Rng::new(24);
        for width in [4, 23, 32, 33, 40, 41, 64] {
            let all = u64::MAX >> (64 - width);
            for degree in [1, 31, 32, 62, 63, 127] {
                let layout = Layout::new(width, degree);
                let masks = layout.exclusions();
                let mut costs = [[Block::default(); 2]; 1];
                let forbidden = [all, rng.next() & all, rng.next() & all, 0];
                let rows = layout.encode(&forbidden);
                let mut scalar = vec![0usize; width];
                for (old, new) in [(usize::MAX, 0), (0, 1), (1, 2), (2, 3)] {
                    for _ in 0..degree {
                        layout.update(&mut costs, &[0], &rows, old, new);
                        for (i, c) in scalar.iter_mut().enumerate() {
                            *c += (forbidden[new] >> i & 1) as usize;
                            if old != usize::MAX {
                                *c -= (forbidden[old] >> i & 1) as usize;
                            }
                        }
                        for excluded in [0, width - 1, rng.index(width), usize::MAX] {
                            let valid = || (0..width).filter(|&i| i != excluded);
                            let min = valid().map(|i| scalar[i]).min().unwrap();
                            let ties = valid()
                                .filter(|&i| scalar[i] == min)
                                .fold(0, |a, i| a | (1 << i));
                            assert_eq!(
                                layout.minimum(&costs[0], &masks, excluded),
                                (min, ties),
                                "width={width} degree={degree} excluded={excluded}"
                            );
                        }
                    }
                }
            }
        }
    }
}
