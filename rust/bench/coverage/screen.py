"""Screen grouped search on Taco before the full paired benchmark."""

import concurrent.futures as cf
import csv
import json
import os
import random
import subprocess
import sys
import threading
from statistics import mean

op = sys.argv[1]
budget = float(sys.argv[2])
seeds = range(int(sys.argv[3]), int(sys.argv[3]) + int(sys.argv[4]))
builds = sys.argv[5:]
with open("docs/results.csv") as input_file:
    names = [
        r
        for r in csv.DictReader(input_file)
        if r["name"].startswith(("frb50", "frb53", "frb56", "frb59"))
    ]
cpus = [*range(0, 16, 2), *range(16, 24)]
if os.getenv("PERF"):
    cpus = cpus[:8]
jobs = [(g, s) for g in names for s in seeds]
random.Random(65021).shuffle(jobs)


def lane(i):
    cpu = cpus[i]
    for g, seed in jobs[i :: len(cpus)]:
        name = g["name"]
        order = builds.copy()
        random.Random(f"{name} {seed}").shuffle(order)
        for b in order:
            p = subprocess.run(
                [
                    "taskset",
                    "-c",
                    str(cpu),
                    "goal/" + b.split(":")[0],
                    "graphs/" + name + ".dimacs",
                    str(budget),
                    str(seed),
                    "--trace",
                ],
                check=True,
                capture_output=True,
                text=True,
                timeout=budget + 5,
                env=dict(os.environ, VARIANT=b.partition(":")[2]),
            )
            trace = [json.loads(x) for x in p.stderr.splitlines() if x.startswith("{")]
            best = max(
                (x for x in trace if x["elapsed_s"] <= budget),
                key=lambda x: x["value"],
                default={"value": 0, "witness": [], "elapsed_s": budget},
            )
            hit = best["value"] >= int(g["target"])
            row = [
                b,
                name,
                seed,
                cpu,
                best["value"],
                int(hit),
                best["elapsed_s"] if hit else budget,
                best["witness"],
            ]
            with lock:
                f.write(json.dumps(row) + "\n")
                f.flush()
                results.append(row)


lock = threading.Lock()
results = []
with open("goal/" + op + ".jsonl", "x") as f, cf.ThreadPoolExecutor(len(cpus)) as pool:
    list(pool.map(lane, range(len(cpus))))
for b in builds:
    rows = [r for r in results if r[0] == b]
    counts = [sum(r[5] for r in rows if r[1] == g["name"]) for g in names]
    print(
        b,
        sum(x > 0 for x in counts),
        sum(counts),
        round(mean(r[6] for r in rows), 4),
        counts,
    )
