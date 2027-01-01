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
  // #text(size: 0.9em, fill: luma(80))[December 2026]
  #text(size: 0.9em, fill: luma(80))[January 2027]
]
#v(6pt)

#paragraph[Abstract][
// The Maximum Clique Problem (MCP) asks for a largest set of pairwise adjacent vertices in an undirected graph.
// Because benchmark families exhibit very different graph structures—such as partitioned constraint encodings (`frb`), dense Steiner-triple graphs (`MANN_a`), planted-clique graphs (`brock`), and dense graphs without those patterns (`C`, `keller`)—a single local-search neighborhood rarely performs evenly across all of them.
// We present #fox (revision `2d28777`), an evolution of an earlier baseline (`e311c42`).
// The main idea is to inspect cheap graph statistics and lightweight structural detectors up front, then route each graph to a tailored local-search or exact sub-procedure—handling partitioned domains, triangle decompositions, two-hop overlap, dense complements, or general swap search as appropriate—while guarding witness validity across fallbacks and deadlines.
//
// We evaluate #fox on 121 #np graphs spanning 13 DIMACS and BHOSLIB families under a one-second single-worker budget, independently verifying every returned clique witness.
// In a 363-trial paired revision audit comparing `2d28777` against `e311c42`, `2d28777` raises median target matches from 79 to 100 of 121 graphs (301 versus 234 target-hitting trials; 124 paired wins, 237 ties, and 2 losses) and adds 209 vertices in summed medians.
// Across 2,420 verified one-second trials against saved baseline runs on the same hardware (plus 30 separate native-completion #amc trials), #fox matches 104 of 121 targets by median compared to 79 for #numvc, 53 for #fastw, and 21 for #amc, recording 36 wins, 83 ties, and 2 losses against #numvc by median (+70 total vertices).
// Finding a largest clique in an undirected graph is a classic NP-hard problem whose benchmark families differ sharply in structure.
// Partitioned constraint graphs (`frb`), Steiner-triple graphs (`MANN_a`), camouflaged planted-clique graphs (`brock`), and dense graphs without those patterns (`C`, `keller`) stress different search neighborhoods, so a single move operator rarely works evenly across all of them.
// We present #fox (frozen evaluation revision `2d28777`), a structure-aware local search solver that profiles each input graph, runs bounded structural detectors, and dispatches the graph to a matching search or exact sub-procedure while maintaining explicit witness invariants.
// Single-change ablations across 1,440 trials show which design choices measurably help: partition detection and SIMD cost updates on `frb`, Steiner-triple reduction on `MANN_a`, exact sparse bipartite matching on `hamming`, two-for-one plateau swaps on `brock400_1` and `C4000.5`, and separating plan selection from low-overlap vertex ranking on `brock`.
//
// We evaluate frozen `2d28777` on 121 #np graphs spanning 13 DIMACS and BHOSLIB families under single-worker one-second budgets, plus 30-seed follow-up comparisons at one and ten seconds on the 17 graphs missed by median.
// In a 363-trial paired audit against baseline `e311c42`, `2d28777` raises median target matches from 79 to 100 of 121 graphs (+209 summed median vertices).
// Across 2,420 timed one-second trials against saved baselines (plus 30 separate native-completion #amc trials), #fox matches 104 of 121 targets by median versus 79 for #numvc, 53 for #fastw, and 21 for #amc (36 wins, 83 ties, and 2 losses against #numvc; +70 total vertices).
// On the 14 selected `frb` misses at 1.0~s and 10.0~s, #fox records 50 and 215 target hits out of 420 trials versus 0 and 9 for LibMVC-#numvc, 33 and 160 for Rosin's ULSA, and 24 and 176 for our reimplementation of published ULSA+ repair operators, while both #fox and LibMVC-#numvc reach target 59 on `keller6` in all 30 ten-second trials.
Finding a largest clique in a graph is a classic hard problem whose benchmarks vary sharply in structure.
Because partitioned constraint graphs, triangle-structured graphs, planted-clique graphs, and dense graphs without those patterns stress different search neighborhoods, one local-search strategy rarely works evenly everywhere.
We present #fox, a structure-aware heuristic solver that profiles each graph, detects tractable patterns directly from its edges, and dispatches a matching search or exact procedure while checking solution validity across fallbacks.

// Across 121 benchmark graphs at one second with one worker, #fox matches 104 targets by median versus 79 for #numvc, 53 for #fastw, and 21 for #amc.
Across 121 benchmark graphs at one second with one worker, #fox matches 104 targets by median versus 79 for #numvc and 53 for #fastw.
Single-change ablations show which choices actually help: on `frb100-40`, e.g., disabling partition detection lowers the one-second median from 95 to 89.
On 14 hard partitioned graphs missed at one second, extending the budget from one to ten seconds lifts #fox from 50 to 215 target hits out of 420 trials, outpacing all compared baselines.
]

= Introduction <sec:intro>
Finding a largest clique in an undirected graph is a classic NP-hard problem~@karp that remains hard to approximate within $n^(1 - epsilon)$ in the worst case~@zuckj.
Exact branch-and-bound solvers prove optimality on many sparse and moderately dense graphs~@tomita @clisat.
However, large dense benchmarks from DIMACS~@dimacs and BHOSLIB~@bhos still challenge exact search under tight time budgets.
Under short wall-clock limits, stochastic local search (SLS) heuristics seek a large feasible clique and return an explicit vertex witness that an external checker can verify directly.

In practice, benchmark families exhibit distinct structural properties.
For example, a `frb` graph encodes a random constraint satisfaction problem in which $G$ partitions into fixed-width independent vertex groups, with inter-group nonedges representing forbidden value pairs~@xx.
On such graphs, an unweighted group-level min-conflicts move~@rosin operates directly on the partition structure rather than generic single-vertex swaps.
// By contrast, `MANN_a` instances have density above 0.99 and a complement built from disjoint degree-3 triangles anchored to a small independent core, whereas `brock` graphs embed a planted clique with ordinary vertex degrees and elevated two-hop overlap.
By contrast, the larger `MANN_a` instances (`MANN_a45` and `MANN_a81`, both with density above 0.99, whereas `MANN_a9` has density 0.927) have a complement built from disjoint degree-3 triangles anchored to a small independent core, whereas `brock` graphs camouflage a planted clique with ordinary vertex degrees and anomalously low external two-hop overlap relative to neighbor degrees.
Meanwhile, other dense graphs (e.g., random `C2000.9` and algebraic `keller6`) trigger none of these specialized detectors and rely on dynamic conflict weighting and flip throughput~@numvc.

// This structural diversity motivated evolving #fox from baseline revision `e311c42` to our frozen evaluation revision `2d28777`~@fox.
// Baseline `e311c42` consisted of 453 lines in `cliquefox.cpp` (plus a separate 316-line `parallel.hpp` coordinator) using `std::ifstream` DIMACS parsing, scalar bitset swap search, and nested-vector complement repair.
// Under a one-second budget, `e311c42` returned trivial size-1 cliques on several 4,000-vertex trials (e.g., `C4000.5` and `frb100-40`), lacked partition detection for `frb` and triangle reduction for `MANN_a`, lacked overlap guidance for `brock`, and stored complement adjacency in nested vectors.
// In revision `2d28777`, we address these gaps while keeping dispatch rules explicit and auditable.
// We pair a strict zero-copy `mmap` reader (with FIFO fallback) and deterministic structural detectors with five specialized search engines guarded by explicit witness and overflow invariants.
// Rather than assuming every added mechanism helps equally, we test individual components through 30-seed single-change ablations (`docs/frontier.csv`).
// Those ablations confirm clear gains from partition detection and SIMD cost updates on `frb`, Steiner-triple reduction on `MANN_a`, exact bipartite matching on `hamming`, and two-for-one swaps on `brock400_1` and `C4000.5`, while revealing that `brock400_1` benefits primarily from plan selection whereas `brock800_1` depends on the low-overlap vertex ranking itself, and that exact small-cover extraction and two-step rescue produce no measurable one-second change on the tested `frb` graphs.
// All benchmark tables in this paper evaluate frozen `2d28777` (which shipped with 16 unit tests); we also document follow-up commit `71308f6`, which adds a bounded greedy fallback when preprocessing exhausts the repair budget and extends the test suite to 17 tests.
// We make no state-of-the-art claim across all solvers or budgets, and we explicitly report remaining misses and shared-host limits.
To handle this structural diversity without hiding behavior behind an opaque ensemble, we developed #fox (`2d28777`)~@fox.
#fox pairs a strict zero-copy `mmap` reader (with FIFO fallback) and deterministic structural detectors with five specialized search engines guarded by explicit witness and overflow invariants.
Rather than assuming every added mechanism helps equally, we isolate individual components through 30-seed single-change ablations (`docs/frontier.csv`).
Those ablations confirm clear gains from partition detection and SIMD cost updates on `frb`, Steiner-triple reduction on `MANN_a`, exact bipartite matching on `hamming`, and two-for-one swaps on `brock400_1` and `C4000.5`, while showing that `brock400_1` benefits primarily from plan selection whereas `brock800_1` depends on the low-overlap vertex ranking itself, and that exact small-cover extraction and two-step rescue produce no measurable one-second change on the tested `frb` graphs.
We make no state-of-the-art claim across all solvers or budgets, and we explicitly report remaining misses and shared-host limits.

// In this paper, we make four contributions:
// (i) we present the architecture and five specialized search engines of #fox (`2d28777`), detailing our structural detectors, L1-resident SIMD grouped search, Steiner-triple reduction, bit-parallel overlap-guided local search, flat-CSR repair, and exact sparse bipartite matching (@sec:overview and @sec:engines);
// (ii) we formalize seven correctness invariants protecting witness integrity across fallbacks, bit-packed SIMD updates, exact sub-procedures, and deadlines, together with audit defects fixed in `2d28777` and the zero-budget fallback added in `71308f6` (@sec:invariants);
// (iii) we evaluate `2d28777` across 121 #np graphs via a 363-trial paired revision audit (`docs/audit.csv`) and 2,420 timed one-second trials (+ 30 native #amc trials) against saved #numvc, #fastw, and #amc baselines (`docs/results.csv`, `docs/trials.csv`; @sec:method through @sec:compare); and
// (iv) we isolate which structural choices measurably help via 1,440 single-change ablation trials and 510 label-shuffle trials (`docs/frontier.csv`), and compare `2d28777` at 1.0~s and 10.0~s against LibMVC-#numvc, Rosin's ULSA, and our reimplementation of published ULSA+ repair operators across the 17 selected missed graphs (`paper/data/compare.csv`; @sec:ablate and @sec:compare10).
In this paper, we make four contributions:
(i) we present the architecture and five specialized search engines of #fox (`2d28777`), detailing our structural detectors, L1-resident SIMD grouped search, Steiner-triple reduction, bit-parallel overlap-guided local search, flat-CSR repair, and exact sparse bipartite matching (@sec:overview and @sec:engines);
(ii) we formalize seven correctness invariants protecting witness integrity across fallbacks, bit-packed SIMD updates, exact sub-procedures, and deadlines, together with concrete defects fixed during auditing (@sec:invariants);
(iii) we evaluate #fox across 121 #np graphs via 2,420 timed one-second trials (plus 30 separate native #amc trials) against saved #numvc, #fastw, and #amc baselines (`docs/results.csv`, `docs/trials.csv`; @sec:method and @sec:compare); and
(iv) we isolate which structural choices measurably help via 1,440 single-change ablation trials and 510 label-shuffle trials (`docs/frontier.csv`), and compare #fox at 1.0~s and 10.0~s against LibMVC-#numvc, Rosin's ULSA, and our reimplementation of published ULSA+ repair operators across the 17 selected missed graphs (`paper/data/compare.csv`; @sec:ablate and @sec:compare10).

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
    boxnode((1.35, 5.15), 2.5, 1.05, [DIMACS Input], [`mmap` / `FILE*`], fillcol: luma(246))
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

    boxnode((7.9, -0.25), 10.2, 1.05, [Shared `Incumbent` and Witness Output], [Verified 1-indexed JSON (`status:"heuristic"`, `value`, `vertices`)], fillcol: luma(246))
  }),
  kind: image,
  caption: [Architecture and dispatch pipeline of #fox (`2d28777`). Zero-copy parsing computes graph statistics and invokes bounded structural detectors (shaded) to route each graph to one of five execution plans. The dashed path shows the safe fallback from grouped search to general search when a partition assignment triggers the step-2,048 guard.],
) <fig:arch>

@fig:arch summarizes the #fox architecture.
Every invocation reads a DIMACS graph, writes one profile summary line to standard error in automatic mode (`plan=<name> edges=<m> density=<rho> degree_cv=<cv> profile_us=<us>`), and prints a single JSON object to standard output containing `"status":"heuristic"`, `"value"`, and the sorted 1-indexed `"vertices"` list.
Notably, #fox always emits `"status":"heuristic"` in stdout JSON, even when an internal sub-procedure proves optimality and calls `mark_solved()` to terminate early.

To illustrate the end-to-end interface using archived trials in `docs/trials.csv`, consider the 1,534-vertex BHOSLIB instance `frb59-26-5` ($m = "1,049,829"$, $rho = 0.893$) run for 1.0~s with seed 101 (abbreviated JSON output below, omitting 53 middle vertices):
```text
{"status":"heuristic","value":59,"vertices":[1,40,56,87,...,1495,1511]}
```
Because $n = 1534 <= 4096$ and $rho >= 0.50$, `Groups::detect` checks whether $G$ partitions into uniform independent sets, identifies 59 groups of width 26, and dispatches `plan=grouped`.
In `docs/trials.csv`, seed 101 returns this verified 59-clique in 0.2296~s after marking the incumbent solved.

By contrast, on the planted-clique graph `brock800_4` ($n = 800$, $m = "207,643"$, $rho = 0.650$), neither Steiner triples nor a uniform independent-set partition exists.
// Accordingly, #fox calls `overlap_rank` with a cutoff of one-eighth of the remaining budget, ranks vertices by concentrated two-hop neighborhood overlap, and dispatches `plan=bit-pls`.
Accordingly, #fox calls `overlap_rank` with a cutoff of one-eighth of the remaining budget, ranks vertices with anomalously low common-neighbor overlap relative to neighbor degrees first, and dispatches `plan=bit-pls`.
In `docs/trials.csv`, seed 101 returns the verified 26-clique `[8,17,112,...,714]` (abbreviated from 26 vertices) in 1.0040~s, matching the target 26 across all five archived seeds.
On dense graphs that trigger none of the structural detectors (e.g., `C1000.9` with $n = 1000$, $m = "450,079"$, $rho = 0.901$), the dispatcher bypasses swap search and routes directly to `plan=dense-repair`.

= Structure-Aware Search Engines <sec:engines>
@alg:dispatch formalizes the top-level dispatch and worker execution in `cliquefox/cliquefox.cpp` (`2d28777`).
Given a DIMACS file, wall-clock budget $T$, seed $s$, and thread count $p$, #fox ingests the graph and computes degree statistics (lines 1--4).
In automatic mode, it runs three bounded structural detectors in priority order (lines 5--9): Steiner-triple reduction (`triples`), independent-group partition recovery (`grouped`), and two-hop overlap ranking (`overlap_rank`).
If no detector fires on a medium-density regular graph with at most 300,000 complement edges, lines 10--11 promote the instance into `hybrid-repair` so CSR repair complements bit-parallel swaps.
Each worker $i$ then runs its assigned sub-engine under the shared `Incumbent` and `Exchange` coordinator (lines 12--20), returning the largest verified clique found before the deadline.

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
      #algline(2, 0)[$G <- "read_graph"(P)$; $t_"end" <- "now"() + T$; compute $(n, m, rho, "cv", overline(d), m_"comp")$]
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
      #algline(18, 2)[$"use_repair" <- "repair_primary" or ("hybrid_dense" and "repair_worker")$]
      #algline(19, 2)[run $"solve"(G, i, "use_repair", "fresh", rho, "overlap", t_"end")$ #h(0.6em) #text(fill: luma(95))[\/\/ `bit_pls` and/or `repair_csr`]]
      #algline(20, 0)[*return* sorted 1-indexed witness from shared `Incumbent`]
    ],
  ),
  kind: "algorithm",
  caption: [Top-level structure-aware dispatch and portfolio execution in #fox (`2d28777`). Structural detection runs once before launching workers (lines 5--11), and each worker executes its assigned sub-engine under a shared deadline and incumbent (lines 12--20).],
) <alg:dispatch>

== Zero-Copy DIMACS Ingestion and Profiling <sec:detect>
// Baseline `e311c42` parsed DIMACS files line by line via `std::ifstream`.
// In `2d28777`, we map regular files directly with `mmap` and parse bytes in a single pass with zero dynamic string allocations.
To avoid line-by-line stream parsing overhead on dense multi-million-edge DIMACS files, #fox maps regular files directly with `mmap` and parses bytes in a single pass with zero dynamic string allocations.
When the input is a named pipe or non-seekable FIFO, #fox falls back to buffered `FILE*` streaming.
The parser accepts both `p edge` and `p col` headers, builds a packed 64-bit adjacency bitset matrix (`edges[u * words + (v >> 6)]`), and accumulates exact vertex degrees on the fly.
To reject malformed inputs cleanly, `parse_dimacs_buffer` separates horizontal whitespace (`' '`, `'\t'`) from line endings (`'\r'`, `'\n'`).
It rejects split-newline edges, multi-edge lines, extra header tokens, integer overflows, and trailing non-whitespace characters (e.g., `1 2x`), and emits a stderr warning when the read edge count differs from the declared header count.

From the degree array, `GraphProfile` computes edge count $m$, density $rho = 2m / (n(n-1))$, degree coefficient of variation $"cv"$, average complement degree $overline(d) = (n - 1)(1 - rho)$, and total complement edges $m_"comp"$.
Because our search loops draw random indices frequently, we replace `std::mt19937_64` and modulo reduction with `xoshiro256**` (`FastRng`), Lemire's multiply-shift bounded index, and BMI2 `_pdep_u64` bit selection (`pick_nth_bit`).

== Incremental SIMD Grouped Min-Conflicts Search <sec:grouped>
Random CSP benchmarks such as BHOSLIB (`frb`) construct a graph $G$ from $c$ disjoint independent sets (groups) of equal width $d$, omitting edges between vertices in different groups whenever the corresponding variable-value pair is forbidden~@xx.
Because every group is an independent set in $G$ (equivalently, a clique in $overline(G)$), any clique in $G$ picks at most one vertex per group.
Thus, finding a clique of size $c$ in $G$ is equivalent to finding a conflict-free assignment $a in {0, dots, d - 1}^c$ with no inter-group nonedges among chosen vertices.

#paragraph[Partition detection][
`Groups::detect` first checks whether consecutive blocks of vertices in $G$ form independent sets of uniform width $d in [4, min(64, floor(n / 8))]$ satisfying $d divides n$ and $c = n / d <= 128$.
// If vertices have been permuted, we run up to five randomized passes of `recover()`, greedily growing independent groups in $G$ from unselected vertices and verifying uniform width $d$.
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
// (iii) `vec_mode = 2` ($d > 40$, `max_deg > 62`, or without BMI2) uses 64-byte 8-bit lanes with two 256-bit SIMD operations.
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
// To expose camouflaged planted cliques on regular graphs (e.g., `brock`, with $128 <= n <= 2048$, $0.40 <= rho <= 0.80$, and $"cv" < 0.20$), `overlap_rank` computes two-hop common-neighbor intersection scores via bitwise population counts under a strict $T / 8$ cutoff.
// If positive excess overlap emerges before the cutoff, the `Overlap` phase prioritizes top-ranked vertices during clique growth.
To expose camouflaged planted cliques on regular graphs (e.g., `brock`, with $128 <= n <= 2048$, $0.40 <= rho <= 0.80$, and $"cv" < 0.20$), `overlap_rank` scores each vertex $u$ by its mean common-neighbor count minus the mean degree of its neighbors relative to $n$, computed via bitwise population counts under a cutoff of one-eighth of the remaining wall-clock budget.
If the cutoff expires or the sum of vertex scores is strictly positive, `overlap_rank` discards the ranking and returns empty; otherwise it sorts scores ascending so vertices with anomalously low external overlap receive the lowest ranks, and `Overlap`-phase growth selects vertices maximizing random noise minus rank.
We enforce two additional guards in `2d28777`: if $|C_"best"|$ reaches the graph's degree upper bound (`deg_bound`), `bit_pls` exits early without entering `repair_csr`; and whenever a worker adopts a larger clique from `shared_`, it immediately runs `rebuild_available(); continue;` to expand the imported clique before restarting.

== Flat-CSR Weighted Repair and Exact Bipartite Matching <sec:repair>
Dense graphs ($n <= 4096$) have small complements $overline(G)$, making minimum vertex cover local search in $overline(G)$ (equivalently maximum independent set repair) an effective alternative to clique-side bitset swaps~@numvc.
// In `e311c42`, complement adjacency lived in `std::vector<std::vector<Link>>`.
// In `2d28777`, we flatten $overline(G)$ into a Compressed Sparse Row (CSR) layout storing `uint16_t` neighbor IDs (`nbr_v`), `int` edge IDs (`nbr_e`), and `int32_t` edge weights (`weight`).
To avoid pointer chasing across nested adjacency vectors during complement traversal, we flatten $overline(G)$ into a Compressed Sparse Row (CSR) layout storing `uint16_t` neighbor IDs (`nbr_v`), `int` edge IDs (`nbr_e`), and `int32_t` edge weights (`weight`).
If $m_"comp" = 0$, the graph is $K_n$, so `repair_csr` records all $n$ vertices, calls `mark_solved()`, and exits immediately.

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
Our parallel coordinator (`cliquefox/parallel.hpp`) synchronizes workers through a lock-minimized `Incumbent` (combining an atomic best-size fast path with a mutex-protected witness and `solved_` flag) and an `Exchange` channel.
Workers use indexed stagnation patience ($2 dot i$ on worker $i$, and unbounded patience on worker 0 so the lead worker is never interrupted by imports).
In multi-worker automatic mode outside `grouped` and `triples`, we reserve the final worker as a `fresh` worker running isolated `bit_pls` without importing incumbents.
For `hybrid-repair`, `repair_worker` assigns `repair_csr` when $p = 1$, when $p = 2$ in automatic mode, or when $i = 1$ or $i equiv 2 mod 4$.
Optional `--diagnostics` output emits decile-sampled JSON traces (10%--90% of wall-clock budget) on stderr without changing stdout JSON.
// All archived results in @sec:results use a single worker (`--threads 1`); multi-worker evaluations are ongoing separately and are excluded here.
Our primary 121-graph benchmarks and hard-instance comparisons use a single worker (`--threads 1`); we also report completed 30-seed one-second scaling and four-worker ablation blocks from `docs/frontier.csv` in @sec:ablate.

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
  caption: [Seven correctness invariants enforced in #fox (`2d28777`). Core invariants are exercised by `cliquefox/test_cliquefox.py` and standalone audit checks across multiple compiler and SIMD builds.],
) <tab:invariants>

@tab:invariants summarizes the seven invariants we enforce in frozen `2d28777`.
We pair manual code auditing with the 16-test regression suite shipped with `2d28777` (`cliquefox/test_cliquefox.py`, executed via `make -C cliquefox test`), which we ran across four build configurations: GCC native, AVX2 without BMI2, scalar (no AVX2/BMI2), and Clang with AddressSanitizer and UndefinedBehaviorSanitizer.
Twelve of those 16 tests run with `--diagnostics` and verify both stdout JSON witnesses and every worker's swap-phase sample against the input edge set; the remaining four tests run without `--diagnostics` to verify non-seekable FIFO streaming, malformed DIMACS rejection, declared-versus-read edge warnings, and early degree-bound termination.
Specifically, `test_cliquefox.py` covers 64-bit word boundaries ($n in {0, 1, 63, 64, 65, 127, 128, 129}$), grouped widths across all three SIMD modes ($d in {4, 15, 23, 32, 33, 40, 41, 64}$), shuffled partitions, infeasible fallback on $K_{16,16,16}$, Steiner-triple reduction and violation fallback, a 65-vertex double-star bipartite complement, a 513-vertex sparse odd-cycle complement, two-worker hybrid assignment, and worker roles.
A separate standalone check outside `test_cliquefox.py` also verified a 4,096-vertex odd-cycle complement (returning 4,094).
In addition, all 2,450 archived rows in `docs/trials.csv` and all witness-bearing records in `docs/frontier.jsonl` and `paper/data/compare-10s.jsonl` store explicit 1-indexed vertex lists and input SHA-256 hashes so reported clique sizes are externally verifiable.

// #paragraph[Zero-budget deadline fallback in follow-up commit `71308f6`][
// During our 510-trial label-shuffle experiment (@sec:ablate), one shuffled `frb100-40` trial (seed `410097`, permutation 2) failed to recover groups, entered dense repair with no budget remaining, and returned a singleton under frozen `2d28777`.
// To prevent trivial singleton outputs when preprocessing consumes the entire budget, follow-up commit `71308f6` adds a bounded descending-degree greedy pass (for $n <= 4096$) whenever a non-fresh repair worker starts at or past its deadline with an empty `best_`, together with a 17th unit test (`test_expired_budget`), raising the current repository suite to 17 tests.
// On a zero-second regression test (`docs/deadline.jsonl`) using that same shuffled `frb100-40` input, `71308f6` returns 71 vertices versus 1 for `2d28777`; across all 121 original inputs at zero seconds, `71308f6` returns a larger clique on 98 graphs and ties on 23 (note that this fallback can finish slightly after the deadline).
// To keep comparisons clean and consistent, every benchmark table in @sec:results evaluates frozen `2d28777`.
// ]

= Experimental Methodology <sec:method>
// We evaluate frozen #fox `2d28777` strictly from complete, archived CSV and JSONL logs (`docs/audit.csv`, `docs/results.csv`, `docs/trials.csv`, `docs/frontier.csv`, `bench/FRONTIER.md`, and `paper/data/compare.csv`).
We evaluate frozen #fox `2d28777` strictly from complete, archived CSV and JSONL logs (`docs/results.csv`, `docs/trials.csv`, `docs/frontier.csv`, `bench/FRONTIER.md`, and `paper/data/compare.csv`).
We exclude all unfinished longer-horizon sweeps (60~s--1,800~s) from our tables and claims.
// Our evaluation answers four concrete research questions:
// - *RQ1 (Revision evolution)*: How much does frozen `2d28777` improve over baseline `e311c42` across all 121 #np graphs under paired one-second trials (@sec:audit)?
// - *RQ2 (Broad one-second comparison)*: How does `2d28777` compare against saved #numvc, #fastw, and #amc runs across all 121 graphs at 1.0~s (@sec:compare)?
// - *RQ3 (Structural ablations and label sensitivity)*: Which structural detectors, SIMD layouts, and local-search operators measurably affect solution size or runtime, and how sensitive is partition recovery to vertex relabeling (@sec:ablate)?
// - *RQ4 (Selected hard-instance comparison at 1.0~s and 10.0~s)*: On the 17 graphs missed by median at 1.0~s, how does `2d28777` perform at 1.0~s and 10.0~s against LibMVC-#numvc, Rosin's ULSA, and our reimplementation of published ULSA+ repair operators, and which instances remain missed (@sec:compare10)?
Our evaluation answers three concrete research questions:
- *RQ1 (Broad one-second comparison)*: How does #fox (`2d28777`) compare against saved #numvc, #fastw, and #amc runs across all 121 #np graphs at 1.0~s (@sec:compare)?
- *RQ2 (Structural ablations and label sensitivity)*: Which structural detectors, SIMD layouts, and local-search operators measurably affect solution size or runtime, and how sensitive is partition recovery to vertex relabeling (@sec:ablate)?
- *RQ3 (Selected hard-instance comparison at 1.0~s and 10.0~s)*: On the 17 graphs missed by median at 1.0~s, how does #fox perform at 1.0~s and 10.0~s against LibMVC-#numvc, Rosin's ULSA, and our reimplementation of published ULSA+ repair operators, and which instances remain missed (@sec:compare10)?

#paragraph[Benchmark corpus][
Our corpus contains 121 unweighted graphs from #np~@npbench covering 13 DIMACS~@dimacs and BHOSLIB~@bhos families: `frb` (41 graphs, including `frb100-40`~@frb), `p_hat` (15), `brock` (12), `san` (11), `C` (7), `c-fat` (7), `hamming` (6), `gen` (5), `MANN_a` (4), `johnson` (4), `sanr` (4), `keller` (3), and `DSJC` (2).
Graph sizes span 28 to 4,000 vertices, and densities range from 0.036 (`c-fat500-1`) to 0.999 (`MANN_a81`).
In #np's reference metadata, 73 targets are proven optima, 40 are author-reported optima (`frb30`--`frb59`), and 8 are best known lower bounds (e.g., `C1000.9`, `C2000.9`, and `keller6`).
]

#paragraph[Archived datasets and protocol][
// We organize our evidence into four separate archived datasets so paired revisions, saved baselines, single-change ablations, and selected-miss follow-ups remain distinct:
// (i) *Paired revision audit (`docs/audit.csv`)* compares `2d28777` directly against baseline `e311c42` across all 121 graphs under a 1.0~s wall-clock limit and one worker (`--threads 1`) over three fresh seeds (`92133, 92137, 92141`; 363 paired trials), followed by a 12-seed retest (`99441..99485`, step 4; 24 paired trials) on the two graphs (`C2000.9` and `keller6`) that showed any single-trial loss.
We organize our evidence into three separate archived datasets so saved baselines, single-change ablations, and selected-miss follow-ups remain distinct:
(i) *Refreshed four-solver benchmark (`docs/results.csv`, `docs/trials.csv`)* comprises 2,420 timed one-second trials—121 graphs $times$ 5 seeds (`101..105`) $times$ 4 solvers (#fox `2d28777`, #numvc, #fastw, and #amc; 605 trials each)—on an Intel Core i7-13700 pinned to performance cores `0,2,4,6,8,10,12,14`, plus 30 separate uninstrumented 25-stage `native` #amc trials on six `brock` graphs (2,450 verified witness rows total).
(ii) *Frontier ablations, label shuffle, and worker scaling (`docs/frontier.csv`, `docs/frontier.jsonl`)* run complete 30-seed blocks (base seeds starting at `410001`, step 8) at 1.0~s using frozen `2d28777` and single-change builds (`bench/ablate.py`): 1,440 ablation trials across 12 targeted graphs, 510 vertex-permutation trials across the 17 missed graphs (five random permutations $times$ six seeds each, inverting each permutation before checking witnesses), and 360 scaling trials at 1, 2, 4, and 8 workers on `keller6`, `C2000.9`, and `frb100-40`.
(iii) *Selected-miss 1.0~s and 10.0~s comparison (`paper/data/compare.csv`, 124 summary rows)* evaluates the 17 graphs where `2d28777` missed the reference target by median in `docs/results.csv` (14 `frb` graphs plus `C2000.9`, `C4000.5`, and `keller6`) over 30 seeds at both 1.0~s (raw records in `docs/frontier.jsonl`) and 10.0~s (raw records in `paper/data/compare-10s.jsonl`), pinned to CPUs 16--23 on the same Intel Core i7-13700 host.
]

#paragraph[Baselines and shared-host disclosure][
// In the 121-graph suite, we compare #fox against three saved open-source heuristics: #numvc~@numvc (dynamic weighted minimum vertex cover local search on $overline(G)$), #fastw 2.0~@fast (a maximum-weight clique heuristic targeting massive sparse graphs, run with unit weights and sampling parameters 4 and 64), and #amc~@amc (ant colony optimization, checkpointed at 1.0~s in the main suite and also run natively for 25 stages on six `brock` graphs).
In the 121-graph suite, we compare #fox against three saved open-source heuristics: #numvc~@numvc (dynamic weighted minimum vertex cover local search on $overline(G)$), #fastw 2.0~@fast (a maximum-weight clique heuristic targeting massive sparse graphs, run with unit weights and sampling parameters 4 and 64), and #amc~@asmc @amc, a historical ant-based optimization (ABO) baseline extending the sequential distributed-ants algorithm ASMC~@asmc (explicitly distinguished from ant colony optimization in~@amc).
In our harness (`bench/compare.py`), #amc is compiled without `-fopenmp` and executed on a single CPU with a 1.0~s checkpoint (with 30 uninstrumented 25-stage `native` runs on six `brock` graphs kept separate); this setup therefore evaluates #amc as a historical single-worker baseline and is not a test of parallel scaling or modern ant-based methods.
In the 17-graph follow-up (`paper/data/compare.csv`), we compare #fox against LibMVC-#numvc~@libmvc (commit `cbcbd53c434b0de096f26b9e91812439ae35f304`, June 14, 2022, patched from `try_step = 100000` to `100` so time checks fire frequently, retaining only improvements observed before the deadline) on all 17 graphs; on the 14 `frb` graphs we additionally run Rosin's original ULSA executable~@rosin and `plus`, our own reimplementation of the additional repair operators described in `arXiv:2609.02804`~@frb (we have not tested the authors' ULSA+ binary).
Note an important structural asymmetry: Rosin's ULSA and `plus` receive the explicit CSP domain partition as input and return only complete conflict-free assignments (a blank median means some trials returned no witness), whereas #fox infers groups directly from DIMACS edges and can return partial cliques.
Every solver is charged file reading inside the requested budget, while graph normalization and complement precomputation occur in advance for complement-side solvers.
// All `2d28777` refreshes, paired audits, ablations, and follow-up comparisons ran on a *shared* Intel Core i7-13700 host with concurrent background activity; in `docs/results.csv` and `docs/trials.csv`, only the #fox rows were refreshed for `2d28777` against earlier saved competitor rows on the same machine, and seeds repeat across solvers and graphs in the 30-seed blocks.
All `2d28777` runs, ablations, and follow-up comparisons ran on a *shared* Intel Core i7-13700 host with concurrent background activity; in `docs/results.csv` and `docs/trials.csv`, only the #fox rows were refreshed for `2d28777` against earlier saved competitor rows on the same machine, and seeds repeat across solvers and graphs in the 30-seed blocks.
We therefore treat measurements as exploratory empirical evidence, emphasizing large-margin differences, target-hit counts, and ablations rather than small single-vertex shifts.
]

= Experimental Results <sec:results>
// We answer `RQ1` through `RQ4` in order: paired revision evolution (@sec:audit), four-solver 1.0~s comparison (@sec:compare), single-change ablations and label sensitivity (@sec:ablate), and 1.0~s versus 10.0~s hard-instance comparison (@sec:compare10).
We answer `RQ1` through `RQ3` in order: four-solver 1.0~s comparison across all 121 graphs (@sec:compare), single-change ablations and label sensitivity (@sec:ablate), and 1.0~s versus 10.0~s hard-instance comparison (@sec:compare10).

// == RQ1: Revision Audit (`2d28777` versus `e311c42`) <sec:audit>
// (Dropped internal-commit comparison so evaluation focuses on external baselines and single-change ablations.)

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
// Second, #amc's 1.0~s checkpoint interrupts its multi-stage ant schedule on larger instances.
// To check whether truncation alone explains #amc's gap on `brock`, we examine the 30 `native` uninstrumented 25-stage #amc runs in `docs/trials.csv` (five seeds each on six `brock` graphs): #amc reaches medians 19, 10, 23, 23, 18, and 18 on `brock200_1`, `brock200_2`, `brock400_1`, `brock400_2`, `brock800_1`, and `brock800_2` (taking up to 5.08~s), whereas #fox finds the proven optima 21, 12, 27, 29, 23, and 24 within 1.0~s on every seed.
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
// - *Label invariance (`shuffle`) and worker scaling (`scale`)*: Across five random vertex permutations $times$ six seeds on the 14 `frb` misses (`docs/frontier.csv`), shuffled inputs matched original labels in aggregate at 50 of 420 target hits (with per-graph variation and one shuffled `frb100-40` seed `410097` permutation 2 falling back to dense repair and returning size 1, which motivated commit `71308f6`).
// - *Label sensitivity (`shuffle`) and worker scaling (`scale`)*: Across five random vertex permutations $times$ six seeds on the 14 `frb` misses (`docs/frontier.csv`), shuffled inputs matched original labels in aggregate at 50 of 420 target hits, though individual graph outcomes varied and one shuffled `frb100-40` trial (seed `410097`, permutation 2) fell back to dense repair and returned size 1, motivating commit `71308f6`.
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
// - *`keller6` and `C4000.5` resolved; `C2000.9` tied*: Both #fox and LibMVC-#numvc reach the target 59 on `keller6` in all 30 of 30 trials (median 59), eliminating the one-second `keller6` gap at ten seconds.
- *`keller6` and `C4000.5` resolved; `C2000.9` tied*: Both #fox and LibMVC-#numvc reach the target 59 on `keller6` in all 30 of 30 trials (median 59), after tying at median 55 at one second.
  On `C4000.5`, #fox reaches the proven optimum 18 in 22 of 30 trials (median 18), while LibMVC-#numvc finishes initialization and reaches median 17 (0 hits).
  On `C2000.9`, both solvers tie at median 77 (0 hits against lower bound 80).
// - *14 `frb` misses at 10.0~s*: Total target hits out of 420 trials climb to 215 for #fox (6 of 14 graphs solved by median), 176 for `plus` (1 median), 160 for Rosin's ULSA (1 median), and 9 for LibMVC-#numvc (0 medians).
- *14 `frb` misses at 10.0~s*: Total target hits out of 420 trials climb to 215 for #fox (6 of 14 graphs solved by median), 176 for `plus`, 160 for Rosin's ULSA, and 9 for LibMVC-#numvc (0 medians); because ULSA and `plus` return only complete assignments, we report their total hit counts (four graphs each exceed 15 hits, and one graph reaches 30 of 30).
  On `frb56-25-3`, #fox, ULSA, and `plus` all reach target 56 in 30 of 30 runs.
- *Remaining misses and limits*: Even at 10.0~s, #fox still misses the target by median on 9 of the 17 graphs (`C2000.9`, `frb100-40`, and seven `frb50`--`frb59` instances), and none of the four solvers finds a size-100 clique on `frb100-40` in 30 ten-second trials (#fox median 96, LibMVC-#numvc median 93).
  Because these 17 graphs were selected specifically as one-second misses and ran on a shared host with repeated seeds across solvers, these counts characterize behavior on hard misses rather than a full-corpus gain, and `plus` reflects our own operator implementation rather than the authors' ULSA+ code~@frb.

= Related Work <sec:related>
We group related work along four technical axes—local search for MCP/MVC, CSP search on hidden-optimum benchmarks, exact solvers and reductions, and algorithm selection—and contrast each with #fox.

#paragraph[Local search for MCP and MVC][
// Stochastic local search for MCP evolved through tabu search~@tabu, reactive local search~@reactive, Dynamic Local Search (DLS)~@dls, Phased Local Search (PLS)~@pls, multi-neighborhood swap heuristics~@grosso, Breakout Local Search~@bls, and ant-based or memetic methods~@ants @amc @mem (surveyed in~@wu @review).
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
Unlike certifying exact solvers, #fox is an incomplete heuristic.
However, we incorporate exact sub-procedures where they are cheap—specifically Steiner-triple core reduction, exact small-graph MVC extraction inside grouped search (for at most 24 conflicts), and König-theorem matching on sparse bipartite complements.
]

#paragraph[Algorithm selection and empirical evaluation][
Instance-space analysis~@isa and dual-channel graph neural selectors~@dual train offline models over graph features to pick an external MCP solver per instance.
Best practices for evaluating stochastic solvers emphasize runtime distributions~@runtime, performance profiles~@profiles, and reproducible benchmark catalogs~@npbench.
Rather than training an offline ML classifier over separate solver binaries, we embed deterministic, zero-training structural detectors inside a single C++ executable with strict overhead cutoffs and full witness logging.
]

= Limitations, Threats to Validity, and Reproducibility <sec:limits>
Four limitations and threats to validity qualify our findings:
- *Incomplete heuristic guarantees*: #fox always emits `"status":"heuristic"` in its JSON output.
  Except when $m_"comp" = 0$, when `solve_bipartite()` completes augmentation, or when `grouped()` finds a full-size clique matching partition count $c$ (where each group is an independent set in $G$, proving $omega(G) <= c$), #fox provides only a verified lower bound and no optimality proof.
  In particular, `deg_bound` in `bit_pls` is a degree-based bound that is rarely tight on dense graphs.
- *Fast-path size thresholds ($n <= 4096$)*: The $n <= 4096$ guard applies specifically to our structural detectors (`triples`, `grouped`) and flat-CSR complement repair (`repair_primary`, `hybrid_dense`), while `overlap_rank` activates only for $128 <= n <= 2048$.
  Graphs with $n > 4096$ are not rejected; they fall back to `bit_pls`, whose dense bitset adjacency matrix scales quadratically in $n$.
  Supporting massive sparse networks ($n > 10^4$) will require sparse adjacency storage and core-peeling reductions~@chang @fast.
// - *Dense-graph losses (`keller6` and `C2000.9`)*: Both our 12-seed audit (55.5 vs. 56.0 against `e311c42` on `keller6`, routed to `hybrid-repair`) and our five-seed comparison against #numvc (55 vs. 57 on `keller6`; 75 vs. 76 on `C2000.9`, routed to `dense-repair`) show that #fox trails slightly at one second on these two large dense graphs.
//   Closing this gap without regressing structured families remains open work.
// - *Threats to validity*: First, our `2d28777` refresh and paired audit ran on a shared host rather than an isolated node, introducing wall-clock variance near 1.0~s.
//   In addition, `docs/results.csv` compares refreshed `2d28777` runs against earlier saved #numvc, #fastw, and #amc runs on the same hardware rather than interleaved same-day trials.
//   Finally, all results here cover single-worker one-second budgets on 121 DIMACS/BHOSLIB graphs; multi-worker scaling and longer budgets are being studied in separate ongoing experiments and are excluded from this paper.
//   Accordingly, we make no state-of-the-art claim.
- *Remaining misses (`C2000.9`, `frb100-40`, and hard `frb`)*: While ten seconds resolves `keller6` (30/30 hits for both #fox and LibMVC-#numvc) and `C4000.5` (22/30 hits), 9 of the 17 selected misses remain unsolved by median at 10.0~s, including `C2000.9` (median 77 vs. 80) and `frb100-40` (median 96 vs. 100, 0/30 across all four solvers).
  // At 1.0~s, `2d28777` still trails `e311c42` slightly on `keller6` (55.5 vs. 56.0 over 12 seeds) and trails saved #numvc on `keller6` (`hybrid-repair`, 55 vs. 57) and `C2000.9` (`dense-repair`, 75 vs. 76).
  At 1.0~s in the five-seed benchmark, #fox trails saved #numvc by median on `keller6` (`hybrid-repair`, 55 vs. 57) and `C2000.9` (`dense-repair`, 75 vs. 76).
// - *Threats to validity and experimental limits*: First, all `2d28777` refreshes, paired audits, ablations, and follow-up comparisons ran on a shared Intel Core i7-13700 host with concurrent background load.
- *Threats to validity and experimental limits*: First, all `2d28777` runs, ablations, and follow-up comparisons ran on a shared Intel Core i7-13700 host with concurrent background load.
  In addition, `docs/results.csv` compares refreshed `2d28777` runs against earlier saved competitor rows on the same hardware; the 17-graph comparison (`paper/data/compare.csv`) focuses on selected one-second misses with repeated seeds across solvers, compares #fox (inferred groups, partial cliques) against ULSA/`plus` (given domain layouts, complete assignments only), and evaluates our own reimplementation of `arXiv:2609.02804` repair operators rather than the authors' ULSA+ binary.
  // Finally, unfinished longer-horizon sweeps (60~s--1,800~s) are excluded, and follow-up commit `71308f6`'s zero-budget greedy fallback can finish slightly past its nominal deadline and is evaluated only in the separate deadline regression check (`docs/deadline.jsonl`).
  Finally, unfinished longer-horizon sweeps (60~s--1,800~s) are excluded.
  Accordingly, we make no state-of-the-art claim.

#paragraph[Reproducibility][
// All source code, unit tests, and archived CSV datasets are hosted at #link("https://github.com/dynaroars/cliquefox")[`https://github.com/dynaroars/cliquefox`] (with the benchmark dashboard at #link("https://roars.dev/cliquefox/")[`https://roars.dev/cliquefox/`])~@fox at commits `e311c42` (baseline), `2d28777` (audited solver), and `b41af42` (archived `docs/results.csv`, `docs/trials.csv`, and `docs/audit.csv`).
// Building #fox and running our 16-test regression suite requires only a C++17 compiler and Python~3 (`make -C cliquefox test`).
// In the four-solver comparison (@sec:compare), every clique size is backed by an explicit 1-indexed witness and input SHA-256 hash in `docs/trials.csv`, enabling external re-verification without re-running any solver; the paired revision audit in `docs/audit.csv` (@sec:audit) archives clique sizes and elapsed times without witness lists.
// Key commits are `e311c42` (baseline), `2d28777` (frozen solver evaluated in all benchmark tables, 16 tests), `b41af42` (121-graph `docs/results.csv`, `docs/trials.csv`, and `docs/audit.csv`), `71308f6` (zero-budget greedy fallback and 17th test), and `b2131f2` (`bench/FRONTIER.md`, `docs/frontier.csv`, `docs/frontier.jsonl`, and `docs/deadline.jsonl`); LibMVC-#numvc uses commit `cbcbd53c434b0de096f26b9e91812439ae35f304`~@libmvc.
// Building #fox and running the current 17-test regression suite requires a C++17 compiler and Python~3 (`make -C cliquefox test`).
// Witnesses and SHA-256 hashes for the four-solver 1.0~s suite reside in `docs/trials.csv`; raw records for the 1.0~s `compare`, ablation, shuffle, and scaling suites reside in `docs/frontier.jsonl` (verifiable via `python3 bench/frontier_report.py verify --out docs`), raw 10.0~s `compare` records reside in `paper/data/compare-10s.jsonl`, and both 1.0~s and 10.0~s `compare` summaries reside in `paper/data/compare.csv` (124 rows).
// The paired revision audit in `docs/audit.csv` (@sec:audit) archives clique sizes and elapsed times without vertex witness lists.
All source code, regression tests, and archived benchmark tables reside at #link("https://github.com/dynaroars/cliquefox")[`https://github.com/dynaroars/cliquefox`] (dashboard: #link("https://roars.dev/cliquefox/")[`https://roars.dev/cliquefox/`])~@fox.
All benchmark tables evaluate frozen commit `2d28777` (16 unit tests), with archived data in `docs/results.csv` and `docs/trials.csv` (`b41af42`), `bench/FRONTIER.md`, `docs/frontier.csv`, and `docs/frontier.jsonl` (`b2131f2`, verifiable via `python3 bench/frontier_report.py verify --out docs`), and `paper/data/compare.csv` plus `paper/data/compare-10s.jsonl` (124 summary rows for 1.0~s and 10.0~s); LibMVC-#numvc uses commit `cbcbd53c434b0de096f26b9e91812439ae35f304`~@libmvc.
A subsequent repository commit (`71308f6`) adds a zero-budget greedy fallback for repair workers (which can finish slightly after the deadline) and a 17th test (`test_expired_budget`), checked separately in `docs/deadline.jsonl` without altering any evaluated benchmark table.
Building #fox and running the current 17-test regression suite requires a C++17 compiler and Python~3 (`make -C cliquefox test`).
]

= Conclusion <sec:conclusion>
// We presented #fox (`2d28777`), a structure-aware maximum clique heuristic coupling zero-copy DIMACS ingestion and lightweight structural detection with five specialized sub-engines—incremental SIMD grouped min-conflicts search, Steiner-triple core reduction, bit-parallel phased local search with overlap ranking, flat-CSR weighted complement repair, and exact sparse bipartite matching—all guarded by explicit witness and overflow invariants.
// On 121 #np benchmarks under a one-second single-worker budget, our archived evaluation shows substantial gains over our `e311c42` baseline (79 to 100 median target matches, +209 summed median vertices) and strong performance against saved #numvc, #fastw, and #amc runs (104 vs. 79, 53, and 21 median matches, backed by verified witnesses in `docs/trials.csv`), while isolating remaining losses on `keller6` and `C2000.9`.
// In future work, we plan to investigate the one-second gap on `keller6` (`hybrid-repair`) and `C2000.9` (`dense-repair`), extend the $n <= 4096$ fast paths (structural detectors and flat-CSR repair) alongside sparse storage for larger graphs, and complete dedicated isolated multi-worker and extended-budget studies.
// Across 121 #np graphs at 1.0~s, frozen `2d28777` raises median target matches from 79 to 100 over baseline `e311c42` (+209 summed median vertices) and matches 104 of 121 targets against saved #numvc (79), #fastw (53), and #amc (21) runs.
We presented #fox (`2d28777`), a structure-aware maximum clique heuristic that pairs lightweight graph profiling and structural detection with five specialized sub-engines guarded by explicit witness and overflow invariants.
Across 121 #np graphs at 1.0~s, #fox matches 104 of 121 reference targets by median against saved #numvc (79), #fastw (53), and #amc (21) runs, winning on 36 graphs and losing on 2 against #numvc (+70 total median vertices).
Single-change ablations across 1,440 trials show which components measurably drive these gains—partition detection and SIMD on `frb`, Steiner-triple reduction on `MANN_a`, exact bipartite matching on `hamming`, two-for-one swaps on `brock400_1` and `C4000.5`, and separating plan selection (`brock400_1`) from low-overlap vertex ranking (`brock800_1`)—while showing that exact small-cover extraction and two-step rescue are neutral on the tested 1.0~s `frb` runs.
On the 17 selected missed graphs, extending the budget from 1.0~s to 10.0~s raises #fox's 14-`frb` hits from 50 to 215 of 420 trials (versus 0/9 for LibMVC-#numvc, 33/160 for Rosin's ULSA, and 24/176 for our reimplementation of ULSA+ repair operators) and solves `keller6` (30/30 hits for both #fox and LibMVC-#numvc) and `C4000.5` (22/30 hits), while leaving 9 graphs missed by median including `C2000.9` and `frb100-40`.
Future work includes closing the remaining gap on `C2000.9` and `frb100-40`, extending the $n <= 4096$ fast paths alongside sparse graph storage for larger networks, and evaluating multi-worker scaling and longer budgets on isolated hardware.

#bibliography("cliquefox.bib", style: "ieee", title: "References")
