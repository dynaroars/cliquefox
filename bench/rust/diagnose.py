"""Collect or verify four-worker trajectories on hard instances and sparse networks."""

import argparse
import csv
import gzip
import io
import json
import random
import subprocess
import time
from array import array
from itertools import combinations
from pathlib import Path
from statistics import median
from zipfile import ZipFile

from proof import proof_fields, search_bound
from report import GRAPHS, TARGET, digest, read_graph, verify_rows
from run import CPUS, ROOT

HARD = ("C2000.9", "frb100-40", "frb59-26-2", "keller6")
SNAP = ("ca-GrQc", "email-Enron", "p2p-Gnutella31", "soc-Epinions1", "web-Stanford")
NETWORKS = {
    "soc-brightkite": "1d9a2847d5545ba32265f5ddfacb4e445a4ac5374e7ad1c905daa8c565e175b4",
    "socfb-Penn94": "36e3f9b6a9ba3ec5ba78d517c3dc8735d98e5a3392fda23e860bf51a28559647",
}
SEEDS = range(930001, 930161, 32)
CPULIST = ",".join(map(str, CPUS[:4]))


def convert(folder):
    for name, expected in NETWORKS.items():
        archive = folder / "cache" / f"{name}.zip"
        if digest(archive) != expected:
            raise ValueError(archive)
        with ZipFile(archive) as z, z.open(name + ".mtx") as src:
            if next(src).split()[-2:] != [b"pattern", b"symmetric"]:
                raise ValueError(archive)
            n, cols, edges = map(int, next(src).split())
            if n != cols:
                raise ValueError(archive)
            with (folder / "graphs" / f"{name}.dimacs").open("wb") as dst:
                dst.write(f"p edge {n} {edges}\n".encode())
                for line in src:
                    dst.write(b"e " + line)


def jobs(study):
    rng = random.Random(3401)
    if study == "long":
        for name in HARD:
            for seed in SEEDS:
                yield name, seed, "auto", 20
        return
    if study == "exact":
        for name in (*TARGET, *SNAP, *NETWORKS):
            modes = ["auto", "exact"]
            rng.shuffle(modes)
            for mode in modes:
                yield name, 940001, mode, 1 if name in TARGET else 2
        return
    for name in (*HARD, *SNAP, *NETWORKS):
        for seed in SEEDS:
            modes = ["auto"] if name in HARD else ["independent", "cooperative", "adaptive"]
            rng.shuffle(modes)
            for mode in modes:
                yield name, seed, mode, 5 if name in HARD else 2


def graph(folder, name):
    return (GRAPHS if name in TARGET else folder / "graphs") / f"{name}.dimacs"


def measure(binary, path, seed, mode, seconds):
    flags = ["--exact"] if mode == "exact" else ["--mode", mode]
    start = time.monotonic()
    p = subprocess.run(
        [
            "/usr/bin/time",
            "-f",
            "rss=%M",
            "taskset",
            "-c",
            CPULIST,
            binary,
            path,
            str(seconds),
            str(seed),
            *flags,
            "--threads",
            "4",
            "--trace",
            "--diagnostics",
        ],
        text=True,
        capture_output=True,
        check=True,
        timeout=seconds + 15,
    )
    elapsed = time.monotonic() - start
    lines = p.stderr.splitlines()
    events = [json.loads(s) for s in lines if s.startswith("{")]
    info = dict(
        field.split("=", 1)
        for s in lines
        if not s.startswith("{")
        for field in s.split()
        if "=" in field
    )
    return {
        "graph": path.stem,
        "seed": seed,
        "mode": mode,
        "seconds": seconds,
        "cpus": CPULIST,
        "binary": digest(binary),
        "sha256": digest(path),
        "elapsed": elapsed,
        "rss_kib": int(info["rss"]),
        "imports": int(info["imports"]),
        **proof_fields(lines),
        "final": json.loads(p.stdout),
        "trace": [e for e in events if "witness" in e],
        "workers": [e for e in events if "worker" in e],
    }


def read_network(path):
    # Store two 32-bit IDs per edge. Python integer bitsets would use quadratic space.
    with path.open() as f:
        _, _, n, m = next(f).split()
        adj = [array("I") for _ in range(int(n) + 1)]
        count = 0
        for line in f:
            _, x, y = line.split()
            a, b = int(x), int(y)
            if not (0 < a <= int(n) and 0 < b <= int(n) and a != b):
                raise ValueError(line)
            adj[a].append(b)
            adj[b].append(a)
            count += 1
    if count != int(m) or any(len(vs) != len(set(vs)) for vs in adj):
        raise ValueError(path)
    return adj


def core(adj, k):
    degree = list(map(len, adj))
    queue = [v for v in range(1, len(adj)) if degree[v] < k]
    for v in queue:
        for u in adj[v]:
            degree[u] -= 1
            if degree[u] == k - 1:
                queue.append(u)
    return [v for v in range(1, len(adj)) if degree[v] >= k]


def check_network_proof(adj, k, reason):
    remaining = core(adj, k)
    if reason == "core-peeling":
        return not remaining
    if reason != "branch-bound":
        return False
    # Restrict the independent search to the k-core and compact its IDs.
    ids = {v: i for i, v in enumerate(remaining, 1)}
    masks = [0] + [sum(1 << ids[u] for u in adj[v] if u in ids) for v in remaining]
    return search_bound(masks, k)


def verify(name, path, rows):
    sha = digest(path)
    adj = None if name in TARGET else read_network(path)
    records = []
    neighbors = {}
    cores = {}
    for row in rows:
        answer, trace, workers = row["final"], row["trace"], row["workers"]
        if not (
            row["sha256"] == sha
            and row["cpus"] == CPULIST
            and 0 < row["elapsed"] <= row["seconds"] + 15
            and row["rss_kib"] > 0
            and [w["worker"] for w in workers] == list(range(4))
            and answer["value"] == max(len(w["vertices"]) for w in workers)
            and answer["vertices"] == sorted(trace[-1]["witness"])
            and answer["value"] == trace[-1]["value"]
        ):
            raise ValueError((name, row["seed"]))
        if row["mode"] == "independent" and row["imports"]:
            raise ValueError("Unexpected import")
        if adj is None:
            records.append(row)
        else:
            k = trace[0]["value"]
            if k not in cores:
                cores[k] = len(core(adj, k))
            if answer["status"] == "optimal":
                if not check_network_proof(adj, answer["value"], row.get("proven")):
                    raise ValueError("Unverified sparse proof")
            elif answer["status"] != "heuristic" or "proven" in row:
                raise ValueError("Invalid status")
        last, best = 0, 0
        cliques = []
        for e in trace:
            if not (last <= e["elapsed_s"] <= row["elapsed"] and best < e["value"] == len(e["witness"])):
                raise ValueError(e)
            last, best = e["elapsed_s"], e["value"]
            if adj is not None:
                cliques.append(e["witness"])
        for w in workers:
            cliques.append(w["vertices"])
            cliques.extend(s["current"] for s in w["samples"] if s["phase"] == "swap")
        for vs in cliques:
            if not vs:
                continue
            if adj is None:
                records.append(
                    {
                        "sha256": sha,
                        "elapsed": 1,
                        "trace": [{"elapsed_s": 0, "value": len(vs), "witness": vs}],
                        "final": {"status": "heuristic", "vertices": sorted(vs), "value": len(vs)},
                    }
                )
            else:
                if len(set(vs)) != len(vs) or not all(0 < v < len(adj) for v in vs):
                    raise ValueError(vs)
                for v in vs:
                    if v not in neighbors:
                        neighbors[v] = set(adj[v])
                if not all(b in neighbors[a] for a, b in combinations(vs, 2)):
                    raise ValueError(vs)
    if records:
        masks = read_graph(name)
        verify_rows(name, records, masks)
        if name in HARD:
            for r in rows:
                witness = r["final"]["vertices"]
                chosen = sum(1 << v for v in witness)
                width = {"frb100-40": 40, "frb59-26-2": 26}.get(name, 1)
                used = {(v - 1) // width for v in witness}
                # On FRB only unused groups can furnish the next vertex.
                conflicts = [
                    (chosen & ~masks[v]).bit_count()
                    for v in range(1, len(masks))
                    if (v - 1) // width not in used
                ]
                r["blockers"] = min(conflicts, default=None)
    return cores


def summarize(name, mode, rows, cores):
    def at(row, seconds):
        return max((e["value"] for e in row["trace"] if e["elapsed_s"] <= seconds), default=0)

    def overlap(row):
        sets = [set(w["vertices"]) for w in row["workers"]]
        return median(len(a & b) / max(1, len(a | b)) for a, b in combinations(sets, 2))

    sizes = [at(r, r["seconds"]) for r in rows]
    return {
        "graph": name,
        "mode": mode,
        "seconds": rows[0]["seconds"],
        "runs": len(rows),
        "core": median(cores[r["trace"][0]["value"]] for r in rows) if cores else "",
        "at_0.5s": median(at(r, 0.5) for r in rows),
        "at_1s": median(at(r, 1) for r in rows),
        "at_5s": median(at(r, 5) for r in rows) if rows[0]["seconds"] >= 5 else "",
        "min": min(sizes),
        "median": median(sizes),
        "max": max(sizes),
        "target": TARGET.get(name, ""),
        "hits": sum(v >= TARGET[name] for v in sizes) if name in TARGET else "",
        "last_gain_s": round(median(r["trace"][-1]["elapsed_s"] for r in rows), 3),
        "min_blockers": " ".join(str(r["blockers"]) for r in rows) if name in HARD else "",
        "optimal": sum(r["final"]["status"] == "optimal" for r in rows),
        "distinct": median(len({tuple(sorted(w["vertices"])) for w in r["workers"]}) for r in rows),
        "jaccard": round(median(map(overlap, rows)), 3),
        "imports": sum(r["imports"] for r in rows),
        "peak_mib": round(median(r["rss_kib"] for r in rows) / 1024, 1),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--inputs", type=Path, default=ROOT / "target/study")
    parser.add_argument("--run", type=Path)
    parser.add_argument("--study", choices=("diagnostics", "exact", "long"), default="diagnostics")
    args = parser.parse_args()
    stem = args.study
    if stem != "long":
        convert(args.inputs)
    archive = args.out / f"{stem}.jsonl.gz"
    if args.run:
        args.out.mkdir(parents=True, exist_ok=True)
        with gzip.open(archive, "xt") as f:
            for name, seed, mode, seconds in jobs(stem):
                row = measure(args.run, graph(args.inputs, name), seed, mode, seconds)
                print(json.dumps(row, separators=(",", ":")), file=f, flush=True)
                print(name, seed, mode, row["final"]["value"], row["imports"], flush=True)
    with gzip.open(archive, "rt") as f:
        rows = list(map(json.loads, f))
    schedule = [(r["graph"], r["seed"], r["mode"], r["seconds"]) for r in rows]
    binaries = {r["binary"] for r in rows}
    if (
        schedule != list(jobs(stem))
        or len(binaries) != 1
        or (args.run and binaries != {digest(args.run)})
    ):
        raise ValueError("Unexpected schedule or binary")
    results = []
    for name in dict.fromkeys(r["graph"] for r in rows):
        group = [r for r in rows if r["graph"] == name]
        print("Checking", name, flush=True)
        cores = verify(name, graph(args.inputs, name), group)
        for mode in sorted({r["mode"] for r in group}):
            results.append(summarize(name, mode, [r for r in group if r["mode"] == mode], cores))
    text = io.StringIO()
    writer = csv.DictWriter(text, fieldnames=results[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows(results)
    summary = args.out / f"{stem}.csv"
    if not summary.exists():
        summary.write_text(text.getvalue())
    elif summary.read_text() != text.getvalue():
        raise ValueError("Summary changed")
    print(len(rows), "verified runs")


if __name__ == "__main__":
    main()
