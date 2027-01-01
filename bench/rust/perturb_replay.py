"""Check the two ports against the original C++ experiment at 8,192 steps."""

import csv
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import replay
from perturb import FLAGS, GRAPHS

REV = "de121f7"


def source(name):
    return subprocess.check_output(
        ["git", "show", f"{REV}:{name}"], cwd=replay.ROOT, text=True
    )


def check(folder, policy, code):
    reference = folder / "reference"
    reference.mkdir(parents=True)
    cpp = source("cliquefox/cliquefox.cpp")
    (reference / "cliquefox.cpp").write_text(f"#define POLICY {code}\n" + cpp)
    (reference / "parallel.hpp").write_text(source("cliquefox/parallel.hpp"))
    bench = folder.parent / "bench/perturb"
    bench.mkdir(parents=True, exist_ok=True)
    (bench / "policy.hpp").write_text(source("bench/perturb/policy.hpp"))
    table = csv.DictReader(source("bench/perturb/training.csv").splitlines())
    (bench / "actions.hpp").write_text(",".join(r["action"] for r in table))
    replay.build(folder, reference)

    def one(graph):
        row = replay.replay(folder, graph, 963101, FLAGS[policy])
        if row["cpp"] != row["rust"] or not all(
            row[k] for k in ("same_plan", "same_trace", "same_result")
        ):
            raise ValueError(row)

    with ThreadPoolExecutor(4) as pool:
        list(pool.map(one, GRAPHS))
    print(
        policy, len(GRAPHS), "matching histories, RNG states, traces and final cliques"
    )


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        for name, code in (("random", 1), ("offline", 4)):
            check(Path(tmp) / name, name, code)
