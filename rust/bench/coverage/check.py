"""One second, five seeds, all 121 instances. Reuse the Rust port verifier."""

import argparse
import csv
import gzip
import io
import json
import os
import sys
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from statistics import mean

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import report
import run


def export_witnesses(path, rows):
    # Pick one run per graph, breaking ties by the earliest reported time.
    best = {}
    for row in rows:
        for event in row["trace"]:
            if event["elapsed_s"] > row["seconds"]:
                break
            rank = (-event["value"], event["elapsed_s"], row["seed"])
            g = row["graph"]
            if g not in best or rank < best[g][0]:
                best[g] = (rank, row, event)
    with path.open("x") as f:
        out = csv.writer(f, lineterminator="\n")
        out.writerow(
            [
                "graph",
                "sha256",
                "workers",
                "seed",
                "target",
                "value",
                "elapsed_s",
                "vertices",
            ]
        )
        for g in sorted(best):
            _, r, e = best[g]
            out.writerow(
                [
                    g,
                    r["sha256"],
                    len(r["cpus"]),
                    r["seed"],
                    report.TARGET[g],
                    e["value"],
                    e["elapsed_s"],
                    json.dumps(sorted(e["witness"])),
                ]
            )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("workers", type=int, choices=[1, 16])
    parser.add_argument(
        "binary", nargs="?", type=Path, help="Omit to verify an existing archive"
    )
    parser.add_argument(
        "--original", action="store_true", help="Use the original five serial seeds"
    )
    parser.add_argument(
        "--witnesses",
        type=Path,
        help="Export the largest verified clique per graph to a new CSV file",
    )
    args = parser.parse_args()
    if not os.environ.get("BENCH_DIR"):
        parser.error("Choose a separate BENCH_DIR for each benchmark.")
    seeds = range(731001, 731006) if args.original else range(850001, 850161, 32)
    if seeds.step < args.workers:
        parser.error("Original seeds would overlap across workers.")
    suite = (args.workers, 1, run.NAMES, seeds)
    if args.binary and report.ARCHIVE.exists():
        parser.error("Use a fresh BENCH_DIR or omit the binary to verify the archive.")
    if not args.binary and not report.ARCHIVE.is_file():
        parser.error("Missing archive. Supply the solver binary to create one.")
    bins = {"rust": args.binary.resolve()} if args.binary else {"rust": None}
    if args.binary:
        run.RAW.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(len(run.CPUS)) as pool:
            list(pool.map(lambda jobs: run.lane(jobs, bins), run.schedule(*suite)))
        rows = [
            json.loads(path.read_text())[0] for path in sorted(run.RAW.glob("*.json"))
        ]
    else:
        with gzip.open(report.ARCHIVE, "rt") as f:
            rows = [json.loads(line) for line in f]
    events = report.verify(rows, [suite], bins)
    if args.binary:
        with gzip.open(report.ARCHIVE, "xt") as f:
            for row in rows:
                f.write(json.dumps(row, separators=(",", ":")) + "\n")
    per_graph = defaultdict(list)
    per_seed = defaultdict(int)
    for row in rows:
        value, hit = report.measure(row)
        per_graph[row["graph"]].append((value, hit))
        per_seed[row["seed"]] += int(hit is not None)
    buf = io.StringIO()
    out = csv.writer(buf, lineterminator="\n")
    out.writerow(["graph", "target", "best", "hits", "mean_ms"])
    counts = []
    for name in run.NAMES:
        values, times = zip(*per_graph[name])
        hits = sum(t is not None for t in times)
        counts.append(hits)
        out.writerow(
            [
                name,
                report.TARGET[name],
                max(values),
                hits,
                round(1000 * mean(t if t is not None else 1 for t in times), 3),
            ]
        )
    path = run.HERE / "scores.csv"
    if args.binary:
        path.write_text(buf.getvalue())
    elif buf.getvalue() != path.read_text():
        raise ValueError("scores changed")
    if args.witnesses:
        export_witnesses(args.witnesses, rows)
    print("Hits per seed", sorted(per_seed.items()))
    print(
        "Capped mean ms",
        round(
            1000
            * mean(
                t if t is not None else 1
                for values in per_graph.values()
                for _, t in values
            ),
            3,
        ),
    )
    print("Verified", len(rows), "trials and", events, "improvements")
    print(
        "Coverage",
        sum(c > 0 for c in counts),
        "majority",
        sum(c >= 3 for c in counts),
        "hits",
        sum(counts),
    )
    print("Missed", [name for name, c in zip(run.NAMES, counts) if not c])


if __name__ == "__main__":
    main()
