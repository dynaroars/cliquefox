"""Instrument temporary copies to compare single-worker states at fixed step counts."""

import csv
import json
import os
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GRAPHS = Path(os.getenv("GRAPHS", ROOT.parent / "npbench/build/graphs")).resolve()
with (ROOT / "docs/results.csv").open() as f:
    NAMES = [r["name"] for r in csv.DictReader(f)]


def replace(path, old, new):
    data = path.read_text()
    if data.count(old) != 1:
        raise ValueError(old)
    path.write_text(data.replace(old, new))


def build(folder, reference=ROOT / "legacy/cliquefox"):
    cpp = folder / "cliquefox.cpp"
    src = folder / "src"
    shutil.copytree(ROOT / "src", src)
    for name in ("cliquefox.cpp", "parallel.hpp"):
        shutil.copy(reference / name, folder)
    replace(src / "rng.rs", "pub struct Rng(", "pub struct Rng(pub ")
    replace(
        cpp,
        "if ((++step_ctr & 31u) == 0) {",
        "if (step_ctr == 64) break;\n if ((++step_ctr & 31u) == 0) {",
    )
    replace(src / "swap.rs", "for iteration in 1usize.. {", "for iteration in 1usize..=64 {")
    for file, marker, condition, exit_code in [
        ("groups/mod.rs", "if (step == 2048u", "step > 8192", "return true"),
        ("triples.rs", "if ((step & 255u) == 0 && stopped())", "step > 2048", "return"),
        (
            "repair.rs",
            "const auto step = static_cast<std::uint32_t>(iteration);",
            "iteration >= n + 4096",
            "return",
        ),
    ]:
        replace(cpp, marker, f"if ({condition}) {exit_code};\n" + marker)
        line = "for iteration in n.. {" if file == "repair.rs" else "for step in 1usize.. {"
        replace(src / file, line, line + f" if {condition} {{ {exit_code}; }}")
    # Hash the complete ordered sequence of elementary vertex changes.
    replace(
        cpp,
        "class CliqueSearch {",
        "class CliqueSearch {\n std::uint64_t history=0; void note(int v){history=history*1000003+v+1;}",
    )
    replace(
        src / "main.rs",
        "mod graph;",
        """mod graph;
thread_local!{static HISTORY:std::cell::Cell<u64>=const{std::cell::Cell::new(0)};}
fn note(v:usize){HISTORY.set(HISTORY.get().wrapping_mul(1000003).wrapping_add(v as u64+1));}""",
    )
    for c, r, cv, rv in [
        (
            "inline void add_fast(int u) {",
            "swap.rs",
            "u",
            "fn add(&mut self, w: &mut Worker, v: usize) {",
        ),
        ("inline void remove_fast(int u) {", "swap.rs", "u", "fn remove(&mut self, v: usize) {"),
        (
            "auto assign_fast = [&](int g, int new_val, int new_cost) {",
            "groups/mod.rs",
            "g*d+new_val",
            "fn assign(&mut self, g: usize, v: usize, cost: usize) {",
        ),
        ("auto flip = [&](int v) {", "triples.rs", "v", "chosen[v] = !chosen[v];"),
        (
            "auto flip = [&](int u, std::uint32_t step) {",
            "repair.rs",
            "u",
            "fn flip(&mut self, u: usize, step: u32) {",
        ),
    ]:
        value = {"groups/mod.rs": "g*self.sys.d+v", "repair.rs": "u"}.get(r, "v")
        replace(cpp, c, c + f" note({cv});")
        replace(src / r, rv, rv + f" crate::note({value});")
    replace(
        cpp,
        "Solution result() {",
        """Solution result() { std::cerr<<"state="<<history;for(auto x:rng_.s)std::cerr<<" "<<x;std::cerr<<"\\n";""",
    )
    replace(
        src / "parallel.rs",
        "search(&mut w);",
        """search(&mut w); eprintln!("state={} {} {} {} {}",crate::HISTORY.get(),w.rng.0[0],w.rng.0[1],w.rng.0[2],w.rng.0[3]);""",
    )
    subprocess.run(
        ["g++", "-std=c++23", "-O3", "-march=native", "-pthread", cpp, "-o", folder / "cpp"], check=True
    )
    subprocess.run(
        ["rustc", "--edition=2024", "-O", "-Ctarget-cpu=native", src / "main.rs", "-o", folder / "rust"],
        check=True,
    )


def replay(folder, name, seed, rust_args=()):
    values = []
    for exe in ("cpp", "rust"):
        p = subprocess.run(
            [folder / exe, GRAPHS / (name + ".dimacs"), "15", str(seed), "--trace",
             *(rust_args if exe == "rust" else ())],
            text=True,
            capture_output=True,
            check=True,
            timeout=20,
        )
        lines = p.stderr.splitlines()
        state = next(s[6:] for s in lines if s.startswith("state="))
        trace = [json.loads(s)["witness"] for s in lines if s.startswith("{")]
        plan = next(s.split()[0][5:] for s in lines if s.startswith("plan="))
        values.append((plan, state, trace, json.loads(p.stdout)))
    a, b = values
    return {
        "graph": name,
        "seed": seed,
        "plan": a[0],
        "same_plan": a[0] == b[0],
        "cpp": a[1],
        "rust": b[1],
        "same_trace": a[2] == b[2],
        "same_result": a[3] == b[3],
    }


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        build(folder)
        with ThreadPoolExecutor(8) as pool:
            rows = list(
                pool.map(
                    lambda pair: replay(folder, *pair), [(g, s) for g in NAMES for s in (720001, 720002)]
                )
            )
    with (ROOT / "bench/rust/replay.csv").open("w") as f:
        writer = csv.DictWriter(f, fieldnames=rows[0], lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    print(
        len(rows),
        "runs",
        sum(r["cpp"] == r["rust"] for r in rows),
        "identical histories and random states",
    )
    errors = [
        (r["graph"], r["seed"], r["plan"])
        for r in rows
        if r["cpp"] != r["rust"] or not all(r[k] for k in ("same_trace", "same_result", "same_plan"))
    ]
    if errors:
        raise SystemExit(f"Replay mismatches: {errors}")
