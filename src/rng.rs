//! The reference uses xoshiro256** with SplitMix64 initialization.
//! Even a singleton choice advances the RNG, which matters for replay.
#[derive(Clone)]
pub struct Rng([u64; 4]);
impl Rng {
    pub fn new(mut seed: u64) -> Self {
        Self(std::array::from_fn(|_| {
            seed = seed.wrapping_add(0x9e3779b97f4a7c15);
            let z = (seed ^ (seed >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
            let z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
            z ^ (z >> 31)
        }))
    }
    #[inline]
    pub fn next(&mut self) -> u64 {
        let s = &mut self.0;
        let result = s[1].wrapping_mul(5).rotate_left(7).wrapping_mul(9);
        let t = s[1] << 17;
        s[2] ^= s[0];
        s[3] ^= s[1];
        s[1] ^= s[2];
        s[0] ^= s[3];
        s[2] ^= t;
        s[3] = s[3].rotate_left(45);
        result
    }
    #[inline]
    pub fn index(&mut self, count: usize) -> usize {
        ((self.next() as u32 as u64 * count as u64) >> 32) as usize
    }
    pub fn pick(&mut self, values: &[usize]) -> Option<usize> {
        (!values.is_empty()).then(|| values[self.index(values.len())])
    }
}

#[inline]
pub fn nth_bit(bits: u64, n: usize) -> usize {
    debug_assert!(n < bits.count_ones() as usize);
    #[cfg(all(target_arch = "x86_64", target_feature = "bmi2"))]
    {
        // SAFETY: The binary is compiled with BMI2 enabled.
        unsafe { std::arch::x86_64::_pdep_u64(1 << n, bits).trailing_zeros() as usize }
    }
    #[cfg(not(all(target_arch = "x86_64", target_feature = "bmi2")))]
    {
        let mut b = bits;
        for _ in 0..n {
            b &= b - 1;
        }
        b.trailing_zeros() as usize
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn stream() {
        let mut r = Rng::new(1);
        assert_eq!(
            [r.next(), r.next(), r.next()],
            [
                12966619160104079557,
                9600361134598540522,
                10590380919521690900
            ]
        );
    }
    #[test]
    fn bit_order() {
        for i in 0..64 {
            assert_eq!(nth_bit(!0, i), i);
        }
        assert_eq!(nth_bit(0b10100001, 1), 5);
    }
}
