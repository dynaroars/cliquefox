"""Verify all improvements and summarize final cliques and time to target."""

import csv
import gzip
import io
import json
import math
import sys
from collections import defaultdict
from functools import cache
from statistics import mean, median

from run import GRAPHS, RAW, ROOT, digest, schedule

sys.path.insert(0, str(ROOT.parent))
from study import GRAPHS as CATALOG
from study import HASH, Edges, benchmark

BATCHES = ["short", "repeat", "medium", "long", "four", "focus"]
ARCHIVE = ROOT / "trials.jsonl.gz"


@cache
def load_graph(name):
    path = GRAPHS / (name + ".dimacs")
    if digest(path) != HASH[name]:
        raise ValueError(f"graph changed: {name}")
    return Edges(path)


def check(row):
    name = row["graph"]
    edges = load_graph(name)
    target = int(CATALOG[name]["target"])
    if row["sha256"] != HASH[name] or row["plan"] != "bit-pls":
        raise ValueError((name, "input or algorithm mismatch"))
    stats = row["stats"]
    if row["variant"] and not (
        0 <= stats["pair_changes"] <= stats["ant_samples"]
        and 0 <= stats["changed"] <= stats["ant_samples"]
        and stats["ant_samples"] > 0
    ):
        raise ValueError((name, "invalid ant counters"))
    if row["variant"] < 6 and stats.get("pair_changes", 0):
        raise ValueError((name, "unexpected pair activity"))
    elapsed = row["elapsed"]
    if not math.isfinite(elapsed) or elapsed < row["limit"] - 0.001:
        raise ValueError("unexpected early exit")
    previous, best, hit = 0, 0, None
    for event in row["trace"]:
        t, clique = event["elapsed_s"], event["witness"]
        size = benchmark.verify("clique", edges.n, edges, clique)
        if not (
            previous <= t <= elapsed + 0.000001
            and best < size == event["value"]
            and len(set(clique)) == size <= target
        ):
            raise ValueError(event)
        if size == target and t <= row["limit"]:
            hit = t
        previous, best = t, size
    result = row["final"]
    if (
        result["value"] != best
        or result["status"] != "heuristic"
        or result["vertices"] != sorted(row["trace"][-1]["witness"])
    ):
        raise ValueError(result)
    # Ignore improvements emitted during a deadline check after the cutoff.
    size = max((e["value"] for e in row["trace"] if e["elapsed_s"] <= row["limit"]), default=0)
    return dict(
        graph=name,
        target=target,
        size=size,
        hit=hit,
        time=hit if hit is not None else row["limit"],
        elapsed=elapsed,
        **stats,
    )


def key(row):
    return row["graph"], row["seed"], row["limit"], tuple(row["cpus"]), row["variant"]


def verify(rows, batches):
    requested = {
        (g, seed, limit, tuple(cpus), v): batch
        for batch in batches
        for g, seed, limit, cpus, variants in schedule(batch)
        for v in variants
    }
    actual = {key(r): r for r in rows}
    if len(actual) != len(rows) or actual.keys() != requested.keys():
        raise ValueError(f"wrong or duplicate runs, e.g. {list(actual.keys() ^ requested.keys())[:3]}")
    binaries = {
        kind: {r["binary"] for r in rows if bool(r["variant"]) == kind} for kind in (False, True)
    }
    if any(len(hashes) != 1 for hashes in binaries.values()) or binaries[False] == binaries[True]:
        raise ValueError("build changed or identical")
    values = {k: check(r) for k, r in actual.items()}
    groups = defaultdict(list)
    for k, batch in requested.items():
        g, seed, limit, cpus, v = k
        base = values[g, seed, limit, cpus, 0]
        groups[batch, limit, len(cpus), v].append((base, values[k]))
        if batch in ("short", "repeat"):
            groups["pooled", limit, len(cpus), v].append((base, values[k]))
    return groups


def paired_p(a, b):
    """Exact two-sided binomial test on discordant seed pairs for one fixed graph."""
    n = a + b
    tail = sum(math.comb(n, i) for i in range(min(a, b) + 1))
    return round(min(1.0, 2 * tail / (1 << n)), 5)


def summary(group, pairs):
    batch, seconds, workers, variant = group
    base, runs = zip(*pairs)
    gains = [r["size"] - b["size"] for b, r in pairs]
    both = [(b["hit"], r["hit"]) for b, r in pairs if None not in (b["hit"], r["hit"])]

    def hits(rs):
        return sum(r["hit"] is not None for r in rs)

    def ms(rs):
        return round(1000 * mean(r["time"] for r in rs), 3)

    return {
        "batch": batch,
        "seconds": seconds,
        "workers": workers,
        "variant": f"A{variant}",
        "runs": len(runs),
        "graphs_hit": len({r["graph"] for r in runs if r["hit"] is not None}),
        "baseline_hits": hits(base),
        "hits": hits(runs),
        "both": len(both),
        "paired_p": paired_p(hits(base) - len(both), hits(runs) - len(both))
        if batch == "focus" and variant
        else "",
        "larger": sum(g > 0 for g in gains),
        "equal": gains.count(0),
        "smaller": sum(g < 0 for g in gains),
        "gain": sum(gains),
        "baseline_capped_ms": ms(base),
        "capped_ms": ms(runs),
        "faster_both": sum(b > r for b, r in both),
        "median_ratio": round(median(r / b for b, r in both), 4) if both else "",
        "samples": sum(r.get("ant_samples", 0) for r in runs),
        "changed": sum(r.get("changed", 0) for r in runs),
        "pair_changes": sum(r.get("pair_changes", 0) for r in runs),
    }


def save(path, rows):
    buf = io.StringIO()
    writer = csv.DictWriter(buf, fieldnames=rows[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    if path.exists():
        if path.read_text() != buf.getvalue():
            raise ValueError(f"summary changed: {path}")
    else:
        path.write_text(buf.getvalue())


def main():
    if ARCHIVE.exists():
        with gzip.open(ARCHIVE, "rt") as f:
            rows = [json.loads(line) for line in f]
    else:
        rows = [json.loads(p.read_text()) for p in sorted(RAW.glob("*.json"))]
    groups = verify(rows, BATCHES)
    if not ARCHIVE.exists():
        data = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in rows)
        ARCHIVE.write_bytes(gzip.compress(data.encode(), mtime=0))
    stats = [summary(k, v) for k, v in sorted(groups.items())]
    save(ROOT / "summary.csv", stats)
    print(len(rows), "trials,", sum(len(r["trace"]) for r in rows), "verified improvements")
    for r in stats:
        if r["batch"] == "pooled":
            print(r["workers"], r["variant"], r["hits"], r["capped_ms"])


if __name__ == "__main__":
    main()
