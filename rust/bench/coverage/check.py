"""One second, five seeds, all 121 instances. Reuse the Rust port verifier."""

import csv
import gzip
import io
import json
import sys
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from statistics import mean

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import report
import run

workers = int(sys.argv[1])
if workers not in (1, 16):
    raise SystemExit("Use 1 or 16 workers.")
seeds = range(850001, 850161, 32) if len(sys.argv) < 4 else range(731001, 731006)
if workers > 1 and seeds.step < workers:
    raise SystemExit("Overlapping worker seeds")
suite = (workers, 1, run.NAMES, seeds)
run.BINS.clear()
run.BINS["rust"] = Path(sys.argv[2]).resolve()
run.SUITES[:] = [suite]
if not report.ARCHIVE.exists():
    run.RAW.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(len(run.CPUS)) as pool:
        list(pool.map(run.lane, run.schedule(*suite)))
    rows = [json.loads(path.read_text())[0] for path in sorted(run.RAW.glob("*.json"))]
else:
    with gzip.open(report.ARCHIVE, "rt") as f:
        rows = [json.loads(line) for line in f]
events = report.verify(rows)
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
