use crate::{Graph, Rng, groups::Perturb};
use std::{
    sync::{
        Mutex,
        atomic::{AtomicBool, AtomicUsize, Ordering::*},
    },
    time::{Duration, Instant},
};

pub const USAGE: &str = "CliqueFox (maximum clique heuristic)\nusage: cliquefox GRAPH.dimacs [--time] SECONDS [[--seed] SEED] [--threads N] [--mode independent|cooperative|adaptive|fresh|auto] [--perturb standard|random|offline] [--trace] [--diagnostics]\ndefaults: --threads 1 --mode auto";
#[derive(Clone, Copy, PartialEq)]
pub enum Mode {
    Auto,
    Independent,
    Cooperative,
    Adaptive,
    Fresh,
}
pub struct Options {
    pub path: String,
    pub budget: Duration,
    pub threads: usize,
    pub mode: Mode,
    pub perturb: Perturb,
    seed: u64,
    trace: bool,
    diagnostics: bool,
}
impl Options {
    pub fn parse(mut args: impl Iterator<Item = String>) -> Result<Self, &'static str> {
        let path = args.next().ok_or("missing graph path")?;
        let (mut time, mut seed, mut threads, mut mode) = (None, None, None, None);
        let mut perturb = None;
        let (mut trace, mut diagnostics) = (false, false);
        while let Some(arg) = args.next() {
            if arg == "--diagnostics" && !diagnostics {
                diagnostics = true;
                continue;
            }
            if arg == "--trace" && !trace {
                trace = true;
                continue;
            }
            let flag = arg.starts_with("--");
            let val = if flag {
                args.next().ok_or("missing flag value")?
            } else {
                arg.clone()
            };
            let integer = || {
                val.parse::<u64>()
                    .ok()
                    .filter(|_| !val.starts_with('+'))
                    .ok_or("expected an unsigned integer")
            };
            if (!flag || arg == "--time") && time.is_none() {
                let seconds = val.parse::<f64>().map_err(|_| "invalid time limit")?;
                time =
                    Some(Duration::try_from_secs_f64(seconds).map_err(|_| "invalid time limit")?);
            } else if (!flag || arg == "--seed") && seed.is_none() {
                seed = Some(integer()?)
            } else if arg == "--threads" && threads.is_none() {
                let n = integer()?;
                let limit = std::thread::available_parallelism().map_or(1, usize::from);
                if n == 0 || n > limit as u64 {
                    return Err("invalid thread count");
                }
                threads = Some(n as usize);
            } else if arg == "--perturb" && perturb.is_none() {
                perturb = Some(match val.as_str() {
                    "standard" => Perturb::Standard,
                    "random" => Perturb::Random,
                    "offline" => Perturb::Offline,
                    _ => return Err("invalid perturbation policy"),
                });
            } else if arg == "--mode" && mode.is_none() {
                mode = Some(match val.as_str() {
                    "independent" => Mode::Independent,
                    "cooperative" => Mode::Cooperative,
                    "adaptive" => Mode::Adaptive,
                    "fresh" => Mode::Fresh,
                    "auto" => Mode::Auto,
                    _ => return Err("invalid mode"),
                });
            } else {
                return Err("unexpected or repeated argument");
            }
        }
        let mode = mode.unwrap_or(Mode::Auto);
        if perturb.is_some() && mode != Mode::Auto {
            return Err("--perturb requires --mode auto");
        }
        Ok(Self {
            path,
            budget: time.ok_or("missing time limit")?,
            threads: threads.unwrap_or(1),
            mode,
            perturb: perturb.unwrap_or(Perturb::Standard),
            seed: seed.unwrap_or(1),
            trace,
            diagnostics,
        })
    }
}
pub fn ids(v: &[usize]) -> Vec<usize> {
    v.iter().map(|x| x + 1).collect()
}

// Only improving publishers take the lock. Readers copy the whole witness under it.
struct Shared {
    best: Mutex<Vec<usize>>,
    size: AtomicUsize,
    solved: AtomicBool,
    imports: AtomicUsize,
    start: Instant,
    trace: bool,
}
#[derive(Default)]
struct Log {
    events: Vec<String>,
    samples: Vec<String>,
    last: usize,
    high: usize,
}
pub struct Worker<'a> {
    pub graph: &'a Graph,
    pub rng: Rng,
    pub deadline: Instant,
    pub index: usize,
    pub best: Vec<usize>,
    pub fresh: bool,
    shared: &'a Shared,
    patience: usize,
    remaining: usize,
    log: Option<Log>,
}
impl Worker<'_> {
    pub fn solved(&self) -> bool {
        self.shared.solved.load(Acquire)
    }
    pub fn stop_all(&self) {
        self.shared.solved.store(true, Release)
    }
    pub fn reached(&self, bound: usize) -> bool {
        self.shared.size.load(Relaxed) == bound
    }
    pub fn stopped(&self) -> bool {
        self.solved() || Instant::now() >= self.deadline
    }
    fn event(&mut self, kind: &str) {
        if let Some(l) = &mut self.log {
            if self.best.len() <= l.high {
                return;
            }
            l.high = self.best.len();
            let elapsed = self.shared.start.elapsed().as_secs_f64();
            l.events.push(format!(
                r#"{{"elapsed_s":{elapsed},"kind":"{kind}","value":{}}}"#,
                self.best.len()
            ));
        }
    }
    pub fn publish(&mut self) {
        self.event("local");
        self.remaining = self.patience;
        let s = self.shared;
        let size = self.best.len();
        if size <= s.size.load(Relaxed) {
            return;
        }
        let mut best = s.best.lock().unwrap();
        if size <= best.len() {
            return;
        }
        best.clone_from(&self.best);
        s.size.store(size, Release);
        if s.trace {
            let elapsed = s.start.elapsed().as_secs_f64();
            // Format before writing to unbuffered stderr. A trace is one record.
            let line = format!(
                r#"{{"elapsed_s":{elapsed},"value":{size},"witness":{:?}}}"#,
                ids(&self.best)
            );
            eprintln!("{line}");
        }
    }
    pub fn consider(&mut self, clique: &[usize]) {
        if clique.len() > self.best.len() {
            self.best.clear();
            self.best.extend_from_slice(clique);
            self.publish()
        }
    }
    pub fn adopt(&mut self) -> bool {
        if self.patience == usize::MAX {
            return false;
        }
        if self.remaining > 0 {
            self.remaining -= 1;
            return false;
        }
        if self.shared.size.load(Relaxed) <= self.best.len() {
            return false;
        }
        self.best.clone_from(&self.shared.best.lock().unwrap());
        self.shared.imports.fetch_add(1, Relaxed);
        self.remaining = self.patience;
        self.event("import");
        true
    }
    pub fn sample(&mut self, now: Instant, phase: &str, current: impl FnOnce() -> Vec<usize>) {
        let Some(log) = &mut self.log else { return };
        if now >= self.deadline {
            return;
        }
        let elapsed = (now - self.shared.start).as_secs_f64();
        let decile = (elapsed * 10. / (self.deadline - self.shared.start).as_secs_f64()) as usize;
        if decile <= log.last || decile > 9 {
            return;
        }
        log.last = decile;
        log.samples.push(format!(
            r#"{{"decile":{decile},"elapsed_s":{elapsed},"phase":"{phase}","current":{:?}}}"#,
            current()
        ));
    }
}

pub fn portfolio(
    graph: &Graph,
    opts: &Options,
    start: Instant,
    deadline: Instant,
    search: impl Fn(&mut Worker) + Sync,
) -> Vec<usize> {
    let shared = Shared {
        best: Mutex::default(),
        size: AtomicUsize::new(0),
        solved: AtomicBool::new(false),
        imports: AtomicUsize::new(0),
        start,
        trace: opts.trace,
    };
    let run = |index: usize| {
        let patience = match opts.mode {
            Mode::Adaptive if index > 0 => index * 2,
            Mode::Cooperative if opts.threads > 1 => 0,
            _ => usize::MAX,
        };
        let mut w = Worker {
            graph,
            index,
            rng: Rng::new(opts.seed.wrapping_add(index as u64)),
            deadline,
            shared: &shared,
            patience,
            remaining: 0,
            log: opts.diagnostics.then(Log::default),
            best: vec![],
            fresh: false,
        };
        search(&mut w);
        w.log.map(|log| {
            format!(
                r#"{{"worker":{index},"fresh":{},"events":[{}],"samples":[{}],"vertices":{:?}}}"#,
                w.fresh,
                log.events.join(","),
                log.samples.join(","),
                ids(&w.best)
            )
        })
    };
    std::thread::scope(|s| {
        let handles: Vec<_> = (1..opts.threads).map(|i| s.spawn(move || run(i))).collect();
        let mut logs = vec![run(0)];
        logs.extend(handles.into_iter().map(|h| h.join().unwrap()));
        for line in logs.into_iter().flatten() {
            eprintln!("{line}")
        }
    });
    if opts.threads > 1 {
        eprintln!(
            "workers={} imports={}",
            opts.threads,
            shared.imports.load(Relaxed)
        )
    }
    shared.best.into_inner().unwrap()
}

#[test]
fn perturbation_flags() {
    let parse = |s: &str| Options::parse(s.split_whitespace().map(String::from));
    assert!(parse("g 1").unwrap().perturb == Perturb::Standard);
    assert!(parse("g 1 --perturb standard").unwrap().perturb == Perturb::Standard);
    assert!(parse("g 1 --perturb random").unwrap().perturb == Perturb::Random);
    assert!(parse("g 1 --perturb offline").unwrap().perturb == Perturb::Offline);
    assert!(parse("g 1 --perturb invalid").is_err());
    assert!(parse("g 1 --perturb random --perturb offline").is_err());
    assert!(parse("g 1 --perturb random --mode fresh").is_err());
}
