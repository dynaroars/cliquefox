#import "@preview/cetz:0.4.2": canvas, draw
#set document(title: "The Maximum Clique Problem: Algorithms, Benchmarks, and Evidence", keywords: ("maximum clique", "heuristics", "exact algorithms", "benchmarking"))
#set page(
  paper: "us-letter",
  margin: (top: 1in, bottom: 1in, left: 1in, right: 1in),
  numbering: "1",
  number-align: center,
)
#set text(font: "Liberation Serif", size: 11pt, lang: "en")
#set par(justify: true, leading: 0.55em, spacing: 0.9em)
#set heading(numbering: "1.", supplement: [§])
#show heading: set block(above: 1.1em, below: 0.7em)
#show ref: it => {
  let e = it.element
  if e != none and e.func() == heading {
    link(e.location(), [§#numbering("1.1", ..counter(heading).at(e.location()))])
  } else { it }
}
#show raw: set text(font: "Liberation Mono", size: 0.85em)
#show figure.where(kind: table): set figure(supplement: [Tab.])
#show figure.where(kind: table): set figure.caption(position: top)
#show figure.where(kind: image): set figure(supplement: [Fig.])
#show figure.caption: set text(size: 9.5pt)
#show figure.caption: set par(justify: false)
#set figure(gap: 0.65em)
#show figure: set block(above: 1em, below: 1em)
#show table: set text(size: 9.5pt)
#show table: set par(justify: false, leading: 0.39em)
#set table(stroke: none, inset: (x: 4pt, y: 3.4pt))
#let top = table.hline(stroke: 0.08em)
#let mid = table.hline(stroke: 0.05em)
#let bot = table.hline(stroke: 0.08em)
#let paragraph(title, body) = {
  text(weight: "bold")[#highlight(fill: gray.lighten(70%))[#title] ]
  body
}
#let tl(name) = smallcaps(name)
#let fox = tl("CliqueFox")
#let np = tl("NPBench")
#let note(body) = block(width: 100%, fill: luma(245), inset: 9pt, stroke: (left: 1.5pt + luma(90)), body)

#align(center)[
  #text(size: 1.4em, weight: "bold")[The Maximum Clique Problem: \ Algorithms, Benchmarks, and Evidence]
  #v(4pt)
  ThanhVu Nguyen \
  George Mason University \
  #link("mailto:tvn@roars.dev")[`tvn@roars.dev`]
  #v(2pt)
  #text(size: 0.9em, fill: luma(80))[Survey Draft · December 2026]
]
#v(6pt)

#paragraph[Abstract][
The Maximum Clique Problem (MCP) asks for a largest set of pairwise adjacent vertices in an undirected graph, and it remains a foundational benchmark in combinatorial optimization, graph theory, and formal reasoning.
Despite decades of algorithmic progress, finding a large clique, proving that no larger clique exists, and independently checking a claimed solution require fundamentally different computational effort.
On the widely studied 4,000-vertex benchmark `frb100-40`, for example, researchers spent over a decade trying to improve a known solution of size 99 by a single vertex, yet once a size-100 witness was discovered, verifying its optimality required only the vertex list and a simple partition of the graph.
In this survey, we use this distinction between finding, proving, and checking a solution to organize maximum clique algorithms, benchmark suites, and empirical evaluation practices.

We trace the field from early sociometry to modern exact, heuristic, parallel, and learning-based solvers, and we pair our literature review with direct computational verification.
Specifically, we (i) independently verify the published size-100 optimality certificate for `frb100-40`, (ii) analyze 2,450 verified solutions from four heuristic solvers (#fox, #tl("NuMVC"), #tl("FastWClq"), and #tl("AMC")) across 121 benchmark graphs under a one-second budget, and (iii) evaluate feature-based solver selection and four-worker parallel overlap in #fox.
Our experiments show that #fox and #tl("NuMVC") tie on 107 of 121 graphs by median clique size, while their disagreements concentrate in specific families (e.g., `brock` and `frb`).
We also demonstrate how time budgets, aggregation metrics, and benchmark composition directly shape conclusions about solver performance.
]

= Introduction <intro>
Finding a large clique in a graph and proving that no larger clique exists are two very different computational tasks.
To certify that a compatibility graph contains 80 mutually compatible objects, a solver only needs to return the 80 vertices, and any independent checker can verify all 3,160 pairwise edges in milliseconds.
In contrast, ruling out a clique of size 81 requires an argument that covers every possible 81-vertex subset in the graph.
On the well-known DIMACS benchmark `C2000.9`, e.g., the #np catalog records a known clique of size 80, whereas a December 2026 preprint reports an upper bound of 168~@npbench @krpan.
In other words, a solver that returns a clique of size 80 matches the best published feasible solution, yet 89 integer values still remain open between the lower and upper bounds.

In this survey, we organize maximum clique research around the exact evidence that a solver produces.
Depending on the application, a user may require (i) a high-quality feasible clique (a witness) within a strict time limit, (ii) an exact optimal value, (iii) all cliques satisfying a given criterion, or (iv) an independently checkable proof of optimality.
These output requirements determine which algorithms are comparable in practice and which experimental metrics actually answer the user's question.

#paragraph[Scope][
We focus on finite, simple, undirected graphs and give primary attention to the unweighted Maximum Clique Problem (MCP), while also covering related variants (e.g., weighted cliques and maximal clique enumeration) whenever a change in objective or graph representation alters computational claims.
Our narrative review covers literature through December 2026, building from earlier surveys and tracing references back to original algorithms, benchmark archives, public implementations, and recent preprints.
For empirical evidence, we combine published exact-solver studies with our own controlled experiments on four heuristic solvers using the frozen 31 December 2026 #np snapshot distributed with this draft.
Rather than aiming for an exhaustive catalog of every published heuristic, we emphasize how algorithmic ideas connect to the verifiable evidence preserved in modern benchmarks.
]

#paragraph[Reading guide][
@problem through @models introduce the core problem formulations, historical context, complexity barriers, and modeling applications.
@classes through @learn review algorithmic families, spanning tractable graph classes, exact branch-and-bound, mathematical programming and proof logging, sparse and parallel search, local-search heuristics, and machine learning.
@bench and @challenge examine benchmark suites, file integrity, and competition protocols.
@solvers through @workers analyze published exact-solver comparisons alongside our own certificate verification, heuristic evaluation, solver-selection, and parallel-overlap experiments.
Finally, @evaluate and @practice distill practical guidelines for empirical evaluation, solver selection, and open research questions, and @conclusion concludes the survey.
]

= Problem Formulation and Variants <problem>
Let $G = (V, E)$ be a simple undirected graph with $n = abs(V)$ vertices and $m = abs(E)$ edges.
A *clique* is a vertex subset $C subset.eq V$ in which every pair of distinct vertices is connected by an edge.
We call a clique *maximal* if no additional vertex from $V without C$ can be added without breaking pairwise adjacency, and *maximum* if its cardinality equals the *clique number* $omega(G)$, i.e., the largest clique size in $G$.
Every maximum clique is automatically maximal, but the converse fails even on tiny connected graphs.

#figure(
  canvas(length: 0.95cm, {
    import draw: *
    let pts = ((0,1.5),(1.5,2.6),(1.5,0.4),(3,1.5),(5,1.5),(6.4,2.6),(6.4,0.4))
    for (i,j) in ((0,1),(0,2),(0,3),(1,2),(1,3),(2,3),(3,4),(4,5),(4,6),(5,6)) {
      line(pts.at(i),pts.at(j),stroke: 0.8pt + luma(60))
    }
    for (i,p) in pts.enumerate() {
      circle(p,radius: 0.32, fill: if i < 4 { rgb("#dce8f5") } else { luma(242) }, stroke: 0.9pt + black)
      content(p,text(fill:black,size:10pt,weight:"bold",str(i+1)))
    }
    content((1.5,-0.35),[Maximum, size 4])
    content((5.7,-0.35),[Maximal, size 3])
    content((8.1,2.55),[Color classes],anchor:"west")
    for (i,s) in ("A     1, 5","B     2, 6","C     3, 7","D     4").enumerate(){
      content((8.1,1.95-i*0.54),text(font:"Liberation Mono",size:9.3pt,s),anchor:"west")
    }
  }), kind: image,
  caption: [A witness and a matching upper bound on a seven-vertex graph. Vertices 1–4 (shaded) form a maximum clique of size four, vertices 5–7 form a maximal clique of size three that cannot be extended, and the four color classes on the right certify $omega(G) <= 4$.],
) <example>

@example illustrates this distinction alongside a matching optimality certificate.
On the right side of the graph, the triangle on vertices 5–7 is maximal because vertex 4 connects to vertex 5 but to neither 6 nor 7, so no single vertex can extend the triangle.
On the left side, vertices 1–4 form a four-clique that immediately certifies the lower bound $omega(G) >= 4$.
Because no two vertices in a clique can share the same color in a proper vertex coloring, the four-coloring displayed on the right simultaneously certifies the upper bound $omega(G) <= 4$, settling $omega(G) = 4$.
That said, proper coloring always provides a valid upper bound ($omega(G) <= chi(G)$), yet equality does not hold in general, e.g., a five-cycle has clique number two and chromatic number three.

== Decision, Optimization, and Enumeration
In practice, maximum clique tasks appear in three closely related forms: (i) the *decision* problem, which asks whether $omega(G) >= k$ for a given integer $k$; (ii) the *optimization* problem, which asks for the exact value $omega(G)$ and a witness clique attaining it; and (iii) *enumeration*, which asks for all maximal (or all maximum) cliques.
Enumerating every maximum clique can require exponentially more output than returning a single optimum.
For example, consider a graph built from $t$ disjoint groups of three vertices each, with edges placed between every pair of vertices belonging to different groups (a Moon–Moser graph).
Selecting one vertex from each group yields a maximum clique of size $t$, so this $3t$-vertex graph contains $3^t$ distinct maximum cliques even before accounting for the search time required to locate them~@moon.

The classic Bron–Kerbosch algorithm enumerates all maximal cliques in a graph~@bron.
While we can solve MCP by running Bron–Kerbosch and keeping the largest clique seen, doing so may generate exponentially many maximal cliques that are irrelevant when we only need a single optimum.
Conversely, applications that genuinely require every maximal clique must measure both enumeration delay and output memory~@deg.

== Independent Sets, Covers, and Complements
MCP is algebraically equivalent to two other classic graph problems via graph complementation.
Let $overline(G)$ denote the complement of $G$, $alpha(G)$ the *independence number* (size of a largest pairwise nonadjacent vertex set), and $tau(G)$ the *minimum vertex-cover size* (fewest vertices touching every edge).
A vertex subset is a clique in $G$ if and only if it is an independent set in $overline(G)$, and the complement of an independent set within $V$ is always a vertex cover of the same graph.
Thus,
$ omega(G) = alpha(overline(G)) = n - tau(overline(G)). $
Notice that the two complements act on different objects: $overline(G)$ flips edges to nonedges, whereas $n - tau(overline(G))$ flips selected vertices to unselected vertices.
Confusing these two transformations is a common source of silent bugs that can produce plausible-looking clique sizes for the wrong graph.
In @example, e.g., a minimum vertex cover of size three in $overline(G)$ leaves behind a four-vertex independent set in $overline(G)$, which corresponds directly to the four-clique in $G$.

= Historical Background and Complexity <history>
Clique analysis predates modern complexity theory by more than two decades.
In 1949, Luce and Perry introduced adjacency matrices to identify cohesive subgroups ("cliques") in sociometry~@luce, and Harary and Ross later formalized a procedure for extracting them from group matrices~@har.
Their motivating observation still applies to modern graph software: when two overlapping communities are both meaningful, returning only the single largest clique discards valid structural information about the other.

#figure(table(columns:(1.2fr,3fr,3.5fr),align:left,
 top, [Period], [Representative work], [What changed], mid,
 [1949–1957], [Luce and Perry, Harary and Ross~@luce @har], [Group membership became a formal graph property amenable to algorithmic extraction.],
 [1965–1979], [Motzkin and Straus, Moon and Moser, Lovász~@motzkin @moon @lovasz], [Continuous formulations, output-size bounds, and semidefinite relaxations clarified distinct facets of MCP.],
 [1972–1973], [Karp, Bron and Kerbosch~@karp @bron], [Worst-case complexity and maximal clique enumeration split into separate research tracks.],
 [1986–1996], [Balas and Yu, Carraghan and Pardalos, DIMACS~@balas @carr @dimacs], [Exact branch-and-bound methods gained a shared benchmark corpus for head-to-head comparison.],
 [2000–2010], [Tomita et al., Pullan and Hoos, Li and Quan~@tomita @dls @bli], [Greedy coloring bounds, adaptive local search, and logical reasoning became central to solver design.],
 [2011–2020], [Rossi et al., Chang, Walteros and Buchanan, Gocht et al.~@pmc @chang @wal @prove], [Large sparse networks and independently checkable proofs introduced new performance criteria.],
 [2021–2026], [#tl("CliSAT"), #tl("HP-MC"), and the FRB certificate~@clisat @hpmc @frb], [Structured dense graphs, multicore sparse graphs, and verified benchmark records require separate evidence.],
 bot),caption:[Selected milestones in maximum clique research from 1949 through 2026. Periods overlap because theoretical, algorithmic, and empirical lines of work evolved concurrently.]) <time>

As we summarize in @time, a single timeline of fastest running times would miss how the problem itself evolved.
The worst-case count of maximal cliques is an output-size property, the tightness of a relaxation is a mathematical property, and the time needed to locate a witness on a benchmark is an empirical observation about a specific implementation and hardware setup.

#paragraph[Complexity and inapproximability][
Karp established that the CLIQUE decision problem is NP-complete when $k$ is part of the input~@karp.
For any fixed constant $k$, checking all $binom(n, k)$ subsets takes polynomial time $O(n^k)$, yet the exponent grows directly with $k$.
Parameterized complexity sharpens this barrier: CLIQUE is W[1]-complete with respect to $k$, meaning that a fixed-parameter tractable running time of the form $f(k) n^c$ (for any computable function $f$ and constant $c$) is unlikely under standard complexity assumptions~@downey.
]

Approximation is equally hard in the worst case.
Zuckerman proved that for every fixed $0 < epsilon < 1$, approximating $omega(G)$ within a factor of $n^(1-epsilon)$ is NP-hard~@zuckj.
This worst-case barrier does not contradict the fact that modern solvers quickly solve many structured or sparse real-world graphs.
However, it does explain why a high empirical success rate on a curated benchmark suite provides no worst-case approximation guarantee on arbitrary inputs.

#paragraph[Earlier surveys][
Pardalos and Xue~@pardalos and Bomze et al.~@bomze provide classic surveys of early discrete, exact, and continuous formulations.
Wu and Hao~@wu review modern exact and heuristic algorithms, while Marino et al.~@review extend the discussion to machine learning and quantum approaches.
In this survey, we complement those reviews by linking algorithmic families directly to the verifiable evidence, benchmark records, and experimental protocols used to evaluate them today.
]

= Modeling Choices and Applications <models>
At a high level, a compatibility graph models a set of discrete choices in which each vertex represents a candidate choice and each edge indicates that two choices can coexist.
This representation is exact if and only if every conflict among choices is pairwise.
When global or higher-order constraints exist, the graph model becomes only an approximation, e.g., a budget that permits any two projects but forbids funding all three forms a triangle in the compatibility graph even though the three-vertex clique violates the budget.

== Correspondence and Matching
A major application of MCP is matching substructures across two labeled graphs (e.g., comparing chemical molecules or protein structures).
In this *association graph* construction, each vertex represents a candidate correspondence $(u, v)$ pairing a vertex $u$ from the first graph with a vertex $v$ from the second.
Two correspondences are connected by an edge when they use distinct endpoints on both sides and preserve the required structural relation, e.g., agreeing on both adjacency and nonadjacency when searching for a maximum common induced subgraph.
Any clique in the association graph therefore yields a consistent partial matching~@molecule @prove.

This construction also explains why application graphs often contain numerous overlapping cliques of similar size.
Because several alternative matches for the same atom or node may look locally plausible, the association graph retains all of them while omitting edges between mutually exclusive assignments.
Even after finding a maximum clique, practitioners frequently run domain-specific post-checks, e.g., verifying stereochemical validity in molecules or connectedness of the matched subgraph.

In 3D geometric registration, vertices similarly represent candidate point correspondences between two point clouds, and edges connect pairs whose pairwise Euclidean distances agree within a tolerance.
Because sensor noise makes distance compatibility approximate, a large clique of consistent pairs can still support a physically wrong rigid alignment.
Consequently, recent registration pipelines extract multiple maximal cliques to generate and score competing pose hypotheses~@reg, illustrating a real domain where returning only a single maximum clique discards essential information.

== Related Clique Objectives
#figure(table(columns:(1.2fr,2.1fr,2.3fr),align:left,
 top, [Task], [Question], [Consequence for evaluation], mid,
 [Maximum weight], [Which clique maximizes the sum of vertex weights?], [A smaller clique can win; benchmarks must record weights and whether the empty set is permitted.],
 [Edge weights], [Which complete subgraph maximizes total edge weight?], [A vertex's contribution depends on which other vertices are already selected.],
 [Maximal enumeration], [Which cliques cannot be extended?], [Evaluations must count distinct outputs and measure enumeration delay and memory.],
 [Quasi-clique], [Which vertex sets satisfy a relaxed density or degree threshold?], [Reports must state the exact relaxation formula and threshold, as definitions vary across papers.],
 [Planted recovery], [Can a solver recover a specific hidden clique?], [An equally large alternative clique satisfies optimization but fails the recovery criterion.],
 bot),caption:[Related clique objectives and how each alters evaluation criteria~@bomze @wu @planted @review.]) <variants>

@variants summarizes five closely related objectives that frequently appear alongside unweighted MCP.
This taxonomy also clarifies what happens when we evaluate a weighted solver (e.g., #tl("FastWClq")) on an unweighted benchmark: assigning weight one to every vertex aligns the objective with unweighted MCP, but it removes the weight variation that weighted reduction rules are designed to exploit.
Conversely, strong results on unweighted graphs tell us very little about how a solver chooses among equal-sized cliques with widely different vertex weights.

= Tractable Graph Classes <classes>
Before running a general-purpose exponential-time solver, it is natural to ask whether the input belongs to a structured graph class where MCP is polynomial-time solvable.
For several well-known graph classes, recognizing the class itself produces the certificate needed to solve MCP directly.
For general graphs, by contrast, we can at best estimate empirically which solver will perform well under a given time limit, a distinction we test directly in @select.

== Interval and Chordal Graphs
Consider a scheduling problem where each vertex is a closed time interval and two intervals share an edge whenever they overlap.
By Helly's property on the real line, for any pairwise overlapping set of intervals, the largest left endpoint is at most the smallest right endpoint (otherwise the two intervals defining those endpoints would be disjoint).
Thus, the maximum clique size equals the maximum number of intervals covering a single point in time, and an application that already stores the interval endpoints can certify the optimum simply by returning that timestamp and the intervals containing it.

More generally, a graph is *chordal* if it contains no induced cycle of length four or greater.
Chordal graphs strictly generalize interval graphs and are characterized by admitting a *perfect elimination ordering* (PEO), i.e., a vertex ordering in which the later neighbors of every vertex form a clique.
Tarjan and Yannakakis~@chordal gave a linear-time algorithm to recognize chordal graphs and construct a PEO.
Intuitively, a PEO acts as a compact optimality certificate: every clique has a first vertex in the ordering, so all other members of that clique must appear among its later neighbors.
In @example, e.g., the ordering $1, 2, 3, 4, 5, 6, 7$ is a PEO: vertex 1's later neighbors (2, 3, and 4) form a clique, vertex 4 has only later neighbor 5, and no vertex has more than three later neighbors, which directly certifies $omega(G) = 4$.

== Perfect Graphs
A graph is *perfect* if every induced subgraph $H$ satisfies $omega(H) = chi(H)$.
Requiring equality only on the full graph is not enough, e.g., the disjoint union of a triangle and a five-cycle has $omega = chi = 3$, yet its induced five-cycle violates the condition.
The Strong Perfect Graph Theorem characterizes perfect graphs by the absence of induced odd cycles of length at least five and their complements~@spgt.
Although polynomial-time algorithms exist both for recognizing perfect graphs~@berge and for computing $omega(G)$ on them via the ellipsoid method~@gls, practical solver pipelines must still weigh recognition cost against how rarely arbitrary real-world inputs satisfy exact perfection.

#note[*Recognition versus empirical prediction.*
Verifying a perfect elimination ordering is a deterministic mathematical statement about the input graph.
In contrast, predicting that #tl("NuMVC") will outperform #fox on a 1,000-vertex graph is an empirical claim about specific implementations, random seeds, and a deadline.
Any study of solver prediction must therefore report both the cost of computing graph features and the penalty incurred when the prediction is wrong.]

= Exact Search and Bounding <exact>
An exact MCP solver maintains a best feasible clique (the *incumbent*) of size $L$ and systematically rules out every candidate subset that could exceed $L$.
In branch-and-bound search, each search-tree node stores a partial clique $C$ together with a candidate set $P$ of vertices that are adjacent to every vertex in $C$.
Any valid upper bound $u(P)$ on the clique number of the induced subgraph $G[P]$ caps the best clique reachable from that node at $abs(C) + u(P)$, allowing the solver to prune the entire subtree whenever $abs(C) + u(P) <= L$~@carr @ost @prosser.

== Coloring-Based Upper Bounds
To see how coloring tightens pruning, we consider a search node in @example that already contains $C = {5}$, leaving candidate set $P = {4, 6, 7}$.
The trivial cardinality bound $u(P) = abs(P) = 3$ allows a clique of size $1 + 3 = 4$, which cannot be pruned against an incumbent of size three.
However, vertices 4 and 6 are nonadjacent and can share a color, while vertex 7 takes a second color, giving a proper two-coloring of $G[P]$ and tightening the node bound to $1 + 2 = 3$.
If the solver already holds a clique of size three and only needs a single optimum, this node is pruned immediately; if the task instead requires enumerating all cliques of size three, equality with the bound means the node must still be explored.

This simple pruning idea drives several generations of exact solvers.
Carraghan and Pardalos~@carr demonstrated that straightforward branch-and-bound with inexpensive degree-based bounds can be surprisingly competitive, while Östergård~@ost reused optimal values of previously solved subgraphs to prune earlier.
Tomita and colleagues~@tomita @mcs then coupled vertex ordering tightly with greedy sequential coloring in #tl("MCQ") and #tl("MCS"), with #tl("MCS") adding *color repair* (recoloring vertices on the fly to avoid opening a new color class).
Importantly, the coloring only needs to be proper: insisting on a minimum coloring at every search node would embed an NP-hard subproblem inside every branch.

#paragraph[Bit-parallel representation][
Modern dense-graph exact solvers represent vertex sets as arrays of machine words, allowing bitwise `AND` and `popcount` instructions to compute common neighborhoods and build color classes in parallel across 64 vertices at a time~@bb.
The payoff depends on how densely packed the candidate sets are relative to the cost of building the bitmatrix.
A dense adjacency bitmatrix requires roughly $n^2 / 8$ bytes: for 4,000 vertices this is only about 2 MB (easily fitting in CPU cache), whereas for one million vertices it balloons to roughly 125 GB before auxiliary structures, making dense bitmatrices impractical on large sparse networks.
]

== Bound Strength versus Node Cost
We emphasize that reducing the number of search-tree nodes does not automatically reduce wall-clock time.
For example, tightening a bound to cut a search tree from one million nodes down to 300,000 still loses overall runtime if the average work per node increases fivefold while other costs remain fixed.
Conversely, a stronger bound at the root can occasionally prove optimality immediately without branching at all.

As Prosser's computational study~@prosser highlights, subtle differences in initial vertex ordering, low-level implementation, and hardware make head-to-head comparisons among closely related branch-and-bound solvers delicate.
A thorough exact-solver evaluation should therefore report four quantities together: (i) the initial heuristic incumbent, (ii) the time to locate the final optimal witness, (iii) the total time to finish the optimality proof, and (iv) the node count (with its counting convention stated explicitly), since a fast witness and a slow proof routinely occur in the same run.

#note[*What an interrupted exact bound certifies.*
Certifying a single optimum only requires ruling out every strictly larger clique.
Even when an exact solver times out before finishing, it can still return a valid interval $[L, U]$ as long as its reported upper bound $U$ accounts for all unexplored branches.]

= Mathematical Programming, Logic, and Certificates <logic>
Beyond pure combinatorial branch-and-bound, MCP admits natural encodings in integer programming, Boolean satisfiability, and continuous optimization.
Introducing a binary variable $x_v in {0, 1}$ to indicate whether vertex $v$ is selected yields the standard *edge formulation*~@pardalos @bomze:
$ max sum_(v in V) x_v quad "subject to" quad x_u + x_v <= 1 quad
  ("for each nonedge" {u,v}), quad x_v in {0,1}. $
Because each constraint forbids only a single nonadjacent pair, its linear programming (LP) relaxation is notoriously weak, e.g., on an edgeless $n$-vertex graph, setting $x_v = 1/2$ for every vertex satisfies all pairwise constraints and yields an LP bound of $n/2$ even though $omega(G) = 1$.
Replacing pairwise nonedge inequalities with *independent-set inequalities* $sum_(v in S) x_v <= 1$ strengthens the relaxation substantially, and partitioning $V$ into independent sets recovers the exact coloring upper bound of @exact.

== Logical Encodings and Specialized Solvers
In Boolean satisfiability (SAT), each nonedge ${u, v}$ becomes a binary clause $not x_u or not x_v$, paired with a cardinality constraint enforcing that at least $k$ variables are true.
A satisfying assignment directly exhibits a $k$-clique, whereas an independently verified unsatisfiability proof at $k = L + 1$ completes a machine-checkable optimality certificate when paired with a witness of size $L$.
Maximum satisfiability (MaxSAT) expresses the optimization objective directly by treating nonedge clauses as hard constraints and assigning unit weight to each soft positive clause $x_v$.

Rather than handing the entire graph to a generic SAT or MILP solver, state-of-the-art dense-graph solvers embed lightweight logical reasoning directly inside combinatorial branch-and-bound.
Li and Quan~@bli showed that detecting unsatisfiable subsets of color classes via unit propagation (MaxSAT reasoning) significantly tightens per-node upper bounds.
Building on this line of work, Li, Jiang, and Manyà~@order studied incremental MaxSAT reasoning and mixed branching orders in #tl("MoMC"), #tl("CliSAT") combines greedy coloring, partial MaxSAT bounding, and constraint-propagation filtering~@clisat, and #tl("CliColCom") alternates between clique and coloring bounds so that improvements in either tighten the other~@colorcli.

== Continuous Bounds and Checkability
Motzkin and Straus~@motzkin connected MCP to continuous quadratic optimization over the standard simplex.
For any nonempty graph with unordered edges,
$ max_(x >= 0, sum_i x_i = 1) sum_({i,j} in E) x_i x_j = (1 - 1/omega(G))/2. $
On the four-clique in @example, e.g., placing uniform weight $1/4$ on vertices 1–4 attains the maximum value $6/16 = 3/8$.
However, a local optimum of this continuous objective cannot certify global optimality on its own.
The *Lovász theta number* provides a stronger semidefinite relaxation sandwiched between the clique and chromatic numbers, $omega(G) <= theta(overline(G)) <= chi(G)$~@lovasz, though numerical semidefinite solvers require a rigorous rounding or dual-certificate argument before a floating-point value close to an integer can validly exclude that integer.

#paragraph[Proof logging][
When $omega(G) = chi(G)$, a single proper coloring suffices as a compact, easily checked optimality certificate.
When $chi(G) > omega(G)$, however, no coloring can certify optimality, and a richer proof format is required.
Gocht et al.~@prove introduced pseudo-Boolean proof logging for maximum clique solvers, separating the complex task of searching for an optimum from the much simpler, trusted task of verifying the proof.
Whenever proof logging is used, benchmark archives should preserve the witness, proof file, input graph digest, and checker version together so third parties can re-verify the claim independently.
]

= Sparse Graphs and Parallel Exact Search <sparse>
Graph size alone is a poor predictor of difficulty: a sparse real-world network with one million vertices is often solved orders of magnitude faster than a dense random graph with 1,000 vertices.
The decisive factor is how much of the graph remains capable of containing a larger clique once a strong initial clique is found.
On real-world sparse networks (e.g., social, web, and collaboration graphs), structural reductions typically collapse the graph down to a tiny dense core where almost all difficult search choices reside~@pmc @lsp @chang @wal.

== Degeneracy and the Gap to the Incumbent
The *degeneracy* $d$ of a graph is the largest minimum degree among all of its nonempty induced subgraphs.
Because any $q$-clique has minimum degree $q - 1$, degeneracy immediately yields the upper bound $omega(G) <= d + 1$.
Relatedly, the *$k$-core* is the maximal induced subgraph with minimum degree at least $k$, and every clique of size at least $k + 1$ must lie completely inside it.
In particular, if a fast heuristic finds a clique of size $d + 1$, optimality is settled immediately without any branching.

Walteros and Buchanan~@wal explain why the gap $(d + 1) - omega(G)$ is frequently tiny (often zero or one) on large real-world networks.
When only a heuristic incumbent $L$ is known, measuring $(d + 1) - L$ gives a practical diagnostic: a large gap indicates either that the heuristic found a weak clique or that the degeneracy bound is loose, and reporting both $L$ and $d + 1$ keeps that distinction transparent.

Several specialized sparse-graph solvers exploit this structure.
Rossi et al.'s parallel maximum clique framework (#tl("PMC"))~@pmc and subsequent sparse solvers~@lsp combine compressed sparse representations with aggressive $k$-core pruning.
Chang~@chang separates the exact #tl("MC-BRB") algorithm (which uses branch-and-reduce-and-bound on small dense subproblems extracted from a sparse graph) from the heuristic #tl("MC-EGO") procedure, a distinction worth tracking because both live in the same codebase.
More recent studies extend these ideas via network decomposition~@recent and high-throughput multicore execution in #tl("HP-MC")~@hpmc.

== Parallel Search Dynamics
Running exact branch-and-bound across multiple cores does not merely divide a fixed workload by the number of threads.
When parallel workers explore different subtrees concurrently, one worker may discover a strong incumbent far earlier than a sequential depth-first search, letting other workers prune branches that a serial run would have expanded (producing superlinear speedup).
Conversely, unfavorable scheduling can delay a key incumbent and cause workers to waste effort on prunable branches.
McCreesh and Prosser~@shape analyze how search-tree shape governs these parallel speedups, while parallel bounded search offers an alternative strategy that coordinates exact work around target clique sizes~@par.

In their multicore evaluation, Bradley and Burtscher report that #tl("HP-MC") scaled across 32 physical cores, achieving a geometric-mean speedup of 5.71x across all tested inputs and 17.31x on the largest graphs~@hpmc.
We note that these figures measure *within-program* thread scaling rather than cross-solver speedups; comparing #tl("HP-MC") against another exact solver uses a different denominator even on the exact same graphs.

#paragraph[Cost of changing representation][
An $n$-vertex graph with $m$ edges has $binom(n, 2) - m$ nonedges, so explicitly materializing the complement $overline(G)$ on a large sparse network can easily dominate total runtime and memory.
When an input is already provided in sparse form, exact independent-set algorithms~@mis and large-scale independent-set heuristics~@lamm become natural alternatives if they match the available representation.
Any fair benchmark comparison must either include the cost of graph conversion in the timed budget or state explicitly that the converted representation was supplied in advance.
]

= Heuristic Search for Feasible Cliques <heur>
When exact search times out or an application only needs a strong feasible solution by a deadline, heuristic algorithms provide a practical alternative.
Every clique returned by a heuristic is a verifiable lower bound on $omega(G)$ that any independent checker can validate in milliseconds.
The central empirical question for heuristics is therefore how reliably they find a large witness within a fixed time budget, and how they escape local optima when simple greedy moves stall.

== Feasible States and Plateaus
Simple greedy construction repeatedly adds a vertex adjacent to all current members until reaching a maximal clique.
In @example, starting at vertex 6 can quickly trap greedy search in the three-vertex triangle ${5, 6, 7}$, where no single addition is feasible.
A *swap* move (replacing one clique member with an outside vertex while preserving feasibility) can traverse a plateau of equal-sized cliques, yet even swaps can stall: in @example, no vertex on the left side is adjacent to two members of the triangle, so no single swap can leave ${5, 6, 7}$.
Escaping such a plateau requires accepting a temporary size drop, applying a broader perturbation, or restarting from a fresh state.

Local-search heuristics differ primarily in how they manage memory and perturbation when search stalls:
- *Memory-guided search:* Tabu search records recent vertex additions and removals to discourage immediate cycling~@tabu, while reactive local search dynamically tunes tabu tenure in response to repeated configurations~@reactive.
- *Penalty and phase schemes:* #tl("DLS-MC") alternates between clique expansion and plateau swaps while updating vertex penalties to diversify search~@dls, and phased local search (#tl("PLS")) cycles through different vertex-selection preferences across search phases~@pls.
- *Perturbation-driven search:* Breakout Local Search (#tl("BLS")) combines steep local improvement with adaptive perturbations whose strength and direction depend on recent search history~@bls.

Grosso, Locatelli, and Pullan~@grosso analyze how randomness, plateau moves, penalties, and restarts interact across these designs.
Because a single lucky restart can skew a best-of-run table, evaluating stochastic local search reliably requires multiple independent trials per graph.

== Infeasible States and Repair
A second family of heuristics temporarily relaxes the clique constraint and allows *conflicts*, i.e., missing edges inside a proposed vertex set.
The search then attempts to eliminate conflicts while maintaining the candidate size.
Crucially, a candidate set missing even a single edge is still infeasible regardless of its size, which is why every solver and benchmark harness should track the best *verified feasible* witness separately from the solver's working state.

Viewed in the complement graph $overline(G)$, each clique conflict corresponds to an uncovered edge in a tentative vertex cover.
#tl("NuMVC")~@numvc solves MCP via this complement reduction, combining two-stage vertex exchange with dynamic edge weighting and periodic weight forgetting.
Consequently, its performance on clique benchmarks reflects both its vertex-cover search mechanics and the structure (and density) of the complement graph presented to it.
Weighted clique heuristics (e.g., #tl("LSCC")~@lscc, which uses local search with configuration checking, and #tl("FastWClq")~@fast, which interleaves greedy construction with exact graph reduction) target maximum-weight cliques by default; in @study, we evaluate #tl("FastWClq") with uniform unit weights to measure how a modern weighted solver behaves on unweighted inputs.

== Populations and Shared Memory
Population-based heuristics maintain multiple candidate solutions simultaneously (e.g., memetic algorithms that hybridize evolutionary recombination with local search~@mem and ant colony optimization methods that guide probabilistic construction via shared pheromone trails~@ants).
In the #tl("AMC") implementation~@fox, a greedy clique provides the initial solution, and each ant starts on that clique with probability 0.9 or on a random vertex from the full graph otherwise; as ants construct cliques, #tl("AMC") reinforces pheromone on productive edges while evaporating pheromone on others.
The original shared-memory #tl("AMC") study by Bui, Nguyen, and Rizzo~@amc evaluated solution quality and parallel speedup under a fixed number of algorithm stages rather than a strict wall-clock cutoff.
Because our one-second deadline in @study changes that evaluation protocol, we also report unmodified full-stage #tl("AMC") runs on a subset of the original `brock` graphs to isolate the effect of the time limit.

= Machine Learning, Algorithm Selection, and Alternative Models <learn>
Machine learning has entered maximum clique research in three distinct roles: (i) ranking or scoring vertices to guide search, (ii) selecting which solver to invoke for a given graph, and (iii) directly generating candidate cliques.
Each role demands different evaluation evidence.
For example, a learned vertex ranking that meaningfully accelerates exact branch-and-bound may have almost no effect on a heuristic solver's final solution quality after a long local-search run.

== Learned Vertex Rankings
Much of the theoretical ML literature studies the *planted-clique* model, where a hidden $k$-clique is inserted into a random graph and the task is to recover that exact planted subset~@planted.
Whenever a graph contains an equally large alternative clique, recovery diverges from ordinary MCP optimization, and a supervised training loss that rewards only the planted label can unfairly penalize equally optimal solutions.

Shoham et al.~@gnn26 found that graph neural networks trained on planted-clique instances largely learned degree-based vertex rankings.
A simple degree ordering is therefore an essential baseline whenever we evaluate a learned vertex scorer, especially because adversarial constructions (e.g., `brock` graphs) deliberately conceal the maximum clique among lower-degree vertices.
From a soundness perspective, a learned ordering preserves exactness as long as the host branch-and-bound solver still explores or validly prunes every branch; dropping candidate vertices purely on a model's prediction, in contrast, turns an exact solver into a heuristic and requires a separate correctness argument.

#figure(table(columns:(1.28fr,1.65fr,2.4fr),align:left,
 top,[Study],[Prediction task],[Reported evidence],mid,
 [Sharman and Hassini~@isa],[Predict performance across five solvers using 35 graph features.],[88% first-choice accuracy on 34 test instances under a composite time-and-quality score.],
 [Li, Wang, and Xiao~@dual],[Select among four exact solvers using local and global graph features.],[90.43% test accuracy in their study (different solver set and evaluation protocol from row 1).],
 [Our comparison (@select)],[Choose between #fox and #tl("NuMVC") via a single vertex-count threshold.],[Gained five vertices total across 93 held-out graphs; fresh seeds erased the gain on the 12 original disagreements.],
 bot),caption:[Three evaluations of solver selection for MCP. The first two entries come from preprints with distinct solver pools and metrics; the third summarizes our controlled holdout study in @select.]) <selectors>

We highlight in @selectors why classification accuracy alone is an incomplete metric for solver selection.
When two candidate solvers tie on most inputs, a selector can achieve high accuracy while still losing to a fixed single-solver baseline if its few mistakes occur on high-margin instances.
Credible algorithm-selection studies should therefore report feature-extraction time, time limits, tie-handling rules, family-level train/test splits, and total objective loss alongside raw accuracy.

== Annealing and Quantum Formulations
Lucas~@ising showed how to encode MCP and other NP-hard problems as Ising Hamiltonians (or QUBO objectives), where selected vertices earn a linear reward and incompatible nonedge pairs incur a large penalty.
In practice, end-to-end performance on quantum or quantum-inspired hardware depends on encoding overhead, minor embedding onto physical qubit topologies, sampling noise, post-processing, and feasibility verification~@review.
Crucially, reporting a raw Ising energy does not prove the existence of a valid clique of a given size.
A defensible comparison against classical solvers must report total end-to-end wall-clock time, repeated-sample hit rates, and the size of the largest independently verified clique on the exact same benchmark graphs.

= Benchmark Families and Graph Identity <bench>
Statements like "we evaluate on DIMACS" are ambiguous unless the exact instance list is specified.
For example, the #tl("CliSAT") study evaluates 86 DIMACS instances~@clisat, whereas our frozen #np snapshot combines 66 binary DIMACS graphs, 14 additional unique graphs extracted after deduplicating 37 COLOR entries, and 41 BHOSLIB graphs~@npbench @dimacs @color @bhos.
These 121 distinct graphs span 28 to 4,000 vertices, and simply changing which subset of instances is included can shift a solver's reported hit rate substantially.

#figure(table(columns:(1.3fr,1.8fr,2.5fr),align:left,
 top,[Examples],[Construction or origin],[What a comparison can reveal],mid,
 [`C`, `DSJC`, `sanr`],[Random graph families at chosen sizes and densities.],[How runtime or quality scales with size and density within a generator; a few fixed draws say little about tail behavior.],
 [`brock`, `gen`],[Graphs with embedded cliques; Brockington–Culberson graphs explicitly disguise the clique.],[Whether a heuristic that favors conspicuous high-degree vertices survives hidden clique embeddings.],
 [`p_hat`],[Random graphs engineered to have a wide spread of vertex degrees.],[How solvers behave when average density hides large degree variance.],
 [`hamming`, `johnson`, `MANN_a`, `keller`],[Coding theory, set systems, combinatorial designs, and cube tilings.],[How search handles high symmetry and many equivalent optimal choices.],
 [`frb`],[Forced-satisfiable Model RB constraint instances translated into graphs~@xx @bhos.],[Whether a solver can recover a full satisfying assignment when $omega(G)$ is known by construction.],
 [Network repositories~@pmc @chang],[Large social, web, and collaboration sparse networks.],[Preprocessing overhead, memory footprint, and residual core size (omitted from our 121-graph dense suite).],
 bot),caption:[Major maximum clique benchmark families, their origins, and the solver behaviors they stress. We group instances by filename prefix for reporting while verifying underlying constructions separately.]) <families>

@families also explains why naive filename-level train/test splits can overstate generalization in machine learning studies.
Five random instances drawn from the same generator at identical parameters may differ by millions of edges yet share the same vertex count, target clique size, and optimal solver choice.
Testing whether a learned model transfers to a genuinely new domain requires holding out entire graph families rather than individual filenames.

#paragraph[File formats and graph verification][
ASCII DIMACS graph files begin with a problem header declaring vertex and edge counts, followed by `e u v` endpoint lines, whereas binary `.clq.b` files require dedicated bit-stream decoding.
In our benchmark pipeline, we verify every parsed graph by recording its vertex numbering, comparing declared against distinct undirected edges, and rejecting self-loops.
Hashing a canonicalized labeled edge list reliably catches duplicate graphs across different file encodings (as occurred when merging DIMACS and COLOR), though it does not detect isomorphic copies under arbitrary vertex relabeling.
]

When we evaluate complement-based solvers (e.g., #tl("NuMVC")), an independent-set file and its clique counterpart can differ dramatically in file size, yet their edge counts must always sum to $binom(n, 2)$.
In @records, we perform the stronger pair-by-pair check confirming that every unordered vertex pair appears in exactly one of the two graph files.

= Challenges, Competitions, and Scoring <challenge>
Shared experimental practices in MCP owe much to the Second DIMACS Implementation Challenge (1992–1993), which established common graph formats, reference suites, and a 1996 proceedings volume~@dchallenge @dimacs.
Early DIMACS participants distributed reference timing programs to normalize runtimes across different machines, yet machine-scaling factors remain noisy: Prosser~@prosser showed that normalizing runtimes via a single reference benchmark can still invert rankings even between closely related clique implementations.

#figure(table(columns:(1.35fr,2.1fr,2.65fr),align:left,
 top,[Event or resource],[What participants did],[How to read the results],mid,
 [Second DIMACS Challenge, 1992–93~@dchallenge],[Evaluated exact and heuristic implementations on shared clique, coloring, and SAT suites.],[Provides a historical baseline, though modern studies often use modified subsets of the original list.],
 [COLOR, 2002–03~@color],[Presented 15 computational papers at Cornell (2002) and follow-up sessions in Copenhagen.],[Supplied additional graph instances for coloring and clique; workshop appearance is not a competition ranking.],
 [BHOSLIB, from 2005~@bhos @xx],[Challenged solvers to find hidden optimal cliques in Model RB instances, including `frb100-40`.],[A single witness settles a known target, but its discovery date tells us little about repeatable hit probability.],
 [PACE 2019~@contest @pace],[Ran a formal competition on exact minimum vertex cover, won by #tl("WeGotYouCovered").],[Organizers reported 87 solved instances for the winner in preliminary results under vertex-cover inputs and limits.],
 bot),caption:[Four widely cited sources of experimental evidence in clique and vertex-cover research. Only PACE 2019 produced a formal competition ranking.]) <events>

#paragraph[Scoring rules and solver behavior][
Scoring rules strongly shape which solver looks best, even on the exact same trial data.
Consider a benchmark graph with a known optimum of 100, and compare two heuristics over ten trials: Solver A returns 99 on all ten runs, whereas Solver B returns 100 once and 95 on the other nine runs.
A best-of-ten metric or hit-rate metric favors Solver B, whereas the median or mean clique size favors Solver A.
Moreover, if the reference value of 100 is merely a known lower bound on an open graph rather than a proven optimum, matching it leaves the true value of $omega(G)$ unresolved.
]

In a formal proof competition, the clean success event is acceptance by an independent proof checker before the cutoff.
In a heuristic competition, organizers must specify upfront how improvements over baseline values are weighted and how repeated stochastic runs are aggregated.
In both settings, publishing the exact instance list, reserving hidden test graphs, enforcing fixed resource limits, and archiving every submitted witness make the final scores auditable.
As @events illustrates, a benchmark record, a workshop paper, and a formal competition win answer fundamentally different questions.

= State-of-the-Art Solvers <solvers>
Among modern exact solvers for dense and structured graphs, the published evaluation of #tl("CliSAT") against #tl("MoMC") provides a clean head-to-head comparison because both implementations ran on the exact same instances under explicit per-instance time limits~@clisat @order.
We reconstructed @comparison directly from the family-level rows in Table 3 of San Segundo et al.~@clisat.
In this exact-solver protocol, a solver receives credit only when it proves optimality before the cutoff, meaning a timeout can still conceal a strong feasible incumbent.

#figure(table(columns:(1.6fr,1fr,1fr,1fr,2fr),align:(left,right,right,right,left),
 top,[Collection],[Inputs],[#tl("CliSAT")],[#tl("MoMC")],[Limit per instance],mid,
 [DIMACS],[86],[75],[75],[15 days],
 [CSPLIB],[223],[212],[168],[1,800 s],
 [MISCLIB],[151],[149],[83],[1,800 s or 15 days],
 [BHOSLIB],[41],[40],[40],[15 days],mid,
 [*Total*],[*501*],[*476*],[*366*],[],bot),
 caption:[Published exact solves for #tl("CliSAT") and #tl("MoMC") reconstructed from Table 3 of San Segundo et al.~@clisat. Within MISCLIB, the Sudoku family had a 1,800-second limit and the other three families had a 15-day limit.]) <comparison>

Looking beneath the aggregate total of 476 versus 366 solved instances reveals how concentrated the advantage is.
All 110 additional solves by #tl("CliSAT") come from just two structured collections: 44 from CSPLIB and 66 from MISCLIB, with Sudoku instances alone accounting for 49 of that gap (50 solves for #tl("CliSAT") versus one for #tl("MoMC")).
On DIMACS and BHOSLIB, both solvers finish the exact same number of instances (75 of 86 and 40 of 41, respectively), and on the 12 `brock` instances where both finish, #tl("MoMC") is actually faster on average (500.7 seconds versus 827.7 seconds for #tl("CliSAT")).
A practitioner working primarily on hidden-clique dense graphs would therefore draw a very different conclusion from the overall solved count.

#note[*Source-table verification.*
The narrative text accompanying Table 3 in San Segundo et al.~@clisat accidentally swaps the #tl("MoMC") subtotals for CSPLIB and MISCLIB.
Summing the eight individual CSPLIB rows yields 168, and summing the four MISCLIB rows yields $17 + 2 + 63 + 1 = 83$, which matches the printed overall total of 366.]

#paragraph[Task-specific solver baselines][
No single solver dominates across all regimes of MCP, so choosing baselines depends directly on the problem setting:
]
- *Large sparse networks:* #tl("PMC"), #tl("MC-BRB"), and #tl("HP-MC") represent the state of the art in sparse data structures, core reductions, and multicore parallelism~@pmc @chang @hpmc.
- *Certified exactness:* Proof-logging exact solvers (@logic) add independent checkability that standard timing tables do not measure.
- *Weighted exact search:* Maximum-weight clique has its own specialized literature, including the 2026 #tl("ULE-MWC") solver~@ule; evaluating weighted solvers with unit weights strips away the weight structure they exploit.
- *Deadline heuristics:* #tl("DLS-MC"), #tl("PLS"), and #tl("NuMVC") serve as established historical baselines~@dls @pls @numvc, while #tl("ULSA+") produced the size-100 witness analyzed in @records.

As a concrete reference point for local search on `brock` graphs, Benlic and Hao~@bls report that #tl("BLS") reached the optimal sizes of 31 and 33 in all 100 trials on `brock400_3` and `brock400_4`, with mean CPU times of 5.08 and 3.17 seconds over successful runs, respectively.
Those same two graphs turn out to drive the total-vertex difference in our one-second study in @results.
In @study, we evaluate #fox alongside #tl("NuMVC"), our older #tl("AMC") implementation, and #tl("FastWClq") (run with unit weights).
Attempting to fold exact proofs, deadline heuristics, weighted solvers, and different machines into a single leaderboard would conflate incompatible tasks.

= Records, Certificates, and Unresolved Bounds <records>
The BHOSLIB benchmark suite contains five instances at each of eight standard size tiers plus a standalone 4,000-vertex challenge graph, `frb100-40`, whose optimum is 100 by construction~@bhos.
In 2014, Rosin reported independent sets of size 99 on `frb100-40`~@bhos, and for more than a decade no solver closed the final one-vertex gap.
In 2026, Uğurlu~@frb reported discovering a size-100 witness using #tl("ULSA+").
With the two benchmark graph files and the published 100-vertex list in hand, we can independently settle this instance in seconds without repeating the underlying search.

== Independent Certificate Verification
We extracted the 100 one-based vertex identifiers from Appendix A of Uğurlu's preprint and verified the original independent-set graph against the paper's published SHA-256 digest.
The independent-set file contains 572,774 edges and the clique file contains 7,425,226 edges; checking every unordered vertex pair across both files confirms that they are exact complements on the same 4,000 vertex labels.

#note[*Verified optimality certificate for `frb100-40`.*
*Lower bound:* All 100 listed vertices are distinct, and all $binom(100, 2) = 4,950$ pairs appear as edges in the clique graph, certifying $omega(G) >= 100$.

*Upper bound:* Partitioning the 4,000 vertices into 100 consecutive blocks of 40 starting at vertex 1 yields $100 times binom(40, 2) = 78,000$ within-block pairs, and we verified that every single one of those 78,000 pairs is a nonedge in the clique graph.
Because a clique can select at most one vertex from each independent block, $omega(G) <= 100$, establishing $omega(G) = 100$ (and a minimum vertex cover of size 3,900 in the original graph).]

The script `check_certificate.py` distributed with this survey reproduces both checks directly from the #np files.
Full credit for discovering the certificate belongs to Uğurlu; our verification confirms that the certificate holds cleanly on the canonical #np graph files.

== Search Reproducibility versus Discovery Rate
Discovering a record witness and repeating that discovery from fresh randomness are two separate questions.
Uğurlu~@frb reports that one #tl("ULSA+") process out of 56 found the size-100 clique after 45.42 hours, and that replaying the run with the original random seed reproduces the result exactly.
In follow-up independent campaigns where full #tl("ULSA"), base #tl("ULSA"), and #tl("NuMVC") each ran 56 processes for 71.75 hours apiece, none produced another size-100 witness.
In other words, exact seed replay confirms deterministic software reproducibility, whereas the independent multi-process runs measure how rarely a fresh stochastic search succeeds.
We did not rerun those multi-day campaigns ourselves.

#figure(table(columns:(1.5fr,1.4fr,1.4fr,1.4fr),align:(left,right,right,right),
 top,[Graph],[Feasible value],[Earlier upper],[New upper],mid,
 [`C500.9`],[57],[83],[73],
 [`C1000.9`],[68],[122],[115],
 [`C2000.9`],[80],[177],[168],bot),
 caption:[Selected open #np benchmarks showing known feasible clique sizes alongside tighter upper bounds reported by Krpan and Povh~@npbench @krpan (December 2026 preprint, version 2).]) <bounds>

@bounds illustrates progress from the opposite direction: tightening upper bounds on open DIMACS graphs.
Lowering the upper bound on `C2000.9` from 177 to 168 eliminates nine candidate integer values without changing the best known clique of size 80.
We have not independently verified the upper-bound computations reported in Krpan and Povh's preprint, which shows why checkable upper-bound certificates matter just as much as checkable lower-bound witnesses.

= Empirical Study: Four Heuristics under a One-Second Limit <study>
To examine how heuristic comparisons behave under controlled conditions, we evaluated four implementations—#fox, #tl("NuMVC"), #tl("FastWClq"), and #tl("AMC")—across all 121 distinct graphs in our #np snapshot (@bench).
For every solver and graph, we ran a single worker across five fixed random seeds (101 through 105), yielding 2,420 timed witnesses plus 30 separate full-stage #tl("AMC") witnesses archived in our repository~@fox.
We independently verified every returned clique against its normalized graph and compared its size against the reference targets and evidence labels in the 31 December 2026 #np catalog~@npbench.

== Protocol
All experiments ran on Linux using an Intel Core i7-13700 CPU, pinning all four solvers to the same logical core for any given graph.
We executed #fox and #tl("NuMVC") pairs in randomized order to control for thermal or system drift, and ran #tl("AMC") and #tl("FastWClq") in separate batches.
Graph-reading time counted inside the one-second wall-clock budget, whereas complement conversion and independent witness verification took place outside the timed interval.
Because each solver polls its clock at slightly different intervals, the longest timed trial finished at 1.02736 seconds.

The four implementations differ substantially in both search strategy and input representation:
- *#fox* ran in its default automatic mode, alternating clique growth and swaps while using graph size, density, and degree variation internally to decide when to invoke conflict-repair search (distinct from the external solver-selection rule studied in @select).
- *#tl("NuMVC")*~@numvc searched for a minimum vertex cover on the complement graph $overline(G)$; we mapped each returned cover back to a clique in $G$ before verification.
- *#tl("FastWClq") 2.0*~@fast ran with uniform unit vertex weights and sampling parameters 4 and 64, using a private build instrumented to log every feasible incumbent improvement.
- *#tl("AMC")*~@fox ran with the sequential settings from its source distribution (up to 25 stages), instrumented with checkpoints after the initial greedy clique and after each completed stage so we could score the latest checkpoint available at the one-second cutoff.

#figure(table(columns:(1.26fr,1.22fr,1fr,1fr,1.32fr),align:(left,right,right,right,right),
 top,[Solver],[At least once],[Median],[All five],[Trials hitting],mid,
 [#fox],[91],[81],[75],[411],
 [#tl("NuMVC")],[90],[79],[74],[401],
 [#tl("FastWClq")],[57],[53],[48],[261],
 [#tl("AMC")],[28],[21],[20],[112],bot),
 caption:[Target matches across 121 #np graphs under a one-second limit (five seeds per graph, 605 trials per solver). The first three numeric columns count graphs out of 121; the last counts individual trials out of 605.]) <hits>

@hits summarizes overall target-matching performance, where a solver's median matches the target whenever at least three of its five trials reach it.
#fox and #tl("NuMVC") perform closely across every aggregate column, with #fox edging ahead by two median matches (81 versus 79) and ten trial hits (411 versus 401), while #tl("FastWClq") and #tl("AMC") trail substantially under the one-second limit.
Breaking down #fox's 81 median matches by catalog evidence label shows 63 of 73 proven optima, 13 of 40 author-reported optima, and five of eight known lower bounds.
Again, matching a catalog target certifies only a lower bound and does not imply that the heuristic proved optimality.

== Impact of the One-Second Cutoff on AMC
Because #tl("AMC") was originally designed to run through 25 full ant-colony stages rather than under a one-second wall clock, only 293 of its 605 timed trials finished all 25 stages, and in 154 trials only the initial greedy clique was available before time expired.
To measure how much this cutoff penalized #tl("AMC"), we ran the unmodified program to completion on six `brock` graphs using the exact same five seeds.
On `brock200_1` and `brock200_2`, medians remained unchanged at 19 and 10, and on `brock400_1` and `brock400_2` both medians stayed at 23.
On `brock800_1` and `brock800_2`, running to completion lifted both medians from 16 to 18, though #fox still reached a median of 21 on each in a single second.
These six full-stage runs confirm that #tl("AMC")'s gap on larger graphs reflects both cutoff truncation and algorithmic speed.

= Per-Family Results and Sensitivity Analysis <results>
Aggregate hit counts like @hits hide two critical phenomena: (i) graphs where both solvers miss the target by different margins, and (ii) family-specific strengths that cancel out in a global sum.
On `keller6`, e.g., the catalog target is at least 59, while #fox and #tl("NuMVC") achieved medians of 55 and 57, respectively.
A binary target-hit counter assigns zero credit to both solvers on `keller6`, erasing #tl("NuMVC")'s two-vertex advantage.

#figure(table(columns:(1.35fr,0.85fr,1.18fr,1fr,1.16fr,0.78fr,1.1fr),align:(left,right,right,right,right,right,right),
 top,[Family],[Graphs],[#fox],[#tl("NuMVC")],[#tl("FastWClq")],[#tl("AMC")],[Wins / losses],mid,
 [`C`],[7],[4],[4],[2],[0],[1 / 1],
 [`DSJC`],[2],[2],[2],[1],[0],[0 / 0],
 [`MANN_a`],[4],[2],[2],[1],[1],[0 / 0],
 [`brock`],[12],[6],[4],[5],[0],[2 / 0],
 [`c-fat`],[7],[7],[7],[7],[7],[0 / 0],
 [`frb`],[41],[13],[14],[0],[0],[1 / 7],
 [`gen`],[5],[5],[5],[2],[0],[0 / 0],
 [`hamming`],[6],[6],[6],[5],[5],[0 / 0],
 [`johnson`],[4],[4],[4],[4],[4],[0 / 0],
 [`keller`],[3],[2],[2],[2],[0],[0 / 1],
 [`p_hat`],[15],[15],[14],[9],[4],[1 / 0],
 [`san`],[11],[11],[11],[11],[0],[0 / 0],
 [`sanr`],[4],[4],[4],[4],[0],[0 / 0],mid,
 [*Total*],[*121*],[*81*],[*79*],[*53*],[*21*],[*5 / 9*],bot),
 caption:[Graphs reaching the reference target by median clique size, grouped by filename prefix. The rightmost column reports direct #fox wins and losses against #tl("NuMVC") by median size regardless of whether either solver hit the target.]) <byfamily>

@byfamily exposes a striking reversal between target hits and head-to-head wins.
Across all 121 graphs, #fox tied #tl("NuMVC") on 107 graphs, #tl("FastWClq") on 55, and #tl("AMC") on 21; it beat #tl("FastWClq") on 66 graphs and #tl("AMC") on 100 without losing to either on any graph by median.
Against #tl("NuMVC"), however, #fox won only five direct comparisons while losing nine, with seven of those nine losses concentrated in the 41-graph `frb` family.

Summing median clique sizes across all 121 graphs produces a different picture still: #fox totals 6,666 vertices versus 6,658 for #tl("NuMVC"), an eight-vertex lead.
Yet almost all of that margin comes from just two hidden-clique graphs: on `brock400_3` #fox achieved a median of 31 versus 25 for #tl("NuMVC"), and on `brock400_4` it achieved 33 versus 25.
Dropping those two graphs alone flips #fox's eight-vertex lead into a six-vertex deficit.
This sensitivity check does not justify excluding either `brock` graph—rather, it shows how heavily a small number of large-margin instances can sway an unweighted total.

#paragraph[Behavior under a longer time budget][
Rankings observed at one second do not necessarily hold under longer budgets.
On `frb100-40`, the one-second medians in table order were 91 (#fox), 89 (#tl("NuMVC")), 77 (#tl("FastWClq")), and 71 (#tl("AMC")).
In a separate #np endurance run allocating two CPUs per solver for 30 minutes, however, #fox reached size 95 while two #tl("NuMVC") processes reached 96 and 97.
Because that endurance test used a single seed group and simultaneously changed the CPU allocation, time limit, and summary statistic, it cannot isolate the effect of time alone, yet it shows why we should never extrapolate one-second rankings blindly to 30-minute runs.
]

= Feature-Based Algorithm Selection <select>
Given that #fox led on `brock` graphs while #tl("NuMVC") won more `frb` comparisons, a natural question is whether a simple feature-based selector can beat both fixed solvers.
In practice, switching solvers can only improve performance on the minority of graphs where the two solvers actually disagree.
When solvers tie on nearly 90% of inputs, measuring the total vertex loss of misclassifications becomes far more informative than raw selection accuracy.

== Threshold Rule from 28 Graphs
An earlier exploratory #np run on 28 graphs suggested a simple threshold rule: invoke #fox on graphs with at most 425 vertices and #tl("NuMVC") on graphs with more than 425 vertices.
We froze that threshold and evaluated it out-of-sample on the remaining 93 graph names using the one-second medians from @study.
Note that this split withholds individual graph filenames rather than entire families, so sibling graphs from the same generator can still appear in both sets.

#figure(table(columns:(2fr,1.25fr,1.25fr,1fr),align:(left,right,right,right),
 top,[Choice],[Sum of medians],[Best or tied],[Vertices lost],mid,
 [#fox],[5,592],[85],[9],
 [#tl("NuMVC")],[5,591],[89],[10],
 [425-vertex rule],[5,597],[90],[4],
 [Best in hindsight],[5,601],[93],[0],bot),
 caption:[Out-of-sample solver selection on 93 held-out graphs. Vertices lost measures the total shortfall relative to the oracle best-in-hindsight median on each graph; ties count as best for both solvers.]) <choice>

As @choice shows, the ceiling for improvement is very narrow because #fox and #tl("NuMVC") tied on 81 of the 93 held-out graphs.
The 425-vertex rule gained just five vertices over always running #fox (about 0.054 vertices per graph), and even an oracle with perfect hindsight could gain only nine vertices across the entire 93-graph set.
Moreover, @choice does not yet deduct the runtime cost of computing features or converting graph representations to invoke #tl("NuMVC").

== Fresh Seeds on the 12 Disagreements
To test whether those 12 held-out disagreements reflected stable solver preferences or five-seed noise, we reran both solvers on the 12 disagreeing graphs using 11 fresh random seeds (301 through 311).
Seven of the 12 disagreements vanished into ties.
#fox kept its lead on `brock400_3`, `frb100-40`, and `p_hat1500-1`, while #tl("NuMVC") retained one-vertex leads on `frb50-23-3` and `keller6`.
Across the 12 graphs, both #fox and the 425-vertex rule totaled 560 vertices compared with 554 for #tl("NuMVC"), erasing the selector's apparent advantage.
Note that this retest measures stability conditional on an initial disagreement and does not tell us whether fresh seeds would create new disagreements among the 81 original ties.

== Withholding Entire Families
Finally, we evaluated family-level generalization via leave-one-family-out cross-validation across all 13 filename prefixes.
On each training fold (12 families), we fit a single-split decision stump on vertex count, edge density, or the coefficient of variation of vertex degrees (requiring at least four graphs per leaf), and compared it against picking the single best fixed solver on the same training fold.
Across all 121 graphs, the decision stump totaled 6,660 vertices and the fold-specific fixed choice totaled 6,652—both worse than simply running #fox everywhere (6,666), largely because the tree lost 14 vertices on the two `brock400` graphs from @results.
Because the selector's gain failed to survive either fresh seeds or family holdouts, we kept #fox's existing single-solver default.

= Parallel Worker Overlap in CliqueFox <workers>
When four parallel heuristic workers search the same graph, final output agreement can be misleading.
Four workers might explore completely different neighborhoods and happen to converge on the same optimal clique at the end, or they might spend most of the budget duplicating work near the same incumbent and diverge right before the cutoff.
To distinguish these two regimes, we analyzed a separate diagnostic dataset of 324 four-worker #fox runs.

We compared three coordination modes—*independent*, *cooperative*, and *adaptive*—across 12 graphs with nine seed groups per graph (giving the four workers distinct consecutive seeds within each group), for 108 runs per mode.
Each run used a 0.5-second budget, except `frb59-26-3` and `frb100-40`, which received one second and three seconds, respectively.
Crucially, the diagnostic logs record each worker's *current working vertex set* (which may temporarily contain conflicts during repair) separately from its *best verified feasible clique*.

#figure(canvas(length:1.13cm, {
  import draw: *
  let accent = rgb("#1f5a96")
  let accent2 = rgb("#c25b14")
  let lab(pos, s, a, col:black) = content(pos,text(font:"Liberation Sans",size:9pt,fill:col,s),anchor:a)
  for t in (0,25,50,75,100) {
    let x=t*0.103
    line((x,0.35),(x,3.55),stroke: (paint: luma(190), thickness: 0.45pt, dash: "dashed"))
    lab((x,0.1),str(t)+"%","north")
  }
  for (i,(mode,cur,fin)) in (("Independent",12.1,21.1),("Cooperative",13.9,97.8),("Adaptive",10.3,64.2)).enumerate() {
    let y=3-i*1.08
    let a=cur*0.103
    let b=fin*0.103
    lab((-0.29,y),mode,"east")
    line((a,y),(b,y),stroke:1.2pt + luma(120))
    circle((a,y),radius:0.105,fill:accent,stroke:0.6pt + black)
    rect((b - 0.1,y - 0.1),(b+0.1,y+0.1),fill:accent2,stroke:0.6pt + black)
    lab((a,y+0.18),str(cur)+"%","south",col:black)
    lab((b,y - 0.17),str(fin)+"%","north",col:black)
  }
}),kind:image,caption:[Mean pairwise Jaccard overlap of workers' current search sets during execution (blue circles) versus final best feasible cliques at the deadline (orange squares) across 108 four-worker #fox runs per mode.]) <overlap>

== Overlap Measurement Protocol
We quantified similarity between any two workers' vertex sets using the *Jaccard index* (intersection size divided by union size).
At every 10% checkpoint from 10% through 90% of the time budget, we averaged all six pairwise Jaccard similarities among the four workers, retaining a checkpoint only if all four workers logged within 2% of the scheduled timestamp (retaining 2,784 of 2,916 scheduled checkpoints).
We averaged checkpoints within each run first and then across all 108 runs per mode, while computing final overlap directly on the four workers' best feasible cliques at the deadline.

== Final Agreement versus Mid-Search Diversity
@overlap reveals a sharp split between mid-search trajectories and final outcomes.
At the deadline, all four workers reported the exact same final clique in 99 of 108 cooperative runs, 27 adaptive runs, and only nine independent runs (mean final Jaccard overlap of 97.8%, 64.2%, and 21.1%, respectively).
During the search itself, however, cooperative workers averaged just 13.9% overlap across their active working sets—barely higher than independent workers (12.1%) and adaptive workers (10.3%).
On `frb100-40`, cooperative workers converged to identical final cliques in all nine runs while averaging only 4.0% working-set overlap mid-search.

In paired solution-quality comparisons, cooperative mode beat independent mode on 11 runs, tied on 85, and lost on 12.
Thus, high final agreement confirms that cooperative workers reliably propagate strong incumbents once discovered, yet periodic snapshots alone cannot tell us how many redundant states workers visited between checkpoints or whether communication overhead paid for itself in wall-clock time.

= Methodological Guidelines for Empirical Comparisons <evaluate>
Comparing solver results across papers is notoriously error-prone when summary statistics omit how failures and cutoffs were treated.
Suppose a paper reports an average time of five seconds to reach a clique of size 80: before acting on that number, we must know (i) the exact target, (ii) the number of attempts and successes, (iii) the per-trial cutoff, and (iv) how timeouts were handled.
In the #tl("BLS") results we cited in @solvers, e.g., the reported mean CPU times average over *successful* trials; when every trial succeeds this distinction disappears, but when some trials fail it can completely reverse which solver appears faster.

== Time to a Target
To make this distortion concrete, consider ten trials run with a 60-second cutoff where two trials hit the target at five and seven seconds while the remaining eight time out.
The conditional mean over successful runs is a flattering six seconds, even though the experiment actually consumed 492 seconds of CPU time for just two successes.
Statistically, the eight timeouts are *right-censored* observations: we know only that their hitting time exceeds 60 seconds, not when (or whether) they would eventually succeed.

Run-time distributions (RTDs) address right censoring cleanly by plotting the empirical probability of hitting the target by each time $t$ up to the common cutoff~@runtime.
Better still, logging a timestamp for every feasible incumbent improvement lets researchers reconstruct solution quality at any earlier deadline without rerunning the solver—information that is permanently lost when a harness records only the final clique at timeout.

== Comparing Many Instances
Across a multi-graph suite, cumulative solved-count plots (cactus plots) show how many instances each solver finishes by time $t$; for exact solvers, completion time should explicitly include proof generation whenever certification is required.
Performance profiles~@profiles instead plot the fraction of instances on which a solver finishes within a factor $tau$ of the fastest solver in the comparison set.
Because performance profiles normalize against the best competitor in the pool, adding or removing a single strong solver can shift the curves of every other solver, so reports must explicitly state how they treat timeouts, sub-millisecond zero times, and instances solved by no competitor.

For deadline heuristics, raw clique-size differences have an immediate, concrete meaning on each individual graph, whereas aggregating across graphs via total vertices, normalized gaps, win counts, or target hits weights the exact same discrepancies differently (as we saw in @results).
Moreover, when a catalog target is only a known lower bound on an open graph, falling two vertices short of that target implies falling *at least* two vertices short of $omega(G)$, while the true optimality gap remains unknown.

== Independence of Observations
Not every additional solver run provides an independent sample of generalization.
Running extra random seeds on the same graph measures stochastic variance conditional on that single graph, while sampling additional graphs from the same random generator measures within-family variance; neither provides independent evidence about an unseen application domain.
Any confidence interval or statistical test claiming superiority over a population of graphs must therefore account for graph-family clustering as well as seed variance.

In our @study evaluation, e.g., 605 trials per solver cover only 121 distinct graphs (grouped into 13 families), and five seeds per graph are too few to estimate rare tail hit probabilities reliably.
For that reason, we report paired per-graph differences and explicit sensitivity checks on this fixed benchmark suite rather than claiming a statistically significant population ranking from a two-target lead in @hits.

= Practical Solver Selection and Open Questions <practice>
Selecting a maximum clique solver starts with the output contract required by the application.
On a small graph like @example, a four-vertex witness and a four-coloring settle everything immediately.
On an open dense graph like `C2000.9`, matching the known size-80 witness is still practically useful even while the upper bound remains at 168.
Conversely, in 3D geometric registration, returning a single maximum clique can discard valid competing pose hypotheses that downstream verification needs to score.

#figure(table(columns:(1.4fr,2fr,2.35fr),align:left,
 top,[Need],[Representative starting points],[What to preserve],mid,
 [One strong clique by a deadline],[#tl("DLS-MC"), #tl("BLS"), #tl("NuMVC"), #tl("AMC"), #fox (@heur, @study)],[Verified witnesses, improvement timestamps, random seeds, and hit rates at the target cutoff.],
 [Exact size on dense graphs],[Bit-parallel branch-and-bound, #tl("MoMC"), #tl("CliSAT") (@exact, @logic)],[Incumbent and upper bound, proof status, time to witness and proof, and memory usage.],
 [Exact size on large sparse networks],[#tl("PMC"), #tl("MC-BRB"), #tl("HP-MC") (@sparse)],[Original and reduced graph sizes, I/O and reduction costs, peak memory, and thread counts.],
 [Weighted clique optimum],[#tl("LSCC") or #tl("FastWClq") for heuristics; #tl("ULE-MWC") for exact search (@solvers)],[Vertex or edge weights, empty-set convention, witness weight, and upper bound if available.],
 [All maximal cliques],[Bron–Kerbosch and sparse enumeration algorithms (@problem)],[Exact output definition, duplicate checks, enumeration delay, total count, and output I/O time.],
 [Independent verification],[Proper coloring or pseudo-Boolean proof logging (@logic, @records)],[Input graph digest, vertex mapping, witness, proof artifact, and checker version.],bot),
 caption:[Practical starting points for maximum clique tasks. The right solver family and archived evidence depend on the output contract, input sparsity, and resource budget.]) <guide>

#paragraph[Open empirical questions][
Our literature review and experiments point to three concrete questions that current benchmark evidence leaves unresolved:
]
- *Independently checkable benchmark records:* On `frb100-40` (@records), two canonical graph files and a 100-vertex list allowed us to complete third-party verification in seconds. For open graphs (e.g., `C2000.9`), maintaining the best verified witness and the strongest checkable upper bound as separate, dated artifacts would make incremental progress auditable across papers.
- *Transfer of solver specialization:* Published algorithm selectors (@learn) evaluate different solver pools and metrics, while our threshold selector in @select lost its advantage under fresh seeds and family holdouts. Future selection studies need family-disjoint test splits that explicitly account for both feature-extraction overhead and the vertex cost of misclassifications.
- *Net payoff of parallel worker cooperation:* Our diagnostic runs in @overlap show that high final agreement among cooperative workers reveals almost nothing about mid-search trajectory diversity. Quantifying the true payoff of sharing incumbents requires measuring time-to-target distributions, hit probabilities, and total CPU time across matched single-core and multi-core budgets.

= Conclusion <conclusion>
Across seven decades of maximum clique research, algorithmic progress has consistently outpaced our ability to compare solvers cleanly unless we separate three distinct outputs: finding a feasible witness, proving that no larger clique exists, and independently checking the resulting claim.
The verified size-100 certificate on `frb100-40` illustrates how easy checking can be even when discovery takes dozens of CPU-hours and rarely repeats, whereas `C2000.9` shows how useful a strong feasible witness remains even when upper and lower bounds sit 88 vertices apart.
Similarly, our controlled experiments on 121 #np graphs demonstrate that aggregate hit counts, total vertex sums, and naive feature-based selectors can all obscure family-level trade-offs and seed sensitivity.
Treating @guide as an evidence contract—preserving normalized inputs, verified witnesses, improvement timestamps, and checkable bounds alongside code—gives both researchers and practitioners a sound foundation for evaluating future clique solvers.

#show bibliography: set text(size: 10pt)
#show bibliography: set par(leading: 0.48em, spacing: 0.52em, justify:false)
#bibliography("survey.bib",title:[References],style:"ieee")
