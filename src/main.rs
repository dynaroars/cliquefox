mod graph;
mod groups;
mod parallel;
mod repair;
mod rng;
mod swap;
mod triples;
use graph::Graph;
use parallel::{Mode, Options, Worker};
use rng::Rng;
use std::{process::ExitCode, time::Instant};

fn solve(mut opts: Options) -> Result<(), &'static str> {
    let start = Instant::now();
    let end = start.checked_add(opts.budget).ok_or("invalid time limit")?;
    let g = Graph::read(std::fs::File::open(&opts.path).map_err(|_| "cannot open graph")?)?;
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
    let auto = opts.mode == Mode::Auto;
    let long = auto && opts.budget.as_secs() >= 30;
    if auto {
        opts.mode = if opts.threads > 1 || long {
            Mode::Adaptive
        } else {
            Mode::Cooperative
        };
    }
    let primary = n <= 4096
        && (density >= 0.85
            || (density >= 0.70 && cv >= 0.15)
            || (density >= 0.80 && (n - 1) as f64 * (1. - density) <= 400.));
    let triples = if auto && n <= 4096 && density > 0.9 {
        triples::Triples::detect(&g)
    } else {
        None
    };
    let groups = if auto && triples.is_none() && density >= 0.5 {
        groups::Groups::detect(&g, end)
    } else {
        None
    };
    let now = Instant::now();
    let overlap = if auto
        && groups.is_none()
        && (128..=2048).contains(&n)
        && (0.4..=0.8).contains(&density)
        && cv < 0.2
    {
        g.overlap(now + end.saturating_duration_since(now) / 8)
    } else {
        vec![]
    };
    let hybrid = !primary
        && n <= 4096
        && (density >= 0.8
            || (auto
                && groups.is_none()
                && overlap.is_empty()
                && density >= 0.4
                && cv < 0.2
                && n * n.saturating_sub(1) / 2 - edges <= 300000));
    let plan = if triples.is_some() {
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
    let mut result = parallel::portfolio(&g, &opts, start, end, |w| {
        if let Some(t) = &triples {
            return t.search(w);
        }
        if let Some(groups) = &groups
            && groups.search(w, opts.perturb, density >= 0.89)
        {
            return;
        }
        w.fresh = opts.mode == Mode::Fresh
            || (auto && groups.is_none() && w.index > 0 && w.index + 1 == opts.threads);
        if n == 0 {
            return;
        }
        let mut rank: Vec<_> = (0..n).collect();
        rank.sort_unstable_by_key(|&v| (std::cmp::Reverse(g.degree[v]), v));
        let profile = w.index % 4;
        let repair_worker =
            opts.threads == 1 || (auto && opts.threads == 2) || w.index == 1 || profile == 2;
        let dense = !w.fresh && (primary || (hybrid && repair_worker));
        if w.best.is_empty() {
            if dense && Instant::now() >= end {
                let mut allowed = g.full();
                for &v in &rank {
                    if allowed[v / 64] >> (v % 64) & 1 != 0 {
                        w.best.push(v);
                        for (a, b) in allowed.iter_mut().zip(g.row(v)) {
                            *a &= b
                        }
                    }
                }
                w.publish();
                return;
            }
            w.consider(&rank[..1]);
        }
        if !dense {
            swap::search(w, &rank, &overlap, end);
            return;
        }
        if density < 0.85 && g.degree[rank[n - 1]] as f64 <= 0.98 * n as f64 {
            let now = Instant::now();
            let cutoff = now
                + (end.saturating_duration_since(now) / 5)
                    .min(std::time::Duration::from_millis(200));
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
            repair::search(w, interval);
        }
    });
    result.sort_unstable();
    println!(
        r#"{{"status":"heuristic","value":{},"vertices":{:?}}}"#,
        result.len(),
        parallel::ids(&result)
    );
    Ok(())
}
fn main() -> ExitCode {
    let mut args = std::env::args().skip(1).peekable();
    if args.len() == 1 && args.peek().map(String::as_str) == Some("--help") {
        println!("{}", parallel::USAGE);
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
