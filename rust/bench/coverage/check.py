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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("workers", type=int, choices=[1, 16])
    parser.add_argument("binary", type=Path)
    parser.add_argument(
        "--original", action="store_true", help="Use the original five serial seeds"
    )
    args = parser.parse_args()
    if not os.environ.get("BENCH_DIR"):
        parser.error("Choose a separate BENCH_DIR for each benchmark.")
    seeds = range(731001, 731006) if args.original else range(850001, 850161, 32)
    if seeds.step < args.workers:
        parser.error("Original seeds would overlap across workers.")
    suite = (args.workers, 1, run.NAMES, seeds)
    bins = {"rust": args.binary.resolve()}
    if not report.ARCHIVE.exists():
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
    if not report.ARCHIVE.exists():
        with gzip.open(report.ARCHIVE, "xt") as f:
            for row in rows:
                f.write(json.dumps(row, separators=(",", ":")) + "\n")
    per_graph = defaultdict(list)
    for row in rows:
        per_graph[row["graph"]].append(report.measure(row))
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
    if path.exists() and buf.getvalue() != path.read_text():
        raise ValueError("scores changed")
    if not path.exists():
        path.write_text(buf.getvalue())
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
