"""Matched competition with a common external wall clock and one physical core per match."""

import json
import os
import random
import re
import select
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from time import monotonic_ns

from competitors import GRAPHS, INPUT, ROOT, TARGET, WORK, digest
from report import HASH, read_graph

CPUS = (0, 2, 4, 6, 10, 12, 14)
SEEDS = range(101, 106)
BINS = {k: WORK / k for k in ("stable", "chils", "numvc", "fast", "amc")}
BINS["local"] = BINS["chils"]
BINS["rust"] = ROOT / "target/release/cliquefox"
SECONDS = int(os.environ.get("CONTEST_SECONDS", "1"))
if SECONDS < 1:
    raise ValueError("CONTEST_SECONDS must be a positive integer")
NS = 1_000_000_000
LIMIT = SECONDS * NS
OUTPUT = WORK if SECONDS == 1 else WORK / f"{SECONDS}s"


def schedule():
    jobs = [(g, s) for g in sorted(TARGET) for s in SEEDS]
    rng = random.Random(20270102)
    rng.shuffle(jobs)
    # Keep the original randomized orders. Repeat CPU 8's whole queue last
    # on the seven remaining performance cores after unrelated load on CPU 8.
    repeats = []
    for i, (g, s) in enumerate(jobs):
        order = list(BINS)
        rng.shuffle(order)
        cpu = (i % 8) * 2
        if cpu == 8:
            repeats.append((g, s, order))
        else:
            yield cpu, g, s, order
    for i, match in enumerate(repeats):
        yield CPUS[i % len(CPUS)], *match


def command(k, g, seed):
    graph = GRAPHS / (g + ".dimacs")
    s = str(seed)
    budget = str(SECONDS)
    args = {
        "rust": [graph, budget, s, "--threads", "1", "--trace"],
        "stable": [
            "-a",
            "local-search",
            "-i",
            graph,
            "-f",
            "dimacs1992",
            "-s",
            s,
            "-t",
            budget,
            "-v",
            "0",
            "-u",
        ],
        "numvc": [INPUT / (g + ".mis"), budget, s],
        "fast": [INPUT / (g + ".w"), s, budget, "4", "64"],
        "amc": [INPUT / (g + ".b"), s],
    }
    if k in ("local", "chils"):
        args[k] = [
            "-g",
            INPUT / (g + ".graph"),
            "-p",
            "1" if k == "local" else "4",
            "-c",
            "1",
            "-s",
            "0.05",
            "-r",
            s,
            "-t",
            budget,
        ]
    return [BINS[k], *args[k]]


def observe(cmd):
    # Timestamp complete lines at receipt. Parse after stopping the child.
    chunks = []
    start = monotonic_ns()
    with subprocess.Popen(
        cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL
    ) as child:
        try:
            while (remaining := start + LIMIT - monotonic_ns()) > 0:
                if not select.select([child.stdout], [], [], remaining / NS)[0]:
                    break
                data = os.read(child.stdout.fileno(), 65536)
                t = monotonic_ns() - start
                if not data or t > LIMIT:
                    break
                chunks.append((t, data))
            code = child.poll()
            if code is None and monotonic_ns() - start < LIMIT:
                code = child.wait(timeout=1)
        finally:
            if child.poll() is None:
                child.kill()
    if code:
        raise RuntimeError((cmd, code, chunks[-1][1][-300:] if chunks else None))
    return chunks, code is None


def parse(k, line):
    if k == "rust" and line.startswith(b'{"elapsed_s"'):
        event = json.loads(line)
        if event["value"] != len(event["witness"]):
            raise ValueError(event)
        return event["witness"]
    if k == "amc" and b"cliq_siz:" in line:
        size, ids = re.search(rb"cliq_siz: (\d+) .*?clique: \(([0-9,]+)\) seed: \d+", line).groups()
        vertices = [int(v) + 1 for v in ids.split(b",")]
        if int(size) != len(vertices):
            raise ValueError(line)
        return vertices
    if line.startswith(b"found "):
        return list(map(int, line.split()[1:]))
    return []


def trial(k, g, seed):
    chunks, killed = observe(command(k, g, seed))
    partial = b""
    best = []
    times = []
    for t, data in chunks:
        *lines, partial = (partial + data).split(b"\n")
        for line in lines:
            vertices = parse(k, line)
            if len(vertices) > len(best):
                best = vertices
                times.append((t, len(best)))
    if not best and not killed:
        raise ValueError((k, g, seed, chunks[-1][1][-300:] if chunks else None))
    return {
        "graph": g,
        "sha256": HASH[g],
        "solver": k,
        "seed": seed,
        "seconds": SECONDS,
        "killed": killed,
        "times": times,
        "vertices": best,
    }


def check(adj, row):
    mask = 0
    for v in row["vertices"]:
        if type(v) != int or not 1 <= v < len(adj) or mask & ~adj[v] or mask >> v & 1:
            raise ValueError((row["graph"], row["solver"], row["seed"], v))
        mask |= 1 << v
    return mask.bit_count()


def lane(cpu, smoke):
    os.sched_setaffinity(0, {cpu})
    os.environ.update(OMP_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1", MKL_NUM_THREADS="1")
    hashes = {k: digest(path) for k, path in BINS.items()}
    if smoke:
        for g in ("brock200_1", "C4000.5"):
            adj = read_graph(g)
            for k in list(BINS)[CPUS.index(cpu) :: len(CPUS)]:
                row = trial(k, g, 101)
                print(g, k, check(adj, row), row["times"][:1], flush=True)
        return
    for c, g, seed, order in schedule():
        if cpu != c:
            continue
        path = OUTPUT / "raw" / f"{g}-{seed}.jsonl"
        if path.exists():
            continue
        records = []
        for k in order:
            record = trial(k, g, seed)
            record.update(cpu=cpu, binary=hashes[k])
            records.append(json.dumps(record, separators=(",", ":")))
        tmp = path.with_suffix(".tmp")
        tmp.write_text("\n".join(records) + "\n")
        tmp.replace(path)
        print(cpu, g, seed, flush=True)


if __name__ == "__main__":
    if sys.argv[1:] not in (["smoke"], ["run"]):
        sys.exit("usage: compete.py smoke | run")
    (OUTPUT / "raw").mkdir(parents=True, exist_ok=True)
    with ProcessPoolExecutor(len(CPUS)) as pool:
        list(pool.map(lane, CPUS, [sys.argv[1] == "smoke"] * len(CPUS)))
