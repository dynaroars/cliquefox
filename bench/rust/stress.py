"""Reproducible CLI stress tests. Check feasibility independently of the search."""

import argparse
import json
import os
import random
import subprocess
import tempfile
from collections import Counter
from itertools import combinations
from pathlib import Path

from proof import check_proof, proof_fields

MODES = ("auto", "fresh", "independent", "cooperative", "adaptive")
SIZES = (0, 1, 2, 3, 7, 16, 31, 32, 33, 63, 64, 65, 95, 127, 128, 129, 191, 192, 193)


def generate(i):
    rng = random.Random(930001 + i)
    n = rng.choice(SIZES) if i % 2 == 0 else rng.randrange(2, 155)
    labels = list(range(1, n + 1))
    rng.shuffle(labels)
    density = rng.choice([0, 0.01, 0.1, 0.4, 0.5, 0.7, 0.8, 0.85, 0.9, 0.98, 1])
    if i % 8 == 1:
        # A planted clique with one vertex per independent group.
        width = rng.choice([4, 7, 8, 15, 16, 23, 31, 32, 33, 40, 41, 64])
        count = rng.randint(8, 12)
        n = width * count
        labels = list(range(1, n + 1))
        if i % 16 == 1:
            rng.shuffle(labels)
        forbidden = {pair for pair in combinations(range(count), 2) if rng.random() < 0.35}
        edges = [
            (labels[x], labels[y])
            for x, y in combinations(range(n), 2)
            if x // width != y // width
            and (
                (x // width, y // width) not in forbidden
                or x % width == y % width == 0
                or rng.random() < 0.5
            )
        ]
    else:
        edges = [e for e in combinations(labels, 2) if rng.random() < density]
    adj = [0] * (n + 1)
    for u, v in edges:
        adj[u] |= 1 << v
        adj[v] |= 1 << u
    if i % 3 == 0 and n:
        edges.extend((v, u) for u, v in edges[:8])
        edges.append((1, 1))
    eol = "\r\n" if i % 3 == 1 else "\n"
    header = f"c random case {i}{eol}p {'edge' if i % 2 else 'col'} {n} {len(edges)}{eol}"
    records = eol.join(f"e {u} {v}" for u, v in edges)
    return (header + records + ("" if i % 5 else eol)).encode(), adj, labels if i % 8 == 1 else None


def check_clique(vs, adj):
    mask = 0
    for v in vs:
        if type(v) is not int or not 1 <= v < len(adj) or mask >> v & 1 or mask & ~adj[v]:
            raise ValueError(vs)
        mask |= 1 << v


def valid(binary, path, i, cpus, exact):
    data, adj, order = generate(i)
    path.write_bytes(data)
    workers = min(cpus, (1, 2, 4, 8, 16)[(i // 5) % 5])
    mode = "auto" if i % 8 == 1 else MODES[i % 5]
    budget = 0 if i % 17 == 0 else 0.01
    seed = 2**64 - 1 if i % 7 == 0 else i
    p = subprocess.run(
        [
            binary,
            path,
            str(budget),
            str(seed),
            "--threads",
            str(workers),
            "--mode",
            mode,
            "--trace",
            "--diagnostics",
            *(["--exact"] if exact else []),
        ],
        timeout=10,
        capture_output=True,
        text=True,
        check=True,
    )
    result = json.loads(p.stdout)
    vs = result["vertices"]
    check_clique(vs, adj)
    check_proof(adj, result, proof_fields(p.stderr.splitlines()).get("proven"), order)
    if (
        result["status"] not in ("heuristic", "optimal")
        or result["vertices"] != sorted(vs)
        or result["value"] != len(vs)
        or set(result.keys()) != {"status", "vertices", "value"}
        or bool(vs) != (len(adj) > 1)
    ):
        raise ValueError(result)
    logs = [json.loads(line) for line in p.stderr.splitlines() if line.startswith("{")]
    # C++ logs one empty witness on a zero-vertex graph. Rust logs no improvement.
    best = -1 if len(adj) == 1 else 0
    previous = []
    ids = set()
    elapsed = 0
    local_best = 0
    for event in logs:
        if "worker" in event:
            ids.add(event["worker"])
            check_clique(event["vertices"], adj)
            local_best = max(local_best, len(event["vertices"]))
            for sample in event["samples"]:
                if sample["phase"] == "swap":
                    check_clique(sample["current"], adj)
        else:
            check_clique(event["witness"], adj)
            if (
                not best < event["value"] == len(event["witness"])
                or not event["elapsed_s"] >= elapsed
            ):
                raise ValueError(event)
            best = event["value"]
            previous = event["witness"]
            elapsed = event["elapsed_s"]
    if sorted(previous) != vs or ids != set(range(workers)) or local_best != len(vs):
        raise ValueError((ids, result, previous, local_best))
    return mode, workers


def invalid(i):
    rng = random.Random(940001 + i)
    n = rng.randint(1, 500)
    junk = rng.choice(
        [b"0", b"-1", b"+", b"1x", b"2147483648", b"9" * 128, b"\xff", b"1.1", str(n + 1).encode()]
    )
    header = f"p edge {n} 1\n".encode()
    choices = [
        header + b"e 1 " + junk,
        header + b"e " + junk + b" 1",
        header + b"e 1\n1",
        header + header,
        header + b"e 1 1 extra",
        b"e 1 2\n" + header,
        b"p edge 2147483648 1\n",
        b"p col 1 -1",
        b"p invalid 2 0",
        b"",
        b"c comment only",
        b"p edge 3",
        b"x " + rng.randbytes(128),
        b"c " + b"x" * 140000 + b"\n" + header + b"e 1 " + junk,
    ]
    return choices[i % len(choices)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--exact", action="store_true")
    parser.add_argument("--cases", type=int, default=1000)
    args = parser.parse_args()
    binary = args.binary.resolve()
    cpus = len(os.sched_getaffinity(0))
    modes, threads = Counter(), Counter()
    with tempfile.TemporaryDirectory() as d:
        path = Path(d) / "case.dimacs"
        for i in range(args.cases):
            try:
                path.write_bytes(invalid(i))
                p = subprocess.run([binary, path, "0"], check=False, capture_output=True, timeout=5)
                if p.returncode != 2 or p.stdout or not p.stderr:
                    raise ValueError((p.returncode, p.stdout, p.stderr))
                mode, workers = valid(binary, path, i, cpus, args.exact)
                modes[mode] += 1
                threads[workers] += 1
            except Exception as exc:
                raise RuntimeError(f"Replay case {i} using generate({i}) or invalid({i})") from exc
    print(f"{args.cases} malformed inputs rejected and {args.cases} randomized cases verified")
    print(dict(modes), dict(threads))


if __name__ == "__main__":
    main()
