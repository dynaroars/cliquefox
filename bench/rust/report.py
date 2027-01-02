"""Independently verify the archived traces, graph hashes and matched runs."""

import csv
import gzip
import io
import json
import math
from collections import defaultdict
from concurrent.futures import ProcessPoolExecutor
from statistics import mean, median

from proof import check_proof
from run import BINS, GRAPHS, HERE, RAW, ROOT, SUITES, digest, schedule

ARCHIVE = HERE / "timed.jsonl.gz"
with (ROOT / "docs/results.csv").open() as f:
    TARGET = {r["name"]: int(r["target"]) for r in csv.DictReader(f)}
with (ROOT / "docs/trials.csv").open() as f:
    HASH = {r["graph"]: r["sha256"] for r in csv.DictReader(f)}


def read_graph(name):
    path = GRAPHS / (name + ".dimacs")
    if digest(path) != HASH[name]:
        raise ValueError(name)
    with path.open() as f:
        n = int(next(f).split()[2])
        adj = [0] * (n + 1)
        for line in f:
            _, u, v = line.split()
            u, v = int(u), int(v)
            adj[u] |= 1 << v
            adj[v] |= 1 << u
    return adj


def verify_graph(item):
    name, rows = item
    return verify_rows(name, rows, read_graph(name))


def verify_rows(name, rows, adj):
    n = len(adj) - 1
    for row in rows:
        if row["sha256"] != HASH[name] or not math.isfinite(row["elapsed"]):
            raise ValueError(name)
        previous, best = 0, 0
        for event in row["trace"]:
            clique = event["witness"]
            t = event["elapsed_s"]
            if not (previous <= t <= row["elapsed"] + 0.000001 and best < len(clique) == event["value"]):
                raise ValueError(event)
            mask = 0
            for v in clique:
                if type(v) != int or not 1 <= v <= n or mask & ~adj[v] or mask >> v & 1:
                    raise ValueError((name, clique))
                mask |= 1 << v
            previous, best = t, len(clique)
        answer = row["final"]
        if (
            not best
            or set(answer) != {"status", "value", "vertices"}
            or answer["value"] != best
            or answer["vertices"] != sorted(row["trace"][-1]["witness"])
        ):
            raise ValueError(answer)
        check_proof(adj, answer, row.get("proven"))
    return sum(len(r["trace"]) for r in rows)


def verify(rows, suites=SUITES, bins=BINS):
    expected = {
        (g, s, limit, tuple(cpus), k)
        for suite in suites
        for lane in schedule(*suite)
        for g, s, limit, cpus in lane
        for k in bins
    }
    actual = {(r["graph"], r["seed"], r["seconds"], tuple(r["cpus"]), r["solver"]) for r in rows}
    if expected != actual or len(actual) != len(rows):
        raise ValueError("missing, duplicate or mismatched trials")
    for k in bins:
        hashes = {r["binary"] for r in rows if r["solver"] == k}
        if len(hashes) != 1 or (not ARCHIVE.exists() and hashes != {digest(bins[k])}):
            raise ValueError(k)
    if len({r["binary"] for r in rows}) != len(bins):
        raise ValueError("Duplicate solver binary")
    graphs = defaultdict(list)
    for r in rows:
        graphs[r["graph"]].append(r)
    with ProcessPoolExecutor(8) as pool:
        return sum(pool.map(verify_graph, graphs.items()))


def measure(row):
    cutoff = row["seconds"]
    events = [e for e in row["trace"] if e["elapsed_s"] <= cutoff]
    value = events[-1]["value"] if events else 0
    hit = next((e["elapsed_s"] for e in events if e["value"] >= TARGET[row["graph"]]), None)
    return value, hit


def summary(threads, limit, name, pairs):
    a, b = zip(*pairs)
    cpp, rust = (list(map(measure, rows)) for rows in (a, b))
    both = [(x, y) for (_, x), (_, y) in zip(cpp, rust) if x is not None and y is not None]
    delta = [y - x for (x, _), (y, _) in zip(cpp, rust)]

    def counts(results):
        by_graph = defaultdict(list)
        for row, (_, t) in zip(a, results):
            by_graph[row["graph"]].append(t is not None)
        return (
            sum(sum(hits) for hits in by_graph.values()),
            sum(any(hits) for hits in by_graph.values()),
            sum(2 * sum(hits) > len(hits) for hits in by_graph.values()),
        )

    c_hits, c_any, c_med = counts(cpp)
    r_hits, r_any, r_med = counts(rust)

    def ms(values):
        return round(1000 * mean(t if t is not None else limit for _, t in values), 3)

    return {
        "workers": threads,
        "seconds": limit,
        "graph": name,
        "pairs": len(pairs),
        "cpp_hits": c_hits,
        "rust_hits": r_hits,
        "cpp_any": c_any,
        "rust_any": r_any,
        "cpp_majority": c_med,
        "rust_majority": r_med,
        "rust_larger": sum(v > 0 for v in delta),
        "equal": delta.count(0),
        "cpp_larger": sum(v < 0 for v in delta),
        "gain": sum(delta),
        "cpp_mean_ms": ms(cpp),
        "rust_mean_ms": ms(rust),
        "both": len(both),
        "rust_faster": sum(y < x for x, y in both),
        "median_ratio": round(median(y / x for x, y in both), 5) if both else "",
        "plan_changes": sum(x["plan"] != y["plan"] for x, y in pairs),
    }


def main(suites=SUITES):
    if ARCHIVE.exists():
        with gzip.open(ARCHIVE, "rt") as f:
            rows = [json.loads(line) for line in f]
    else:
        rows = [r for p in sorted(RAW.glob("*.json")) for r in json.loads(p.read_text())]
    count = verify(rows, suites)
    print(len(rows), "trials,", count, "verified improvements")
    for solver in sorted({r["solver"] for r in rows}):
        certified = [r for r in rows if r["solver"] == solver and r.get("proven")]
        if certified:
            print(solver, len(certified), "verified optima on",
                  len({r["graph"] for r in certified}), "graphs")
    data = {(r["graph"], r["seed"], r["solver"]): r for r in rows}
    results = []
    for threads, limit, names, seeds in suites:
        pairs = [(data[g, s, "cpp"], data[g, s, "rust"]) for g in names for s in seeds]
        results.append(summary(threads, limit, "all", pairs))
        print(results[-1])
        if threads == 1 and limit == 1:
            for plan in sorted({a["plan"] for a, _ in pairs}):
                subset = [(a, b) for a, b in pairs if a["plan"] == plan]
                stats = summary(threads, limit, plan, subset)
                print(
                    plan,
                    stats["pairs"],
                    "pairs, mean ms (C++, Rust)",
                    stats["cpp_mean_ms"],
                    stats["rust_mean_ms"],
                )
        for name in names:
            results.append(
                summary(threads, limit, name, [(a, b) for a, b in pairs if a["graph"] == name])
            )
    if not ARCHIVE.exists():
        with ARCHIVE.open("xb") as out, gzip.GzipFile(fileobj=out, mode="wb", mtime=0) as f:
            for row in rows:
                f.write((json.dumps(row, separators=(",", ":")) + "\n").encode())
    path = HERE / "summary.csv"
    buf = io.StringIO()
    writer = csv.DictWriter(buf, fieldnames=results[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows(results)
    if path.exists():
        if path.read_text() != buf.getvalue():
            raise ValueError("summary changed")
    else:
        path.write_text(buf.getvalue())


if __name__ == "__main__":
    main()
