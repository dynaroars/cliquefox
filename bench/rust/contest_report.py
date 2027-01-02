"""Validate the single-core tournament and reproduce the per-graph summary."""

import csv
import gzip
import io
import json
import sys
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from statistics import median

from compete import (
    BINS,
    HASH,
    LIMIT,
    OUTPUT,
    ROOT,
    SECONDS,
    SEEDS,
    TARGET,
    check,
    digest,
    read_graph,
    schedule,
)

ARCHIVE = Path(__file__).resolve().parent / "external"
if SECONDS != 1:
    ARCHIVE /= f"{SECONDS}s"
SOLVERS = ("rust", "numvc", "chils", "local", "stable", "fast", "amc")
with (ROOT / "docs/results.csv").open() as f:
    META = {row["name"]: row for row in csv.DictReader(f)}


def verify_graph(item):
    g, rows = item
    adj = read_graph(g)
    for r in rows:
        size = check(adj, r)
        if size > TARGET[g] and META[g]["status"] == "proven-optimum":
            raise ValueError(f"{g} exceeds proven optimum")
        previous = value = 0
        for t, v in r["times"]:
            if type(t) is not int or type(v) is not int or not (previous <= t <= LIMIT and value < v):
                raise ValueError((g, t, v))
            previous, value = t, v
        if value != size or (not value and not r["killed"]):
            raise ValueError((g, size, value))
    return sum(bool(r["vertices"]) for r in rows)


def verify(rows, binaries=None):
    expected = [(c, g, s, k) for c, g, s, order in schedule() for k in order]
    if [(r["cpu"], r["graph"], r["seed"], r["solver"]) for r in rows] != expected:
        raise ValueError("missing, duplicated or out-of-order trial")
    hashes = {} if binaries is None else {p: digest(p) for p in set(binaries.values())}
    groups = defaultdict(list)
    for r in rows:
        g = r["graph"]
        # The original one-second archive predates the per-trial budget field.
        if r.get("seconds", 1) != SECONDS:
            raise ValueError(f"Wrong time budget for {g}")
        path = BINS[r["solver"]]
        if r["sha256"] != HASH[g] or r["binary"] != hashes.setdefault(path, r["binary"]):
            raise ValueError((g, path))
        groups[g].append(r)
    if len(set(hashes.values())) != len(set(BINS.values())):
        raise ValueError("duplicate binary")
    with ProcessPoolExecutor(8) as pool:
        verified = sum(pool.map(verify_graph, groups.items()))
    print(f"{len(rows)} trials, {verified} verified cliques, {len(rows) - verified} without a report")


def report(rows):
    values = defaultdict(list)
    for r in rows:
        values[r["graph"], r["solver"]].append(len(r["vertices"]))
    out = io.StringIO()
    writer = csv.writer(out, lineterminator="\n")
    writer.writerow(
        [
            "graph",
            "family",
            "status",
            "target",
            *SOLVERS,
            *(k + "_hits" for k in SOLVERS),
            *(k + "_empty" for k in SOLVERS),
        ]
    )
    results = {}
    for g, target in TARGET.items():
        scores = [values[g, k] for k in SOLVERS]
        medians = list(map(median, scores))
        results[g] = dict(zip(SOLVERS, medians, strict=True))
        writer.writerow(
            [
                g,
                META[g]["family"],
                META[g]["status"],
                target,
                *medians,
                *(sum(v >= target for v in group) for group in scores),
                *(group.count(0) for group in scores),
            ]
        )
    complete = {g for g in TARGET if all(min(values[g, k]) > 0 for k in SOLVERS)}
    print(f"All configurations returned cliques on every seed for {len(complete)} graphs")
    print("solver   majority  once  all5  hits  empty  proven  complete  Rust W/T/L (median size)")
    for k in SOLVERS:
        hits = {g: sum(v >= t for v in values[g, k]) for g, t in TARGET.items()}
        diff = [r["rust"] - r[k] for r in results.values()]
        proven = sum(h >= 3 and META[g]["status"] == "proven-optimum" for g, h in hits.items())
        print(
            f"{k:8} {sum(h >= 3 for h in hits.values()):8} {sum(h > 0 for h in hits.values()):5}"
            f" {sum(h == len(SEEDS) for h in hits.values()):5} {sum(hits.values()):5}"
            f" {sum(values[g, k].count(0) for g in TARGET):6} {proven:7}"
            f" {sum(hits[g] >= 3 for g in complete):9}"
            f"  {sum(d > 0 for d in diff)}/{diff.count(0)}/{sum(d < 0 for d in diff)}"
        )
    print(
        "Rust ties or beats every competing median on",
        sum(r["rust"] == max(r.values()) for r in results.values()),
        "graphs",
    )
    for g, r in results.items():
        if r["rust"] < TARGET[g] or r["rust"] < max(r.values()):
            print(g, TARGET[g], *r.values())
    return out.getvalue()


def main():
    if sys.argv[1:] == ["collect"]:
        rows = []
        for _, g, s, _ in schedule():
            path = OUTPUT / "raw" / f"{g}-{s}.jsonl"
            rows.extend(map(json.loads, path.read_text().splitlines()))
        verify(rows, BINS)
        summary = report(rows)
        data = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows)
        (OUTPUT / "timed.jsonl.gz").write_bytes(gzip.compress(data.encode(), mtime=0))
        (OUTPUT / "summary.csv").write_text(summary)
    elif not sys.argv[1:]:
        with gzip.open(ARCHIVE / "timed.jsonl.gz", "rt") as f:
            rows = list(map(json.loads, f))
        verify(rows)
        if report(rows) != (ARCHIVE / "summary.csv").read_text():
            raise ValueError("archived summary differs")
    else:
        sys.exit("usage: contest_report.py [collect]")


if __name__ == "__main__":
    main()
