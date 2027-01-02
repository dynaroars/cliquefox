"""Compare CPU, GPU and hybrid portfolios and check their saved witnesses."""

import csv
import gzip
import io
import json
import random
import sys
import time
from collections import Counter, defaultdict
from pathlib import Path
from statistics import mean, median

from acceleration import busy
from report import TARGET, measure, read_graph, verify_rows
from run import BINS, CPUS, ROOT, digest, lane

ARCHIVE = Path(__file__).resolve().parent / "portfolio"
WORK = ROOT / "target" / "portfolio"
SEEDS = (871001, 871033, 871065)
CONFIGS = {
    "cpu16": (CPUS, []),
    "cuda": ([0], ["--cuda"]),
    "hybrid": (CPUS, ["--cuda"]),
    "cooperate": ([0], ["--cuda", "--mode", "cooperative"]),
}
LONG = {"frb100-40": (870101, "cooperate"), "C2000.9": (870201, "hybrid")}


def schedule():
    for seed in SEEDS:
        graphs = list(TARGET)
        random.Random(seed).shuffle(graphs)
        for graph in graphs:
            keys = [k for k in CONFIGS if k != "cooperate" or graph.startswith("frb")]
            yield graph, seed, keys


def trial(directory, graph, seed, seconds, flags, cpus):
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / f"{graph}-{seed}.json"
    bins = dict.fromkeys(flags, BINS["rust"])
    while not path.exists():
        while busy():
            time.sleep(3)
        lane([(graph, seed, seconds, CPUS)], bins, raw=directory, flags=flags, affinity=cpus)
        if busy():
            print("Repeating after contention", graph, seed, flush=True)
            path.replace(path.with_suffix(".busy"))
    return json.loads(path.read_text())


def run():
    rows = []
    for graph, seed, keys in schedule():
        flags = {k: CONFIGS[k][1] for k in keys}
        cpus = {k: CONFIGS[k][0] for k in keys}
        rows.extend(trial(WORK / "raw", graph, seed, 1, flags, cpus))
    if {r["binary"] for r in rows} != {digest(BINS["rust"])}:
        raise ValueError("binary changed")
    summary = report(rows)
    (WORK / "summary.csv").write_text(summary)
    data = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows)
    (WORK / "timed.jsonl.gz").write_bytes(gzip.compress(data.encode(), mtime=0))


def check_long(rows):
    for graph, (seed, k) in LONG.items():
        row = rows[graph]
        if (row["graph"], row["seed"], row["seconds"], row["solver"], row["flags"], row["cpus"]) != (
            graph, seed, 600, k, CONFIGS[k][1], CPUS,
        ):
            raise ValueError("long trial mismatch")
        if row["plan"] != ("cuda" if k == "cooperate" else "cuda-dense") or row.get("cuda_batches", 0) < 1:
            raise ValueError("long trial did not exercise the requested GPU kernel")
        count = verify_rows(graph, [row], read_graph(graph))
        values = [measure(dict(row, seconds=s))[0] for s in (1, 10, 60, 300, 600)]
        print(graph, values, "last gain", row["trace"][-1]["elapsed_s"], "verified", count)


def run_long():
    rows = {}
    for g, (seed, k) in LONG.items():
        row, = trial(ROOT / "target/long", g, seed, 600, {k: CONFIGS[k][1]}, {k: CPUS})
        rows[g] = row
    check_long(rows)
    WORK.mkdir(exist_ok=True)
    (WORK / "long.json").write_text(json.dumps(rows, separators=(",", ":")) + "\n")


def report(rows):
    expected = []
    for g, seed, keys in schedule():
        random.Random(f"{g}/{seed}").shuffle(keys)
        expected.extend((g, seed, 1, k, *CONFIGS[k]) for k in keys)
    observed = [(r["graph"], r["seed"], r["seconds"], r["solver"], r["cpus"], r["flags"]) for r in rows]
    if observed != expected or len({r["binary"] for r in rows}) != 1:
        raise ValueError("schedule or binary mismatch")
    groups = defaultdict(list)
    for r in rows:
        if r["solver"] == "cpu16":
            if r["plan"].startswith("cuda"):
                raise ValueError("unexpected GPU run")
        elif r["plan"] not in ("cuda", "cuda-dense"):
            raise ValueError(("missing GPU plan", r["graph"]))
        if r["solver"] in ("cuda", "cooperate") and r.get("cuda_batches", 0) < 1:
            raise ValueError(("no GPU batch", r["graph"]))
        if r["solver"] == "hybrid" and not r.get("cuda_batches") and not r.get("proven"):
            raise ValueError(("no GPU batch or CPU proof", r["graph"]))
        if r["solver"] == "cooperate" and r["plan"] != "cuda":
            raise ValueError("missing grouped plan")
        groups[r["graph"]].append(r)
    events = 0
    scores = {}
    counts = defaultdict(Counter)
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(["graph", "target", "gpu_plan", *CONFIGS, *(k + "_hits" for k in CONFIGS)])
    for g, target in TARGET.items():
        group = groups[g]
        events += verify_rows(g, group, read_graph(g))
        plans = {r["plan"] for r in group if r["solver"] != "cpu16"}
        if len(plans) != 1:
            raise ValueError(("inconsistent GPU plans", g))
        plan = plans.pop()
        medians, hits = [], []
        for k in CONFIGS:
            trials = [r for r in group if r["solver"] == k]
            if not trials:
                medians.append("")
                hits.append("")
                continue
            values = []
            for r in trials:
                size, _ = measure(r)
                values.append(size)
                scores[g, r["seed"], k] = size
            hit = sum(v >= target for v in values)
            medians.append(median(values))
            hits.append(hit)
            for subset in ("all", "frb" if g.startswith("frb") else "other"):
                counts[subset, k].update(
                    graphs=1, majority=int(hit * 2 > len(values)), hits=hit, trials=len(values),
                    proofs=sum(bool(r.get("proven")) and r["trace"][-1]["elapsed_s"] <= 1 for r in trials),
                )
        writer.writerow([g, target, plan, *medians, *hits])
    print("Verified", len(rows), "answers and", events, "improvements")
    for key, count in sorted(counts.items()):
        print(*key, dict(count))
    for k in CONFIGS:
        runs = [r for r in rows if r["solver"] == k]
        first = median(r["trace"][0]["elapsed_s"] for r in runs)
        capped = mean(t if (t := measure(r)[1]) is not None else r["seconds"] for r in runs)
        print(k, "median first (ms)", round(first * 1000, 1), "mean capped (ms)", round(capped * 1000, 1))
    hybrid = [r for r in rows if r["solver"] == "hybrid"]
    no_launch = sum("setup_s" not in r for r in hybrid)
    early = sum(r["trace"][-1]["elapsed_s"] < r.get("setup_s", 0) for r in hybrid)
    print("Hybrid CPU finishes before setup", no_launch + early, "including", no_launch, "without a launch")
    for a, b in [("hybrid", "cpu16"), ("cuda", "cpu16"), ("cooperate", "cuda")]:
        diff = [s - scores[g, seed, b] for (g, seed, k), s in scores.items() if k == a]
        print(a, b, "W/T/L", sum(d > 0 for d in diff), diff.count(0), sum(d < 0 for d in diff))
    return out.getvalue()


if __name__ == "__main__":
    if sys.argv[1:] == ["run"]:
        run()
    elif sys.argv[1:] == ["long"]:
        run_long()
    elif not sys.argv[1:]:
        with gzip.open(ARCHIVE / "timed.jsonl.gz", "rt") as archive:
            records = list(map(json.loads, archive))
        if report(records) != (ARCHIVE / "summary.csv").read_text():
            raise ValueError("summary differs")
        check_long(json.loads((ARCHIVE / "long.json").read_text()))
    else:
        sys.exit("usage: portfolio.py [run|long]")
