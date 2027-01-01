"""Run matched A0–A7 trials on a Linux host. See README for the CPU layout."""

import json
import os
import random
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from functools import cache
from hashlib import sha256
from pathlib import Path

ROOT = Path(__file__).resolve().parent
GRAPHS = Path(os.environ.get("GRAPHS", ROOT.parents[2] / "npbench/build/graphs")).resolve()
RAW = ROOT / "raw"
SHORT = [
    "C4000.5",
    "C2000.5",
    "brock800_1",
    "brock800_2",
    "brock400_3",
    "brock400_4",
    "DSJC1000.5",
    "p_hat1500-1",
]
FAST = list(range(0, 16, 2))
SMALL = list(range(16, 24))


@cache
def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def block(graph, seed, limit, cpus, variants):
    path = GRAPHS / (graph + ".dimacs")
    order = list(variants)
    random.Random(f"{graph}/{seed}/{limit}/{cpus}").shuffle(order)
    for v in order:
        tag = f"{graph}-{seed}-{limit}-{len(cpus)}-A{v}"
        dst = RAW / (tag + ".json")
        if dst.exists():
            continue
        exe = ROOT / ("antfox" if v else "baseline")
        cmd = [
            "taskset",
            "-c",
            ",".join(map(str, cpus)),
            exe,
            path,
            str(limit),
            str(seed),
            "--threads",
            str(len(cpus)),
            "--trace",
        ]
        start = time.monotonic()
        p = subprocess.run(
            cmd,
            env=dict(os.environ, ANTFOX=str(v)),
            text=True,
            capture_output=True,
            timeout=limit + 10,
            check=True,
        )
        elapsed = time.monotonic() - start
        events = [json.loads(line) for line in p.stderr.splitlines() if line.startswith("{")]
        result = json.loads(p.stdout)
        stats = dict(
            re.findall(r"(ant_samples|changed|pair_changes|evaporations|imports)=(\d+)", p.stderr)
        )
        if not events or result["value"] != events[-1]["value"] or (v and not int(stats["ant_samples"])):
            raise ValueError((tag, p.stderr))
        row = {
            "graph": graph,
            "seed": seed,
            "limit": limit,
            "cpus": cpus,
            "variant": v,
            "sha256": digest(path),
            "binary": digest(exe),
            "elapsed": round(elapsed, 6),
            "plan": re.search("plan=([^ ]+)", p.stderr)[1],
            "trace": events,
            "final": result,
            "stats": {k: int(val) for k, val in stats.items()},
        }
        tmp = dst.with_suffix(".tmp")
        tmp.write_text(json.dumps(row))
        tmp.replace(dst)
        print(tag, result["value"], flush=True)


def schedule(batch):
    if batch == "long":
        # Each adjacent pair of variants gets a fresh baseline on the same cores.
        for i in range(4):
            for cpus in (FAST[2 * i : 2 * i + 2], [SMALL[i]]):
                yield "C4000.5", 708301 + i, 60, cpus, [0, 2 * i + 1, 2 * i + 2] if i < 3 else [0, 7]
    elif batch == "medium":
        for i in range(4):
            for cpus in (FAST[2 * i : 2 * i + 2], [SMALL[i]]):
                yield "C2000.5", 708401 + i, 10, cpus, range(8)
    elif batch == "focus":
        # Fresh seeds on the only graph missed in the first single-worker batch.
        for i in range(128):
            yield "C4000.5", 708801 + i, 1, [FAST[i % 8]], [0, 2, 6, 7]
        for i in range(32):
            j = 2 * (i % 2)
            yield "C4000.5", 709101 + 2 * i, 1, SMALL[j : j + 2], [0, 2, 6, 7]
    elif batch == "four":
        # Four simultaneous roles on a disjoint set of cores after the short batch.
        for graph in ["C4000.5", "brock800_3", "brock800_4"]:
            for seed in range(708701, 708705):
                yield graph, seed, 1, SMALL[4:], range(8)
        yield "C4000.5", 708705, 10, SMALL[4:], range(8)
    elif batch in ("short", "repeat"):
        first = 708501 if batch == "short" else 708601
        for i, graph in enumerate(SHORT):
            for seed in range(first, first + 4):
                if batch == "short":
                    cpus = [
                        [20 + (i + seed) % 4],
                        [20 + 2 * ((i + seed) % 2), 21 + 2 * ((i + seed) % 2)],
                    ]
                else:
                    j = (i + seed) % 4
                    cpus = [[SMALL[j]], FAST[2 * j : 2 * j + 2]]
                for cpu in cpus:
                    yield graph, seed, 1, cpu, range(8)
    else:
        raise ValueError(batch)


def lane(blocks):
    for args in blocks:
        block(*args)


if __name__ == "__main__":
    RAW.mkdir(exist_ok=True)
    jobs = list(schedule(sys.argv[1]))
    # Only the short batch reuses the same cores across thread counts.
    for widths in [(1,), (2,)] if sys.argv[1] == "short" else [(1, 2, 4)]:
        groups = {}
        for args in jobs:
            if len(args[3]) in widths:
                groups.setdefault(tuple(args[3]), []).append(args)
        with ThreadPoolExecutor() as pool:
            list(pool.map(lane, groups.values()))
