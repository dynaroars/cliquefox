"""Longer runs on the five search plans, checked against the input graphs."""

import gzip
import json
import subprocess
import sys
from pathlib import Path
from time import monotonic

from proof import proof_fields
from report import GRAPHS, digest, verify_graph

# Stagger worker counts. These tests check correctness under sustained load.
CASES = [
    ("frb100-40", 4, 300),
    ("C2000.9", 8, 120),
    ("keller6", 16, 60),
    ("MANN_a81", 1, 60),
    ("brock800_1", 4, 60),
    ("C4000.5", 1, 60),
]


def solve(binary, graph, workers, seconds, seed):
    path = GRAPHS / (graph + ".dimacs")
    start = monotonic()
    p = subprocess.run(
        [
            binary,
            path,
            str(seconds),
            str(seed),
            "--threads",
            str(workers),
            "--trace",
            "--diagnostics",
        ],
        capture_output=True,
        text=True,
        check=True,
        timeout=seconds + 15,
    )
    elapsed = monotonic() - start
    lines = p.stderr.splitlines()
    events = [json.loads(x) for x in lines if x.startswith("{")]
    return {
        "graph": graph,
        "seed": seed,
        "workers": workers,
        "seconds": seconds,
        "sha256": digest(path),
        "binary": digest(binary),
        "elapsed": elapsed,
        "plan": next(x.split()[0][5:] for x in lines if x.startswith("plan=")),
        **proof_fields(lines),
        "trace": [e for e in events if "witness" in e],
        "final": json.loads(p.stdout),
        "diagnostics": [e for e in events if "worker" in e],
    }


def check(row):
    name = row["graph"]
    logs = row["diagnostics"]
    if sorted(e["worker"] for e in logs) != list(range(row["workers"])):
        raise ValueError("Missing worker logs")
    if not 0 < row["elapsed"] <= row["seconds"] + 15:
        raise ValueError("Unexpected duration")
    if max(len(e["vertices"]) for e in logs) != row["final"]["value"]:
        raise ValueError("Worker and shared best differ")
    # Workers can stop before publishing a clique. Check each nonempty
    # solution and feasible swap sample with the same edge verifier.
    records = [row]
    for log in logs:
        cliques = [log["vertices"]] + [e["current"] for e in log["samples"] if e["phase"] == "swap"]
        for vs in cliques:
            if vs:
                records.append(
                    {
                        "sha256": row["sha256"],
                        "elapsed": row["elapsed"],
                        "trace": [{"elapsed_s": 0, "value": len(vs), "witness": vs}],
                        "final": {"status": "heuristic", "value": len(vs), "vertices": sorted(vs)},
                    }
                )
    count = verify_graph((name, records))
    print(
        name,
        row["plan"],
        row["workers"],
        row["seconds"],
        round(row["elapsed"], 3),
        row["final"]["value"],
        count,
        flush=True,
    )


def main():
    out = Path(sys.argv[1])
    if len(sys.argv) == 3:
        binary = Path(sys.argv[2]).resolve()
        with gzip.open(out, "xt") as f:
            for i, case in enumerate(CASES):
                row = solve(binary, *case, 920001 + i * 32)
                check(row)
                f.write(json.dumps(row, separators=(",", ":")) + "\n")
                f.flush()
    else:
        with gzip.open(out, "rt") as f:
            rows = list(map(json.loads, f))
        expected = [(*case, 920001 + i * 32) for i, case in enumerate(CASES)]
        actual = [(r["graph"], r["workers"], r["seconds"], r["seed"]) for r in rows]
        if actual != expected or len({r["binary"] for r in rows}) != 1:
            raise ValueError("Unexpected run list, seed or binary")
        for row in rows:
            check(row)


if __name__ == "__main__":
    main()
