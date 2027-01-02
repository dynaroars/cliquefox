"""Matched CPU, CUDA and hybrid runs and a longer CUDA sweep of all FRB graphs."""

import csv
import gzip
import io
import json
import os
import random
import subprocess
import sys
import time
from pathlib import Path
from statistics import median

from cuda import GRAPHS as PILOT_GRAPHS
from report import TARGET, measure, read_graph, verify_rows
from run import BINS, CPUS, ROOT, digest, lane

SWEEP = os.environ.get("CUDA_SWEEP", "0") == "1"
SUITE = "acceleration-10s" if SWEEP else "acceleration"
ARCHIVE = Path(__file__).resolve().parent / SUITE
WORK = ROOT / "target" / SUITE
if SWEEP:
    FLAGS = {"cuda": ["--cuda"]}
    AFFINITY = {"cuda": [22]}
    SEEDS = range(101, 106)
    GRAPHS = [g for g in TARGET if g.startswith("frb")]
    SECONDS = 10
else:
    FLAGS = {"pilot": ["--cuda"], "cuda": ["--cuda"], "cpu16": [], "hybrid": ["--cuda"]}
    AFFINITY = {"pilot": [0], "cuda": [0], "cpu16": CPUS, "hybrid": CPUS}
    SEEDS = range(8101, 8106)
    GRAPHS = PILOT_GRAPHS
    SECONDS = 2


def jobs():
    matches = [(g, seed, SECONDS, CPUS) for g in GRAPHS for seed in SEEDS]
    random.Random(8171).shuffle(matches)
    return matches


def busy():
    pids = subprocess.check_output(
        ["nvidia-smi", "--query-compute-apps=pid", "--format=csv,noheader", "-i", "0"], text=True
    )
    return bool(pids.strip())


def run():
    bins = dict.fromkeys(FLAGS, BINS["rust"])
    if "pilot" in FLAGS:
        bins["pilot"] = Path(os.environ["CUDA_PILOT"]).resolve()
    raw = WORK / "raw"
    raw.mkdir(parents=True, exist_ok=True)
    for job in jobs():
        g, seed, *_ = job
        path = raw / f"{g}-{seed}.json"
        while not path.exists():
            while busy():
                time.sleep(3)
            lane([job], bins, flags=FLAGS, affinity=AFFINITY, raw=raw)
            if busy():
                print("Repeating after GPU contention", g, seed, flush=True)
                path.replace(path.with_suffix(".busy"))
    rows = []
    for g, seed, *_ in jobs():
        rows.extend(json.loads((raw / f"{g}-{seed}.json").read_text()))
    if any(r["binary"] != digest(bins[r["solver"]]) for r in rows):
        raise ValueError("binary changed")
    summary = report(rows)
    data = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows)
    (WORK / "timed.jsonl.gz").write_bytes(gzip.compress(data.encode(), mtime=0))
    (WORK / "summary.csv").write_text(summary)


def report(rows, diagnostic=None):
    expected = []
    for g, seed, seconds, _ in jobs():
        order = list(FLAGS)
        random.Random(f"{g}/{seed}").shuffle(order)
        expected.extend((g, seed, seconds, AFFINITY[k], k, FLAGS[k]) for k in order)
    if [(r["graph"], r["seed"], r["seconds"], r["cpus"], r["solver"], r["flags"]) for r in rows] != expected:
        raise ValueError("schedule mismatch")
    hashes = {}
    for r in rows:
        key = r["solver"] == "pilot"
        if r["binary"] != hashes.setdefault(key, r["binary"]):
            raise ValueError("binary changed")
        if r["plan"] != ("grouped" if r["solver"] == "cpu16" else "cuda"):
            raise ValueError("unexpected plan")
    if not SWEEP and hashes[False] == hashes[True]:
        raise ValueError("duplicate pilot")
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(["graph", "target", *FLAGS, *(k + "_hits" for k in FLAGS)])
    events = 0
    for g in GRAPHS:
        group = [r for r in rows if r["graph"] == g]
        adj = read_graph(g)
        events += verify_rows(g, group, adj)
        if diagnostic is not None and g == "frb100-40":
            trial, = diagnostic
            if (
                (trial["graph"], trial["seed"], trial["seconds"], trial["cpus"])
                != (g, 9001, 60, list(range(16, 24)))
                or (trial["solver"], trial["flags"], trial["plan"], trial["binary"])
                != ("hybrid", ["--cuda"], "cuda", hashes[False])
            ):
                raise ValueError("unexpected diagnostic")
            count = verify_rows(g, diagnostic, adj)
            print("60s hybrid diagnostic", measure(trial)[0], "verified improvements", count)
        scores = [[measure(r)[0] for r in group if r["solver"] == k] for k in FLAGS]
        writer.writerow(
            [g, TARGET[g], *map(median, scores), *(sum(v >= TARGET[g] for v in s) for s in scores)]
        )
    print(f"Verified {len(rows)} answers and {events} improvements")
    for k in FLAGS:
        trials = [r for r in rows if r["solver"] == k]
        hits = [t for r in trials if (t := measure(r)[1]) is not None]
        first = median(r["trace"][0]["elapsed_s"] for r in trials)
        elapsed = (sum(hits) + (len(trials) - len(hits)) * trials[0]["seconds"]) / len(trials)
        limits = (1, 2, 5, 10) if SWEEP else (1, 2)
        print(
            k,
            "hits at", " / ".join(f"{s}s" for s in limits),
            *(sum(t <= s for t in hits) for s in limits),
            "median first",
            round(first, 4),
            "mean capped",
            round(elapsed, 4),
        )
    sizes = {(r["graph"], r["seed"], r["solver"]): measure(r)[0] for r in rows}
    for a, b in (("cuda", "pilot"), ("cuda", "cpu16"), ("hybrid", "cuda"), ("hybrid", "cpu16")):
        if a not in FLAGS or b not in FLAGS:
            continue
        diff = [sizes[g, s, a] - sizes[g, s, b] for g in GRAPHS for s in SEEDS]
        print(a, "versus", b, "W/T/L", sum(d > 0 for d in diff), diff.count(0), sum(d < 0 for d in diff))
    print(out.getvalue(), end="")
    return out.getvalue()


if __name__ == "__main__":
    if sys.argv[1:] == ["run"]:
        run()
    elif not sys.argv[1:]:
        diagnostic = json.loads((ARCHIVE / "hybrid-60s.json").read_text()) if SWEEP else None
        with gzip.open(ARCHIVE / "timed.jsonl.gz", "rt") as archive:
            if report(list(map(json.loads, archive)), diagnostic) != (ARCHIVE / "summary.csv").read_text():
                raise ValueError("summary differs")
    else:
        sys.exit("usage: acceleration.py [run]")
