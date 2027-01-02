#import "@preview/cetz:0.4.2": canvas, draw
#set document(
  author: "ThanhVu Nguyen",
  title: "CliqueFox: Structure-Aware Local Search for Maximum Clique",
  keywords: ("maximum clique", "local search", "structural detection", "SIMD", "benchmarking"),
)
#set page(
  paper: "us-letter",
  margin: (top: 1in, bottom: 1in, left: 1in, right: 1in),
  numbering: "1",
  number-align: center,
)
#set text(font: "Liberation Serif", size: 11pt, lang: "en")
#set par(justify: true, leading: 0.55em, spacing: 0.88em)
#set heading(numbering: "1.", supplement: [§])
#show heading: set block(above: 1.1em, below: 0.6em)
#show ref: it => {
  let e = it.element
  if e != none and e.func() == heading {
    link(e.location(), [§#numbering("1.1", ..counter(heading).at(e.location()))])
  } else {
    it
  }
}
#show raw: set text(font: "Liberation Mono", size: 0.84em)
#show figure.where(kind: table): set figure(supplement: [Tab.])
#show figure.where(kind: table): set figure.caption(position: top)
#show figure.where(kind: "algorithm"): set figure(supplement: [Alg.])
#show figure.where(kind: "algorithm"): set figure.caption(position: top)
#show figure.where(kind: image): set figure(supplement: [Fig.])
#show figure.caption: set text(size: 9.5pt)
#show figure.caption: set par(justify: false)
#set figure(gap: 0.5em)
#show figure: set block(above: 0.85em, below: 0.85em)
#show table: set text(size: 8.8pt)
#show table: set par(justify: false, leading: 0.36em)
#set table(stroke: none, inset: (x: 4pt, y: 2.6pt))
#show bibliography: set text(size: 9pt)
#show bibliography: set par(leading: 0.40em, spacing: 0.45em)

#let toprule = table.hline(stroke: 0.08em)
#let midrule = table.hline(stroke: 0.05em)
#let botrule = table.hline(stroke: 0.08em)
#let paragraph(title, body) = {
  text(weight: "bold")[#highlight(fill: gray.lighten(70%))[#title] ]
  body
}
#let tl(name) = smallcaps(name)
#let fox = tl("CliqueFox")
#let numvc = tl("NuMVC")
#let fastw = tl("FastWClq")
#let amc = tl("AMC")
#let np = tl("NPBench")

#let algline(num, indent, body) = {
  grid(
    columns: (1.5em, 1fr),
    column-gutter: 0.4em,
    align(right, text(size: 8.5pt, fill: luma(95))[#num]),
    pad(left: indent * 1.1em, body),
  )
}

#align(center)[
  #text(size: 1.4em, weight: "bold")[CliqueFox: Structure-Aware Local Search for Maximum Clique]
  #v(4pt)
  #text(size: 1.0em)[ThanhVu Nguyen]
  #v(2pt)
  #text(size: 0.9em, fill: luma(80))[January 2027]
]
#v(6pt)

#paragraph[Abstract][
Finding a largest clique in a graph is a classic hard problem whose benchmarks vary sharply in structure.
Because partitioned constraint graphs, triangle-structured graphs, planted-clique graphs, and dense graphs without those patterns stress different search neighborhoods, one local-search strategy rarely works evenly everywhere.
We present #fox, a structure-aware heuristic solver that profiles each graph, detects tractable patterns directly from its edges, and dispatches a matching search or exact procedure while checking solution validity across fallbacks.

Across 121 benchmark graphs at one second with one worker, #fox matches 104 targets by median versus 79 for #numvc and 53 for #fastw.
Single-change ablations show which choices actually help: on `frb100-40`, e.g., disabling partition detection lowers the one-second median from 95 to 89.
On 14 hard partitioned graphs missed at one second, extending the budget from one to ten seconds lifts #fox from 50 to 215 target hits out of 420 trials, outpacing all compared baselines.
// In a 2,420-pair comparison across 1, 4, 8, and 16 workers on a 16-core host, our dependency-free Rust implementation matches the frozen C++ reference in solution quality (2,188 versus 2,184 target hits), reaches targets 17.7% faster by median among shared hits, and solves 118 of 121 graphs at least once in one second with 16 workers.
In 2,420 matched one-second trials, the original Rust port reaches 2,188 targets versus 2,184 for C++.
Among shared hits, the median paired reduction in time to target is 17.7%.
With 16 workers, Rust reaches 118 of 121 targets at least once.
]

= Introduction <sec:intro>
Finding a largest clique in an undirected graph is a classic NP-hard problem~@karp that remains hard to approximate within $n^(1 - epsilon)$ in the worst case~@zuckj.
Exact branch-and-bound solvers prove optimality on many sparse and moderately dense graphs~@tomita @clisat.
However, large dense benchmarks from DIMACS~@dimacs and BHOSLIB~@bhos still challenge exact search under tight time budgets.
Under short wall-clock limits, stochastic local search (SLS) heuristics seek a large feasible clique and return an explicit vertex witness that an external checker can verify directly.

In practice, benchmark families exhibit distinct structural properties.
For example, a `frb` graph encodes a random constraint satisfaction problem in which $G$ partitions into fixed-width independent vertex groups, with inter-group nonedges representing forbidden value pairs~@xx.
On such graphs, an unweighted group-level min-conflicts move~@rosin operates directly on the partition structure rather than generic single-vertex swaps.
By contrast, the larger `MANN_a` instances (`MANN_a45` and `MANN_a81`, both with density above 0.99, whereas `MANN_a9` has density 0.927) have a complement built from disjoint degree-3 triangles anchored to a small independent core, whereas `brock` graphs camouflage a planted clique with ordinary vertex degrees and anomalously low external two-hop overlap relative to neighbor degrees.
Meanwhile, other dense graphs (e.g., random `C2000.9` and algebraic `keller6`) trigger none of these specialized detectors and rely on dynamic conflict weighting and flip throughput~@numvc.

To handle this structural diversity without hiding behavior behind an opaque ensemble, we developed #fox~@fox.
// We evaluate frozen C++ revision `2d28777` in our broad external comparisons and ablations, and we validate our current dependency-free Rust 2024 default implementation (`src/`) against the frozen C++23 reference (`legacy/cliquefox/`, `e233438`).
// #fox pairs fast zero-copy DIMACS ingestion and deterministic structural detectors with five specialized search engines guarded by explicit witness and overflow invariants.
We use frozen C++ revision `2d28777` for comparisons with other solvers and for ablations.
We compare the Rust 2024 port (`0d34968`) with the C++23 reference (`e233438`) and repeat the comparison after adding sparse search and optimality reporting.
The five search plans in the original study operate on bitsets.
The current Rust solver also stores sparse graphs as adjacency lists and can reduce them to smaller cores before search.
Rather than assuming every added mechanism helps equally, we isolate individual components through 30-seed single-change ablations (`docs/frontier.csv`).
Those ablations confirm clear gains from partition detection and SIMD cost updates on `frb`, Steiner-triple reduction on `MANN_a`, exact bipartite matching on `hamming`, and two-for-one swaps on `brock400_1` and `C4000.5`, while showing that `brock400_1` benefits primarily from plan selection whereas `brock800_1` depends on the low-overlap vertex ranking itself, and that exact small-cover extraction and two-step rescue produce no measurable one-second change on the tested `frb` graphs.
We make no state-of-the-art claim across all solvers or budgets, and we explicitly report remaining misses, negative search experiments, and host constraints.

In this paper, we make five contributions:
(i) we present the architecture and five specialized search engines of #fox, detailing our structural detectors, L1-resident SIMD grouped search, Steiner-triple reduction, bit-parallel overlap-guided local search, flat-CSR repair, and exact sparse bipartite matching (@sec:overview and @sec:engines);
(ii) we formalize seven correctness invariants protecting witness integrity across fallbacks, bit-packed SIMD updates, exact sub-procedures, and deadlines, backed by regression, stress, enumeration, and step-level replay checks (@sec:invariants);
(iii) we evaluate frozen #fox (`2d28777`) across 121 #np graphs via 2,420 timed one-second trials (plus 30 separate native #amc trials) against saved #numvc, #fastw, and #amc baselines (`docs/results.csv`, `docs/trials.csv`; @sec:method and @sec:compare);
(iv) we isolate which structural choices measurably help via 1,440 single-change ablation trials and 510 label-shuffle trials (`docs/frontier.csv`), and compare #fox at 1.0~s and 10.0~s against LibMVC-#numvc, Rosin's ULSA, and our reimplementation of published ULSA+ repair operators across the 17 selected missed graphs (`paper/data/compare.csv`; @sec:ablate and @sec:compare10); and
// (v) we validate our default Rust 2024 port against the frozen C++23 reference across 2,420 matched one-second pairs at 1, 4, 8, and 16 workers on a 16-core host, reaching 118 of 121 targets in one second while documenting two negative grouped-search experiments (`bench/rust/validation/`; @sec:rust).
(v) we compare Rust with the C++23 reference at 1, 4, 8, and 16 workers, report two negative grouped-search experiments, and check the upper bounds behind optimality claims (@sec:rust).

= Problem Setting and System Overview <sec:overview>
Let $G = (V, E)$ be a simple undirected graph with $n = |V|$ vertices and $m = |E|$ edges.
A *clique* $C subset.eq V$ is a set of pairwise adjacent vertices, and the *clique number* $omega(G)$ is the cardinality of a largest clique in $G$.
Equivalently, let $overline(G) = (V, overline(E))$ denote the complement graph with $m_"comp" = binom(n, 2) - m$ nonedges, $alpha(overline(G))$ its independence number, and $tau(overline(G))$ its minimum vertex-cover size.
A subset $C subset.eq V$ is a clique in $G$ if and only if $C$ is an independent set in $overline(G)$, and $V without C$ is then a vertex cover of $overline(G)$.
Thus,
$ omega(G) = alpha(overline(G)) = n - tau(overline(G)). $
In simpler terms, we can search directly for mutually adjacent vertices in $G$, minimize violated nonedges inside a partitioned vertex selection of $G$, or maintain a near-feasible vertex cover of $overline(G)$ and extract its complement.
Whenever #fox outputs a candidate clique $C$, an external verifier checks in $O(|C|^2)$ time that all vertices are distinct, lie in $1..n$, and form a complete subgraph.

#figure(
  placement: auto,
  canvas(length: 0.90cm, {
    import draw: *
    set-style(stroke: 0.75pt + black)

    let boxnode(p, w, h, title, sub, fillcol: white, dashed: false) = {
      let st = if dashed { (paint: black, thickness: 0.75pt, dash: "dashed") } else { 0.75pt + black }
      rect((p.at(0) - w / 2, p.at(1) - h / 2), (p.at(0) + w / 2, p.at(1) + h / 2), fill: fillcol, stroke: st)
      if sub == none {
        content(p, text(size: 8.8pt, weight: "bold")[#title])
      } else {
        content((p.at(0), p.at(1) + 0.19), text(size: 8.8pt, weight: "bold")[#title])
        content((p.at(0), p.at(1) - 0.21), text(size: 7.8pt, fill: luma(45))[#sub])
      }
    }

    // Top row: Input -> Profile -> Detectors
//     boxnode((1.35, 5.15), 2.5, 1.05, [DIMACS Input], [`mmap` / `FILE*`], fillcol: luma(246))
    boxnode((1.35, 5.15), 2.5, 1.05, [DIMACS Input], [bitset input], fillcol: luma(246))
    boxnode((5.65, 5.15), 4.0, 1.05, [Graph Profile], [$n$, $rho$, degree CV, $m_"comp"$], fillcol: luma(246))
    boxnode((11.45, 5.15), 5.0, 1.05, [Structural Detectors (`auto`)], [triples, groups, `overlap_rank`], fillcol: rgb("#eaf1fb"))

    line((2.6, 5.15), (3.65, 5.15), mark: (end: ">", fill: black))
    line((7.65, 5.15), (8.95, 5.15), mark: (end: ">", fill: black))

    // Spine distributing to 5 execution plans
    line((11.45, 4.625), (11.45, 3.95))
    line((1.4, 3.95), (14.4, 3.95))
    for x in (1.4, 4.65, 7.9, 11.15, 14.4) {
      line((x, 3.95), (x, 3.4), mark: (end: ">", fill: black))
    }

    // Five execution plans
    boxnode((1.4, 2.75), 2.55, 1.25, [`triples`], [Steiner core tabu], fillcol: rgb("#eaf1fb"))
    boxnode((4.65, 2.75), 2.85, 1.25, [`grouped`], [SIMD ULSA + MVC], fillcol: rgb("#eaf1fb"))
    boxnode((7.9, 2.75), 2.9, 1.25, [`dense-repair`], [CSR repair / König], fillcol: white)
    boxnode((11.15, 2.75), 2.9, 1.25, [`hybrid-repair`], [Bit-PLS + CSR], fillcol: white)
    boxnode((14.4, 2.75), 2.65, 1.25, [`bit-pls`], [Bit-parallel PLS], fillcol: white)

    // Output lines to shared incumbent rail
    for x in (1.4, 4.3, 7.9, 11.5, 14.4) {
      line((x, 2.125), (x, 0.72))
    }
    line((1.4, 0.72), (14.4, 0.72))
    line((7.9, 0.72), (7.9, 0.30), mark: (end: ">", fill: black))

    // Dashed fallback from grouped to solve engines with opaque label pill
    line((5.05, 2.125), (5.05, 1.38), stroke: (paint: black, thickness: 0.75pt, dash: "dashed"))
    line((5.05, 1.38), (10.75, 1.38), stroke: (paint: black, thickness: 0.75pt, dash: "dashed"))
    line((10.75, 1.38), (10.75, 2.125), stroke: (paint: black, thickness: 0.75pt, dash: "dashed"), mark: (end: ">", fill: black))
    rect((5.35, 1.15), (10.45, 1.61), fill: white, stroke: none)
    content((7.9, 1.38), text(size: 7.6pt)[fallback at step 2,048 (preserving `best_`)])

//     boxnode((7.9, -0.25), 10.2, 1.05, [Shared `Incumbent` and Witness Output], [Verified 1-indexed JSON (`status:"heuristic"`, `value`, `vertices`)], fillcol: luma(246))
    boxnode((7.9, -0.25), 10.2, 1.05, [Shared `Incumbent` and Witness Output], [JSON with `status`, `value`, and one-based `vertices`], fillcol: luma(246))
  }),
  kind: image,
//   caption: [Architecture and dispatch pipeline of #fox. Zero-copy parsing computes graph statistics and invokes bounded structural detectors (shaded) to route each graph to one of five execution plans. The dashed path shows the safe fallback from grouped search to general search when a partition assignment triggers the step-2,048 guard.],
  caption: [The five plans used on the 121 benchmark graphs.
    The dashed path preserves the best clique when grouped search falls back at step 2,048.],
) <fig:arch>

// @fig:arch summarizes the #fox architecture.
// Every invocation reads a DIMACS graph, writes one profile summary line to standard error in automatic mode (`plan=<name> edges=<m> density=<rho> degree_cv=<cv> profile_us=<us>`), and prints a single JSON object to standard output containing `"status":"heuristic"`, `"value"`, and the sorted 1-indexed `"vertices"` list.
// Notably, #fox always emits `"status":"heuristic"` in stdout JSON, even when an internal sub-procedure proves optimality and calls `mark_solved()` to terminate early.
// To illustrate the end-to-end interface using archived trials in `docs/trials.csv`, consider the 1,534-vertex BHOSLIB instance `frb59-26-5` ($m = "1,049,829"$, $rho = 0.893$) run for 1.0~s with seed 101 (abbreviated JSON output below, omitting 53 middle vertices):
@fig:arch shows how #fox selects a search plan on the benchmark graphs.
In automatic mode, #fox writes the plan and graph statistics to standard error.
The JSON answer gives the clique size in `value` and the sorted, one-based vertex IDs in `vertices`.
Current Rust builds report `"status":"optimal"` when they establish a matching upper bound and print `proven=<reason>` on standard error.
All other answers carry `"status":"heuristic"`.

The archived C++ runs use the heuristic label even when a worker establishes optimality.
For example, consider the 1,534-vertex BHOSLIB graph `frb59-26-5` ($m = "1,049,829"$, $rho = 0.893$).
The following abbreviated record omits 53 vertices from the run with seed 101 in `docs/trials.csv`.
```text
{"status":"heuristic","value":59,"vertices":[1,40,56,87,...,1495,1511]}
```
Because $n = 1534 <= 4096$ and $rho >= 0.50$, `Groups::detect` checks whether $G$ partitions into uniform independent sets, identifies 59 groups of width 26, and dispatches `plan=grouped`.
// In `docs/trials.csv`, seed 101 returns this verified 59-clique in 0.2296~s after marking the incumbent solved.
The run finds this 59-clique in 0.2296~s.
The 59 independent groups give an upper bound of 59, so the Rust solver can certify the same result with `proven=partition`.

By contrast, on the planted-clique graph `brock800_4` ($n = 800$, $m = "207,643"$, $rho = 0.650$), neither Steiner triples nor a uniform independent-set partition exists.
Accordingly, #fox calls `overlap_rank` with a cutoff of one-eighth of the remaining budget, ranks vertices with anomalously low common-neighbor overlap relative to neighbor degrees first, and dispatches `plan=bit-pls`.
In `docs/trials.csv`, seed 101 returns the verified 26-clique `[8,17,112,...,714]` (abbreviated from 26 vertices) in 1.0040~s, matching the target 26 across all five archived seeds.
On dense graphs without these patterns (e.g., `C1000.9` with $n = 1000$, $m = "450,079"$, $rho = 0.901$), #fox bypasses swap search and selects `plan=dense-repair`.

= Structure-Aware Search Engines <sec:engines>
// @alg:dispatch formalizes the top-level dispatch and worker execution shared by frozen C++ `2d28777` (preserved in `legacy/cliquefox/cliquefox.cpp` at `e233438`) and the current Rust implementation (`src/main.rs`).
@alg:dispatch describes the bitset search used in the 121-graph study.
The current Rust solver first handles empty, edgeless, and complete graphs directly and selects storage as described in @sec:detect.
Given a DIMACS file, wall-clock budget $T$, seed $s$, and thread count $p$, #fox ingests the graph and computes degree statistics (lines 1--4).
In automatic mode, it runs three bounded structural detectors in priority order (lines 5--9): Steiner-triple reduction (`triples`), independent-group partition recovery (`grouped`), and two-hop overlap ranking (`overlap_rank`).
If no detector fires on a medium-density regular graph with at most 300,000 complement edges, lines 10--11 promote the instance into `hybrid-repair` so CSR repair complements bit-parallel swaps.
// Each worker $i$ then runs its assigned sub-engine under the shared `Incumbent` and `Exchange` coordinator (lines 12--20), returning the largest verified clique found before the deadline.
Workers share a deadline and publish improving cliques to a common incumbent (lines 12--20).
The solver returns the best available clique when the workers stop.
We count only improvements within the budget when scoring a timed run.

#figure(
  placement: auto,
  block(
    width: 100%,
    inset: (y: 5pt, x: 4pt),
    stroke: (top: 0.08em + black, bottom: 0.08em + black),
    align(left)[
      #set text(size: 9pt)
      #set par(justify: false, leading: 0.42em)
      #algline(1, 0)[*Input:* DIMACS path $P$, time budget $T$, seed $s$, threads $p$, mode $M$]
//       #algline(2, 0)[$G <- "read_graph"(P)$; $t_"end" <- "now"() + T$; compute $(n, m, rho, "cv", overline(d), m_"comp")$]
      #algline(2, 0)[$t_"end" <- "now"() + T$, $G <- "read_graph"(P)$; compute $(n, m, rho, "cv", overline(d), m_"comp")$]
      #algline(3, 0)[$"repair_primary" <- n <= 4096 and (rho >= 0.85 or (rho >= 0.70 and "cv" >= 0.15) or (rho >= 0.80 and overline(d) <= 400))$]
      #algline(4, 0)[$"hybrid_dense" <- not "repair_primary" and n <= 4096 and rho >= 0.80$]
      #algline(5, 0)[*if* $M = "Auto"$ *then*]
      #algline(6, 1)[$"reduced" <- (n <= 4096 and rho > 0.90 and "triples.detect"(G))$]
      #algline(7, 1)[*if* $not "reduced" and rho >= 0.50 and n <= 4096$ *then* $"groups.detect"(G, t_"end")$]
      #algline(8, 1)[*if* $not "reduced" and "groups.width" = 0 and 128 <= n <= 2048 and 0.40 <= rho <= 0.80 and "cv" < 0.20$ *then*]
      #algline(9, 2)[$"overlap" <- "overlap_rank"(G, "now"() + (t_"end" - "now"()) / 8)$]
      #algline(10, 1)[*if* $not "reduced" and "groups.width" = 0 and not "repair_primary" and not "hybrid_dense" and "overlap" = emptyset$ *then*]
      #algline(11, 2)[*if* $n <= 4096 and rho >= 0.40 and "cv" < 0.20 and m_"comp" <= 300000$ *then* $"hybrid_dense" <- "true"$]
      #algline(12, 0)[*parallel for* worker $i in {0, dots, p - 1}$ with seed $s + i$ *do*]
      #algline(13, 1)[*if* $"reduced"$ *then* run $"triples_search"(G, "triples", t_"end")$]
      #algline(14, 1)[*else if* $"groups.width" > 0$ *and* $"grouped_simd"(G, "groups", t_"end")$ *then* *continue*]
      #algline(15, 1)[*else*]
      #algline(16, 2)[$"fresh" <- (M = "Fresh") or (M = "Auto" and "groups.width" = 0 and i > 0 and i + 1 = p)$]
      #algline(17, 2)[$"repair_worker" <- (p = 1) or (M = "Auto" and p = 2) or (i = 1) or (i mod 4 = 2)$]
//       #algline(18, 2)[$"use_repair" <- "repair_primary" or ("hybrid_dense" and "repair_worker")$]
      #algline(18, 2)[$"use_repair" <- not "fresh" and ("repair_primary" or ("hybrid_dense" and "repair_worker"))$]
      #algline(19, 2)[run $"solve"(G, i, "use_repair", "fresh", rho, "overlap", t_"end")$ #h(0.6em) #text(fill: luma(95))[\/\/ `bit_pls` and/or `repair_csr`]]
      #algline(20, 0)[*return* sorted 1-indexed witness from shared `Incumbent`]
    ],
  ),
  kind: "algorithm",
//   caption: [Top-level structure-aware dispatch and portfolio execution in #fox. Structural detection runs once before launching workers (lines 5--11), and each worker executes its assigned sub-engine under a shared deadline and incumbent (lines 12--20).],
  caption: [Bitset search in #fox.
//    Workers share one structural analysis (lines 5--11), deadline, and incumbent (lines 12--20).],
    Workers share the graph profile, deadline, and incumbent.],
) <alg:dispatch>

// == Zero-Copy DIMACS Ingestion and Profiling <sec:detect>
// To avoid line-by-line stream parsing overhead on dense multi-million-edge DIMACS files, #fox maps regular files directly with `mmap` and parses bytes in a single pass with zero dynamic string allocations.
// When the input is a named pipe or non-seekable FIFO, #fox falls back to buffered `FILE*` streaming.
// The parser accepts both `p edge` and `p col` headers, builds a packed 64-bit adjacency bitset matrix (`edges[u * words + (v >> 6)]`), and accumulates exact vertex degrees on the fly.
// To reject malformed inputs cleanly, `parse_dimacs_buffer` separates horizontal whitespace (`' '`, `'\t'`) from line endings (`'\r'`, `'\n'`).
// It rejects split-newline edges, multi-edge lines, extra header tokens, integer overflows, and trailing non-whitespace characters (e.g., `1 2x`), and emits a stderr warning when the read edge count differs from the declared header count.
== DIMACS Input, Storage, and Core Peeling <sec:detect>
The C++ reference maps regular files with `mmap` and reads pipes through a buffered stream.
Rust reads both through a reusable buffer, retaining incomplete records across reads.
Both readers accept `p edge` and `p col`, ignore self-loops and duplicate edges, and reject endpoints outside $1..n$.
If the number of edge records differs from the header, Rust warns the caller and withholds any optimality claim.

#paragraph[Choosing a representation][
A packed adjacency matrix needs $n ceil(n / 64)$ words of 64 bits each.
In compressed sparse row (CSR) storage, the two 32-bit neighbor IDs per undirected edge take one such word, excluding row offsets.
Rust uses bitsets through 4,096 vertices.
Above that threshold it uses bitsets when the matrix fits in 128~MiB and its word count does not exceed the declared edge count.
For example, a complete graph on 4,097 vertices needs 266,305 words for bitsets and 8,390,656 words for the CSR neighbors.
Large bitset graphs start with a greedy clique in descending degree order.
If the missing edges form a matching, this pass selects every unpaired vertex and one endpoint per missing edge, attaining the upper bound.
]

#paragraph[Reducing sparse graphs][
For a CSR graph, let $k$ be the size of a greedy clique.
We repeatedly remove any vertex whose remaining degree is below $k$~@chang.
A clique of size $k+1$ cannot lose its first vertex in this process because that vertex would still have at least $k$ neighbors in the clique.
Thus an empty core proves optimality.
When at most 4,096 vertices remain, Rust runs the bitset solver on the core, maps its witness back to the original IDs, and keeps the larger of the two cliques.
An exact solution of the core also settles the original problem, even if the greedy clique contains removed vertices.

On larger cores, workers intersect sorted neighbor lists to grow a clique, try one-for-one swaps, and periodically repeat the peeling check after improvements.
A worker adopting a larger clique drops one randomly chosen member, then grows from the remaining members.
Every imported improvement lies in the core by the same first-removal argument.
]

#paragraph[Optional branch and bound][
With `--exact`, worker zero spends half its remaining budget on the heuristic and then applies branch and bound with greedy coloring~@tomita.
Other workers continue searching and publishing improvements.
If the current clique has size $r$ and a greedy coloring of the candidates uses $c$ colors, every extension has size at most $r+c$.
Thus we prune the branch when $r+c$ cannot improve the incumbent.
On large sparse cores, we repeat peeling with the current lower bound and group the remaining cliques by their first vertex in degree order.
Each branch then needs to color only the later neighbors of that vertex.
Exhausting the search proves optimality.
Reaching the deadline or the 64~MiB limit on stacked candidate lists leaves the best witness available.
]

From the degree array, `GraphProfile` computes edge count $m$, density $rho = 2m / (n(n-1))$, degree coefficient of variation $"cv"$, average complement degree $overline(d) = (n - 1)(1 - rho)$, and total complement edges $m_"comp"$.
Because our search loops draw random indices frequently, we replace `std::mt19937_64` and modulo reduction with `xoshiro256**` (`FastRng`), Lemire's multiply-shift bounded index, and BMI2 `_pdep_u64` bit selection (`pick_nth_bit`).

== Incremental SIMD Grouped Min-Conflicts Search <sec:grouped>
Random CSP benchmarks such as BHOSLIB (`frb`) construct a graph $G$ from $c$ disjoint independent sets (groups) of equal width $d$, omitting edges between vertices in different groups whenever the corresponding variable-value pair is forbidden~@xx.
Because every group is an independent set in $G$ (equivalently, a clique in $overline(G)$), any clique in $G$ picks at most one vertex per group.
Thus, finding a clique of size $c$ in $G$ is equivalent to finding a conflict-free assignment $a in {0, dots, d - 1}^c$ with no inter-group nonedges among chosen vertices.

#paragraph[Partition detection][
`Groups::detect` first checks whether consecutive blocks of vertices in $G$ form independent sets of uniform width $d in [4, min(64, floor(n / 8))]$ satisfying $d divides n$ and $c = n / d <= 128$.
If vertices have been permuted, we run up to five deterministic passes of `recover()` using rotated starting word offsets (`attempt * graph.words / 5`), greedily growing independent groups in $G$ from unselected vertices and verifying uniform width $d$.
To distinguish CSP encodings from complete multipartite graphs or overly dense conflict structures, the detector requires inter-group nonedges (`links > 0`) and a bounded group-conflict density $3 dot "links" <= 2 c (c - 1)$.
]

#paragraph[L1-resident cost table][
Inspired by Rosin's Unweighted Local Search Algorithm (ULSA)~@rosin, `grouped()` maintains an assignment $a[g]$ for each group $g in {0, dots, c-1}$ and a per-candidate conflict counter `cost[g][val]`.
Specifically, `cost[g][val]` counts how many currently chosen vertices in other groups are nonadjacent in $G$ to candidate `(g, val)`.
Whenever group $g$ switches from `old_val` to `new_val`, `grouped()` decrements `cost[h][*]` over the inter-group nonedge bitmasks of `(g, old_val)` and increments them over `(g, new_val)`.
Because $c <= 128$, we store `cost` in a contiguous L1-cache-resident array (`cost32[128][32]` of 4~KB, or `cost64[128][64]` of 8~KB) and pre-pack each vertex's inter-group nonedge masks sequentially in `out_vec[g][val]`.
]

#paragraph[Vectorized lane layouts][
On AVX2/BMI2 hosts, we select among three packed SIMD layouts based on group width $d$ and maximum group conflict degree `max_deg`:
(i) `vec_mode = 0` ($d <= 32$) stores 32-byte 8-bit lanes and updates a neighbor group in one `_mm256_add_epi8` or `_mm256_sub_epi8` instruction;
(ii) `vec_mode = 1` ($32 < d <= 40$ and `max_deg <= 62`) packs 40 6-bit lanes into 32 bytes (four 64-bit words of 10 lanes each), using BMI2 `_pext_u64` and precomputed `lane_idx`/`lane_bit` tables to stay inside 4~KB of L1 cache; and
(iii) `vec_mode = 2` ($d > 40$, or $d > 32$ when `max_deg > 62` or BMI2 is unavailable) uses 64-byte 8-bit lanes with two 256-bit SIMD operations.
Without AVX2, a portable scalar loop executes identical semantics.
In `vec_mode = 1`, checking whether any 6-bit lane reaches 32 (`v_hb6`) triggers a scalar tie-scan fallback, while our guard `max_deg <= 62` guarantees that $c + "new_v" <= 63 < 64$ cannot overflow into an adjacent 6-bit lane.
]

#paragraph[Conflict maintenance, extraction, and fallback][
When `max_deg <= 64`, we track active conflicts in a 64-bit bitmask per group (`conf_mask`), updating the active conflict list in $O("deg")$ time per flip.
Whenever the conflict count drops to a new low, `grouped()` extracts a valid clique from the current assignment: if the conflict graph has at most 24 conflict edges, it computes an exact branch-and-bound minimum vertex cover; otherwise it falls back to a greedy vertex cover.
Removing the covered vertices eliminates all conflicts, after which a greedy re-augmentation pass over dropped groups reinserts any vertex adjacent to the remaining clique.
For tiny residual conflicts ($<= 2$ conflicts or a two-star), a two-step terminal rescue checks single-group moves that immediately clear all conflicts.
If `best_` reaches size $c$ during extraction or rescue, #fox calls `mark_solved()` and stops immediately.
Conversely, if a partitioned graph has clique number strictly below $c / 2$ (e.g., an over-split complete tripartite graph), `grouped()` checks at step 2,048 whether $2 |C_"best"| < c$ and returns `false`, falling back to `solve()` (lines 14--19 of @alg:dispatch) while preserving `best_`.
]

== Steiner-Triple Core Reduction <sec:triples>
Dense combinatorial instances (e.g., `MANN_a45` with $n = 1035, rho = 0.996$ and `MANN_a81` with $n = 3321, rho = 0.999$) originate from Steiner triple systems.
In their complement $overline(G)$, most vertices have degree three and partition into vertex-disjoint triangles.
Each triangle's three vertices have one external nonedge each, anchored to three distinct vertices in a smaller independent core $K$.
`TripleSystem::detect` verifies this decomposition in linear time over $overline(G)$ when $n <= 4096$ and $rho > 0.90$, requiring $|K| <= 256$ and confirming that every non-core vertex belongs to a disjoint complement triangle with three distinct core anchors.

Once detected, any independent set in $overline(G)$ picks at most one vertex from each complement triangle, and a triangle can contribute one vertex unless all three of its anchors in $K$ are chosen together.
We therefore reduce MCP on $G$ to maximizing $|S|$ over core subsets $S subset.eq K$ that never select all three anchors of any triangle (tracked incrementally via `blocked[i] == 0`), using a tabu search over $|K| <= 256$ variables.
Each feasible subset $S$ reconstructs a valid clique in $G$ of size $|"triangles"| + |S|$ in linear time by picking one unblocked vertex from each triangle together with $S$.

== Bit-Parallel Phased Local Search and Overlap Ranking <sec:bitpls>
For general sparse and medium-density graphs, we implement a bit-parallel Phased Local Search (`bit_pls`) modeled after Pullan's PLS~@pls.
The search maintains the current clique $C$, its bitset `clique_bits_`, the candidate set $C_0$ of vertices adjacent to all of $C$, and the tight set $C_1$ of vertices missing exactly one edge into $C$ (masked with `& ~clique_bits_[w]`).
To sample zero-penalty candidates without scanning arrays, we maintain a `zero_pen_bits_` bitset and pick the $k$-th set bit with `_pdep_u64`.
When $C_0$ becomes empty, `bit_pls` performs plateau swaps from $C_1$ and runs an exact 2-for-1 check whenever $2 <= |C_1| <= 96$, detecting any adjacent pair in $C_1$ sharing the same single non-neighbor in $C$ and growing $|C|$ by one.

Search phases cycle across four selection criteria (`Overlap`, `SubDegree`, `Penalty`, and `Random`), paired with plateau-adaptive restarts and a tournament-8 minimum-penalty forced-add perturbation.
To expose camouflaged planted cliques on regular graphs (e.g., `brock`, with $128 <= n <= 2048$, $0.40 <= rho <= 0.80$, and $"cv" < 0.20$), `overlap_rank` scores each vertex $u$ by its mean common-neighbor count minus the mean degree of its neighbors relative to $n$, computed via bitwise population counts under a cutoff of one-eighth of the remaining wall-clock budget.
If the cutoff expires or the sum of vertex scores is strictly positive, `overlap_rank` discards the ranking and returns empty; otherwise it sorts scores ascending so vertices with anomalously low external overlap receive the lowest ranks, and `Overlap`-phase growth selects vertices maximizing random noise minus rank.
We enforce two additional guards in `2d28777`: if $|C_"best"|$ reaches the graph's degree upper bound (`deg_bound`), `bit_pls` exits early without entering `repair_csr`; and whenever a worker adopts a larger clique from `shared_`, it immediately runs `rebuild_available(); continue;` to expand the imported clique before restarting.

== Flat-CSR Weighted Repair and Exact Bipartite Matching <sec:repair>
Dense graphs ($n <= 4096$) have small complements $overline(G)$, making minimum vertex cover local search in $overline(G)$ (equivalently maximum independent set repair) an effective alternative to clique-side bitset swaps~@numvc.
To avoid pointer chasing across nested adjacency vectors during complement traversal, we flatten $overline(G)$ into a Compressed Sparse Row (CSR) layout storing `uint16_t` neighbor IDs (`nbr_v`), `int` edge IDs (`nbr_e`), and `int32_t` edge weights (`weight`).
// If $m_"comp" = 0$, the graph is $K_n$, so `repair_csr` records all $n$ vertices, calls `mark_solved()`, and exits immediately.
In the current Rust solver, repair workers share the complement and the result of its bipartiteness check.
Each worker keeps its own edge weights and conflict counts.
Below density 0.85, eligible workers spend at most one fifth of the remaining time, capped at 50~ms, on feasible swaps before repair.
When the initial clique has at most two vertices and the block-minimum cache is disabled, a worker greedily picks vertices of minimum residual degree in the complement.

#paragraph[Exact sparse bipartite complement matching][
When $m_"comp" <= 6n$, we invoke `solve_bipartite()` before starting stochastic repair.
A breadth-first search first tests whether $overline(G)$ is bipartite (2-colorable).
If so, #fox computes a greedy maximal matching followed by iterative single-path augmenting BFS until no augmenting path remains.
By König's theorem, the minimum vertex cover of a bipartite graph equals its maximum matching size.
Orienting alternating reachability (`side[v] ? parent[v] < 0 : parent[v] >= 0`) extracts an exact maximum independent set of $overline(G)$—i.e., a proven maximum clique of $G$—and calls `mark_solved()`.
If the deadline expires mid-matching, `solve_bipartite()` stops augmenting and keeps the larger global color class of the valid 2-coloring as a feasible clique without setting `solved_`.
]

#paragraph[AVX2 weighted repair loop][
When $overline(G)$ is non-bipartite or has more than $6n$ edges, `repair_csr` runs a NuMVC-inspired dynamic weighted repair loop~@numvc.
Each vertex stores a 32-bit `eff_cost[v]` word combining its weighted conflict cost (low 30 bits), clique membership (bit 31, `IN_BIT`), and configuration checking (bit 30, `UNCH_BIT`, active on `profile % 4 == 2`) without extra branches.
To select the minimum-cost vertex to add, we scan `eff_cost` with a 2x-unrolled AVX2 `_mm256_min_epu32` loop and resolve oldest-age ties via `_mm256_cmpeq_epi32` and `_mm256_movemask_ps`.
On sparse non-bipartite complements ($n >= 512$ and $m_"comp" <= 6n$), we instead maintain a 64-vertex `dirty` block-minima cache so each step rescans only modified blocks.
Dense profiles also evaluate a Generalized Star Unweighted Aspiration check (disabled on sparse complements) to spot single-removal multi-add improvements.
When average edge weight reaches `threshold`, weight forgetting rescales every edge weight to `max(min_weight, 3 * weight / 10)` and rebuilds `eff_cost`.
Whenever `active.empty()` holds (a feasible clique), `repair_csr` saves any improvement *before* checking the periodic 256-iteration deadline so no improving witness is lost at timeout.
]

== Parallel Portfolio Coordination <sec:parallel>
Our parallel coordinator (`legacy/cliquefox/parallel.hpp` in C++, `src/parallel.rs` in Rust) synchronizes workers through a lock-minimized `Incumbent` (combining an atomic best-size fast path with a mutex-protected witness and `solved_` flag) and an `Exchange` channel.
// Workers use indexed stagnation patience ($2 dot i$ on worker $i$, and unbounded patience on worker 0 so the lead worker is never interrupted by imports).
// In multi-worker automatic mode outside `grouped` and `triples`, we reserve the final worker as a `fresh` worker running isolated `bit_pls` without importing incumbents.
In adaptive mode, worker zero never imports another clique.
After improving its incumbent, worker $i > 0$ skips the next $2 i$ opportunities to import a larger clique.
Cooperative workers can import immediately.
In automatic mode with at least two workers, the last worker outside `grouped` and `triples` starts fresh on each restart and never imports.
On sparse graphs, it uses the same CSR representation as the other workers.
For `hybrid-repair`, `repair_worker` assigns `repair_csr` when $p = 1$, when $p = 2$ in automatic mode, or when $i = 1$ or $i equiv 2 mod 4$.
Optional `--diagnostics` output emits decile-sampled JSON traces (10%--90% of wall-clock budget) on stderr without changing stdout JSON.
Our external baseline comparisons use a single worker (`--threads 1`); we evaluate multi-worker scaling in 30-seed blocks on three hard graphs in @sec:ablate and across all 121 graphs at 1, 4, 8, and 16 workers in @sec:rust.

= Correctness Invariants and Verification <sec:invariants>
Combining structural detectors, bit-packed SIMD updates, and tight deadlines can introduce subtle soundness bugs, e.g., returning a subset missing one edge, overflowing a narrow counter, or truncating an exact reduction.
During our audit of `2d28777`, we uncovered and fixed two concrete defects of this kind.
First, on the complete tripartite graph $K_{16,16,16}$ (where `Groups::detect` splits each 16-vertex independent part into four groups of four), `grouped()` triggered its step-2,048 fallback with an optimal size-3 clique already stored in `best_`, and `solve()` then unconditionally appended `rank_[0]` to `best_`, returning an invalid size-4 witness.
Second, in `repair_csr`, checking the periodic wall-clock deadline prior to recording an improving `active.empty()` state could discard a valid new best clique on the final iteration.

#figure(
  placement: auto,
  table(
    columns: (1.45fr, 2.75fr, 2.5fr),
    align: left,
    toprule,
    [Component], [Invariant], [Enforcement mechanism],
    midrule,
    [DIMACS parser], [Reject malformed records; no out-of-range edges], [`skip_horizontal()` + `record_end()`, overflow guard, `1 <= u, v <= n`],
    [Grouped SIMD], [6-bit counters never overflow into adjacent lanes], [Require `max_deg <= 62` ($c + 1 <= 63 < 64$) and `v_hb6` scalar fallback],
    [Grouped extraction], [Every candidate in `best_` is pairwise adjacent in $G$], [Exact ($<= 24$) or greedy cover removes conflicts; re-add checks adjacency],
    [Grouped fallback], [Fallback never corrupts a valid partial `best_`], [Seed `rank_[0]` only if `best_.empty()`; `solve()` preserves existing `best_`],
    [Bipartite matching], [Claim solved only after full augmentation], [König extraction sets `solved_`; timeout keeps larger color class],
    [CSR repair], [Feasible gains are saved before deadline exit], [Save `active.empty()` gain before `(iter & 255) == 0` timeout check],
    [Bit-PLS imports], [Explore imported cliques before restarting], [`rebuild_available(); continue;` on adopt; stop on `best_.size() == deg_bound`],
    botrule,
  ),
  caption: [Seven correctness invariants enforced in #fox (`2d28777` and the current Rust solver). Core invariants are exercised by `tests/test_cliquefox.py`, Rust unit tests, and standalone stress and enumeration checks across multiple compiler and SIMD builds.],
) <tab:invariants>

@tab:invariants summarizes the seven invariants we enforce in frozen `2d28777` and preserve in the Rust port.
We pair manual code auditing with the 16-test regression suite originally shipped with `2d28777` (now expanded to 19 shared CLI tests in `tests/test_cliquefox.py`, executed via `make test` for Rust and `make test-reference` for C++), which we ran across GCC native, AVX2 without BMI2, scalar, and Clang ASan/UBSan builds.
Twelve of the original 16 tests run with `--diagnostics` and verify both stdout JSON witnesses and every worker's swap-phase sample against the input edge set; the remaining tests verify non-seekable FIFO streaming, malformed DIMACS rejection, declared-versus-read edge warnings, early degree-bound termination, option bounds, and zero-budget fallback.
Specifically, `test_cliquefox.py` covers 64-bit word boundaries ($n in {0, 1, 63, 64, 65, 127, 128, 129}$), grouped widths across all three SIMD modes ($d in {4, 15, 23, 32, 33, 40, 41, 64}$), shuffled partitions, infeasible fallback on $K_{16,16,16}$, Steiner-triple reduction and violation fallback, a 65-vertex double-star bipartite complement, a 513-vertex sparse odd-cycle complement, two-worker hybrid assignment, and worker roles.
A separate standalone check outside `test_cliquefox.py` also verified a 4,096-vertex odd-cycle complement (returning 4,094).

// To validate the Rust implementation (`src/`) against the frozen C++23 reference (`e233438`), we add four automated checks beyond the shared CLI suite and eight Rust unit tests.
// First, step-level replay (`bench/rust/replay.py`, `bench/rust/replay.csv`) instruments temporary copies of both solvers across all 121 #np graphs and two seeds (242 runs) under fixed step limits, confirming identical selected plans, 64-bit move-history fingerprints, final RNG states, improving cliques, and final results in all 242 pairs.
The current test suite also exercises both sides of the storage decision at 4,097 vertices and a sparse graph with a 4,808-vertex residual core.
On that graph, the initial clique has size two.
A worker finds an eight-clique, and peeling at degree eight removes the entire core.
The tests check the original vertex IDs in the trace and in the worker reports.
Another test removes a star before a worker proves a degree bound on the remaining core.
The checker repeats the reduction before checking that bound.

We also repeated the 4,097-vertex regression five times per graph with a 0.5~s budget (`bench/rust/prime/boundary.csv`).
On the complete graph and the same graph with 2,048 disjoint edges removed, Rust `d2a48cf` returned a singleton in every run.
The updated solver proved the respective optima of 4,097 and 2,049 in every run.
Median peak resident memory fell from about 131~MiB to 4.6~MiB on both graphs.
Two runs took 0.53~s and 0.54~s, illustrating the approximate deadline.

We used four further checks when validating the original Rust port.
First, step-level replay (`bench/rust/replay.csv`) compared 242 pairs under fixed step limits and found identical plans, move-history fingerprints, generator states, improving cliques, and final results.
Subsequent changes to greedy initialization and the repair schedule can change the search trajectory.
Second, stress testing (`bench/rust/stress.py`) checks 1,000 random graphs and 1,000 malformed inputs across all five search modes and 1, 2, 4, 8, and 16 workers on both solvers, including native, portable, and assertion-plus-overflow-checked Rust builds.
Third, exact enumeration (`bench/rust/small.py`) checks optimality on all 1,024 labeled five-vertex graphs and 512 bipartite-complement 12-vertex graphs.
Fourth, sustained 60--300~s endurance runs on six graphs covering all five plans and Valgrind Memcheck on `-C target-cpu=x86-64-v3` (five four-worker runs) found zero witness violations, zero memory errors, and zero definite or indirect leaks.
In addition, all archived rows in `docs/trials.csv`, `docs/frontier.jsonl`, `paper/data/compare-10s.jsonl`, and `bench/rust/validation/` store explicit 1-indexed vertex lists and input SHA-256 hashes so every reported clique size is externally verifiable.

= Experimental Methodology <sec:method>
// We evaluate #fox strictly from complete, archived CSV and JSONL logs: frozen C++ `2d28777` in `docs/results.csv`, `docs/trials.csv`, `docs/frontier.csv`, and `paper/data/compare.csv`, and the Rust 2024 default solver versus the frozen C++23 reference (`e233438`) in `bench/rust/validation/`.
We keep the external comparisons and ablations for C++ `2d28777` separate from the matched Rust and C++ trials.
// The original paired study and its replication use separate archives and different hosts.
We keep the original paired study and the two replications in separate archives.
We exclude all unfinished longer-horizon sweeps (60~s--1,800~s) from our tables and claims.
Our evaluation answers four concrete research questions:
- *RQ1 (Broad one-second comparison)*: How does #fox (`2d28777`) compare against saved #numvc, #fastw, and #amc runs across all 121 #np graphs at 1.0~s (@sec:compare)?
- *RQ2 (Structural ablations and label sensitivity)*: Which structural detectors, SIMD layouts, and local-search operators measurably affect solution size or runtime, and how sensitive is partition recovery to vertex relabeling (@sec:ablate)?
- *RQ3 (Selected hard-instance comparison at 1.0~s and 10.0~s)*: On the 17 graphs missed by median at 1.0~s, how does #fox perform at 1.0~s and 10.0~s against LibMVC-#numvc, Rosin's ULSA, and our reimplementation of published ULSA+ repair operators, and which instances remain missed (@sec:compare10)?
// - *RQ4 (Rust implementation and multi-worker scaling)*: How does our default Rust solver compare to the frozen C++23 reference across 1, 4, 8, and 16 workers on all 121 graphs at 1.0~s, and which instances remain missed at 16 workers (@sec:rust)?
- *RQ4 (Rust implementation and multi-worker scaling)*: How do the two Rust builds compare with the C++ reference at 1, 4, 8, and 16 workers, and how often can Rust certify its answer (@sec:rust)?

#paragraph[Benchmark corpus][
Our corpus contains 121 unweighted graphs from #np~@npbench covering 13 DIMACS~@dimacs and BHOSLIB~@bhos families: `frb` (41 graphs, including `frb100-40`~@frb), `p_hat` (15), `brock` (12), `san` (11), `C` (7), `c-fat` (7), `hamming` (6), `gen` (5), `MANN_a` (4), `johnson` (4), `sanr` (4), `keller` (3), and `DSJC` (2).
Graph sizes span 28 to 4,000 vertices, and densities range from 0.036 (`c-fat500-1`) to 0.999 (`MANN_a81`).
In #np's reference metadata, 73 targets are proven optima, 40 are author-reported optima (`frb30`--`frb59`), and 8 are best known lower bounds (e.g., `C1000.9`, `C2000.9`, and `keller6`).
]

#paragraph[Archived datasets and protocol][
// We organize our evidence into four separate archived datasets so saved baselines, single-change ablations, selected-miss follow-ups, and multi-worker Rust validation remain distinct:
We group the archived data by experiment.
(i) *Refreshed four-solver benchmark (`docs/results.csv`, `docs/trials.csv`)* comprises 2,420 timed one-second trials—121 graphs $times$ 5 seeds (`101..105`) $times$ 4 solvers (#fox `2d28777`, #numvc, #fastw, and #amc; 605 trials each)—on an Intel Core i7-13700 pinned to performance cores `0,2,4,6,8,10,12,14`, plus 30 separate uninstrumented 25-stage `native` #amc trials on six `brock` graphs (2,450 verified witness rows total).
(ii) *Frontier ablations, label shuffle, and worker scaling (`docs/frontier.csv`, `docs/frontier.jsonl`)* run complete 30-seed blocks (base seeds starting at `410001`, step 8) at 1.0~s using frozen `2d28777` and single-change builds (`bench/ablate.py`): 1,440 ablation trials across 12 targeted graphs, 510 vertex-permutation trials across the 17 missed graphs (five random permutations $times$ six seeds each, inverting each permutation before checking witnesses), and 360 scaling trials at 1, 2, 4, and 8 workers on `keller6`, `C2000.9`, and `frb100-40`.
(iii) *Selected-miss 1.0~s and 10.0~s comparison (`paper/data/compare.csv`, 124 summary rows)* evaluates the 17 graphs where `2d28777` missed the reference target by median in `docs/results.csv` (14 `frb` graphs plus `C2000.9`, `C4000.5`, and `keller6`) over 30 seeds at both 1.0~s (raw records in `docs/frontier.jsonl`) and 10.0~s (raw records in `paper/data/compare-10s.jsonl`), pinned to CPUs 16--23 on the same Intel Core i7-13700 host.
(iv) *Matched Rust-versus-C++ multi-worker validation (`bench/rust/validation/w{1,4,8,16}/`)* runs 2,420 paired one-second trials across all 121 graphs, four worker counts (1, 4, 8, and 16), and five disjoint base seeds (`910001, 910033, 910065, 910097, 910129`; worker $i$ receives `base + i`) on an Intel Core i9-12900KF (eight performance and eight efficiency cores).
// Each pair compares the Rust solver (`0d34968`, Rust 1.101.0 native release) against the frozen C++23 reference (`e233438`, GCC 14.2.0 `-O3 -march=native`) sequentially in randomized order on identical pinned cores, while concurrent pairs occupy disjoint cores.
Each pair compares the Rust solver (`0d34968`, Rust 1.101.0 native release) against the frozen C++23 reference (`e233438`, GCC 14.2.0 `-O3 -march=native`) sequentially in randomized order on identical pinned cores, while concurrent pairs occupy disjoint cores.
We repeat this schedule on a shared Intel Core i7-13700 with the updated Rust solver and the same C++ source (`bench/rust/prime/`).
The replication uses Rust 1.100.1 and GCC 16.2.1 with native CPU optimizations.
// We compare solvers within each run because both the host and the Rust implementation changed.
We also test Rust `3b1504d` on the original i9-12900KF with the original compiler versions (`bench/rust/taco/`).
Both replications use the same updated Rust source.
We compare solvers within each study to account for differences in host load.
(v) *Single-core comparisons (`bench/rust/external/`)* pair Rust `1dd2338` with six configurations on five seeds per graph.
Each budget covers $121 times 5 times 7 = 4235$ trials.
We keep these runs separate from the saved C++ comparisons.
]

#paragraph[Baselines and shared-host disclosure][
// In the 121-graph suite, we compare #fox against three saved open-source heuristics.
In the original 121-graph suite, we compare the C++ solver with three saved open-source heuristics, #numvc~@numvc (dynamic weighted minimum vertex cover local search on $overline(G)$), #fastw 2.0~@fast (a maximum-weight clique heuristic targeting massive sparse graphs, run with unit weights and sampling parameters 4 and 64), and #amc~@asmc @amc, a historical ant-based optimization (ABO) baseline extending the sequential distributed-ants algorithm ASMC~@asmc (explicitly distinguished from ant colony optimization in~@amc).
In our harness (`bench/compare.py`), #amc is compiled without `-fopenmp` and executed on a single CPU with a 1.0~s checkpoint (with 30 uninstrumented 25-stage `native` runs on six `brock` graphs kept separate); this setup therefore evaluates #amc as a historical single-worker baseline and is not a test of parallel scaling or modern ant-based methods.
In the 17-graph follow-up (`paper/data/compare.csv`), we compare #fox against LibMVC-#numvc~@libmvc (commit `cbcbd53c434b0de096f26b9e91812439ae35f304`, June 14, 2022, patched from `try_step = 100000` to `100` so time checks fire frequently, retaining only improvements observed before the deadline) on all 17 graphs; on the 14 `frb` graphs we additionally run Rosin's original ULSA executable~@rosin and `plus`, our own reimplementation of the additional repair operators described in `arXiv:2609.02804`~@frb (we have not tested the authors' ULSA+ binary).
Note an important structural asymmetry: Rosin's ULSA and `plus` receive the explicit CSP domain partition as input and return only complete conflict-free assignments (a blank median means some trials returned no witness), whereas #fox infers groups directly from DIMACS edges and can return partial cliques.
Every solver is charged file reading inside the requested budget, while graph normalization and complement precomputation occur in advance for complement-side solvers.
All `2d28777` runs, ablations, and follow-up comparisons ran on a *shared* Intel Core i7-13700 host with concurrent background activity; in `docs/results.csv` and `docs/trials.csv`, only the #fox rows were refreshed for `2d28777` against earlier saved competitor rows on the same machine, and seeds repeat across solvers and graphs in the 30-seed blocks.
We therefore treat measurements as exploratory empirical evidence, emphasizing large-margin differences, target-hit counts, and ablations rather than small single-vertex shifts.
]

= Experimental Results <sec:results>
We answer `RQ1` through `RQ4` in order: four-solver 1.0~s comparison across all 121 graphs (@sec:compare), single-change ablations and label sensitivity (@sec:ablate), 1.0~s versus 10.0~s hard-instance comparison (@sec:compare10), and the matched Rust-versus-C++ multi-worker study (@sec:rust).

== RQ1: Four-Solver Comparison on 121 Benchmarks <sec:compare>
We next compare #fox (`2d28777`) against saved #numvc, #fastw, and #amc runs across the five-seed, 121-graph dataset (`docs/results.csv`, `docs/trials.csv`).
@tab:aggregate reports aggregate totals across 605 trials per solver.
#fox matches 104 of 121 reference targets by median—71 of 73 proven optima, 27 of 40 author-reported optima, and 6 of 8 lower bounds—compared to 79 for #numvc (59 proven, 14 author-reported, 6 lower bounds), 53 for #fastw, and 21 for #amc.
At least one seed of #fox hits the target on 110 graphs, and all five seeds hit the target on 96 graphs (520 target-hitting trials out of 605, with 128 early exits below 0.5~s: 113 on `frb` and 15 on `hamming`).

#figure(
  placement: auto,
  table(
    columns: (1.5fr, 0.65fr, 0.72fr, 1.32fr, 0.65fr, 0.92fr, 0.92fr, 1.05fr),
    align: (left, right, right, center, right, right, right, right),
    toprule,
    [Solver], [$>=1$], [Med.], [Prov. / Auth. / LB], [All 5], [Trials / 605], [Sum med.], [Early ($<0.5$s)],
    midrule,
    [#fox (`2d28777`)], [*110*], [*104*], [71 / 27 / 6], [*96*], [*520*], [*6,728*], [128],
    [#numvc], [90], [79], [59 / 14 / 6], [74], [401], [6,658], [0],
    [#fastw 2.0], [57], [53], [52 / 0 / 1], [48], [261], [6,282], [20],
    [#amc (1.0~s)], [28], [21], [21 / 0 / 0], [20], [112], [5,756], [192],
    botrule,
  ),
  caption: [Aggregate five-seed results across 121 #np graphs (`docs/results.csv` and `docs/trials.csv`, 1 worker, 1.0~s, Intel Core i7-13700). Reference targets comprise 73 proven optima, 40 author-reported optima, and 8 lower bounds. #fox runs are refreshed at `2d28777` on a shared host; competitor rows are saved runs from the same hardware.],
) <tab:aggregate>

To see where the solvers diverge, @fig:families plots median target hit rates across the six contested families where at least two solvers differ, and @tab:families gives exact counts for all 13 families.
Across the seven remaining families (`DSJC`, `c-fat`, `gen`, `hamming`, `johnson`, `san`, `sanr`; 40 graphs total), both #fox and #numvc match every target (40 of 40).

#figure(
  placement: auto,
  canvas(length: 0.96cm, {
    import draw: *
    let fams = (
      ("frb (41)", 27 / 41, 14 / 41, 0 / 41, 0 / 41, "27", "14"),
      ("brock (12)", 12 / 12, 4 / 12, 5 / 12, 0 / 12, "12", "4"),
      ("MANN_a (4)", 4 / 4, 2 / 4, 1 / 4, 1 / 4, "4", "2"),
      ("C (7)", 5 / 7, 4 / 7, 2 / 7, 0 / 7, "5", "4"),
      ("p_hat (15)", 15 / 15, 14 / 15, 9 / 15, 4 / 15, "15", "14"),
      ("keller (3)", 2 / 3, 2 / 3, 2 / 3, 0 / 3, "2", "2"),
    )
    let x0 = 2.6
    let w = 10.0
    let ytop = 6.6
    let rowh = 1.05
    let bh = 0.17

    // Faint dashed vertical grid at round ticks
    for (p, lbl) in ((0.0, "0%"), (0.25, "25%"), (0.5, "50%"), (0.75, "75%"), (1.0, "100%")) {
      let x = x0 + p * w
      line((x, 0.3), (x, ytop + 0.15), stroke: (paint: luma(200), thickness: 0.5pt, dash: "dashed"))
      content((x, 0.02), text(font: "Liberation Sans", size: 8.5pt)[#lbl])
    }
    line((x0, 0.3), (x0, ytop + 0.15), stroke: 0.75pt + black)
    line((x0, 0.3), (x0 + w, 0.3), stroke: 0.75pt + black)
    content((x0 + w / 2, -0.45), text(font: "Liberation Sans", size: 9pt)[Median target hit rate (%)])

    // Colorblind-safe and grayscale-distinct fills
    let c_cf = rgb("#1f4e79")
    let c_nm = rgb("#e68a00")
    let c_fw = rgb("#7aa6c2")
    let c_am = luma(220)

    for (i, row) in fams.enumerate() {
      let yc = ytop - 0.52 - i * rowh
      content((x0 - 0.18, yc), text(font: "Liberation Sans", size: 8.8pt)[#row.at(0)], anchor: "east")

      let vals = (row.at(1), row.at(2), row.at(3), row.at(4))
      let cols = (c_cf, c_nm, c_fw, c_am)
      let offs = (0.27, 0.09, -0.09, -0.27)
      for j in range(4) {
        let v = vals.at(j)
        let y = yc + offs.at(j)
        let bw = v * w
        if bw > 0.01 {
          rect((x0, y - bh / 2), (x0 + bw, y + bh / 2), fill: cols.at(j), stroke: 0.45pt + black)
        } else {
          line((x0, y - bh / 2), (x0, y + bh / 2), stroke: 0.9pt + black)
        }
        if j == 0 {
          content((x0 + bw + 0.12, y + 0.02), text(font: "Liberation Sans", size: 7.6pt, weight: "bold")[#row.at(5)], anchor: "west")
        } else if j == 1 {
          content((x0 + bw + 0.12, y - 0.02), text(font: "Liberation Sans", size: 7.6pt, fill: luma(55))[#row.at(6)], anchor: "west")
        }
      }
    }

    // Legend along top
    let leg = (
      ("CliqueFox (2d28777)", c_cf, 2.6),
      ("NuMVC", c_nm, 6.25),
      ("FastWClq 2.0", c_fw, 8.2),
      ("AMC (1.0s)", c_am, 10.65),
    )
    for (lbl, col, lx) in leg {
      rect((lx, ytop + 0.42), (lx + 0.34, ytop + 0.62), fill: col, stroke: 0.45pt + black)
      content((lx + 0.44, ytop + 0.52), text(font: "Liberation Sans", size: 8.3pt)[#lbl], anchor: "west")
    }
  }),
  kind: image,
  caption: [Median target hit rates across the six contested #np families (`docs/results.csv`, 5 seeds, 1.0~s, 1 worker). Bar-end numbers show exact median target hits for #fox (bold) and #numvc. All seven remaining families (`DSJC`, `c-fat`, `gen`, `hamming`, `johnson`, `san`, `sanr`; 40 graphs) are solved completely by both #fox and #numvc.],
) <fig:families>

#figure(
  placement: auto,
  table(
    columns: (1.2fr, 0.45fr, 0.75fr, 0.75fr, 0.75fr, 0.75fr, 1.3fr, 0.75fr),
    align: (left, right, right, right, right, right, right, right),
    toprule,
    [Family], [$N$], [#fox], [#numvc], [#fastw], [#amc], [CF vs. NM (W/T/L)], [$Delta$ med.],
    midrule,
    [`frb`], [41], [*27*], [14], [0], [0], [24 / 17 / 0], [+34],
    [`brock`], [12], [*12*], [4], [5], [0], [8 / 4 / 0], [+33],
    [`MANN_a`], [4], [*4*], [2], [1], [1], [2 / 2 / 0], [+4],
    [`p_hat`], [15], [*15*], [14], [9], [4], [1 / 14 / 0], [+1],
    [`C`], [7], [*5*], [4], [2], [0], [1 / 5 / 1], [0],
    [`keller`], [3], [2], [2], [2], [0], [0 / 2 / 1], [-2],
    [`san`], [11], [11], [11], [11], [0], [0 / 11 / 0], [0],
    [`c-fat`], [7], [7], [7], [7], [7], [0 / 7 / 0], [0],
    [`hamming`], [6], [6], [6], [5], [5], [0 / 6 / 0], [0],
    [`gen`], [5], [5], [5], [2], [0], [0 / 5 / 0], [0],
    [`johnson`], [4], [4], [4], [4], [4], [0 / 4 / 0], [0],
    [`sanr`], [4], [4], [4], [4], [0], [0 / 4 / 0], [0],
    [`DSJC`], [2], [2], [2], [1], [0], [0 / 2 / 0], [0],
    midrule,
    [*Total*], [*121*], [*104*], [79], [53], [21], [36 / 83 / 2], [*+70*],
    botrule,
  ),
  caption: [Per-family median target matches across all 121 #np graphs (`docs/results.csv`, 5 seeds, 1.0~s, 1 worker) and head-to-head median comparison of #fox (`2d28777`) against #numvc (wins / ties / losses and summed median difference).],
) <tab:families>

Head-to-head against #numvc by median, #fox wins on 36 graphs, ties on 83, and loses on 2 (+70 total median vertices).
Across all 605 individual paired trials (`docs/trials.csv`), #fox records 178 wins, 418 ties, and 9 losses against #numvc (sum of five-seed means 6,727.80 vs. 6,661.40, +66.40).
Against #fastw and #amc, #fox records zero median losses and zero trial losses: 68 wins, 53 ties, and 0 losses by median (344 wins, 261 ties, 0 losses by trial) against #fastw, and 100 wins, 21 ties, and 0 losses by median (493 wins, 112 ties, 0 losses by trial) against #amc.
@tab:hard lists median clique sizes on 13 representative hard instances spanning both our strongest gains and our exact losses.

#figure(
  placement: auto,
  table(
    columns: (1.5fr, 0.6fr, 0.55fr, 0.7fr, 0.85fr, 0.8fr, 0.8fr, 0.8fr),
    align: (left, right, right, right, right, right, right, right),
    toprule,
    [Instance], [$n$], [$rho$], [Target], [#fox], [#numvc], [#fastw], [#amc],
    midrule,
    [`brock400_1`], [400], [0.75], [27], [*27*], [25], [25], [23],
    [`brock400_2`], [400], [0.75], [29], [*29*], [25], [25], [23],
    [`brock400_4`], [400], [0.75], [33], [*33*], [25], [25], [22],
    [`brock800_1`], [800], [0.65], [23], [*23*], [21], [20], [16],
    [`brock800_4`], [800], [0.65], [26], [*26*], [21], [20], [17],
    [`MANN_a45`], [1,035], [1.00], [345], [*345*], [344], [332], [342],
    [`MANN_a81`], [3,321], [1.00], [1,100], [*1,100*], [1,097], [1,080], [1,096],
    [`C2000.5`], [2,000], [0.50], [16], [*16*], [15], [14], [10],
    [`C2000.9`], [2,000], [0.90], [80], [75], [*76*], [65], [56],
    [`C4000.5`], [4,000], [0.50], [18], [17], [17], [15], [12],
    [`keller6`], [3,361], [0.82], [59], [55], [*57*], [43], [37],
    [`frb59-26-5`], [1,534], [0.89], [59], [*59*], [57], [48], [37],
    [`frb100-40`], [4,000], [0.93], [100], [*95*], [89], [77], [71],
    botrule,
  ),
  caption: [Five-seed median clique sizes on 13 representative hard instances (`docs/results.csv`, 1 worker, 1.0~s). Bold marks the strictly highest median per row; `C2000.9` and `keller6` are the only two graphs in the entire 121-graph suite where #numvc exceeds #fox by median.],
) <tab:hard>

#paragraph[Where #fox loses and baseline context][
All gains over #numvc concentrate in structured or planted families (`frb` +34, `brock` +33, `MANN_a` +4, `p_hat1500-1` +1, and `C2000.5` +1).
By contrast, both median losses occur on large dense graphs without specialized structural matches: `keller6` (55 vs. 57, -2; routed to `hybrid-repair`) and `C2000.9` (75 vs. 76, -1; routed to `dense-repair`).
Inspecting all nine individual trial losses out of 605 trials confirms this split: four occur on `C2000.9` (seeds `101, 102, 103, 105`), four on `keller6` (seeds `101, 103, 104, 105`, where #numvc hits target 59 on seed `103`), and one on `frb45-21-2` (seed `104`, 44 vs. 45).
In both cases, #numvc achieves higher one-second medians in the saved logs.

Two competitor-specific points also contextualize @tab:aggregate and @tab:families.
First, #fastw 2.0 targets massive sparse networks with millions of vertices~@fast, so dense DIMACS and BHOSLIB graphs with unit weights lie outside its primary domain.
Second, #amc is included as a historical ABO baseline~@asmc @amc compiled without `-fopenmp` on one CPU (`bench/compare.py`), and the 1.0~s limit heavily truncates its 25-stage schedule: in `docs/trials.csv`, 312 of 605 timed #amc trials completed fewer than 25 stages, including 154 trials with `stages = 0` that reported only the initial greedy checkpoint.
Separately, all 30 uninstrumented `native` #amc runs on six `brock` graphs (five seeds each) completed all 25 stages, reaching medians 19, 10, 23, 23, 18, and 18 on `brock200_1`, `brock200_2`, `brock400_1`, `brock400_2`, `brock800_1`, and `brock800_2` (taking up to 5.08~s) versus #fox's 21, 12, 27, 29, 23, and 24 within 1.0~s; neither timed nor native single-worker runs evaluate #amc's shared-memory parallelism or modern ant-based algorithms.
]

== RQ2: Structural Ablations and Label Sensitivity <sec:ablate>
To isolate which structural choices in frozen `2d28777` measurably help—rather than relying on coarse whole-revision totals—@tab:ablate summarizes our 1,440 single-change ablation trials in `docs/frontier.csv` (30 seeds per variant at 1.0~s, built via `bench/ablate.py`).
Each variant disables exactly one mechanism while holding the rest of `2d28777` fixed.

#figure(
  placement: auto,
  table(
    columns: (1.15fr, 0.48fr, 1.78fr, 1.05fr, 0.82fr, 0.92fr, 1.48fr),
    align: (left, right, left, right, right, right, left),
    toprule,
    [Instance], [Tgt], [Variant], [Med.], [Hits / 30], [Med. $t$ (s)], [Observed effect],
    midrule,
    [`frb100-40`], [100], [Baseline (`2d28777`)], [*95*], [0], [1.003], [reference],
    [`frb100-40`], [100], [`nogroup`], [89], [0], [1.004], [-6 median],
    [`frb100-40`], [100], [`scalar` (no AVX2/BMI2)], [94], [0], [1.004], [-1 median],
    [`frb100-40`], [100], [`nocover` / `norescue`], [95], [0], [1.003], [no change],
    [`frb50-23-2`], [50], [Baseline / `nocover` / `norescue`], [49], [*9*], [1.003], [reference],
    [`frb50-23-2`], [50], [`nogroup` / `scalar`], [49 / 49], [0 / 2], [1.003], [-9 / -7 hits],
    [`frb59-26-3`], [59], [Baseline / `nocover` / `norescue`], [*58*], [*4*], [1.003], [reference],
    [`frb59-26-3`], [59], [`nogroup` / `scalar`], [56 / 57], [0 / 2], [1.003], [-2 / -1 med., fewer hits],
    midrule,
    [`MANN_a45`], [345], [Baseline / `notriples`], [*345* / 344], [*30* / 0], [1.003], [-30 hits, -1 med.],
    [`MANN_a81`], [1,100], [Baseline / `notriples`], [*1,100* / 1,097], [*24* / 0], [1.003], [-24 hits, -3 med.],
    [`hamming8-2`], [128], [Baseline / `nomatching`], [128 / 128], [30 / 30], [*0.003* / 1.002], [323$times$ slower],
    [`hamming10-2`], [512], [Baseline / `nomatching`], [512 / 512], [*30* / 29], [*0.017* / 1.002], [58$times$ slower, -1 hit],
    midrule,
    [`brock400_1`], [27], [Baseline (`2d28777`)], [*27*], [*30*], [1.002], [reference (`bit-pls`)],
    [`brock400_1`], [27], [`nooverlap`], [25], [9], [1.003], [plan switches; -2 med.],
    [`brock400_1`], [27], [`rankonly`], [27], [27], [1.002], [same plan; -3 hits only],
    [`brock400_1`], [27], [`noswappair`], [23], [11], [1.002], [-4 med., -19 hits],
    [`brock800_1`], [23], [Baseline / `noswappair`], [*23* / 23], [*30* / 30], [1.002], [reference / neutral],
    [`brock800_1`], [23], [`nooverlap` / `rankonly`], [21 / 21], [0 / 3], [1.003 / 1.002], [-2 med. (ranking drives)],
    [`C4000.5`], [18], [Baseline / `nooverlap` / `rankonly`], [*17*], [*4*], [1.003], [identical across all three],
    [`C4000.5`], [18], [`noswappair`], [15], [0], [1.003], [-2 med., -4 hits],
    [`C2000.9`], [80], [Baseline / `norepair`], [*75* / 74], [0 / 0], [1.003], [-1 median],
    [`keller6`], [59], [Baseline / `norepair`], [55 / 55], [0 / 0], [1.005 / 1.003], [neutral at 1~s],
    botrule,
  ),
  caption: [Single-change 1.0~s ablations on frozen #fox `2d28777` (`docs/frontier.csv`, 30 seeds per row, 1 worker, shared host). Comparing `nooverlap` against `rankonly` separates search-plan selection from the effect of the low-overlap ranking itself.],
) <tab:ablate>

Four empirical lessons emerge from @tab:ablate:
- *High-impact structural choices*: Disabling partition detection (`nogroup`) drops `frb100-40` from median 95 to 89 and eliminates all target hits on `frb50-23-2` (9 to 0) and `frb59-26-3` (4 to 0); disabling AVX2/BMI2 (`scalar`) lowers `frb100-40` to 94, `frb59-26-3` to 57, and reduces hits on `frb50-23-2` from 9 to 2.
  Disabling Steiner-triple reduction (`notriples`) eliminates every target hit on `MANN_a45` (30 to 0; median 345 to 344) and `MANN_a81` (24 to 0; median 1,100 to 1,097).
  Disabling exact sparse bipartite matching (`nomatching`) slows `hamming8-2` from 0.003~s to 1.002~s and `hamming10-2` from 0.017~s to 1.002~s (dropping hits from 30 to 29).
  Disabling two-for-one plateau swaps (`noswappair`) lowers `C4000.5` from median 17 (4 hits) to 15 (0 hits) and `brock400_1` from median 27 (30 hits) to 23 (11 hits).
- *Separating plan selection from overlap ranking (`nooverlap` vs. `rankonly`)*: Removing overlap preprocessing (`nooverlap`) drops `brock400_1` from median 27 (30 hits) to 25 (9 hits) because an empty `overlap` vector promotes the graph into `hybrid-repair` (lines 10--11 of @alg:dispatch).
  When `rankonly` computes the overlap signal so `plan=bit-pls` is kept and then clears the ranking before search, `brock400_1` stays at median 27 with 27 hits—showing that plan selection drives most of the `brock400_1` jump, while the ranking lifts hits from 27 to 30.
  On `brock800_1`, however, both `nooverlap` (0 hits, median 21) and `rankonly` (3 hits, median 21) collapse relative to baseline (30 hits, median 23), confirming that the low-overlap ranking itself drives the gain on `brock800_1`.
- *Neutral or small-effect components at 1.0~s*: Disabling exact small-cover extraction (`nocover`) or two-step terminal rescue (`norescue`) produced identical medians and hit counts on all three tested `frb` graphs.
  Disabling CSR repair (`norepair`) lowered `C2000.9` from 75 to 74 and left `keller6` unchanged at median 55 (1 worker).
  In four-worker ablations (`docs/frontier.csv`, 1.0~s), disabling incumbent sharing (`noshare`) or fresh-worker reservation (`nofresh`) yielded tiny or neutral shifts (`C2000.9`: baseline 75.0, `nofresh` 75.5, `noshare` 75.0; `keller6`: all median 56.0 with 1, 0, and 1 hit; `brock800_1`: all 30 hits, median 23).
- *Label sensitivity (`shuffle`) and worker scaling (`scale`)*: Across five random vertex permutations $times$ six seeds on the 14 `frb` misses (`docs/frontier.csv`), shuffled inputs matched original labels in aggregate at 50 of 420 target hits, though individual graph outcomes varied and one shuffled `frb100-40` trial (seed `410097`, permutation 2) fell back to dense repair with no budget remaining and returned size 1 (archived as observed).
  Across 1, 2, 4, and 8 workers at 1.0~s (`scale`), medians shifted modestly: 55, 55, 56, and 56 on `keller6`; 75 throughout on `C2000.9`; and 95, 95.5, 96, and 96 on `frb100-40`.

== RQ3: Hard-Instance Comparison at 1.0~s and 10.0~s <sec:compare10>
@tab:compare reports our completed 30-seed comparison (`paper/data/compare.csv`, 124 summary rows) across all 17 graphs where frozen `2d28777` missed the reference target by median in `docs/results.csv`, evaluated at both 1.0~s and 10.0~s.

#figure(
  placement: auto,
  table(
    columns: (1.28fr, 0.42fr, 0.85fr, 0.85fr, 0.52fr, 0.52fr, 0.88fr, 0.88fr, 0.55fr, 0.55fr),
    align: (left, right, right, right, right, right, right, right, right, right),
    toprule,
    [], [], table.cell(colspan: 4, align: center)[*1.0~s (30 seeds)*], table.cell(colspan: 4, align: center)[*10.0~s (30 seeds)*],
    table.hline(start: 2, end: 6, stroke: 0.04em),
    table.hline(start: 6, end: 10, stroke: 0.04em),
    [Instance], [Tgt], [#fox], [LibMVC], [ULSA], [`plus`], [#fox], [LibMVC], [ULSA], [`plus`],
    midrule,
    [`C2000.9`], [80], [*75* (0)], [74 (0)], [--], [--], [77 (0)], [77 (0)], [--], [--],
    [`C4000.5`], [18], [*17* (4)], [-- (0)], [--], [--], [*18* (22)], [17 (0)], [--], [--],
    [`keller6`], [59], [55 (0)], [55 (0)], [--], [--], [*59* (30)], [*59* (30)], [--], [--],
    midrule,
    [`frb50-23-2`], [50], [*49* (9)], [48 (0)], [(8)], [(2)], [*50* (28)], [49 (1)], [(25)], [(25)],
    [`frb50-23-3`], [50], [*49* (0)], [48 (0)], [(2)], [(1)], [49 (8)], [49 (1)], [(7)], [(6)],
    [`frb53-24-1`], [53], [*52* (0)], [51 (0)], [(1)], [(0)], [52 (8)], [52 (0)], [(7)], [(12)],
    [`frb53-24-2`], [53], [*52* (2)], [51 (0)], [(1)], [(1)], [*53* (17)], [52 (1)], [(10)], [(12)],
    [`frb53-24-4`], [53], [*52* (8)], [51 (0)], [(5)], [(2)], [*53* (24)], [52 (0)], [(21)], [(22)],
    [`frb56-25-1`], [56], [*55* (1)], [53 (0)], [(0)], [(1)], [55 (9)], [55 (0)], [(3)], [(5)],
    [`frb56-25-2`], [56], [*55* (0)], [53 (0)], [(0)], [(0)], [*55* (10)], [54.5 (1)], [(4)], [(3)],
    [`frb56-25-3`], [56], [*55* (14)], [54 (0)], [(8)], [(8)], [*56* (30)], [55 (2)], [*56* (30)], [*56* (30)],
    [`frb56-25-4`], [56], [*55* (7)], [53 (0)], [(8)], [(5)], [*56* (29)], [55 (3)], [(27)], [(28)],
    [`frb59-26-1`], [59], [*58* (2)], [56 (0)], [(0)], [(1)], [*58* (13)], [57 (0)], [(6)], [(9)],
    [`frb59-26-2`], [59], [*58* (1)], [56 (0)], [(0)], [(1)], [*58* (7)], [57 (0)], [(5)], [(3)],
    [`frb59-26-3`], [59], [*58* (4)], [56 (0)], [(0)], [(2)], [*59* (23)], [57 (0)], [(12)], [(15)],
    [`frb59-26-4`], [59], [*58* (2)], [56 (0)], [(0)], [(0)], [*58* (9)], [57 (0)], [(3)], [(6)],
    [`frb100-40`], [100], [*95* (0)], [89 (0)], [(0)], [(0)], [*96* (0)], [93 (0)], [(0)], [(0)],
    midrule,
    [*14 FRB hits*], [/420], [*50*], [0], [33], [24], [*215*], [9], [160], [176],
    botrule,
  ),
  caption: [Thirty-seed comparison on the 17 graphs missed by median in `docs/results.csv` (`paper/data/compare.csv`, frozen #fox `2d28777`, CPUs 16--23, shared host). Cells show `median (hits / 30)`; ULSA and `plus` (our reimplementation of `arXiv:2609.02804` repair operators, not the authors' binary) return only complete assignments, so `(hits)` omits medians whenever some trials returned no witness. LibMVC-#numvc exhausted 1.0~s initializing `C4000.5` on all 30 trials (`--`).],
) <tab:compare>

At 1.0~s, #fox achieves a strictly higher median than LibMVC-#numvc on 15 of the 16 graphs with 30 scores from both solvers, tying on `keller6` (both median 55, 0 hits).
On `C4000.5`, LibMVC-#numvc spent the entire second initializing on all 30 trials (no median reported), whereas #fox reached median 17 with 4 hits.
Across the 14 `frb` graphs (420 trials total), #fox records 50 target hits at 1.0~s versus 33 for Rosin's ULSA, 24 for `plus`, and 0 for LibMVC-#numvc.

Extending the budget to 10.0~s sharpens both the strengths and the remaining ceiling of each solver:
- *`keller6` and `C4000.5` resolved; `C2000.9` tied*: Both #fox and LibMVC-#numvc reach the target 59 on `keller6` in all 30 of 30 trials (median 59), after tying at median 55 at one second.
  On `C4000.5`, #fox reaches the proven optimum 18 in 22 of 30 trials (median 18), while LibMVC-#numvc finishes initialization and reaches median 17 (0 hits).
  On `C2000.9`, both solvers tie at median 77 (0 hits against lower bound 80).
- *14 `frb` misses at 10.0~s*: Total target hits out of 420 trials climb to 215 for #fox (6 of 14 graphs solved by median), 176 for `plus`, 160 for Rosin's ULSA, and 9 for LibMVC-#numvc (0 medians); because ULSA and `plus` return only complete assignments, we report their total hit counts (four graphs each exceed 15 hits, and one graph reaches 30 of 30).
  On `frb56-25-3`, #fox, ULSA, and `plus` all reach target 56 in 30 of 30 runs.
- *Remaining misses and limits*: Even at 10.0~s, #fox still misses the target by median on 9 of the 17 graphs (`C2000.9`, `frb100-40`, and seven `frb50`--`frb59` instances), and none of the four solvers finds a size-100 clique on `frb100-40` in 30 ten-second trials (#fox median 96, LibMVC-#numvc median 93).
  Because these 17 graphs were selected specifically as one-second misses and ran on a shared host with repeated seeds across solvers, these counts characterize behavior on hard misses rather than a full-corpus gain, and `plus` reflects our own operator implementation rather than the authors' ULSA+ code~@frb.

== RQ4: Rust Implementation and Multi-Worker Scaling <sec:rust>
// To evaluate both our dependency-free Rust 2024 default solver (`src/`) and parallel portfolio scaling across the full 121-graph corpus, @tab:rust summarizes all 2,420 matched one-second pairs (`bench/rust/validation/w{1,4,8,16}/summary.csv`) on the 16-core Intel Core i9-12900KF host.
@tab:rust reports the original 2,420 pairs on the Intel Core i9-12900KF (`bench/rust/validation/`).
Every pair runs the Rust solver and the frozen C++23 reference (`e233438`) in randomized order on identical pinned cores with the same graph, base seed, and one-second budget (including input reading).
We count a target hit at the first trace event reaching the #np target within 1.0~s, charging each miss 1,000~ms in the mean time to target.
The verifier checked all 4,840 final answers and 103,634 improving cliques against the normalized graphs.

#figure(
  placement: auto,
  table(
    columns: (0.62fr, 0.92fr, 0.92fr, 1.06fr, 1.06fr, 0.95fr, 0.92fr),
    align: (right, right, right, right, right, right, right),
    toprule,
    [Workers], [Once \ (C++ / Rust)], [Majority \ (C++ / Rust)], [Hits / 605 \ (C++ / Rust)], [Mean ms \ (C++ / Rust)], [Rust faster \ / both], [Med. ratio \ (R / C)],
    midrule,
    [1], [109 / *110*], [104 / 104], [521 / *523*], [186.9 / *183.4*], [480 / 521], [0.833],
    [4], [112 / 112], [108 / 108], [*542* / 541], [146.8 / *144.7*], [517 / 541], [0.806],
    [8], [117 / 117], [111 / 111], [554 / *556*], [121.8 / *118.2*], [508 / 554], [0.831],
    [16], [118 / 118], [*113* / 112], [567 / *568*], [106.3 / *101.5*], [507 / 565], [0.824],
    midrule,
    [*Total*], [--], [--], [2,184 / *2,188*], [140.5 / *136.9*], [2,012 / 2,181], [*0.823*],
    botrule,
  ),
  caption: [Matched one-second comparison of the frozen C++23 reference (`e233438`) and the Rust 2024 solver (`0d34968`) across 121 #np graphs and five disjoint base seeds (`bench/rust/validation/`, 605 pairs per worker count, Intel Core i9-12900KF). Rust matches C++ in target coverage while reducing median time to target by 17.7% among shared hits; 16 workers reach 118 of 121 targets in one second.],
) <tab:rust>

Three findings stand out in @tab:rust:
- *Consistent speedup with matched solution quality*: Across all 2,420 pairs, Rust records 2,188 target hits versus 2,184 for C++, returning identical cutoff clique sizes in 2,401 pairs (larger in 10 pairs, smaller in 9).
  Among the 2,181 pairs where both solvers hit the target, Rust finishes first in 2,012 pairs (92.3%) with a median paired time ratio of 0.823 (a 17.7% reduction), lowering overall mean time to target from 140.5~ms to 136.9~ms.
  The speedup comes from buffered I/O, fast decimal edge parsing, vectorized `repair` scans, and compressed 32-bit group conflict masks (`bench/rust/coverage/work.csv`, cutting grouped loop time by 12.2% at median across 124 two-million-step pairs with identical move histories).
- *Multi-worker scaling resolves most one-second misses*: Scaling Rust from 1 to 16 workers lifts graphs reached at least once from 110 to 118 of 121, majority-solved graphs from 104 to 112 (113 for C++, differing only on `frb56-25-1` at 2 versus 3 hits), and individual trial hits from 523 to 568 out of 605 while cutting mean time to target from 183.4~ms to 101.5~ms.
  At 16 workers, both solvers miss only three targets across all five seeds: `C2000.9`, `frb100-40`, and `frb59-26-2`.
  On the six sustained endurance runs (60--300~s on a shared host), both solvers returned equal clique sizes on five graphs, while C++ reached 79 versus 78 for Rust on `C2000.9` in 120~s.
- *Negative grouped-search experiments kept out of the default solver*: Because remaining `frb` misses motivate richer escape moves, we tested two targeted additions to grouped search on 20--21 hard `frb` instances and rejected both after controlled trials.
  Bounded neighborhood backtracking (`bench/rust/coverage/neighborhood.csv`, `79813c2`) reached 70--75 hits across 200 0.8~s runs versus 76 for standard grouped search.
  Reversing the conflicting-endpoint tie order during stalls with an offline policy or random coin flip (`bench/rust/perturb/`, `archive/research/perturb-rust`) reached 77 and 76 hits across 210 one-second runs versus 80 for standard search (48 and 52 versus 56 at two million steps; permutation $p >= 0.439$).
  We therefore keep standard ULSA-style grouped search as the default.

#paragraph[Replication on a shared host][
We repeated the 2,420 pairs with the updated Rust solver on a shared Intel Core i7-13700 (`bench/rust/prime/`).
Rust reached the target in 2,089 runs and C++ in 2,086.
At 16 workers, Rust hit 113 of 121 targets at least once and C++ hit 112.
Among the 2,075 pairs where both succeeded, the median ratio of Rust to C++ time was 0.765.
We checked 97,319 improving cliques and all 4,840 final answers.
For 619 Rust answers on 39 graphs, we also verified optimality by reconstructing 559 independent-set partitions and 60 complement matchings.
The two studies differ in hardware and background load, so we cannot attribute changes in coverage to the solver revision alone.
]

#paragraph[Replication on the original host][
On the i9-12900KF, Rust `3b1504d` reached 2,185 targets in 2,420 trials and C++ reached 2,187.
The solvers returned equal clique sizes at the cutoff in 2,390 pairs.
Among the 2,179 pairs where both succeeded, Rust reached the target first in 1,928, with a median paired time ratio of 0.868.
The mean time including misses was 137.0~ms for Rust and 139.7~ms for C++.
With 16 workers, both solvers reached 117 of 121 targets at least once.
We checked 103,051 improving cliques, 4,840 final answers, and 695 Rust optimality claims across 42 graphs.
]

#paragraph[Four remaining misses][
We reran the four graphs missed at 16 workers in the i9-12900KF replication with four workers and five seeds on the shared i7-13700.
Within the 20~s runs, the median on `keller6` increased from 56 at 5~s to 59 at 20~s.
All five runs reached 59 between 6.294 and 10.770~s.
Over the same interval, the median rose from 76 to 77 on `C2000.9` and from 96 to 97 on `frb100-40`.
On `frb59-26-2`, all five runs ended at 58.
In three runs every vertex in the one missing group conflicted with at least two selected vertices.
]

#paragraph[Optional exact search][
On the shared i7-13700, we paired the default solver and `--exact` at revision `62c7c81` with four workers and one seed (940001).
In one second per graph, the default proved 30 optima on the 121 graphs and `--exact` proved 59.
Of these 59 proofs, 27 came from branch and bound, 29 from partitions, and three from matchings.
The two configurations returned equal clique sizes on 119 graphs.
The two gains came from partition search on `frb45-21-5` and `frb53-24-3`.
A single seed gives little evidence of a change in solution quality.

On seven additional networks (5,242 to 281,903 vertices, e.g., Epinions and Brightkite) with a two-second budget, the default proved one optimum and `--exact` proved six.
Both configurations returned the same size on every network.
In separate five-seed trials of `3b1504d`, cooperative, adaptive and independent workers tied in median clique size on each network.
On Epinions, the median time to reach size 23 was 0.085~s in cooperative mode and 0.920~s in independent mode.
Cooperative workers also returned fewer distinct final cliques (one versus four at the median).
]

#paragraph[Single-core comparison with six external configurations][
We compared Rust `1dd2338` with six configurations on all 121 graphs using the i9-12900KF.
For each graph and seed (101 through 105), we ran the seven configurations in random order on the same performance core.
We repeated the schedule with a 10~s budget.
The parent process measured elapsed time from launch to receipt of a complete vertex list, including input and output.
// We converted the graphs before timing and checked each reported clique against the original graph.
We converted inputs beforehand and checked each final witness on the original graph.
]

#figure(
  table(
    columns: 5, align: (left, right, right, right, right),
    toprule,
    table.header([Configuration], [Graphs at 1~s], [Graphs at 10~s], [Hits at 1~s], [Hits at 10~s]),
    midrule,
    [#fox], [*106*], [*117*], [*531*], [*576*],
    [LibMVC-#numvc], [81], [91], [399], [459],
    [#tl("CHILS")], [61], [66], [316], [333],
    [#tl("CHILS") local], [61], [62], [297], [316],
    [#fastw], [49], [60], [248], [300],
    [#tl("StableSolver")], [38], [47], [190], [235],
    [#amc], [21], [22], [112], [120],
    botrule,
  ),
  caption: [
    #fox reached 11 more targets by majority when we increased the budget from 1 to 10~s.
//     Graph counts require at least three hits in five trials per graph (121 graphs).
    We count a graph if at least three of five seeds reach its target.
//     Hit counts include every trial that reached the target (605 trials per configuration).
    We count hits over all 605 trials.
  ],
) <tab:rust-contest>

At 10~s, #fox returned a larger median clique than every other configuration on 27 graphs and tied the largest median on 94 (@tab:rust-contest).
We ran #tl("CHILS") on the complement with one thread and either four solutions or one.
At 1~s, #tl("StableSolver") produced no complete report on 20 trials, which we counted as misses.
All 4,235 trials at 10~s produced valid cliques.

On `frb53-24-2` and `frb56-25-1`, #fox reached the target twice in five trials at 10~s.
// No configuration reached 80 on `C2000.9` or 100 on `frb100-40`.
No single-core configuration reached 80 on `C2000.9` or 100 on `frb100-40` within 10~s.
These two targets have different meanings.
The former is a lower bound and the latter a proven optimum.

#paragraph[GPU and CPU workers][
On the same i9-12900KF with a GeForce RTX 3080 Ti, we compared 16 CPU workers, a GPU with one host thread, and a hybrid with one GPU thread and 15 CPU workers.
Each GPU batch runs 2,048 searches, one per warp.
The GPU uses grouped repair when #fox finds a partition and otherwise grows a clique by adding, exchanging, and dropping vertices.
The host checks GPU improvements on the original graph.
We ran the three configurations in random order on each graph with seeds 871001, 871033, and 871065.
We scored improvements within 1~s of solver startup using internal timestamps, including input and setup time.
]

#figure(
  table(
    columns: 5, align: (left, right, right, right, right),
    toprule,
    table.header([Workers], [Graphs / 121], [Hits / 363], [Proofs / 363], [First clique (ms)]),
    midrule,
    [16 CPU], [113], [340], [115], [2.7],
    [GPU], [107], [323], [108], [219.9],
    [GPU + 15 CPU], [*116*], [*347*], [*122*], [3.3],
    botrule,
  ),
  caption: [
    Hybrid search reached the target on at least two of three seeds for 116 graphs.
    We report verified optimality proofs separately from target hits and give the median time to the first clique.
  ],
) <tab:gpu>

Hybrid search found a larger clique than 16 CPU workers in nine trials, tied in 351, and lost in three (@tab:gpu).
// Seven gains came on BHOSLIB and two on `C4000.5`.
Seven gains came on BHOSLIB (e.g., two on `frb53-24-1`) and two on `C4000.5`.
The three losses came on `keller6` and `C2000.9`.
The CPU workers supplied the final hybrid clique before GPU setup finished in at least 340 trials.

We also ran 123 additional GPU trials on the 41 BHOSLIB graphs.
Half the warps could reuse parts of the eight assignments with the fewest conflicts in the previous batch.
This change tied independent restarts on 120 trials and lost one vertex on each of the remaining three.
We retained independent restarts by default.

#paragraph[Two ten-minute runs][
On `C2000.9`, a hybrid run with seed 870201 reached 79 vertices in 20.19~s and 80 in 472.64~s.
We verified all 3,160 edges of this clique, which matches the reference lower bound.
On `frb100-40`, an earlier hybrid prototype with shared assignments and seed 870101 reached 98 vertices in 18.55~s and found no larger clique by 600~s.
We verified all 4,753 edges.
These single runs give no estimate of the probability of repeating either result.
]

= Related Work <sec:related>
We group related work along four technical axes—local search for MCP/MVC, CSP search on hidden-optimum benchmarks, exact solvers and reductions, and algorithm selection—and contrast each with #fox.

#paragraph[Local search for MCP and MVC][
Stochastic local search for MCP evolved through tabu search~@tabu, reactive local search~@reactive, Dynamic Local Search (DLS)~@dls, Phased Local Search (PLS)~@pls, multi-neighborhood swap heuristics~@grosso, Breakout Local Search~@bls, ant colony optimization~@ants, distributed ant-based optimization (ASMC and parallel #amc)~@asmc @amc, and memetic methods~@mem (surveyed in~@wu @review).
On the complement side, #numvc~@numvc introduced two-stage vertex exchange and dynamic edge weighting with forgetting for minimum vertex cover.
Separately, configuration-checking and sampling heuristics such as #tl("LSCC")~@lscc and #fastw~@fast target the maximum weight clique problem, with #fastw emphasizing massive sparse graphs.
In contrast to single-neighborhood solvers that apply one move operator uniformly, we integrate bit-parallel PLS (`bit_pls`) and AVX2 flat-CSR weighted repair (`repair_csr`) behind lightweight structural detectors that switch to specialized engines when structure is present.
]

#paragraph[Unweighted CSP local search and planted benchmarks][
BHOSLIB (`frb`) benchmarks come from Model RB random CSP instances designed to embed hidden optima near the phase transition~@xx @bhos; a size-100 optimality certificate for `frb100-40` was established only recently~@frb.
Rosin~@rosin demonstrated that unweighted local search (ULSA) over CSP variable domains outperforms generic graph heuristics on random CSP benchmarks.
In parallel, planted-clique theory~@planted studies recovering hidden cliques in random graphs, motivating the camouflaged DIMACS `brock` benchmarks~@dimacs.
In contrast to CSP solvers that require explicit variable domains as input, #fox recovers uniform independent-set partitions in $G$ directly from raw DIMACS edge lists (`Groups::detect`), accelerates ULSA using L1-resident 6-bit/8-bit SIMD tables, and applies budgeted two-hop overlap ranking to guide PLS on `brock`.
]

#paragraph[Exact solvers, reductions, and certificates][
Exact MCP solvers pair branch-and-bound with incremental greedy coloring bounds~@tomita, bit-parallel adjacency encoding~@bb, and MaxSAT reasoning as in #tl("CliSAT")~@clisat.
Parallel and sparse exact frameworks (e.g., PMC~@pmc, core-peeling solvers~@chang @wal, #tl("HP-MC")~@hpmc, and reduction-based independent-set solvers~@lamm) exploit low degeneracy and balanced tree shapes~@shape, while recent work explores reduction-based upper bounds~@krpan and proof logging~@prove.
// Unlike certifying exact solvers, #fox is an incomplete heuristic.
// However, we incorporate exact sub-procedures where they are cheap—specifically Steiner-triple core reduction, exact small-graph MVC extraction inside grouped search (for at most 24 conflicts), and König-theorem matching on sparse bipartite complements.
#fox uses exact procedures for selected subproblems, including vertex cover extraction on at most 24 conflicts, matching on sparse bipartite complements, and core peeling.
Other searches can reach the deadline with only a lower bound.
]

#paragraph[Algorithm selection and empirical evaluation][
Instance-space analysis~@isa and dual-channel graph neural selectors~@dual train offline models over graph features to pick an external MCP solver per instance.
Best practices for evaluating stochastic solvers emphasize runtime distributions~@runtime, performance profiles~@profiles, and reproducible benchmark catalogs~@npbench.
// Rather than training an offline ML classifier over separate solver binaries, we embed deterministic, zero-training structural detectors inside a single dependency-free Rust executable (with a frozen C++23 reference) using strict overhead cutoffs and full witness logging.
#fox selects a search method using structural tests on each input graph.
The default Rust executable uses the standard library.
The optional GPU build uses `cudarc` to launch CUDA kernels.
]

#pagebreak(weak: true)
= Limitations, Threats to Validity, and Reproducibility <sec:limits>
// Four limitations and threats to validity qualify our findings:
// - *Incomplete heuristic guarantees*: #fox always emits `"status":"heuristic"` in its JSON output.
//   Except when $m_"comp" = 0$, when `solve_bipartite()` completes augmentation, or when `grouped()` finds a full-size clique matching partition count $c$ (where each group is an independent set in $G$, proving $omega(G) <= c$), #fox provides only a verified lower bound and no optimality proof.
//   In particular, `deg_bound` in `bit_pls` is a degree-based bound that is rarely tight on dense graphs.
// - *Fast-path size thresholds ($n <= 4096$)*: The $n <= 4096$ guard applies specifically to our structural detectors (`triples`, `grouped`) and flat-CSR complement repair (`repair_primary`, `hybrid_dense`), while `overlap_rank` activates only for $128 <= n <= 2048$.
//   Graphs with $n > 4096$ are not rejected; they fall back to `bit_pls`, whose dense bitset adjacency matrix scales quadratically in $n$.
//   Supporting massive sparse networks ($n > 10^4$) will require sparse adjacency storage and core-peeling reductions~@chang @fast.
We identify four limitations.
- *Optimality.* A clique of size $k$ proves $omega(G) >= k$.
//   The Rust solver reports an optimum only if a degree bound, independent partition, matching, peeling, or a trivial graph case also establishes $omega(G) <= k$.
  The Rust solver reports an optimum only if a structural bound, peeling, or exhaustive search also establishes $omega(G) <= k$.
  Reaching a reference target alone does not establish this inequality.
- *Graph size.* All 121 graphs have at most 4,000 vertices.
  The matched comparisons therefore measure bitset search.
//   Separate tests cover CSR storage and the transition to bitsets after peeling, but these tests cannot establish performance on large networks.
  Only four of the seven additional networks retained a core large enough for sparse local search.
  These trials give limited evidence about scalability.
  The 128~MiB limit applies to the bitset matrix alone.
  Input buffers, CSR lists, and worker state require additional memory.
// - *Remaining misses (`C2000.9`, `frb100-40`, and hard `frb`)*: While 16 workers at 1.0~s reach 118 of 121 targets at least once (@sec:rust) and 10.0~s with one worker resolves `keller6` (30/30 hits for both #fox and LibMVC-#numvc) and `C4000.5` (22/30 hits), three graphs (`C2000.9`, `frb100-40`, and `frb59-26-2`) remain missed at 16 workers and 1.0~s, and nine of the 17 selected misses remain unsolved by median at 10.0~s with one worker (`C2000.9` at median 77 versus 80; `frb100-40` at median 96 versus 100, 0/30 across all four solvers).
- *Remaining misses (`C2000.9`, `frb100-40`, and hard `frb`)*: In the original comparison, 16 workers at 1.0~s reach 118 of 121 targets at least once (@sec:rust).
  At 10.0~s with one worker, #fox reaches the targets on `keller6` (30/30 hits for both #fox and LibMVC-#numvc) and `C4000.5` (22/30 hits).
  The original 16-worker runs miss `C2000.9`, `frb100-40`, and `frb59-26-2` on all five seeds.
  With one worker at 10.0~s, the median still falls short on nine of 17 graphs, including `C2000.9` (77 versus 80) and `frb100-40` (96 versus 100).
  At 1.0~s in the single-worker five-seed benchmark, #fox also trails saved #numvc by median on `keller6` (`hybrid-repair`, 55 versus 57) and `C2000.9` (`dense-repair`, 75 versus 76).
- *Threats to validity and experimental limits*: First, the single-worker external baseline comparisons, ablations, and follow-up sweeps (`RQ1`--`RQ3`) ran on a shared Intel Core i7-13700 host with concurrent background load, and `docs/results.csv` compares refreshed `2d28777` runs against earlier saved competitor rows on the same hardware.
  Second, the 17-graph comparison (`paper/data/compare.csv`) focuses on selected one-second misses with repeated seeds across solvers, compares #fox (inferred groups, partial cliques) against ULSA/`plus` (given domain layouts, complete assignments only), and evaluates our own reimplementation of `arXiv:2609.02804` repair operators rather than the authors' ULSA+ binary.
//   Third, while the Rust-versus-C++ multi-worker study (`RQ4`) ran in randomized pairs on pinned cores of the 16-core Intel Core i9-12900KF, we did not rerun external baselines on that host or in multi-worker configurations.
//   Third, both matched studies randomized solver order and pinned each pair to the same cores.
  Third, all three matched studies randomized solver order and pinned each pair to the same cores.
//   Background processes shared the replication host.
  Other jobs shared the i7-13700.
  We monitored background CPU use during the i9-12900KF replication but did not reserve the machine exclusively.
//   We did not rerun external baselines on the i9-12900KF or with multiple workers.
  The external configurations in @tab:rust-contest each used one core.
  We measured complete outputs at the parent process, so their timing includes reporting costs.
  The Rust and C++ replications used timestamps inside each solver.
  The GPU comparison used three seeds per graph and different hardware resources for each configuration.
  We cannot attribute improvements after GPU setup to a particular worker.
  Finally, unfinished longer-horizon sweeps (60~s--1,800~s) are excluded.
  Accordingly, we make no state-of-the-art claim.

#paragraph[Reproducibility][
All source code, tests, and archived tables reside at #link("https://github.com/dynaroars/cliquefox")[`https://github.com/dynaroars/cliquefox`] (dashboard: #link("https://roars.dev/cliquefox/")[`https://roars.dev/cliquefox/`])~@fox.
External comparisons and ablations (`RQ1`--`RQ3`) evaluate frozen C++ `2d28777` via `docs/results.csv`, `docs/trials.csv` (`b41af42`), `docs/frontier.csv`, `docs/frontier.jsonl` (`b2131f2`, verified via `bench/frontier_report.py verify --out docs`), and `paper/data/compare.csv` with `paper/data/compare-10s.jsonl` (124 rows); LibMVC-#numvc uses commit `cbcbd53c434b0de096f26b9e91812439ae35f304`~@libmvc.
Commit `71308f6` (carried into `e233438` and Rust) adds a zero-budget greedy fallback (`docs/deadline.jsonl`).
// Multi-worker Rust-versus-C++ archives (`RQ4`) reside in `bench/rust/validation/w{1,4,8,16}/` (verified via `bench/rust/match.py` and `bench/rust/endurance.py`), alongside replay (`bench/rust/replay.csv`) and negative grouped-search logs (`bench/rust/coverage/neighborhood.csv`, `bench/rust/perturb/`).
// For RQ4, `bench/rust/match.py` verifies the original trials in `bench/rust/validation/` and the replication in `bench/rust/prime/`.
For RQ4, `bench/rust/match.py` verifies the original trials in `bench/rust/validation/` and the replications in `bench/rust/prime/` and `bench/rust/taco/`.
Each directory contains the run records and a summary by graph for each worker count.
The single-core comparisons in @tab:rust-contest use `bench/rust/external/` and its `10s/` subdirectory.
The checker `bench/rust/contest_report.py` verifies witnesses, trial schedules, and graph hashes.
The GPU comparison and the checker for @tab:gpu are in `bench/rust/portfolio/` and `bench/rust/portfolio.py`.
The separate four-worker trials and instructions for obtaining the seven networks are in `bench/rust/diagnostics/`.
// Building and testing the Rust solver (eight unit tests plus 19 CLI tests in `tests/test_cliquefox.py`) uses Cargo and Python~3 (`make test`); the C++23 reference uses `make test-reference`.
// Run `make test` for Rust and `make test-reference` for the C++23 reference.
Test the Rust solver with `make test` and the C++ reference with `make test-reference`.
The independent checker in `bench/rust/proof.py` reconstructs upper bounds from the graph without consulting benchmark targets.
]

#pagebreak(weak: true)
= Conclusion <sec:conclusion>
We presented #fox, a structure-aware maximum clique heuristic that pairs fast graph profiling and lightweight structural detection with five specialized sub-engines guarded by explicit witness and overflow invariants.
Across 121 #np graphs at 1.0~s with one worker, frozen C++ #fox (`2d28777`) matches 104 of 121 reference targets by median against saved #numvc (79), #fastw (53), and #amc (21) runs, winning on 36 graphs and losing on two against #numvc (+70 total median vertices).
Single-change ablations across 1,440 trials show which components measurably drive these gains: partition detection and SIMD on `frb`, Steiner-triple reduction on `MANN_a`, exact bipartite matching on `hamming`, two-for-one swaps on `brock400_1` and `C4000.5`, and separating plan selection (`brock400_1`) from low-overlap vertex ranking (`brock800_1`), while showing that exact small-cover extraction and two-step rescue are neutral on the tested 1.0~s `frb` runs.
On the 17 selected missed graphs, extending the budget from 1.0~s to 10.0~s raises #fox's 14-`frb` hits from 50 to 215 of 420 trials (versus 0/9 for LibMVC-#numvc, 33/160 for Rosin's ULSA, and 24/176 for our reimplementation of ULSA+ repair operators) and solves `keller6` (30/30 hits) and `C4000.5` (22/30 hits).
// Finally, across 2,420 matched one-second pairs on a 16-core host, our default Rust 2024 port matches the frozen C++23 reference in solution quality (2,188 versus 2,184 hits), cuts median time to target by 17.7% among shared hits, and reaches 118 of 121 targets in one second with 16 workers.
// Future work includes closing the remaining gap on `C2000.9` and `frb100-40`, extending the $n <= 4096$ fast paths alongside sparse storage and core peeling for larger networks, and evaluating multi-worker external baselines on isolated hardware.
The original Rust port reached 2,188 targets in 2,420 paired runs, compared with 2,184 for the C++ reference.
// The Rust solver now also reports when an upper bound certifies the returned clique and can reduce large sparse inputs before search.
On the same host, the updated Rust solver reached 2,185 targets versus 2,187 for C++.
With one core per configuration, Rust `1dd2338` reached 117 targets by majority at 10~s, compared with 91 for LibMVC-#numvc.
In a separate four-worker trial with one seed per graph, optional branch and bound increased the number of verified optima from 30 to 59.
// Future work includes evaluating sparse search on larger networks, comparing multi-worker external baselines on isolated hardware, and closing the remaining gaps on `C2000.9` and `frb100-40`.
One 600~s hybrid run matched the lower bound of 80 on `C2000.9`, and another reached 98 of 100 vertices on `frb100-40`.
Future work includes measuring how often these runs succeed, evaluating larger sparse networks, and comparing multi-worker baselines on isolated hardware.

#bibliography("cliquefox.bib", style: "ieee", title: "References")
