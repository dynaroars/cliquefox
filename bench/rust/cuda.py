"""Paired CUDA pilot on the FRB targets missed in the one-second CPU comparison."""

import csv
import gzip
import io
import json
import random
import sys
from pathlib import Path
from statistics import median

from report import TARGET, measure, verify_graph
from run import BINS, ROOT, digest, lane

ARCHIVE = Path(__file__).resolve().parent / "cuda"
WORK = ROOT / "target/cuda-bench"
FLAGS = {"cpu": [], "cuda": ["--cuda"]}
SEEDS = range(7001, 7006)
with (ARCHIVE.parent / "external/summary.csv").open() as f:
    GRAPHS = [r["graph"] for r in csv.DictReader(f) if r["family"] == "frb" and int(r["rust_hits"]) < 3]


def jobs():
    matches = [(g, seed, 2, [22]) for g in GRAPHS for seed in SEEDS]
    random.Random(1717).shuffle(matches)
    return matches


def run():
    raw = WORK / "raw"
    raw.mkdir(parents=True, exist_ok=True)
    lane(jobs(), {k: BINS["rust"] for k in FLAGS}, flags=FLAGS, raw=raw)


def report(rows):
    expected = []
    for g, seed, seconds, cpus in jobs():
        order = list(FLAGS)
        random.Random(f"{g}/{seed}").shuffle(order)
        expected.extend((g, seed, seconds, cpus, k, FLAGS[k]) for k in order)
    if [
        (r["graph"], r["seed"], r["seconds"], r["cpus"], r["solver"], r["flags"]) for r in rows
    ] != expected or len({r["binary"] for r in rows}) != 1:
        raise ValueError("missing or mismatched pilot trials")
    if any(r["plan"] != {"cpu": "grouped", "cuda": "cuda"}[r["solver"]] for r in rows):
        raise ValueError("unexpected search plan")
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(
        ["graph", "target", "cpu", "cuda", "cpu_hits", "cuda_hits", "cuda_wins", "ties", "cpu_wins"]
    )
    events = 0
    for g in GRAPHS:
        group = [r for r in rows if r["graph"] == g]
        events += verify_graph((g, group))
        values = {(r["solver"], r["seed"]): measure(r)[0] for r in group}
        cpu, gpu = [[values[k, seed] for seed in SEEDS] for k in FLAGS]
        delta = [b - a for a, b in zip(cpu, gpu, strict=True)]
        writer.writerow(
            [
                g,
                TARGET[g],
                median(cpu),
                median(gpu),
                sum(v >= TARGET[g] for v in cpu),
                sum(v >= TARGET[g] for v in gpu),
                sum(v > 0 for v in delta),
                delta.count(0),
                sum(v < 0 for v in delta),
            ]
        )
    print(f"Verified {len(rows)} results and {events} improving cliques")
    print(out.getvalue(), end="")
    return out.getvalue()


def collect():
    rows = []
    for g, seed, _, _ in jobs():
        rows.extend(json.loads((WORK / "raw" / f"{g}-{seed}.json").read_text()))
    if {r["binary"] for r in rows} != {digest(BINS["rust"])}:
        raise ValueError("binary changed")
    summary = report(rows)
    data = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows)
    (WORK / "timed.jsonl.gz").write_bytes(gzip.compress(data.encode(), mtime=0))
    (WORK / "summary.csv").write_text(summary)


if __name__ == "__main__":
    if sys.argv[1:] == ["run"]:
        run()
        collect()
    elif sys.argv[1:] == ["collect"]:
        collect()
    elif not sys.argv[1:]:
        with gzip.open(ARCHIVE / "timed.jsonl.gz", "rt") as f:
            if report(list(map(json.loads, f))) != (ARCHIVE / "summary.csv").read_text():
                raise ValueError("summary differs")
    else:
        sys.exit("usage: cuda.py [run | collect]")
