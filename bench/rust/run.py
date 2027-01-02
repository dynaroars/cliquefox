"""Paired wall-clock benchmarks on disjoint physical CPU sets."""

import json
import os
import random
import subprocess
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
from time import monotonic

from proof import proof_fields
from replay import GRAPHS, NAMES, ROOT

BINS = {"cpp": ROOT / "legacy/cliquefox/cliquefox-cpp", "rust": ROOT / "target/release/cliquefox"}
HERE = Path(os.environ.get("BENCH_DIR", ROOT / "bench/rust"))
RAW = HERE / "raw"
CPUS = [*range(0, 16, 2), *range(16, 24)]
FOCUS = [
    "C4000.5",
    "C2000.9",
    "MANN_a81",
    "brock800_1",
    "keller6",
    "gen400_p0.9_55",
    "frb50-23-2",
    "frb53-24-2",
    "frb56-25-4",
    "frb59-26-4",
    "frb100-40",
    "p_hat1500-3",
    "C1000.9",
    "brock400_4",
    "frb56-25-1",
    "frb59-26-1",
]
SUITES = [
    (1, 1, NAMES, range(731001, 731006)),
    (4, 1, FOCUS, range(732001, 732017, 4)),
    (1, 10, FOCUS, [733001]),
]


def schedule(threads, seconds, names, seeds):
    lanes = [CPUS[i : i + threads] for i in range(0, len(CPUS), threads)]
    jobs = [(g, s) for g in names for s in seeds]
    random.Random(310955).shuffle(jobs)
    return [[(g, s, seconds, cpus) for g, s in jobs[i :: len(lanes)]] for i, cpus in enumerate(lanes)]


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def lane(jobs, bins=BINS, *, flags=None, raw=RAW, affinity=None):
    binaries = {k: digest(v) for k, v in bins.items()}
    variants = {
        (h, tuple(flags[k]) if flags else (), tuple(affinity[k]) if affinity else ())
        for k, h in binaries.items()
    }
    if len(variants) != len(binaries):
        raise ValueError("Comparison requires distinct solver configurations")
    for g, seed, seconds, cpus in jobs:
        path = GRAPHS / (g + ".dimacs")
        graph_hash = digest(path)
        order = list(bins)
        random.Random(f"{g}/{seed}").shuffle(order)
        dst = raw / f"{g}-{seed}.json"
        if dst.exists():
            continue
        records = []
        for solver in order:
            cores = affinity[solver] if affinity else cpus
            start = monotonic()
            p = subprocess.run(
                [
                    "taskset",
                    "-c",
                    ",".join(map(str, cores)),
                    bins[solver],
                    path,
                    str(seconds),
                    str(seed),
                    "--threads",
                    str(len(cores)),
                    "--trace",
                    *(flags[solver] if flags else []),
                ],
                capture_output=True,
                text=True,
                timeout=seconds + 10,
                check=True,
            )
            elapsed = monotonic() - start
            trace = [json.loads(s) for s in p.stderr.splitlines() if s.startswith("{")]
            plan = next(s.split()[0][5:] for s in p.stderr.splitlines() if s.startswith("plan="))
            work = [s.split()[1:] for s in p.stderr.splitlines() if s.startswith("work ")]
            gpu = {}
            for field in p.stderr.split():
                key, _, value = field.partition("=")
                if key == "setup_s":
                    gpu[key] = float(value)
                elif key == "cuda_batches":
                    gpu[key] = int(value)
            result = json.loads(p.stdout)
            if not trace or sorted(trace[-1]["witness"]) != result["vertices"]:
                raise ValueError((solver, g, seed))
            records.append(
                {
                    "graph": g,
                    "seed": seed,
                    "seconds": seconds,
                    "cpus": cores,
                    **gpu,
                    "solver": solver,
                    **({"flags": flags[solver]} if flags else {}),
                    **({"work": list(map(int, work[0]))} if work else {}),
                    "plan": plan,
                    **proof_fields(p.stderr.splitlines()),
                    "binary": binaries[solver],
                    "sha256": graph_hash,
                    "elapsed": round(elapsed, 6),
                    "trace": trace,
                    "final": result,
                }
            )
        tmp = dst.with_suffix(".tmp")
        tmp.write_text(json.dumps(records, separators=(",", ":")))
        tmp.replace(dst)
        print(g, seed, flush=True)


if __name__ == "__main__":
    if (HERE / "timed.jsonl.gz").exists():
        raise SystemExit("Choose a new BENCH_DIR to keep existing measurements intact.")
    RAW.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(len(CPUS)) as pool:
        for suite in SUITES:
            list(pool.map(lane, schedule(*suite)))
