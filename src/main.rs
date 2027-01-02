mod exact;
mod graph;
mod groups;
mod parallel;
mod repair;
mod rng;
mod sparse;
mod swap;
mod triples;
use graph::{Graph, InputGraph};
use parallel::{Mode, Options, Proof, Worker};
use rng::Rng;
use std::{process::ExitCode, time::Instant};

fn solve_dense(
    g: &Graph,
    opts: &Options,
    start: Instant,
    end: Instant,
    id_map: Option<&[usize]>,
    seed: &[usize],
) -> Result<(Vec<usize>, Proof), &'static str> {
    let profile = Instant::now();
    let n = g.n;
    let edges = g.degree.iter().sum::<usize>() / 2;
    let mean = 2. * edges as f64 / n.max(1) as f64;
    let density = mean / (n.max(2) - 1) as f64;
    let squares = g.degree.iter().map(|&d| (d as f64).powi(2)).sum::<f64>();
    let cv = if edges == 0 {
        0.
    } else {
        (squares / n as f64 - mean * mean).max(0.).sqrt() / mean
    };
    #[cfg(feature = "cuda")]
    let cuda = opts.cuda;
    #[cfg(not(feature = "cuda"))]
    let cuda = false;
    let auto = opts.mode == Mode::Auto || cuda;
    let long = auto && opts.budget.as_secs() >= 30;
    let mut local_opts_mode = opts.mode;
    if auto {
        local_opts_mode = if opts.threads > 1 || long {
            Mode::Adaptive
        } else {
            Mode::Cooperative
        };
    }
    let eff_opts = opts.with_mode(local_opts_mode);
    let complete = n > 0 && edges == n.saturating_mul(n - 1) / 2;
    let matching = n > graph::REPAIR_LIMIT && !complete && g.degree.iter().all(|&d| d >= n - 2);
    let primary = !complete
        && edges > 0
        && n <= graph::REPAIR_LIMIT
        && (density >= 0.85
            || (density >= 0.70 && cv >= 0.15)
            || (density >= 0.80 && (n - 1) as f64 * (1. - density) <= 400.));
    let triples = if auto && !complete && edges > 0 && n <= graph::REPAIR_LIMIT && density > 0.9 {
        triples::Triples::detect(g)
    } else {
        None
    };
    let groups = if auto && !complete && edges > 0 && triples.is_none() && (cuda || density >= 0.5)
    {
        groups::Groups::detect(g, end)
    } else {
        None
    };
    let now = Instant::now();
    let overlap = if (!cuda || opts.threads > 1)
        && auto
        && !complete
        && edges > 0
        && groups.is_none()
        && (128..=2048).contains(&n)
        && (0.4..=0.8).contains(&density)
        && cv < 0.2
    {
        g.overlap(now + end.saturating_duration_since(now) / 8)
    } else {
        vec![]
    };
    let hybrid = !complete
        && edges > 0
        && !primary
        && n <= graph::REPAIR_LIMIT
        && (density >= 0.8
            || (auto
                && groups.is_none()
                && overlap.is_empty()
                && density >= 0.4
                && cv < 0.2
                && n * n.saturating_sub(1) / 2 - edges <= 300000));
    let plan = if cuda && n > 0 && !complete && edges > 0 {
        if groups.is_some() {
            "cuda"
        } else {
            "cuda-dense"
        }
    } else if n == 0 {
        "empty"
    } else if edges == 0 {
        "edgeless"
    } else if complete {
        "complete"
    } else if matching {
        "matching"
    } else if triples.is_some() {
        "triples"
    } else if groups.is_some() {
        "grouped"
    } else if primary {
        "dense-repair"
    } else if hybrid {
        "hybrid-repair"
    } else {
        "bit-pls"
    };
    if auto {
        eprintln!(
            "plan={plan} edges={edges} density={density} degree_cv={cv} profile_us={}",
            profile.elapsed().as_secs_f64() * 1e6
        )
    }
    let shared_comp = repair::SharedComplement::new();
    let heuristic = |w: &mut Worker| {
        let end = w.deadline;
        w.fresh = opts.fresh(w.index) && groups.is_none() && triples.is_none();
        if n == 0 {
            w.prove(Proof::Empty);
            return;
        }
        if edges == 0 {
            w.consider(&[0]);
            w.prove(Proof::Edgeless);
            return;
        }
        if complete {
            w.best = (0..n).collect();
            w.prove(Proof::Complete);
            return;
        }
        if let Some(t) = &triples {
            return t.search(w);
        }
        if let Some(groups) = &groups
            && groups.search(w)
        {
            return;
        }
        let mut rank: Vec<_> = (0..n).collect();
        rank.sort_unstable_by_key(|&v| (std::cmp::Reverse(g.degree[v]), v));
        let profile = w.index % 4;
        let repair_worker =
            opts.threads == 1 || (auto && opts.threads == 2) || w.index == 1 || profile == 2;
        let dense = !w.fresh && (primary || (hybrid && repair_worker));
        if w.best.is_empty() {
            if n > graph::REPAIR_LIMIT || Instant::now() >= end {
                let mut allowed = g.full();
                for &v in &rank {
                    if allowed[v / 64] >> (v % 64) & 1 != 0 {
                        w.best.push(v);
                        for (a, b) in allowed.iter_mut().zip(g.row(v)) {
                            *a &= b
                        }
                    }
                }
                if matching {
                    // Every maximal clique picks one endpoint per missing pair.
                    w.prove(Proof::Bipartite);
                    return;
                }
                w.publish();
                if w.stopped() {
                    return;
                }
            } else {
                w.consider(&rank[..1]);
            }
        }
        if !dense {
            swap::search(w, &rank, &overlap, end);
            return;
        }
        if density < 0.85 && g.degree[rank[n - 1]] as f64 <= 0.98 * n as f64 {
            let now = Instant::now();
            let cutoff = now
                + (end.saturating_duration_since(now) / 5)
                    .min(std::time::Duration::from_millis(50));
            if Instant::now() < cutoff && swap::search(w, &rank, &overlap, cutoff) {
                return;
            }
        }
        if !w.stopped() {
            w.adopt();
            let interval = match (long, profile) {
                (true, 1) => 65536,
                (true, 2 | 3) => 262144,
                (_, 2) => 131072,
                _ => 0,
            };
            repair::search(w, &shared_comp, interval);
        }
    };
    #[cfg(feature = "cuda")]
    if cuda && n > 0 && edges > 0 && !complete {
        return groups::cuda::search(groups.as_ref(), g, opts, start, end, heuristic).map_err(
            |e| {
                eprintln!("{e}");
                "CUDA search failed"
            },
        );
    }
    let (mut result, proof) =
        parallel::portfolio_mapped(g, &eff_opts, start, end, id_map, seed, |w| {
            if exact::after_heuristic(w, opts.exact, heuristic) {
                exact::dense(w);
            }
        });
    if let Some(map) = id_map {
        for v in &mut result {
            *v = map[*v];
        }
    }
    Ok((result, proof))
}

fn solve_sparse(
    g: &sparse::SparseGraph,
    opts: &Options,
    start: Instant,
    end: Instant,
) -> Result<(Vec<usize>, Proof), &'static str> {
    let profile = Instant::now();
    let seed_best = sparse::initial_bound(g, end);
    let k = seed_best.len();
    if opts.mode == Mode::Auto {
        let density = 2. * g.edges as f64 / (g.n as f64 * (g.n.max(2) - 1) as f64);
        eprintln!(
            "plan=sparse-peel n={} edges={} density={density} init_bound={k} profile_us={}",
            g.n,
            g.edges,
            profile.elapsed().as_secs_f64() * 1e6
        );
    }
    if opts.trace && !seed_best.is_empty() {
        let elapsed = start.elapsed().as_secs_f64();
        let line = format!(
            r#"{{"elapsed_s":{elapsed},"value":{k},"witness":{:?},"publisher":null,"source":"preprocess"}}"#,
            parallel::ids(&seed_best)
        );
        eprintln!("{line}");
    }
    let surviving = g.peel_core(k);
    if surviving.is_empty() || Instant::now() >= end {
        let dummy = Graph::empty();
        let proof = if !surviving.is_empty() {
            Proof::None
        } else if g.edges == 0 {
            Proof::Edgeless
        } else {
            Proof::CorePeeling
        };
        let (_, _) = parallel::portfolio_mapped(&dummy, opts, start, end, None, &seed_best, |w| {
            w.fresh = opts.fresh(w.index);
            w.consider(&seed_best);
        });
        return Ok((seed_best, proof));
    }
    if surviving.len() <= graph::REPAIR_LIMIT {
        if opts.mode == Mode::Auto {
            eprintln!("core={} handoff=dense", surviving.len());
        }
        let dense = g.induced_dense(&surviving)?;
        let (sub_best, sub_proof) =
            solve_dense(&dense, opts, start, end, Some(&surviving), &seed_best)?;
        let proof = match sub_proof {
            Proof::None | Proof::BranchBound => sub_proof,
            _ => Proof::CorePeeling,
        };
        return Ok((
            if sub_best.len() > k {
                sub_best
            } else {
                seed_best
            },
            proof,
        ));
    }
    if opts.mode == Mode::Auto {
        eprintln!("core={} handoff=sparse-ls", surviving.len());
    }
    let compacted = if surviving.len() < g.n {
        Some(g.induced_sparse(&surviving)?)
    } else {
        None
    };
    let (core, orig) = match &compacted {
        Some(c) => (c, Some(surviving.as_slice())),
        None => (g, None),
    };
    let eff_opts = if opts.mode == Mode::Auto {
        opts.with_mode(if opts.threads > 1 {
            Mode::Adaptive
        } else {
            Mode::Cooperative
        })
    } else {
        opts.clone()
    };
    let dummy = Graph::empty();
    Ok(parallel::portfolio_mapped(
        &dummy,
        &eff_opts,
        start,
        end,
        None,
        &seed_best,
        |w| {
            w.fresh = opts.fresh(w.index);
            if exact::after_heuristic(w, opts.exact, |w| {
                sparse::local_search(core, w, orig, &seed_best)
            }) {
                exact::sparse(w, core, orig);
            }
        },
    ))
}

fn solve(opts: Options) -> Result<(), &'static str> {
    let start = Instant::now();
    let end = start.checked_add(opts.budget).ok_or("invalid time limit")?;
    let (input, count_matches) =
        InputGraph::read(std::fs::File::open(&opts.path).map_err(|_| "cannot open graph")?)?;
    let (mut result, proof) = match input {
        #[cfg(feature = "cuda")]
        InputGraph::Dense(ref g) if opts.cuda && g.n > graph::REPAIR_LIMIT => {
            return Err("CUDA supports at most 4096 vertices");
        }
        #[cfg(feature = "cuda")]
        InputGraph::Sparse(_) if opts.cuda => {
            return Err("CUDA requires a bitset graph with at most 4096 vertices");
        }
        InputGraph::Dense(g) => solve_dense(&g, &opts, start, end, None, &[])?,
        InputGraph::Sparse(s) => solve_sparse(&s, &opts, start, end)?,
    };
    result.sort_unstable();
    let status = if count_matches && let Some(label) = proof.label() {
        eprintln!("proven={label}");
        "optimal"
    } else {
        "heuristic"
    };
    println!(
        r#"{{"status":"{status}","value":{},"vertices":{:?}}}"#,
        result.len(),
        parallel::ids(&result)
    );
    Ok(())
}
fn main() -> ExitCode {
    let mut args = std::env::args().skip(1).peekable();
    if args.len() == 1 && args.peek().map(String::as_str) == Some("--help") {
        println!("{}", parallel::USAGE);
        #[cfg(feature = "cuda")]
        println!(
            "--cuda: device 0 and N-1 CPU workers, up to 4096 vertices. --mode cooperative shares grouped assignments"
        );
        return ExitCode::SUCCESS;
    }
    match Options::parse(&mut args).and_then(solve) {
        Ok(()) => ExitCode::SUCCESS,
        Err(msg) => {
            eprintln!("{msg}\n{}", parallel::USAGE);
            ExitCode::from(2)
        }
    }
}
