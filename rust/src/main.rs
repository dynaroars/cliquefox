mod graph;
mod parallel;
mod rng;
mod swap;
use graph::Graph;
use parallel::{Mode, Options, Worker};
use rng::Rng;
use std::{process::ExitCode, time::Instant};

fn solve(mut opts: Options) -> Result<(), &'static str> {
    let start = Instant::now();
    let end = start.checked_add(opts.budget).ok_or("invalid time limit")?;
    let g = Graph::parse(&std::fs::read(&opts.path).map_err(|_| "cannot read graph")?)?;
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
    let now = Instant::now();
    let overlap = if auto && (128..=2048).contains(&n) && (0.4..=0.8).contains(&density) && cv < 0.2
    {
        g.overlap(now + end.saturating_duration_since(now) / 8)
    } else {
        vec![]
    };
    if auto {
        eprintln!(
            "plan=bit-pls edges={edges} density={density} degree_cv={cv} profile_us={}",
            profile.elapsed().as_secs_f64() * 1e6
        )
    }
    let mut result = parallel::portfolio(&g, &opts, start, end, |w| {
        if n == 0 {
            return;
        }
        w.fresh = opts.mode == Mode::Fresh || (auto && w.index > 0 && w.index + 1 == opts.threads);
        let mut rank: Vec<_> = (0..n).collect();
        rank.sort_unstable_by_key(|&v| (std::cmp::Reverse(g.degree[v]), v));
        w.consider(&rank[..1]);
        swap::search(w, &rank, &overlap, end);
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
