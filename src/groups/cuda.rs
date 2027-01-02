//! Optional CUDA search. Only assignments cross the device boundary.
//! Rebuild their conflict graphs and verify cliques on the host.
use super::{Assignment, Groups};
use crate::{Graph, Options, Proof, Worker, parallel::portfolio_mapped};
use cudarc::{
    driver::{self, CudaContext, LaunchConfig, PushKernelArg},
    nvrtc::Ptx,
};
use std::{
    error::Error,
    sync::Mutex,
    time::{Duration, Instant},
};

const WARPS: usize = 2048;
const PER_BLOCK: u32 = 4;
const STEPS: i32 = 8192;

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

    pub fn cuda_search(
        &self,
        graph: &Graph,
        opts: &Options,
        start: Instant,
        end: Instant,
    ) -> Result<(Vec<usize>, Proof), Box<dyn Error>> {
        eprintln!(
            "plan=cuda groups={} width={} cpu_workers={}",
            self.groups.len(),
            self.d,
            opts.threads - 1
        );
        let error = Mutex::new(None);
        let result = portfolio_mapped(graph, opts, start, end, None, &[], |w| {
            if w.index == 0 {
                if let Err(e) = self.cuda_worker(w, start) {
                    *error.lock().unwrap() = Some(e.to_string());
                    w.stop_all();
                }
            } else {
                self.search(w);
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

    fn cuda_worker(&self, w: &mut Worker, start: Instant) -> Result<(), Box<dyn Error>> {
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
        let search = module.load_function("search")?;
        let n = self.groups.len();
        let table = stream.clone_htod(&self.cuda_table())?;
        let mut results = stream.alloc_zeros::<u32>(WARPS * (n + 1))?;
        let config = LaunchConfig {
            grid_dim: (WARPS as u32 / PER_BLOCK, 1, 1),
            block_dim: (32 * PER_BLOCK, 1, 1),
            shared_mem_bytes: PER_BLOCK * 128 * 8,
        };
        eprintln!(
            "device={} setup_s={:.6}",
            ctx.name()?,
            start.elapsed().as_secs_f64()
        );
        let end = w.deadline;
        let mut batches = 0;
        let mut rows = vec![0u32; WARPS * (n + 1)];
        // A launch cannot be preempted. Reserve time for one more batch
        // using the previous batch's measured duration.
        let mut reserve = Duration::ZERO;
        while !w.solved() && end.saturating_duration_since(Instant::now()) > reserve {
            let launched = Instant::now();
            let seed = w.rng.next() as u32;
            let (count, width) = (n as i32, self.d as i32);
            let mut args = stream.launch_builder(&search);
            args.arg(&table)
                .arg(&mut results)
                .arg(&count)
                .arg(&width)
                .arg(&seed)
                .arg(&STEPS);
            // SAFETY: detect() bounds count by 128 and width by 64. Each warp
            // owns one 128-mask row and writes one disjoint count+1 output row.
            unsafe { args.launch(config) }?;
            stream.memcpy_dtoh(&results, &mut rows)?;
            stream.synchronize()?;
            reserve = launched.elapsed();
            batches += 1;
            if w.stopped() {
                break;
            }
            let mut candidates: Vec<_> = rows.chunks_exact(n + 1).collect();
            candidates.select_nth_unstable_by_key(8, |row| row[0]);
            for row in &candidates[..8] {
                let mut a = self.unpack(row)?;
                if (1..=2).contains(&a.conflicts.len()) {
                    a.rescue();
                }
                if a.extract_into(&mut w.best) {
                    let best = &w.best;
                    if !best
                        .iter()
                        .enumerate()
                        .all(|(i, &v)| best[..i].iter().all(|&u| w.graph.adjacent(u, v)))
                    {
                        return Err("invalid CUDA clique".into());
                    }
                    if best.len() == n {
                        w.prove(Proof::Partition);
                        break;
                    }
                    w.publish();
                }
            }
        }
        eprintln!(
            "cuda_batches={batches} trajectories_per_batch={WARPS} steps={STEPS} elapsed_s={:.6}",
            start.elapsed().as_secs_f64()
        );
        Ok(())
    }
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
            let (best, proof) = sys
                .cuda_search(&graph, &opts, start, start + opts.budget)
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
        let (best, proof) = sys
            .cuda_search(&graph, &hybrid, start, start + hybrid.budget)
            .unwrap();
        assert_eq!(best.len(), 16);
        assert_eq!(proof, Proof::Partition);
    }
}
