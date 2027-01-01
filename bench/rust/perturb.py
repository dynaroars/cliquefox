"""Paired Rust grouped search on the 21 FRB graphs used by research/perturb."""

import argparse
import csv
import gzip
import io
import json
import os
import random
import sys
import tempfile
from collections import Counter, defaultdict
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor
from functools import partial
from pathlib import Path
from statistics import mean

import report
import run

sys.path.insert(0, str(Path(__file__).parent / "coverage"))
import work

CPUS = [3, 5, 7, 11]
FLAGS = {p: ["--perturb", p] for p in ("standard", "random", "offline")}
GRAPHS = sorted(
    g
    for g in run.NAMES
    if g.startswith(("frb50-", "frb53-", "frb56-", "frb59-", "frb100-"))
)
SEEDS = range(963101, 963111)


def schedule(seconds):
    jobs = [(g, s) for g in GRAPHS for s in SEEDS]
    random.Random(963100).shuffle(jobs)
    return [
        [(g, s, seconds, [cpu]) for g, s in jobs[i :: len(CPUS)]]
        for i, cpu in enumerate(CPUS)
    ]


def collect(binary, seconds, raw):
    raw.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(len(CPUS)) as pool:
        lane = partial(
            run.lane, bins=dict.fromkeys(FLAGS, binary), flags=FLAGS, raw=raw
        )
        list(pool.map(lane, schedule(seconds)))


def verify(rows, seconds, binary):
    expected = []
    for lane in schedule(seconds):
        for g, seed, limit, cpus in lane:
            policies = list(FLAGS)
            random.Random(f"{g}/{seed}").shuffle(policies)
            expected.extend((g, seed, limit, cpus, p) for p in policies)
    expected.sort(key=lambda t: t[:2])
    actual = [
        (r["graph"], r["seed"], r["seconds"], r["cpus"], r["solver"]) for r in rows
    ]
    if actual != expected:
        raise ValueError("Missing, duplicate or mismatched trial or execution order")
    hashes = {r["binary"] for r in rows}
    if len(hashes) != 1 or (binary and hashes != {run.digest(binary)}):
        raise ValueError("Wrong solver binary")
    graphs = defaultdict(list)
    for r in rows:
        if r["flags"] != FLAGS[r["solver"]] or r["plan"] != "grouped":
            raise ValueError("Invalid policy or plan")
        if seconds != 1:
            steps, _, _, _ = r["work"]
            if r["trace"][-1]["elapsed_s"] > seconds:
                raise ValueError("Exceeded fixed-work time limit")
            if not 0 <= steps <= work.LIMIT or (
                steps < work.LIMIT and r["final"]["value"] != report.TARGET[r["graph"]]
            ):
                raise ValueError("Unexpected early stop")
        graphs[r["graph"]].append(r)
    with ProcessPoolExecutor(4) as pool:
        count = sum(pool.map(report.verify_graph, graphs.items()))
    print(len(rows), "answers and", count, "improvements verified")


def graph_test(differences):
    # Swap the two policy labels for all seeds of each graph together.
    dist = Counter({0: 1})
    for d in differences:
        counts = Counter()
        for v, n in dist.items():
            counts[v + d] += n
            counts[v - d] += n
        dist = counts
    return sum(n for v, n in dist.items() if abs(v) >= abs(sum(differences))) / sum(
        dist.values()
    )


def summarize(rows, folder):
    data = {(r["graph"], r["seed"], r["solver"]): report.measure(r) for r in rows}
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow(["graph", *FLAGS])
    hits = {}
    for g in GRAPHS:
        hits[g] = {p: sum(data[g, s, p][1] is not None for s in SEEDS) for p in FLAGS}
        writer.writerow([g, *hits[g].values()])
    for p in FLAGS:
        times = [
            t if t is not None else 1 for (_, _, k), (_, t) in data.items() if k == p
        ]
        print(
            p,
            sum(h[p] for h in hits.values()),
            "hits",
            round(mean(times) * 1000, 2) if rows[0]["seconds"] == 1 else "",
            "ms" if rows[0]["seconds"] == 1 else "",
        )
    for a, b in [
        ("offline", "standard"),
        ("random", "standard"),
        ("offline", "random"),
    ]:
        diffs = [h[a] - h[b] for h in hits.values()]
        sizes = [data[g, s, a][0] - data[g, s, b][0] for g in GRAPHS for s in SEEDS]
        print(
            a,
            b,
            "larger/equal/smaller",
            sum(d > 0 for d in sizes),
            sizes.count(0),
            sum(d < 0 for d in sizes),
            "graph p",
            graph_test(diffs),
        )
    path = folder / "summary.csv"
    if not path.exists():
        path.write_text(buf.getvalue())
    elif path.read_text() != buf.getvalue():
        raise ValueError("Summary differs from archive")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", action="store_true")
    parser.add_argument("--fixed", action="store_true")
    args = parser.parse_args()
    seconds = 15 if args.fixed else 1
    default = Path(__file__).with_suffix("")
    folder = Path(os.getenv("BENCH_DIR", default / "fixed" if args.fixed else default))
    archive = folder / "timed.jsonl.gz"
    raw = folder / "raw"
    if args.run and archive.exists():
        parser.error("Set BENCH_DIR to a new directory")
    with tempfile.TemporaryDirectory() as tmp:
        if args.run:
            binary = work.build(run.ROOT, Path(tmp)) if args.fixed else run.BINS["rust"]
            collect(binary, seconds, raw)
            rows = [r for p in raw.glob("*.json") for r in json.loads(p.read_text())]
            rows.sort(key=lambda r: (r["graph"], r["seed"]))
            verify(rows, seconds, binary)
            with gzip.GzipFile(filename=archive, mode="xb", mtime=0) as f:
                for row in rows:
                    f.write((json.dumps(row, separators=(",", ":")) + "\n").encode())
        else:
            with gzip.open(archive, "rt") as f:
                rows = [json.loads(line) for line in f]
            verify(rows, seconds, None)
    summarize(rows, folder)


if __name__ == "__main__":
    main()
