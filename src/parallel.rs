use crate::{Graph, Rng};
use std::{
    sync::{
        Mutex,
        atomic::{AtomicBool, AtomicU8, AtomicUsize, Ordering::*},
    },
    time::{Duration, Instant},
};

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Proof {
    None = 0,
    Empty = 1,
    Edgeless = 2,
    Complete = 3,
    DegreeBound = 4,
    Bipartite = 5,
    Partition = 6,
    CorePeeling = 7,
    BranchBound = 8,
}

impl Proof {
    pub fn from_u8(v: u8) -> Self {
        match v {
            1 => Self::Empty,
            2 => Self::Edgeless,
            3 => Self::Complete,
            4 => Self::DegreeBound,
            5 => Self::Bipartite,
            6 => Self::Partition,
            7 => Self::CorePeeling,
            8 => Self::BranchBound,
            _ => Self::None,
        }
    }

    pub fn label(self) -> Option<&'static str> {
        match self {
            Self::None => None,
            Self::Empty => Some("empty"),
            Self::Edgeless => Some("edgeless"),
            Self::Complete => Some("complete"),
            Self::DegreeBound => Some("degree-bound"),
            Self::Bipartite => Some("bipartite"),
            Self::Partition => Some("partition"),
            Self::CorePeeling => Some("core-peeling"),
            Self::BranchBound => Some("branch-bound"),
        }
    }
}

pub const USAGE: &str = "CliqueFox (maximum clique heuristic)\nusage: cliquefox GRAPH.dimacs [--time] SECONDS [[--seed] SEED] [--threads N] [--mode independent|cooperative|adaptive|fresh|auto] [--exact] [--trace] [--diagnostics]\ndefaults: --threads 1 --mode auto";
#[derive(Clone, Copy, PartialEq)]
pub enum Mode {
    Auto,
    Independent,
    Cooperative,
    Adaptive,
    Fresh,
}
#[derive(Clone)]
pub struct Options {
    pub path: String,
    pub budget: Duration,
    pub threads: usize,
    pub mode: Mode,
    seed: u64,
    #[cfg(feature = "cuda")]
    pub cuda: bool,
    pub exact: bool,
    pub trace: bool,
    diagnostics: bool,
}
impl Options {
    pub fn fresh(&self, index: usize) -> bool {
        self.mode == Mode::Fresh
            || (self.mode == Mode::Auto && index > 0 && index + 1 == self.threads)
    }
    pub fn with_mode(&self, mode: Mode) -> Self {
        let mut copy = self.clone();
        copy.mode = mode;
        copy
    }
    pub fn parse(mut args: impl Iterator<Item = String>) -> Result<Self, &'static str> {
        let path = args.next().ok_or("missing graph path")?;
        let (mut time, mut seed, mut threads, mut mode) = (None, None, None, None);
        let mut cuda = false;
        let (mut exact, mut trace, mut diagnostics) = (false, false, false);
        while let Some(arg) = args.next() {
            let switch = match arg.as_str() {
                "--cuda" => Some(&mut cuda),
                "--exact" => Some(&mut exact),
                "--diagnostics" => Some(&mut diagnostics),
                "--trace" => Some(&mut trace),
                _ => None,
            };
            if let Some(switch) = switch {
                if *switch {
                    return Err("unexpected or repeated argument");
                }
                *switch = true;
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
        if cuda && !cfg!(feature = "cuda") {
            return Err("--cuda requires a build with --features cuda");
        }
        if cuda
            && (exact
                || diagnostics
                || !matches!(mode, None | Some(Mode::Auto | Mode::Cooperative)))
        {
            return Err("--cuda requires auto or cooperative mode and no --exact or --diagnostics");
        }
        Ok(Self {
            #[cfg(feature = "cuda")]
            cuda,
            path,
            budget: time.ok_or("missing time limit")?,
            threads: threads.unwrap_or(1),
            mode: mode.unwrap_or(Mode::Auto),
            seed: seed.unwrap_or(1),
            exact,
            trace,
            diagnostics,
        })
    }
}
pub fn ids(v: &[usize]) -> Vec<usize> {
    v.iter().map(|x| x + 1).collect()
}

// Only improving publishers take the lock. Readers copy the whole witness under it.
struct Shared<'a> {
    best: Mutex<Vec<usize>>,
    size: AtomicUsize,
    solved: AtomicBool,
    proven: AtomicU8,
    imports: AtomicUsize,
    start: Instant,
    deadline: Instant,
    trace: bool,
    trace_floor: usize,
    id_map: Option<&'a [usize]>,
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
    /// Search that produced a newly published witness, including host repair.
    pub source: &'static str,
    pub best: Vec<usize>,
    pub fresh: bool,
    shared: &'a Shared<'a>,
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
    pub fn prove(&mut self, proof: Proof) {
        self.publish();
        let s = self.shared;
        {
            let best = s.best.lock().unwrap();
            // Exhaustion certifies the shared lower bound, including when
            // another worker supplied its witness.
            if proof == Proof::BranchBound
                || (self.best.len() == best.len() && proof != Proof::None)
            {
                let _ = s
                    .proven
                    .compare_exchange(Proof::None as u8, proof as u8, Release, Relaxed);
            }
        }
        self.stop_all();
    }
    pub fn map_ids(&self, v: &[usize]) -> Vec<usize> {
        match self.shared.id_map {
            Some(m) => v.iter().map(|&x| m[x] + 1).collect(),
            None => ids(v),
        }
    }
    // A greedy witness can contain vertices outside the reduced graph.
    pub fn lower_bound(&self) -> usize {
        self.shared.size.load(Relaxed).max(self.shared.trace_floor)
    }
    pub fn reached(&self, bound: usize) -> bool {
        self.shared.size.load(Relaxed) == bound
    }
    pub fn stopped(&self) -> bool {
        self.solved() || Instant::now() >= self.deadline
    }
    fn event(&mut self, kind: &str, size: usize) {
        if let Some(l) = &mut self.log {
            if size <= l.high {
                return;
            }
            l.high = size;
            let elapsed = self.shared.start.elapsed().as_secs_f64();
            l.events.push(format!(
                r#"{{"elapsed_s":{elapsed},"kind":"{kind}","value":{}}}"#,
                size
            ));
        }
    }
    pub fn publish(&mut self) {
        self.event("local", self.best.len());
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
        if s.trace && size > s.trace_floor {
            let elapsed = s.start.elapsed().as_secs_f64();
            // Format before writing to unbuffered stderr. A trace is one record.
            let line = format!(
                r#"{{"elapsed_s":{elapsed},"value":{size},"witness":{:?},"publisher":{},"source":"{}"}}"#,
                self.map_ids(&self.best),
                self.index,
                self.source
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
        if self.fresh || self.patience == usize::MAX {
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
        self.event("import", self.best.len());
        true
    }
    pub fn sample(&mut self, now: Instant, phase: &str, current: impl FnOnce() -> Vec<usize>) {
        let Some(log) = &mut self.log else { return };
        if now >= self.deadline {
            return;
        }
        let elapsed = (now - self.shared.start).as_secs_f64();
        let decile =
            (elapsed * 10. / (self.shared.deadline - self.shared.start).as_secs_f64()) as usize;
        if decile <= log.last || decile > 9 {
            return;
        }
        log.last = decile;
        let raw = current();
        let verts = match self.shared.id_map {
            Some(m) => raw.into_iter().map(|v| m[v - 1] + 1).collect(),
            None => raw,
        };
        log.samples.push(format!(
            r#"{{"decile":{decile},"elapsed_s":{elapsed},"phase":"{phase}","current":{verts:?}}}"#
        ));
    }
}

pub fn portfolio_mapped(
    graph: &Graph,
    opts: &Options,
    start: Instant,
    deadline: Instant,
    id_map: Option<&[usize]>,
    seed: &[usize],
    search: impl Fn(&mut Worker) + Sync,
) -> (Vec<usize>, Proof) {
    let shared = Shared {
        best: Mutex::default(),
        size: AtomicUsize::new(0),
        solved: AtomicBool::new(false),
        proven: AtomicU8::new(Proof::None as u8),
        imports: AtomicUsize::new(0),
        start,
        deadline,
        trace: opts.trace,
        trace_floor: seed.len(),
        id_map,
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
            source: "cpu",
            rng: Rng::new(opts.seed.wrapping_add(index as u64)),
            deadline,
            shared: &shared,
            patience,
            remaining: 0,
            log: opts.diagnostics.then(Log::default),
            best: vec![],
            fresh: false,
        };
        w.event("local", seed.len());
        search(&mut w);
        let log = w.log.as_ref()?;
        let verts = if seed.len() > w.best.len() {
            ids(seed)
        } else {
            w.map_ids(&w.best)
        };
        Some(format!(
            r#"{{"worker":{index},"fresh":{},"events":[{}],"samples":[{}],"vertices":{:?}}}"#,
            w.fresh,
            log.events.join(","),
            log.samples.join(","),
            verts
        ))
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
    let proof = Proof::from_u8(shared.proven.load(Acquire));
    (shared.best.into_inner().unwrap(), proof)
}

#[test]
fn cuda_options() {
    let parse = |flags: &str| {
        Options::parse(
            ["graph", "1", "--cuda"]
                .into_iter()
                .chain(flags.split_whitespace())
                .map(String::from),
        )
    };
    assert_eq!(parse("--trace --mode auto").is_ok(), cfg!(feature = "cuda"));
    assert_eq!(parse("--mode cooperative").is_ok(), cfg!(feature = "cuda"));
    for flags in ["--cuda", "--diagnostics", "--exact", "--mode independent"] {
        assert!(parse(flags).is_err(), "{flags}");
    }
}

#[test]
fn sparse_imports_use_original_vertex_ids() {
    use crate::sparse::{SparseBuilder, local_search};
    use std::sync::Barrier;

    // Publish a clique before worker one starts. The initial edge was
    // peeled away, so only the imported clique has a valid inverse map.
    let mut builder = SparseBuilder::new(4, 6).unwrap();
    for u in 0..4 {
        for v in u + 1..4 {
            builder.add(u, v);
        }
    }
    let graph = builder.finish().unwrap();
    let map = [101, 203, 301, 409];
    let seed = [5, 8];
    for (mode, imports) in [
        (Mode::Cooperative, 1),
        // Adaptive worker one finds K4 during its two-restart delay.
        (Mode::Adaptive, 0),
        (Mode::Independent, 0),
    ] {
        let opts = Options {
            path: String::new(),
            budget: Duration::from_secs(2),
            threads: 2,
            mode,
            seed: 42,
            #[cfg(feature = "cuda")]
            cuda: false,
            exact: false,
            trace: false,
            diagnostics: false,
        };
        let ready = Barrier::new(2);
        let start = Instant::now();
        let (_, proof) = portfolio_mapped(
            &Graph::empty(),
            &opts,
            start,
            start + opts.budget,
            None,
            &seed,
            |w| {
                if w.index == 0 {
                    w.consider(&map);
                    ready.wait();
                } else {
                    ready.wait();
                    local_search(&graph, w, Some(&map), &seed);
                    assert_eq!(w.shared.imports.load(Relaxed), imports);
                }
            },
        );
        assert_eq!(proof, Proof::DegreeBound);
    }
}
