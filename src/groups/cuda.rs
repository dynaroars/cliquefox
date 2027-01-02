//! CUDA workers return grouped assignments or clique bitsets.
//! Rebuild their conflict graphs and verify cliques on the host.
use super::{Assignment, Groups};
use crate::{Graph, Options, Proof, Worker, parallel::portfolio_mapped};
use cudarc::{
    driver::{self, CudaContext, LaunchConfig, PushKernelArg},
    nvrtc::Ptx,
};
use std::{
    error::Error,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

const WARPS: usize = 2048;
const PER_BLOCK: u32 = 4;
const STEPS: i32 = 8192;
const ELITES: usize = 8; // Parent indices in search.cu use three bits.

fn config(shared_mem_bytes: u32) -> LaunchConfig {
    LaunchConfig {
        grid_dim: (WARPS as u32 / PER_BLOCK, 1, 1),
        block_dim: (32 * PER_BLOCK, 1, 1),
        shared_mem_bytes,
    }
}

impl Groups {
    fn cuda_table(&self) -> Vec<u64> {
        let n = self.groups.len();
        let mut table = vec![0; n * n * self.d];
        for (h, group) in self.groups.iter().enumerate() {
            for v in 0..self.d {
                for (&g, &mask) in group.neighbors.iter().zip(group.row(v)) {
                    table[(g * n + h) * self.d + v] = mask;
                }
            }
        }
        table
    }

    fn unpack(&self, row: &[u32]) -> Result<Assignment<'_>, &'static str> {
        let mut a = Assignment::new(self);
        if row.len() != self.groups.len() + 1 || row[1..].iter().any(|&v| v as usize >= self.d) {
            return Err("invalid CUDA assignment");
        }
        for (g, &v) in row[1..].iter().enumerate() {
            let group = &self.groups[g];
            let cost = group
                .neighbors
                .iter()
                .zip(group.row(v as usize))
                .filter(|&(&h, &mask)| h < g && mask >> a.choice[h] & 1 != 0)
                .count();
            a.assign(g, v as usize, cost);
        }
        if row[0] as usize != a.conflicts.len() {
            return Err("CUDA conflict count mismatch");
        }
        Ok(a)
    }
}

pub fn search(
    groups: Option<&Groups>,
    graph: &Graph,
    opts: &Options,
    start: Instant,
    end: Instant,
    cpu: impl Fn(&mut Worker) + Sync,
) -> Result<(Vec<usize>, Proof), Box<dyn Error>> {
    if graph.n == 0 || graph.n > 4096 {
        return Err("invalid CUDA graph size".into());
    }
    if groups.is_none() && opts.mode == crate::Mode::Cooperative {
        return Err("cooperative CUDA requires a grouped graph".into());
    }
    let error = Mutex::new(None);
    let worker_opts = opts.with_mode(crate::Mode::Adaptive);
    let result = portfolio_mapped(graph, &worker_opts, start, end, None, &[], |w| {
        if w.index == 0 {
            if let Err(e) = cuda_worker(groups, w, start, opts.mode == crate::Mode::Cooperative) {
                *error.lock().unwrap() = Some(e.to_string());
                w.stop_all();
            }
        } else {
            cpu(w);
        }
    });
    if let Some(e) = error.into_inner().unwrap() {
        return Err(e.into());
    }
    if result.0.is_empty() {
        return Err("budget expired before the first CUDA batch completed".into());
    }
    Ok(result)
}

fn cuda_worker(
    groups: Option<&Groups>,
    w: &mut Worker,
    start: Instant,
    cooperate: bool,
) -> Result<(), Box<dyn Error>> {
    // SAFETY: The CUDA driver is loaded from the same trusted library path as cudarc.
    if !unsafe { driver::sys::is_culib_present() } {
        return Err("CUDA driver missing from the library path".into());
    }
    let ctx = CudaContext::new(0)?;
    if ctx.compute_capability()?.0 < 8 {
        return Err("CUDA warp reductions require compute capability 8.0 or newer".into());
    }
    let stream = ctx.default_stream();
    if w.stopped() {
        return Ok(());
    }
    let ptx = kernel()?;
    let module = ctx.load_module(ptx)?;
    let Some(groups) = groups else {
        return dense(w, start, &stream, &module);
    };
    groups.grouped(w, start, cooperate, &stream, &module)
}

impl Groups {
    fn grouped(
        &self,
        w: &mut Worker,
        start: Instant,
        cooperate: bool,
        stream: &Arc<driver::CudaStream>,
        module: &Arc<driver::CudaModule>,
    ) -> Result<(), Box<dyn Error>> {
        let search = module.load_function("search")?;
        let n = self.groups.len();
        let table = stream.clone_htod(&self.cuda_table())?;
        let mut results = stream.alloc_zeros::<u32>(WARPS * (n + 1))?;
        let mut parents = stream.alloc_zeros::<u32>(ELITES * n)?;
        let mut pool = Vec::with_capacity(ELITES * n);
        let mut best_cost = u32::MAX;
        let mut stale = 0;
        let mut keep = 0i32;
        let mut rows = vec![0u32; WARPS * (n + 1)];
        batches(w, start, stream, |w| {
            let seed = w.rng.next() as u32;
            let (count, width) = (n as i32, self.d as i32);
            let mut args = stream.launch_builder(&search);
            args.arg(&table)
                .arg(&mut results)
                .arg(&count)
                .arg(&width)
                .arg(&seed)
                .arg(&STEPS)
                .arg(&parents)
                .arg(&keep);
            // SAFETY: detect() bounds count by 128 and width by 64. Each warp
            // owns one 128-mask row and writes one disjoint count+1 output row.
            unsafe { args.launch(config(PER_BLOCK * 128 * 8)) }?;
            stream.memcpy_dtoh(&results, &mut rows)?;
            stream.synchronize()?;
            if w.stopped() {
                return Ok(());
            }
            let mut candidates: Vec<_> = rows.chunks_exact(n + 1).collect();
            candidates.select_nth_unstable_by_key(ELITES, |row| row[0]);
            pool.clear();
            for row in &candidates[..ELITES] {
                if cooperate {
                    pool.extend_from_slice(&row[1..]);
                }
                let mut a = self.unpack(row)?;
                let rescued = (1..=2).contains(&a.conflicts.len()) && a.rescue();
                if a.extract_into(&mut w.best) {
                    w.source = if rescued {
                        "cuda-rescue"
                    } else {
                        "cuda-grouped"
                    };
                    verify(w.graph, &w.best)?;
                    if w.best.len() == n {
                        w.prove(Proof::Partition);
                        break;
                    }
                    w.publish();
                }
            }
            if cooperate && !w.stopped() {
                // Widen the rebuilt neighborhood as batches stall. After
                // eight stagnant batches, discard the parents for one round.
                let cost = candidates[..ELITES].iter().map(|row| row[0]).min().unwrap();
                if cost < best_cost {
                    best_cost = cost;
                    stale = 0;
                } else {
                    stale += 1;
                }
                if stale == 8 {
                    keep = 0;
                    stale = 0;
                } else {
                    keep = (n as i32 * (95 - 5 * stale)) / 100;
                    stream.memcpy_htod(&pool, &mut parents)?;
                }
            }
            Ok(())
        })
    }
}

// A launch cannot be preempted. Reserve the measured cost of the previous
// batch (including transfers and host-side checks) before starting another.
fn batches(
    w: &mut Worker,
    start: Instant,
    stream: &Arc<driver::CudaStream>,
    mut run: impl FnMut(&mut Worker) -> Result<(), Box<dyn Error>>,
) -> Result<(), Box<dyn Error>> {
    eprintln!(
        "device={} setup_s={:.6}",
        stream.context().name()?,
        start.elapsed().as_secs_f64()
    );
    let mut batches = 0;
    let mut reserve = Duration::ZERO;
    while !w.solved() && w.deadline.saturating_duration_since(Instant::now()) > reserve {
        let launched = Instant::now();
        run(w)?;
        reserve = launched.elapsed();
        batches += 1;
    }
    eprintln!(
        "cuda_batches={batches} trajectories_per_batch={WARPS} steps={STEPS} elapsed_s={:.6}",
        start.elapsed().as_secs_f64()
    );
    Ok(())
}

fn verify(graph: &Graph, best: &[usize]) -> Result<(), &'static str> {
    if best.is_empty()
        || !best
            .iter()
            .enumerate()
            .all(|(i, &v)| v < graph.n && best[..i].iter().all(|&u| graph.adjacent(u, v)))
    {
        return Err("invalid CUDA clique");
    }
    Ok(())
}

fn dense(
    w: &mut Worker,
    start: Instant,
    stream: &Arc<driver::CudaStream>,
    module: &Arc<driver::CudaModule>,
) -> Result<(), Box<dyn Error>> {
    let search = module.load_function("dense")?;
    let n = w.graph.n as i32;
    let words = w.graph.words;
    let edges = stream.clone_htod(w.graph.bitsets())?;
    let mut results = stream.alloc_zeros::<u64>(WARPS * words)?;
    let mut rows = vec![0u64; WARPS * words];
    batches(w, start, stream, |w| {
        let seed = w.rng.next() as u32;
        let mut args = stream.launch_builder(&search);
        args.arg(&edges)
            .arg(&mut results)
            .arg(&n)
            .arg(&seed)
            .arg(&STEPS);
        // SAFETY: n <= 4096, so two 64-bit words per lane cover all vertices.
        // Each warp writes exactly its own words, including the padded last word.
        unsafe { args.launch(config(0)) }?;
        stream.memcpy_dtoh(&results, &mut rows)?;
        stream.synchronize()?;
        if w.stopped() {
            return Ok(());
        }
        let best = rows
            .chunks_exact(words)
            .max_by_key(|row| row.iter().map(|x| x.count_ones()).sum::<u32>())
            .unwrap();
        let clique: Vec<_> = crate::graph::vertices(best).collect();
        verify(w.graph, &clique)?;
        w.source = "cuda-dense";
        w.consider(&clique);
        Ok(())
    })
}

#[cfg(embedded_ptx)]
fn kernel() -> Result<Ptx, Box<dyn Error>> {
    Ok(Ptx::from_src(include_str!(concat!(
        env!("OUT_DIR"),
        "/search.ptx"
    ))))
}

#[cfg(not(embedded_ptx))]
fn kernel() -> Result<Ptx, Box<dyn Error>> {
    use cudarc::nvrtc::{self, CompileOptions};
    // SAFETY: NVRTC is loaded from the trusted CUDA library path.
    if !unsafe { nvrtc::sys::is_culib_present() } {
        return Err("NVRTC missing from the library path".into());
    }
    Ok(nvrtc::compile_ptx_with_opts(
        include_str!("search.cu"),
        CompileOptions {
            arch: Some("compute_80"),
            ..Default::default()
        },
    )?)
}

#[cfg(test)]
mod tests {
    use super::*;

    // Complete between groups except for one forbidden pair.
    fn fixture(n: usize, width: usize) -> (Graph, Groups) {
        let mut graph = Graph::with_capacity(n * width).unwrap();
        for v in 0..graph.n {
            for u in 0..(v / width * width) {
                if (u, v) != (1, graph.n - 1) {
                    graph.add_edge(u, v);
                }
            }
        }
        let sys = Groups::detect(&graph, Instant::now() + Duration::from_secs(2)).unwrap();
        assert_eq!((sys.groups.len(), sys.d), (n, width));
        (graph, sys)
    }

    #[test]
    fn masks_and_conflict_counts() {
        let (graph, sys) = fixture(8, 4);
        let table = sys.cuda_table();
        for g in 0..8 {
            for v in 0..32 {
                let mask = table[g * 32 + v];
                for x in 0..4 {
                    assert_eq!(
                        mask >> x & 1 != 0,
                        g != v / 4 && !graph.adjacent(g * 4 + x, v)
                    );
                }
            }
        }
        let mut row = [1, 1, 0, 0, 0, 0, 0, 0, 3];
        let mut a = sys.unpack(&row).unwrap();
        assert_eq!(a.deg, [1, 0, 0, 0, 0, 0, 0, 1]);
        assert!(a.rescue());
        assert!(a.conflicts.is_empty());
        assert_eq!(a.deg, [0; 8]);
        let mut best = vec![];
        assert!(a.extract_into(&mut best));
        assert_eq!(best.len(), 8);
        assert!(!best.contains(&1) || !best.contains(&31));
        row[0] = 0;
        assert!(sys.unpack(&row).is_err());
        row[1] = 4;
        assert!(sys.unpack(&row).is_err());
        assert!(sys.unpack(&row[..7]).is_err());
    }

    #[test]
    fn reject_invalid_device_witnesses() {
        let (graph, _) = fixture(8, 4);
        assert!(verify(&graph, &[0, 4, 31]).is_ok());
        for invalid in [&[][..], &[1, 31], &[0, 0], &[4, 5], &[32], &[32, 2]] {
            assert!(verify(&graph, invalid).is_err());
        }
    }

    #[test]
    #[ignore = "requires a CUDA device"]
    fn dense_word_boundaries() {
        let opts = Options::parse(
            ["test", "1.5", "42", "--cuda"]
                .map(str::to_string)
                .into_iter(),
        )
        .unwrap();
        // The only triangle spans word boundaries and includes the last ID.
        for n in [64, 65, 2049, 4096] {
            let mut graph = Graph::with_capacity(n).unwrap();
            let verts = [0, n / 2, n - 1];
            for (i, &v) in verts.iter().enumerate() {
                for &u in &verts[..i] {
                    graph.add_edge(u, v);
                }
            }
            let start = Instant::now();
            let (best, proof) = search(
                None,
                &graph,
                &opts,
                start,
                start + opts.budget,
                |_| unreachable!(),
            )
            .unwrap();
            assert_eq!(best, verts);
            assert_eq!(proof, Proof::None);
        }
    }

    #[test]
    #[ignore = "requires a CUDA device"]
    fn cuda_group_boundaries() {
        let opts = Options::parse(
            ["test", "5", "42", "--cuda"]
                .map(str::to_string)
                .into_iter(),
        )
        .unwrap();
        for (n, width) in [(8, 4), (8, 64), (128, 4)] {
            let (graph, sys) = fixture(n, width);
            let start = Instant::now();
            let (best, proof) = search(
                Some(&sys),
                &graph,
                &opts,
                start,
                start + opts.budget,
                |_| unreachable!(),
            )
            .unwrap();
            assert_eq!(best.len(), n);
            assert_eq!(proof, Proof::Partition);
        }
        // The CPU can finish and publish a partition proof during device setup.
        let (graph, sys) = fixture(16, 5);
        let hybrid = Options::parse(
            ["test", "5", "42", "--cuda", "--threads", "2"]
                .map(str::to_string)
                .into_iter(),
        )
        .unwrap();
        let start = Instant::now();
        let (best, proof) = search(
            Some(&sys),
            &graph,
            &hybrid,
            start,
            start + hybrid.budget,
            |w| {
                sys.search(w);
            },
        )
        .unwrap();
        assert_eq!(best.len(), 16);
        assert_eq!(proof, Proof::Partition);
    }
}
