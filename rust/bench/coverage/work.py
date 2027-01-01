"""Compare grouped move histories and elapsed times in two temporary Rust builds."""

import csv
import os
import random
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from replay import GRAPHS, NAMES, ROOT, replace
from run import CPUS

LIMIT = 2_000_000
GRAPHS20 = [g for g in NAMES if g.startswith(("frb50", "frb53", "frb56", "frb59"))]


def build(src, path):
    shutil.copytree(src / "src", path / "src")
    for name in ("Cargo.toml", "Cargo.lock"):
        shutil.copyfile(src / name, path / name)
    p = path / "src/groups/mod.rs"
    replace(
        p,
        "struct Assignment<'a> {",
        "struct Assignment<'a> { history:u64, steps:usize,",
    )
    replace(p, "choice: vec![NONE; n],", "history:0, steps:0, choice: vec![NONE; n],")
    marker = "fn assign(&mut self, g: usize, v: usize, cost: usize) {"
    replace(
        p,
        marker,
        marker
        + """
        self.history=self.history.wrapping_mul(1000003).wrapping_add((g*64+v+1) as u64);
        self.steps+=1;
    """,
    )
    marker = "for step in 1usize.. {"
    log = 'eprintln!("work {} {} {} {}",step-1,s.steps,s.history,started.elapsed().as_nanos());'
    replace(
        p,
        marker,
        "let started=Instant::now();"
        + marker
        + f"if step>{LIMIT} {{ {log} return true; }}",
    )
    marker = "if w.best.len() == count {"
    replace(p, marker, marker + log)
    subprocess.run(
        ["cargo", "build", "--release", "--offline"],
        cwd=path,
        check=True,
        env=dict(os.environ, RUSTFLAGS="-C target-cpu=native"),
    )
    return path / "target/release/cliquefox"


def measure(bins, cpu, jobs):
    for graph, seed in jobs:
        times = {}
        order = list(bins)
        random.Random(f"{seed}-{graph}").shuffle(order)
        for key in order:
            p = subprocess.run(
                [
                    "taskset",
                    "-c",
                    str(cpu),
                    bins[key],
                    GRAPHS / (graph + ".dimacs"),
                    "15",
                    str(seed),
                ],
                text=True,
                capture_output=True,
                timeout=20,
                check=True,
            )
            line = next(x for x in p.stderr.splitlines() if x.startswith("work "))
            times[key] = list(map(int, line.split()[1:]))
        if times["before"][:3] != times["after"][:3]:
            raise ValueError((graph, seed, times))
        yield [graph, seed, cpu, order[0], *times["before"], times["after"][-1]]


def main():
    jobs = [(g, s) for g in GRAPHS20 for s in range(830001, 830009)]
    random.Random(84714).shuffle(jobs)
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(16) as pool:
        bins = {
            key: build(src, Path(tmp) / key)
            for key, src in [("before", Path(sys.argv[1])), ("after", ROOT)]
        }

        def lane(i):
            return list(measure(bins, CPUS[i], jobs[i :: len(CPUS)]))

        rows = [r for result in pool.map(lane, range(len(CPUS))) for r in result]
    with Path(sys.argv[2]).open("x") as f:
        writer = csv.writer(f, lineterminator="\n")
        writer.writerow(
            [
                "graph",
                "seed",
                "cpu",
                "first",
                "steps",
                "assignments",
                "fingerprint",
                "before_ns",
                "after_ns",
            ]
        )
        writer.writerows(sorted(rows))
    full = [r[-1] / r[-2] for r in rows if r[4] == LIMIT]
    print(
        len(rows),
        "matched histories,",
        len(full),
        "full runs, median ratio",
        median(full),
    )


if __name__ == "__main__":
    main()
