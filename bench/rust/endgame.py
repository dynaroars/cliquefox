"""Matched ten-minute trials on two graphs with worker-level attribution."""

import csv
import gzip
import io
import json
import random
import subprocess
import sys
import time
from pathlib import Path
from statistics import median

from proof import proof_fields
from report import TARGET, verify_graph
from run import BINS, CPUS, GRAPHS, ROOT, digest

WORK = ROOT / "target/endgame"
ARCHIVE = Path(__file__).resolve().parent / "endgame"
FLAGS = {"cpu16": [], "hybrid": ["--cuda"], "cooperative": ["--cuda", "--mode", "cooperative"]}
GRAPHS_TO_RUN = {"frb100-40": list(FLAGS), "C2000.9": ["cpu16", "hybrid"]}
SEEDS = range(881001, 881161, 32)
LIMIT = 600
CUTS = (1, 10, 60, 300, LIMIT)
BINARY = BINS["rust"]


def schedule():
    rng = random.Random(881000)
    for seed in SEEDS:
        order = [(g, seed, k) for g, configs in GRAPHS_TO_RUN.items() for k in configs]
        rng.shuffle(order)
        yield from order


def clients():
    output = subprocess.check_output(
        ["nvidia-smi", "-i", "0", "--query-compute-apps=pid", "--format=csv,noheader"], text=True
    )
    return {int(pid) for pid in output.split()}


def trial(graph, seed, solver, binary_hash):
    path = GRAPHS / (graph + ".dimacs")
    graph_hash = digest(path)
    args = ["taskset", "-c", ",".join(map(str, CPUS)), BINARY, path, str(LIMIT), str(seed),
            "--threads", str(len(CPUS)), "--trace", *FLAGS[solver]]
    log = WORK / "current.log"
    while True:
        while clients():
            time.sleep(15)
        print(time.strftime("%FT%T%z"), "starting", graph, seed, solver, flush=True)
        start = time.monotonic()
        busy = False
        with log.open("w") as stderr, subprocess.Popen(args, stderr=stderr, stdout=subprocess.PIPE, text=True) as p:
            try:
                while True:
                    try:
                        output, _ = p.communicate(timeout=15)
                        break
                    except subprocess.TimeoutExpired:
                        if time.monotonic() - start > LIMIT + 30:
                            raise
                        busy |= bool(clients() - {p.pid})
            finally:
                if p.poll() is None:
                    p.kill()
            elapsed = time.monotonic() - start
            if p.returncode:
                raise RuntimeError(log.read_text()[-1000:])
        if not busy:
            break
        print("Repeating after GPU contention", graph, seed, solver, flush=True)
    lines = log.read_text().splitlines()
    trace = [json.loads(line) for line in lines if line.startswith("{")]
    stats = {}
    for line in lines:
        for word in line.split():
            field, _, value = word.partition("=")
            if field == "cuda_batches":
                stats[field] = int(value)
            if field == "setup_s":
                stats[field] = float(value)
            if field == "plan":
                stats[field] = value
    return dict(graph=graph, seed=seed, seconds=LIMIT, solver=solver, cpus=CPUS,
                flags=FLAGS[solver], binary=binary_hash, sha256=graph_hash, elapsed=elapsed,
                trace=trace, final=json.loads(output), **proof_fields(lines), **stats)


def run():
    WORK.mkdir(parents=True, exist_ok=True)
    binary_hash = digest(BINARY)
    rows = []
    for g, seed, k in schedule():
        path = WORK / f"{g}-{seed}-{k}.json"
        if digest(BINARY) != binary_hash:
            raise ValueError("executable changed")
        if not path.exists():
            row = trial(g, seed, k, binary_hash)
            check(row, g, seed, k)
            tmp = path.with_suffix(".tmp")
            tmp.write_text(json.dumps(row, separators=(",", ":")))
            tmp.replace(path)
        row = json.loads(path.read_text())
        if row["binary"] != binary_hash:
            raise ValueError("mixed builds")
        print("completed", g, seed, k, row["final"]["value"], row["trace"][-1]["source"], flush=True)
        rows.append(row)
    save(rows)


def check(row, g, seed, k):
    if (row["graph"], row["seed"], row["solver"], row["cpus"], row["flags"], row["seconds"]) != (
        g, seed, k, CPUS, FLAGS[k], LIMIT
    ):
        raise ValueError("trial configuration mismatch")
    grouped = g == "frb100-40"
    plan = ("grouped" if grouped else "dense-repair") if k == "cpu16" else ("cuda" if grouped else "cuda-dense")
    if row["plan"] != plan:
        raise ValueError("unexpected plan")
    for e in row["trace"]:
        i = e["publisher"]
        if type(i) is not int or not 0 <= i < len(CPUS):
            raise ValueError("invalid publisher")
        sources = {"cpu"}
        if k != "cpu16" and i == 0:
            sources = {"cuda-grouped", "cuda-rescue"} if grouped else {"cuda-dense"}
            if not row.get("cuda_batches") or e["elapsed_s"] < row["setup_s"]:
                raise ValueError("impossible GPU publication")
        if e["source"] not in sources:
            raise ValueError("invalid source")


def at(row, seconds):
    return next(e for e in reversed(row["trace"]) if e["elapsed_s"] <= seconds)


def report(rows):
    if len({row["binary"] for row in rows}) != 1:
        raise ValueError("mixed builds")
    for row, job in zip(rows, schedule(), strict=True):
        check(row, *job)
    output = io.StringIO()
    writer = csv.writer(output, lineterminator="\n")
    writer.writerow(["graph", "seed", "solver", *[f"size_{t}s" for t in CUTS],
                     "last_gain_s", "source", "publisher", "first_target_s"])
    for g, configs in GRAPHS_TO_RUN.items():
        trials = [r for r in rows if r["graph"] == g]
        print("Verified", g, verify_graph((g, trials)), "improvements")
        for k in configs:
            group = [r for r in trials if r["solver"] == k]
            hits = []
            sizes = []
            for r in group:
                last = at(r, LIMIT)
                reached = next((e["elapsed_s"] for e in r["trace"]
                                if e["value"] >= TARGET[g] and e["elapsed_s"] <= LIMIT), None)
                if reached is not None:
                    hits.append(reached)
                values = [at(r, t)["value"] for t in CUTS]
                sizes.append(values)
                writer.writerow([g, r["seed"], k, *values, last["elapsed_s"], last["source"],
                                 last["publisher"], reached])
            print(k, "medians", list(map(median, zip(*sizes))), "hits", len(hits), "times", hits)
    return output.getvalue()


def save(rows):
    summary = report(rows)
    (WORK / "summary.csv").write_text(summary)
    data = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows)
    (WORK / "timed.jsonl.gz").write_bytes(gzip.compress(data.encode(), mtime=0))


if __name__ == "__main__":
    if sys.argv[1:] == ["run"]:
        run()
    elif not sys.argv[1:]:
        with gzip.open(ARCHIVE / "timed.jsonl.gz", "rt") as f:
            if report(list(map(json.loads, f))) != (ARCHIVE / "summary.csv").read_text():
                raise ValueError("archive differs")
    else:
        sys.exit("usage: endgame.py [run]")
