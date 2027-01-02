"""Check the release binary on two families with brute-force optima."""

import json
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from itertools import combinations, product
from pathlib import Path

from proof import check_proof, proof_fields

BINARY = Path(__file__).resolve().parents[2] / "target/release/cliquefox"


def optimum(vertices, edges):
    for k in reversed(range(len(vertices) + 1)):
        if any(set(combinations(s, 2)) <= edges for s in combinations(vertices, k)):
            return k


def check(case):
    n, core, edges = case
    # All vertices outside the core are universal. They force the dense plan
    # in the second family and belong to every maximum clique.
    expected = n - core + optimum(range(1, core + 1), edges)
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "graph.dimacs"
        path.write_text(f"p edge {n} {len(edges)}\n" + "".join(f"e {u} {v}\n" for u, v in sorted(edges)))
        result = subprocess.run(
            [BINARY, path, "0.05" if n > core else "0.01", "42"],
            text=True,
            capture_output=True,
            check=True,
            timeout=2,
        )
    answer = json.loads(result.stdout)
    vertices = answer["vertices"]
    adj = [0] * (n + 1)
    for u, v in edges:
        adj[u] |= 1 << v
        adj[v] |= 1 << u
    check_proof(adj, answer, proof_fields(result.stderr.splitlines()).get("proven"))
    if n > core:
        expected_plan = "plan=complete" if len(edges) == n * (n - 1) // 2 else "plan=dense-repair"
        if expected_plan not in result.stderr:
            raise ValueError(result.stderr)
    if not (
        len(vertices) == len(set(vertices)) == answer["value"] == expected
        and all(1 <= v <= n for v in vertices)
        and set(combinations(sorted(vertices), 2)) <= edges
    ):
        raise ValueError((edges, expected, answer))


def family(n, core, optional):
    edges = set(combinations(range(1, n + 1), 2))
    for mask in range(1 << len(optional)):
        yield n, core, edges - {e for i, e in enumerate(optional) if mask >> i & 1}


if __name__ == "__main__":
    with ThreadPoolExecutor(4) as pool:
        for cases in (
            family(5, 5, list(combinations(range(1, 6), 2))),
            family(12, 6, list(product(range(1, 4), range(4, 7)))),
        ):
            print(len(list(pool.map(check, cases))), "verified optima")
