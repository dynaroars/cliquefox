#import "@preview/cetz:0.4.2": canvas, draw
#set document(title: "The Maximum Clique Problem: Algorithms, Benchmarks, and Evidence", keywords: ("maximum clique", "heuristics", "exact algorithms", "benchmarking"))
#let blue = rgb("#174b77")
#let ink = rgb("#1d2932")
#let quiet = rgb("#536474")
#let linecol = rgb("#a4b3c0")
#let gold = rgb("#ad510d")
#let sans(body) = text(font: "Liberation Sans", body)
#set page(paper: "us-letter", margin: (x: 0.94in, top: 0.9in, bottom: 0.86in),
  header: context if counter(page).get().first() > 1 {
    set text(size: 8.4pt, fill: quiet)
    sans[THE MAXIMUM CLIQUE PROBLEM #h(1fr) SURVEY DRAFT  /  DECEMBER 2026]
    v(-4pt)
    line(length: 100%, stroke: 0.45pt + linecol)
  },
  footer: context {
    set text(size: 9pt, fill: quiet)
    sans[ROARS  /  CliqueFox and NPBench #h(1fr) #counter(page).display("1") ]
  })
#set text(font: "Liberation Serif", size: 12pt, fill: ink, lang: "en")
#set par(justify: true, leading: 0.64em, spacing: 0.92em)
#set heading(numbering: "1.", supplement: [§])
#show heading: set text(fill: blue)
#show heading.where(level: 1): set text(size: 16pt)
#show heading.where(level: 2): set text(size: 13pt)
#show heading: set block(above: 1.14em, below: 0.72em)
#show ref: it => {
  let e = it.element
  if e != none and e.func() == heading {
    link(e.location(), [§#numbering("1.1", ..counter(heading).at(e.location()))])
  } else { it }
}
#show link: set text(fill: blue)
#show raw: set text(font: "Liberation Mono", size: 0.85em)
#show figure.where(kind: table): set figure(supplement: [Tab.])
#show figure.where(kind: table): set figure.caption(position: top)
#show figure.where(kind: image): set figure(supplement: [Fig.])
#show figure.caption: set text(size: 10pt)
#show figure.caption: set par(justify: false)
#set figure(gap: 0.7em)
#show figure: set block(above: 1em, below: 1em)
#show table: set text(size: 10.3pt)
#show table: set par(justify: false, leading: 0.39em)
#set table(stroke: none, inset: (x: 4pt,y: 3.6pt))
#let top = table.hline(stroke: 0.85pt + blue)
#let mid = table.hline(stroke: 0.48pt + linecol)
#let bot = table.hline(stroke: 0.8pt + blue)
#let paragraph(title, body) = {
  text(weight: "bold")[#highlight(fill: gray.lighten(77%))[#title] ]
  body
}
#let fox = smallcaps("CliqueFox")
#let np = smallcaps("NPBench")
#let note(body) = block(width: 100%, fill: rgb("#f1f5f8"), inset: 9pt, stroke: (left: 2pt + blue), body)
#let pg = pagebreak(weak: true)

#text(fill: quiet, size: 9.4pt)[#sans[SURVEY DRAFT #h(1fr) 31 DECEMBER 2026]]
#v(6pt)
#text(size: 23pt, weight: "bold", fill: blue)[The Maximum Clique Problem]
#v(-2pt)
#text(size: 15pt, fill: ink)[Algorithms, Benchmarks, and Evidence]
#v(5pt)
#paragraph[Abstract][
A maximum clique is a largest set of pairwise adjacent vertices in a graph.
On one widely studied 4,000-vertex graph, researchers spent more than a decade trying to improve a solution of size 99 by one vertex.
Once a solution of size 100 became available, checking that it was optimal required only a list of vertices and a partition of the graph.
We use this difference between finding, proving, and checking a solution to review maximum clique algorithms, benchmark collections, and computational challenges.

We trace the problem from sociometry to modern exact, heuristic, parallel, and learning-based solvers.
We independently check the published certificate for `frb100-40` and analyze 2,450 verified solutions from four implementations on 121 graphs.
In the one-second comparison, #fox and NuMVC tie on 107 graphs, yet their differences concentrate in particular graph families.
We examine how time limits, statistical summaries, and the choice of test graphs affect conclusions about which solver to use.
]

= What does it mean to solve a graph? <intro>
Consider two questions about a compatibility graph.
Can we exhibit 80 mutually compatible objects?
Can we rule out a set of 81?
For the first, a reader can check the 3,160 pairs in a proposed set of 80.
For the second, the reader needs an argument that covers every possible choice of 81 objects.
On the benchmark `C2000.9`, the catalog records a clique of 80, whereas a December 2026 preprint reports an upper bound of 168~@npbench @krpan.
A solver returning 80 has matched a published feasible value.
The interval still contains 89 possible integer answers.

We organize this survey around the evidence a solver returns.
An application may need a witness by a deadline, an exact objective value, all solutions meeting a criterion, or an independently checkable proof.
These requirements determine which algorithms make reasonable comparisons and which measurements answer the user's question.

#paragraph[Scope][
We review finite, simple, undirected graphs and give special attention to unweighted maximum clique.
We include related objectives where a change in the objective or representation affects a computational claim.
We conducted a narrative review through December 2026, starting with earlier surveys and following references to original algorithms, experiments, and recent preprints.
We use primary papers, challenge archives, public implementations, and the frozen #np data distributed with this draft.
Our experiments cover four heuristics, while our discussion of exact solvers draws on published studies.
We make no claim of exhaustive coverage.
]

#paragraph[Reading guide][
@problem through @models introduce the problems and their history.
@classes through @learn review methods.
@bench and @challenge cover datasets and competitions.
@solvers through @workers examine published records and our experiments.
@evaluate and @practice cover evaluation and solver selection.
]

#pg
= One graph, several different problems <problem>
Let $G=(V,E)$ have $n$ vertices and $m$ edges.
A *clique* is a set $C subset.eq V$ whose distinct members are pairwise adjacent.
A clique is *maximal* if no vertex can be added, and *maximum* if its size equals the clique number $omega(G)$.
Every maximum clique is maximal.
The converse fails even on a small connected graph.

#figure(
  canvas(length: 0.95cm, {
    import draw: *
    let pts = ((0,1.5),(1.5,2.6),(1.5,0.4),(3,1.5),(5,1.5),(6.4,2.6),(6.4,0.4))
    for (i,j) in ((0,1),(0,2),(0,3),(1,2),(1,3),(2,3),(3,4),(4,5),(4,6),(5,6)) {
      line(pts.at(i),pts.at(j),stroke: 0.9pt + quiet)
    }
    for (i,p) in pts.enumerate() {
      circle(p,radius: 0.32, fill: if i < 4 {blue} else {gold}, stroke: none)
      content(p,text(fill:white,size:10pt,weight:"bold",str(i+1)))
    }
    content((1.5,-0.35),[Maximum, size 4])
    content((5.7,-0.35),[Maximal, size 3])
    content((8.1,2.55),[Color classes],anchor:"west")
    for (i,s) in ("A     1, 5","B     2, 6","C     3, 7","D     4").enumerate(){
      content((8.1,1.95-i*0.54),text(font:"Liberation Mono",size:9.3pt,s),anchor:"west")
    }
  }), kind: image,
  caption: [A witness and a matching bound. Vertices 1–4 form a clique, and the four classes on the right give a proper coloring of the entire graph.],
) <example>
In @example, the triangle on vertices 5–7 cannot grow.
Vertex 4 sees vertex 5, but neither 6 nor 7.
The four vertices on the left certify $omega(G) >= 4$.
Because members of a clique require different colors, the displayed coloring certifies $omega(G) <= 4$.
A proper coloring always gives an upper bound, but equality can fail, e.g., a five-cycle has clique number two and chromatic number three.

== Decision, optimization, and enumeration
The decision problem asks whether $omega(G) >= k$.
Optimization asks for the largest value or a set attaining it.
Enumerating all maximum cliques can require much more output than returning one witness.
For example, take $t$ disjoint groups of three vertices each, with edges precisely between vertices in different groups.
Every choice of one vertex per group is a maximum clique.
An input with $3t$ vertices thus has $3^t$ answers, even before considering the time to find them~@moon.

Bron and Kerbosch's classic algorithm enumerates maximal cliques~@bron.
Reporting the largest among them is correct, but the output can include exponentially many sets irrelevant to a request for one optimum.
An application requiring all maximal sets, in contrast, must account for that output in both time and space~@deg.

== Independent sets, covers, and complements
Write $overline(G)$ for the complement, $alpha$ for the independence number, and $tau$ for minimum vertex-cover size.
A set is complete in $G$ exactly when it is independent in $overline(G)$.
The vertices outside an independent set meet every edge of the same graph.
Consequently,
$ omega(G) = alpha(overline(G)) = n - tau(overline(G)). $
The first complement changes edges, whereas the second changes the selected vertices.
Confusing them can produce plausible scores for the wrong problem.
For example, a cover of size three in the complement of @example leaves a clique of size four in the original graph.

#pg
= From group structure to computational benchmarks <history>
Luce and Perry used matrices to study groups in sociometry in 1949~@luce.
Harary and Ross subsequently described a procedure for identifying cliques from a group matrix~@har.
Their question remains relevant to modern software.
If two overlapping groups are both of interest, returning only the larger one discards information about the other.

#figure(table(columns:(1.2fr,3fr,3.5fr),align:left,
 top, [Period], [Representative work], [What changed], mid,
 [1949–1957], [Luce and Perry, Harary and Ross~@luce @har], [Group membership became a graph property amenable to computation.],
 [1965–1979], [Motzkin and Straus, Moon and Moser, Lovász~@motzkin @moon @lovasz], [Continuous formulations, output-size limits, and semidefinite bounds clarified different aspects of the problem.],
 [1972–1973], [Karp, Bron and Kerbosch~@karp @bron], [Complexity and enumeration became distinct lines of study.],
 [1986–1996], [Balas and Yu, Carraghan and Pardalos, DIMACS~@balas @carr @dimacs], [Exact methods could be compared on a shared corpus.],
 [2000–2010], [Tomita and colleagues, Pullan and Hoos, Li and Quan~@tomita @dls @bli], [Coloring, adaptive local search, and logical reasoning became central to implementations.],
 [2011–2020], [Rossi et al., Chang, Walteros and Buchanan, Gocht et al.~@pmc @chang @wal @prove], [Sparse networks and checkable proofs brought different performance criteria.],
 [2021–2026], [CliSAT, HP-MC, and the FRB certificate~@clisat @hpmc @frb], [Structured dense graphs, multicore sparse graphs, and individual records require separate evidence.],
 bot),caption:[Selected milestones. The periods overlap because the questions developed concurrently.]) <time>
@time shows why a single chronology of running-time records would miss much of the history.
The number of maximal sets is an output constraint, the quality of a bound is a mathematical property, and the cost of finding a particular witness is an empirical observation.

== What complexity theory tells us
Karp included CLIQUE among the NP-complete decision problems~@karp.
Here $k$ is part of the input.
For every fixed $k$, checking all $k$-subsets takes polynomial time, although the exponent depends on $k$.
The parameterized problem is W[1]-complete with respect to $k$, which makes a general running time of the form $f(k)n^c$ unlikely under standard parameterized complexity assumptions~@downey.

For every fixed $0 < epsilon < 1$, approximating maximum clique within a factor $n^(1-epsilon)$ is NP-hard~@zuckj.
This worst-case statement is compatible with rapid success on many measured instances.
It also explains why a high empirical hit rate on a chosen suite gives little information about approximation guarantees on arbitrary graphs.

#paragraph[Earlier surveys][
Pardalos and Xue~@pardalos and Bomze et al.~@bomze cover early discrete and continuous methods.
Wu and Hao~@wu review exact and heuristic algorithms, and Marino et al.~@review extend the discussion to learning and quantum approaches.
We emphasize the connection between these methods and the evidence preserved by current benchmarks.
]

#pg
= Modeling choices and applications <models>
A compatibility graph represents a collection of choices.
Each vertex is a choice, and an edge means that two choices can coexist.
This representation is exact when every obstruction to a proposed solution already occurs in some pair.
A budget that allows any two projects but forbids three provides a simple counterexample.
All three projects form a triangle, although the budget precludes selecting the triangle.

== Correspondence and matching
Suppose we want to match part of one labeled graph to part of another.
A vertex in an association graph represents a possible correspondence $(u,v)$ between the two graphs.
Two correspondences can coexist when they use distinct endpoints on each side and respect the required relationship between endpoints.
For an induced common subgraph, the two endpoint pairs must agree on both adjacency and nonadjacency.
A clique then describes a consistent partial matching~@molecule @prove.

This construction explains why some application graphs have many overlapping cliques.
Several matches for the same object may be individually plausible.
The association graph must retain the alternatives but exclude their simultaneous selection.
The final clique may still require domain checks, e.g., stereochemical constraints on a molecule or connectedness of the matched fragment.

In geometric registration, a vertex can instead describe a candidate match between two point clouds.
A common test compares distances between matched pairs.
Measurement noise makes compatibility approximate, and a large set of compatible matches may support an incorrect alignment.
Recent work on registration uses multiple maximal cliques to generate and assess hypotheses~@reg.
This is one application where discarding every clique except a largest one may discard useful evidence.

== Variants that change the answer
#figure(table(columns:(1.2fr,2.1fr,2.3fr),align:left,
 top, [Task], [Question], [Consequence for evaluation], mid,
 [Maximum weight], [Which clique maximizes the sum of vertex weights?], [A smaller set can win. Record the weights and whether the empty set is allowed.],
 [Edge weights], [Which complete subgraph has the largest total edge value?], [The contribution of a vertex depends on the other selected vertices.],
 [Maximal enumeration], [Which cliques have no extension?], [Count distinct outputs and measure delay and memory.],
 [Quasi-clique], [Which sets satisfy a relaxed density or degree constraint?], [State the exact relaxation and threshold. Definitions differ.],
 [Planted recovery], [Can we recover a particular hidden set?], [An equally large alternative may fail the recovery criterion.],
 bot),caption:[Related objectives. Each row changes what counts as a correct output~@bomze @wu @planted @review.]) <variants>
@variants also explains how to use weighted solvers in an unweighted study.
Assigning every vertex weight one makes the two objectives agree, but removes variation in the weights that a weighted solver may exploit.
Conversely, an unweighted benchmark tells us little about choices among cliques of the same size but quite different values.

#pg
= Graph classes that admit exact answers <classes>
Can we recognize the kind of graph we have before choosing an algorithm?
For some graph classes, the recognition step itself supplies much of the evidence needed to solve the instance.
For others we can only estimate how a given solver will perform.
The distinction matters when we interpret the experiments in @select.

== Interval and chordal graphs
Suppose the objects are closed time intervals and compatibility means overlap.
For any pairwise intersecting family, the largest left endpoint is at most the smallest right endpoint.
Otherwise the two intervals defining those endpoints would be disjoint.
Thus the largest clique is the largest number of intervals covering any one time.
An application that already has the endpoints can express the answer as a time and the intervals containing it.

A *chordal* graph has no induced cycle of length four or more.
These graphs include interval graphs and admit a perfect elimination ordering.
In this ordering, the later neighbors of each vertex form a clique.
Tarjan and Yannakakis~@chordal give a linear-time recognition algorithm.
The order provides a short explanation of the optimum, since every clique has a first vertex and the other members must be among its later neighbors.

In @example, consider the order $1,2,3,4,5,6,7$.
The later neighbors of vertex 1 are the mutually adjacent vertices 2, 3, and 4.
Those of vertex 4 consist of vertex 5 alone.
At no point are there more than three later neighbors.
The order thus gives another certificate of the four-vertex optimum.

== Perfect graphs
A graph is *perfect* if every induced subgraph has equal clique number and chromatic number.
Equality on the original graph alone is insufficient.
For example, the disjoint union of a triangle and a five-cycle has clique number and chromatic number three, yet the five-cycle violates equality.

The strong perfect graph theorem characterizes perfect graphs by the absence of induced odd cycles of length at least five and their complements~@spgt.
There are polynomial-time algorithms for recognition~@berge and maximum clique on perfect graphs~@gls.
The latter result uses the ellipsoid method.
These results establish tractability.
The cost of recognition still matters if, e.g., a test rarely succeeds on the intended inputs.

#note[*Recognition and prediction.*
Checking an elimination order is a statement about the input graph.
Predicting that NuMVC will beat #fox on a graph with 1,000 vertices is a statement about implementations, seeds, and a deadline.
An experiment on prediction must include the cases where the preference is wrong and account for the cost of obtaining the features.]

#pg
= Exact search and the cost of a bound <exact>
An exact solver maintains a feasible incumbent of size $L$ and accounts for every alternative that might improve it.
In branch and bound, a node represents a partial clique $C$ and a set $P$ of possible extensions.
Each member of $P$ is adjacent to every member of $C$.
An upper bound $u(P)$ on the number of mutually compatible extensions limits the node to $abs(C) + u(P)$ vertices~@carr @ost @prosser.

== What coloring contributes
Consider the node that already contains vertex 5 in @example.
The possible extensions are 4, 6, and 7.
Counting candidates gives an upper bound of four on the completed clique.
Vertices 4 and 6 can share a color, and vertex 7 can use a second color.
At most two candidates can therefore extend the partial clique, giving a bound of three.
If the solver already has the triangle, this node cannot improve the incumbent.
If the task requires every clique of size three, equality with the bound still matters.

This example illustrates a design choice behind several generations of exact algorithms.
Carraghan and Pardalos~@carr showed that a simple search with inexpensive bounds can be competitive.
Östergård~@ost used information about previously solved subgraphs.
The MCQ and MCS algorithms of Tomita and colleagues~@tomita @mcs connect vertex order to greedy coloring, with MCS also using color repair.
The coloring need only be proper.
Insisting on an optimal coloring at each node would introduce a second difficult optimization problem.

#paragraph[Representation][
A bit-parallel algorithm represents a vertex set by machine words.
Word operations can compute common neighborhoods and manipulate color classes in batches~@bb.
The benefit depends on the width of the sets that the program scans and the cost of constructing them.
A dense matrix of adjacency bits uses roughly $n^2/8$ bytes.
For 4,000 vertices this is about 2 MB, whereas for a million vertices it is about 125 GB before auxiliary data.
]

== Why fewer nodes need not mean less time
An expensive bound can remove a large fraction of the search tree while increasing elapsed time.
For example, reducing a million nodes to 300,000 loses time if the average cost per node increases fivefold and all other costs stay fixed.
Conversely, a stronger bound at the root can discharge an instance without branching.

Prosser's computational study~@prosser explains how ordering, implementation, and the machine used for timing can complicate comparisons among closely related algorithms.
A useful experiment records the initial incumbent, time to the final witness, total proof time, and number of nodes, together with the counting convention.
A fast first solution and a long proof can occur in the same run.

#note[*What the bound establishes.* To certify a single optimum, it suffices to rule out every strictly larger solution.
A solver that stops early can still report a valid interval if its upper bound accounts for all unexplored branches.]

#pg
= Mathematical programming, logic, and certificates <logic>
For each vertex $v$, let $x_v$ indicate whether the solution selects it.
The following integer program states the unweighted objective directly~@pardalos @bomze.
$ max sum_(v in V) x_v quad "subject to" quad x_u + x_v <= 1 quad
  ("each nonedge" {u,v}), quad x_v in {0,1}. $
Each nonedge forbids a pair.
The linear relaxation can be weak, e.g., on an edgeless graph, assigning every variable one half satisfies every pair constraint even though the optimum is one.
The valid inequality $sum_(v in S) x_v <= 1$ for any independent set $S$ captures a stronger restriction.
Partitioning vertices into such sets recovers the coloring argument of @exact.

== Logical encodings and specialized solvers
A Boolean encoding has a clause $not x_u or not x_v$ for each nonedge.
A cardinality constraint asks whether at least $k$ variables can be true.
A satisfying assignment exhibits a clique.
An independently checked unsatisfiability proof at $k=L+1$ supplies the other half of an optimality certificate when a witness of size $L$ is available.

Maximum satisfiability (MaxSAT) also expresses the optimization problem directly.
Keep the nonedge clauses mandatory and reward each satisfied positive unit clause $x_v$.
Specialized solvers can use logical reasoning inside a combinatorial search.
Li and Quan~@bli showed how conflicts between groups of choices can strengthen bounds.
Li, Jiang, and Manyà~@order studied branching and mixed ordering in MoMC.
CliSAT combines coloring and partial MaxSAT with filtering based on constraint propagation~@clisat.
CliColCom alternates reasoning about colorings and cliques, exploiting improvements to either bound~@colorcli.

== Continuous bounds and what a reader can check
Motzkin and Straus~@motzkin relate maximum clique to continuous optimization on the simplex.
For a nonempty graph and unordered edges, their identity is
$ max_(x >= 0, sum_i x_i = 1) sum_({i,j} in E) x_i x_j = (1 - 1/omega(G))/2. $
For example, uniform weight on the four-clique of @example gives $6/16$.
A local optimum of the continuous objective alone cannot certify that no better point exists.
The Lovász theta number gives a different tool, with $omega(G) <= theta(overline(G)) <= chi(G)$~@lovasz.
A numerical estimate close to an integer needs a justified rounding or certificate argument before it can exclude that integer.

#paragraph[Proof logging][
A reader can check a matching coloring directly.
When the chromatic number exceeds the clique number, a more general proof may be necessary.
Gocht et al.~@prove describe pseudo-Boolean certificates for clique algorithms.
Their work separates the correctness of the search program from the smaller task of checking its evidence.
A benchmark archive should retain the witness, proof, input identity, and checker version together.
]

#pg
= Sparse graphs, dense subproblems, and parallelism <sparse>
A million-vertex network can be easier than a dense graph with a thousand vertices.
The key question is how much of the input can still contain a better solution after the first clique has been found.
Large sparse graphs often have a small region where most of the difficult choices remain~@pmc @lsp @chang @wal.

== Degeneracy and the gap to the incumbent
The *degeneracy* $d$ of a graph is the largest minimum degree among its nonempty subgraphs.
A clique of size $q$ induces a subgraph of minimum degree $q-1$, so $omega(G) <= d+1$.
A $k$-core is the maximal induced subgraph with minimum degree at least $k$.
Every clique of size at least $k+1$ survives in that core.
Consequently, a feasible clique of size $d+1$ settles the optimum at once.

Walteros and Buchanan~@wal explain why the gap $(d+1)-omega(G)$ can be small on real networks.
An experiment can measure the related quantity $(d+1)-L$ when only an incumbent is available.
A large value can mean either that the initial solution is weak or that the degree bound is loose.
Reporting both endpoints makes the ambiguity visible.

Rossi et al.'s parallel maximum clique work~@pmc and subsequent sparse solvers~@lsp illustrate the importance of graph representation and reductions.
Chang~@chang distinguishes the exact MC-BRB procedure from the heuristic MC-EGO.
MC-BRB solves smaller dense subproblems within a globally sparse graph.
The distinction matters when comparing solver names from the same codebase.
Recent studies examine network decomposition~@recent and multicore execution in HP-MC~@hpmc.

== Parallel search changes the work
Two processors exploring different branches may discover a strong incumbent earlier than a serial run.
Other workers can then discard branches that the serial program would have explored.
The reverse can also happen when scheduling delays a useful discovery.
McCreesh and Prosser~@shape relate this behavior to the shape of the search tree.
Parallel bounded search gives another way to organize exact work around candidate solution sizes~@par.

Bradley and Burtscher report that HP-MC scaled through 32 physical cores on their machine.
Their thread-scaling study gives a geometric-mean speedup of 5.71 over all inputs and 17.31 on the largest graphs~@hpmc.
These are within-program scaling numbers.
A comparison with another solver has a different denominator, even if both studies use the same graphs.

#paragraph[Cost of changing representation][
A graph with $m$ edges has $binom(n,2)-m$ nonedges.
On a sparse input, explicitly constructing its complement can dominate the search.
Exact independent-set methods~@mis and large-scale independent-set heuristics~@lamm are relevant alternatives when the available representation suits them.
A valid comparison includes the cost of producing that representation or states that it was supplied in advance.
]

#pg
= Heuristics and the search for a witness <heur>
A clique returned at a deadline is a lower bound that an independent program can check.
The central question for heuristic search is how frequently it finds a sufficiently large witness within the available time.
Different methods choose different intermediate states and retain different information when a search stalls.

== Feasible states and plateaus
Greedy construction adds compatible vertices until no addition is possible.
In @example, starting at vertex 6 can lead to the triangle.
A search that only adds vertices cannot escape it.
A swap replaces a clique member with an outside vertex while preserving size and feasibility.
Even a swap can be impossible, e.g., the left side of @example contains no vertex adjacent to two members of the triangle.
Escaping such a state requires allowing a loss, a more general change, or a restart.

Tabu search records recent choices to discourage immediate reversal~@tabu.
Reactive local search changes how it uses this memory in response to repeated configurations~@reactive.
DLS-MC alternates growth and plateau moves and adjusts vertex penalties~@dls.
Phased local search changes the preference used to choose among feasible moves~@pls.
Breakout Local Search (BLS) combines local improvement with perturbations whose strength and direction depend on the search history~@bls.
Grosso, Locatelli, and Pullan~@grosso examine how randomness, plateaus, penalties, and restarts interact.
A fair comparison of such methods requires multiple runs because one lucky restart can dominate a best-of-run table.

== Infeasible states and repair
A second family permits a temporary violation of the clique requirement.
For a proposed set of vertices, the missing pairs are conflicts.
The search can try to eliminate them while retaining the proposed size.
A set with just one missing pair is still infeasible, even if it is larger than every verified solution.
This is why a benchmark should preserve the last feasible witness separately from an algorithm's current state.

Viewed through the complement, a conflict is an edge left uncovered by a tentative vertex cover.
NuMVC uses a two-stage exchange and edge weighting with forgetting~@numvc.
Its performance on clique inputs depends both on the search and on the graph that complementation presents to it.
Weighted clique heuristics such as LSCC~@lscc and FastWClq~@fast address a different objective by default.
The former uses local search and the latter interleaves construction with reduction.
We use unit weights for FastWClq in @study.

== Populations and shared memory
Memetic algorithms combine population search with local improvement~@mem.
Ant colony methods use collective information to influence later decisions~@ants.

In AMC~@fox, a greedy clique supplies the first solution.
Each ant starts on that clique with probability 0.9 and otherwise starts on a vertex drawn from the entire graph.
As the ants move, the program reinforces some edges and reduces the pheromone levels on others.

The original shared-memory study by Bui, Nguyen, and Rizzo~@amc measured solution quality and parallel speedup under a specified amount of work.
Our deadline experiment changes that protocol.
We therefore also report complete runs on a subset of the original graphs in @study.

#pg
= Learning, selection, and alternative computing models <learn>
Machine learning appears in maximum clique research in at least three roles.
A model can rank vertices within a graph, select a solver for the graph, or return a candidate solution.
The evidence needed to evaluate each role differs.
A good ranking can shorten a complete search while having little effect on the quality of a heuristic after a long run.

== What has the model learned?
The planted-clique model starts with a random graph and makes a designated subset complete.
Recovery asks for that particular subset~@planted.
A graph with an equally large alternative clique separates the recovery task from ordinary optimization.
It also shows why a training label that identifies one preferred answer can penalize another equally good solution.

Shoham et al.~@gnn26 report that graph neural networks learned degree-based rankings in their planted-clique experiments.
A simple degree ranking is consequently an important baseline for interpreting a learned ranking.
On instances constructed to conceal a clique among less conspicuous vertices, the same preference can be misleading.
A learned ordering can retain exactness when the underlying solver still accounts for every branch.
Discarding alternatives solely because of a prediction requires a separate correctness argument.

#figure(table(columns:(1.28fr,1.65fr,2.4fr),align:left,
 top,[Study],[Prediction task],[Reported evidence],mid,
 [Sharman and Hassini~@isa],[Predict performance across five methods using 35 features.],[88% first-choice accuracy on 34 test instances with a composite score for time and quality.],
 [Li, Wang, and Xiao~@dual],[Choose among four exact solvers using local and global graph information.],[90.43% test accuracy in their study. The solver set and evaluation protocol differ from the first row.],
 [Our comparison (@select)],[Choose between two heuristics using one feature threshold.],[On 93 additional graphs the rule gained five vertices in total. Fresh seeds erased the gain on the original disagreements.],
 bot),caption:[Three ways of evaluating selection. The first two results come from preprints and measure different quantities.]) <selectors>
@selectors illustrates a limitation of accuracy alone.
If two solvers usually tie, a system can often select a best solver and still lose to a fixed baseline on the few expensive mistakes.
The feature cost, time limit, tie policy, family split, and loss on the chosen objective must accompany the accuracy.

== Annealing and quantum formulations
Lucas~@ising describes encodings of combinatorial problems as Ising objectives.
For clique, a binary selection earns a reward for selected vertices and pays a penalty for incompatible pairs.
Encoding, embedding onto available hardware, sampling, decoding, and feasibility checks can all affect the result~@review.
An energy value alone does not establish the size of a feasible clique.
A defensible comparison reports end-to-end time, repeated-sample success, and the best independently checked solution against classical baselines on exactly the same inputs.

#pg
= Benchmark families and graph identity <bench>
What does a test on “DIMACS” include?
The CliSAT study uses 86 DIMACS instances~@clisat.
Our #np snapshot combines 66 binary DIMACS graphs, 14 additional graphs after removing repeats from 37 COLOR entries, and 41 BHOSLIB graphs~@npbench @dimacs @color @bhos.
The 121 distinct inputs range from 28 to 4,000 vertices.
The choice of collection alone can change the apparent success rate of a solver.

#figure(table(columns:(1.3fr,1.8fr,2.5fr),align:left,
 top,[Examples],[Construction or origin],[What a comparison can reveal],mid,
 [`C`, `DSJC`, `sanr`],[Random graph families at selected sizes and densities.],[The cost of increasing size or density within a generator. A few fixed draws give little information about the tails.],
 [`brock`, `gen`],[Graphs with embedded cliques. The Brockington–Culberson construction conceals the clique.],[Whether a preference for conspicuous high-degree vertices survives a change in how the solution is embedded.],
 [`p_hat`],[Random graphs with a wider spread of vertex degrees.],[How performance changes when a single density statistic masks substantial degree variation.],
 [`hamming`, `johnson`, `MANN_a`, `keller`],[Codes, set systems, design problems, and cube tilings.],[How search behaves on highly structured inputs, including graphs with many equivalent choices.],
 [`frb`],[Forced satisfiable instances from Model RB, translated to graphs~@xx @bhos.],[Whether the solver finds a full assignment when the optimum is known by construction.],
 [Network repositories~@pmc @chang],[Large social, web, and other sparse networks.],[Preprocessing time, memory, and the size of the residual search. Our 121 graphs omit this regime.],
 bot),caption:[Examples of graph origins and evaluation questions. We use names as convenient groups and check the construction separately.]) <families>
@families also illustrates why a train/test split by filename can be misleading.
Five realizations of a generator at one parameter setting may differ by millions of edges yet share the same size, target, and useful solver preference.
For a claim about a new domain, it matters whether the entire generator was unseen.

== Which file did the solver read?
ASCII DIMACS files commonly give a problem line with vertex and edge counts followed by endpoint pairs.
A binary `.clq.b` file needs decoding.
We record the vertex numbering, compare the declared and distinct edge counts, and check that the simple graph has no loops.
A digest of a normalized labeled graph can identify repeats across encodings.
It does not identify every isomorphic copy under a relabeling.

An independent-set file and its clique counterpart may have very different sizes.
Their edge counts must sum to the number of unordered vertex pairs.
@records illustrates the stronger check that each pair appears in exactly one file.

#pg
= Challenges, competitions, and scoring <challenge>
The second DIMACS Implementation Challenge helped establish a common experimental practice for clique, coloring, and satisfiability~@dchallenge @dimacs.
The activity ran from 1992 to the 1993 workshop at Rutgers, with a volume published in 1996.
Test programs and machine information allowed researchers to estimate performance differences across computers.
Those estimates remain a source of uncertainty.
Prosser~@prosser shows how scaling times by a reference program can give misleading comparisons, even for closely related clique implementations.

#figure(table(columns:(1.35fr,2.1fr,2.65fr),align:left,
 top,[Event or resource],[What participants did],[How to read the results],mid,
 [Second DIMACS Challenge, 1992–93~@dchallenge],[Studied implementations on common problems, including maximum clique.],[The archive supports comparisons across methods. A modern subset may have a different instance list.],
 [COLOR, 2002–03~@color],[Presented 15 papers at Cornell in 2002, with follow-up sessions in Copenhagen.],[A computational series on coloring and generalizations also supplied clique inputs. A workshop paper does not imply a competition placing.],
 [BHOSLIB, from 2005~@bhos @xx],[Searched for hidden solutions in constraint-derived instances, including the 4,000-vertex challenge.],[A single witness can meet a known bound. The date of discovery tells us little about the probability of repeating it.],
 [PACE 2019~@contest @pace],[Competed on exact minimum vertex cover. WeGotYouCovered won that track.],[The organizers list 87 solved instances for the winner in the preliminary results. These were vertex-cover inputs with their own representation and limits.],
 bot),caption:[Four frequently related sources of experimental evidence. Only the last row gives a ranking from that specific competition.]) <events>

== Different rules favor different behavior
Consider a graph with a known target of 100.
One solver returns 99 on every run.
Another returns 100 once in ten trials and 95 on the other nine.
A single best result favors the second solver, as does the probability of hitting 100.
The median favors the first.
If the target is a feasible lower bound on an open graph, success on this measure leaves the exact question open.

For a proof competition, the relevant event may be acceptance by a checker before a cutoff.
For a heuristic competition, the organizer must decide how to score an improvement over a reference value and how to aggregate repeated runs.
In both cases a published input list, hidden test instances, fixed resource limits, and retention of every submitted witness make the result easier to interpret.
As @events illustrates, a challenge record, a workshop comparison, and a contest victory support different claims.

#pg
= Which solvers represent the state of the art? <solvers>
The published comparison of CliSAT and MoMC uses the same dense and structured inputs for both exact solvers and gives explicit time limits~@clisat @order.
We reconstructed @comparison from the family rows in Table 3 of San Segundo et al.~@clisat.
In this experiment a solver receives credit for solving an instance to optimality.
A timeout can still conceal a good feasible solution.

#figure(table(columns:(1.6fr,1fr,1fr,1fr,2fr),align:(left,right,right,right,left),
 top,[Collection],[Inputs],[CliSAT],[MoMC],[Limit per instance],mid,
 [DIMACS],[86],[75],[75],[15 days],
 [CSPLIB],[223],[212],[168],[1,800 s],
 [MISCLIB],[151],[149],[83],[1,800 s or 15 days],
 [BHOSLIB],[41],[40],[40],[15 days],mid,
 [*Total*],[*501*],[*476*],[*366*],[],bot),
 caption:[Published exact solves. In MISCLIB the Sudoku family had 1,800 seconds and the other three families had 15 days.]) <comparison>

All 110 additional solves come from two collections.
CSPLIB accounts for 44 and MISCLIB for 66.
Sudoku alone accounts for 49, with 50 solves for CliSAT and one for MoMC.
On the 12 `brock` instances both solvers finished, with reported average times of 827.7 seconds for CliSAT and 500.7 for MoMC.
A reader interested mainly in that family would draw a different conclusion from the overall count.

#note[*Reading the source.*
The prose accompanying the original table reverses the two MoMC subtotals for CSPLIB and MISCLIB.
Adding the eight CSPLIB rows gives 168, and the four MISCLIB rows give $17+2+63+1=83$.
These numbers agree with the printed total of 366.]

== A comparison set depends on the task
For large sparse graphs, PMC, MC-BRB, and HP-MC represent studies of sparse data structures, reduction, and parallelism~@pmc @chang @hpmc.
For an independently checkable optimum, the proof-producing work in @logic adds a requirement absent from a conventional timing table.
Weighted exact search has a separate literature, including the 2026 ULE-MWC study~@ule.
Uniform weights remove the very variation that a weighted solver may exploit.

For deadline search, DLS-MC, phased local search, and NuMVC give historical reference points~@dls @pls @numvc.
ULSA+ supplies the witness discussed in @records.

Benlic and Hao~@bls report that BLS reached the reference sizes of 31 and 33 in all 100 trials on each of `brock400_3` and `brock400_4`.
Their mean CPU times over successful trials were 5.08 and 3.17 seconds, respectively.
The same two graphs influence our one-second comparison in @results.

We include AMC as our older implementation and FastWClq as a weighted solver run with unit weights.
Our comparison in @study addresses that particular choice of implementations and budgets.
A ranking across all these programs would mix exact proofs, feasible solutions, different objectives, and different computers.

#pg
= Records, certificates, and unresolved bounds <records>
BHOSLIB contains five instances at each of eight ordinary size settings and a separate challenge, `frb100-40`~@bhos.
In 2014, Rosin reported independent sets of size 99 on the challenge graph~@bhos.
In 2026, Uğurlu~@frb reported a set of size 100.
With the two graph files and the published vertex list, a reader can settle this instance without running the search.

== An independent check
We extracted the 100 one-based identifiers from Appendix A of Uğurlu's preprint and checked the original file against the paper's SHA-256 digest.
The independent-set graph has 572,774 edges.
The clique graph has 7,425,226.
We checked the membership of every pair in both graphs, confirming that they are complements on the same 4,000 labels.

#note[*Lower bound.*
The 100 listed vertices are distinct, and all 4,950 pairs are edges in the clique graph.

*Upper bound.*
Partition the labels into 100 consecutive groups of 40 starting at 1.
We checked that all 78,000 pairs within groups are nonedges in the clique graph.
A clique can take at most one vertex per group.
Thus the clique number is 100, and the minimum vertex cover of the original graph has size 3,900.]

The accompanying `check_certificate.py` performs both checks.
The certificate belongs to Uğurlu.
Our check establishes its validity on the #np files.

== How often did the search succeed?
The paper reports one successful ULSA+ process among 56, after 45.42 hours, and an exact replay with the original seed~@frb.
In subsequent independent experiments, full ULSA, base ULSA, and NuMVC each received 56 processes with a budget of 71.75 hours apiece.
None produced another size-100 witness.
The replay checks reproducibility under the original conditions.
The independent runs address how often a new search succeeds.
We did not rerun those campaigns.

#figure(table(columns:(1.5fr,1.4fr,1.4fr,1.4fr),align:(left,right,right,right),
 top,[Graph],[Feasible value],[Earlier upper],[New upper],mid,
 [`C500.9`],[57],[83],[73],
 [`C1000.9`],[68],[122],[115],
 [`C2000.9`],[80],[177],[168],bot),
 caption:[Selected #np targets and reported upper bounds from Krpan and Povh~@npbench @krpan, December 2026 preprint, version 2.]) <bounds>
@bounds illustrates the other direction of progress.
A smaller upper bound can eliminate many potential answers without changing the best feasible value.
We have not independently verified the upper-bound computations in this preprint.

#pg
= Four heuristics under a one-second limit <study>
We compared four implementations on the 121 graphs of @bench.
For each solver and graph, we used one worker and five seeds, 101 through 105.
We include the 2,420 timed witnesses and 30 separate full-stage AMC witnesses with the repository~@fox.
We checked every returned set against the corresponding normalized graph.
We took the target values and evidence labels from the 31 December 2026 #np snapshot~@npbench.

== Protocol
We used Linux on an Intel Core i7-13700 and assigned the same logical CPU to all four programs for a given graph.
We ran the #fox and NuMVC pairs in randomized order and collected AMC and FastWClq in separate batches.
Reading the graph counted toward one second of elapsed time.
Conversion and verification took place outside the timed interval.
The programs checked their clocks at different intervals, and the longest timed trial took 1.02736 seconds.

#fox ran in automatic mode.
It grows a clique and exchanges vertices, using graph size, density, and degree variation to decide when to allow conflict repair.
This decision takes place inside #fox and is separate from choosing between programs in @select.

NuMVC~@numvc searched for a cover in the complement.
We converted its solution back to a clique before checking it.
FastWClq 2.0~@fast used unit vertex weights and sampling limits of 4 and 64.
We added output of feasible improvements to a private build.
We used the sequential settings in the AMC source~@fox, with up to 25 stages.
We added checkpoints after the initial greedy solution and each completed stage and scored the last available checkpoint.

#figure(table(columns:(1.26fr,1.22fr,1fr,1fr,1.32fr),align:(left,right,right,right,right),
 top,[Solver],[At least once],[Median],[All five],[Trials hitting],mid,
 [#fox],[91],[81],[75],[411],
 [NuMVC],[90],[79],[74],[401],
 [FastWClq],[57],[53],[48],[261],
 [AMC],[28],[21],[20],[112],bot),
 caption:[Matches to the reference target. The first three columns count graphs out of 121. The last counts individual trials out of 605 per solver.]) <hits>
The median in @hits reaches the target when at least three of the five trials reach it.
For #fox the 81 matches consist of 63 of 73 proven optima, 13 of 40 optima reported by authors, and five of eight lower bounds.
We retain the evidence labels of the frozen catalog for this analysis.
Matching a target does not imply that the program established optimality.

== How much did the clock cost AMC?
Only 293 of 605 timed runs completed all 25 stages.
In 154 trials we could score only the greedy solution.
We therefore ran the unmodified program to completion on six `brock` graphs, using the same five seeds.
On the first two 200-vertex graphs the medians remained 19 and 10.
On the first two 400-vertex graphs both remained 23.
On `brock800_1` and `brock800_2` both medians rose from 16 to 18.
#fox reached a median of 21 on each in one second.
The six comparisons measure the sensitivity of this baseline to the cutoff.

#pg
= What the aggregate score hides <results>
The first two rows of @hits differ by two median target matches.
This difference leaves out any graph where both solvers miss the target by different amounts.
For example, the reference value for `keller6` is at least 59.
#fox and NuMVC returned medians of 55 and 57, respectively.
Both receive zero credit for this graph in a count of targets reached.

#figure(table(columns:(1.35fr,0.85fr,1.18fr,1fr,1.16fr,0.78fr,1.1fr),align:(left,right,right,right,right,right,right),
 top,[Family],[Graphs],[#fox],[NuMVC],[FastWClq],[AMC],[Wins / losses],mid,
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
 caption:[Graphs reaching the target by median, grouped by name prefix. The last column counts larger and smaller #fox medians against NuMVC irrespective of the target.]) <byfamily>

#fox tied NuMVC on 107 graphs, FastWClq on 55, and AMC on 21.
It exceeded FastWClq on 66 graphs and AMC on 100, losing to neither by median.
NuMVC won more direct comparisons than #fox, including seven of the eight disagreements in the `frb` family (@byfamily).

Summing medians gives 6,666 for #fox and 6,658 for NuMVC.
On `brock400_3` the medians were 31 and 25, and on `brock400_4` they were 33 and 25.
Removing these two graphs reverses the eight-vertex lead to a six-vertex deficit.
This sensitivity check illustrates the influence of large margins on the sum.
It gives no reason to remove either graph from the evaluation.

== A different deadline
On `frb100-40` the one-second medians were 91, 89, 77, and 71 in table order.
In a separate #np experiment with two CPUs per method and 30 minutes, #fox found 95 and two NuMVC processes found 96 and 97.
That experiment used one seed group.
The CPU allocation, budget, and summary all changed, so it cannot isolate the effect of time.

#pg
= Can graph features select a solver? <select>
Suppose we can choose between #fox and NuMVC after reading an input.
The choice can help only on graphs where the two programs differ on the measure we care about.
The more often they tie, the more useful it becomes to measure the cost of a mistake in vertices as well as the fraction of correct choices.

== A rule from 28 graphs
An earlier #np experiment suggested using #fox through 425 vertices and NuMVC above 425.
We froze that threshold and evaluated it on the remaining 93 graph names.
The experiment withholds individual graphs, although a related graph from the same family may have appeared among the original 28.
We used the one-second medians of @study.
The final row of @choice takes the larger observed median for each graph after both solvers have run.

#figure(table(columns:(2fr,1.25fr,1.25fr,1fr),align:(left,right,right,right),
 top,[Choice],[Sum of medians],[Best or tied],[Vertices lost],mid,
 [#fox],[5,592],[85],[9],
 [NuMVC],[5,591],[89],[10],
 [425-vertex rule],[5,597],[90],[4],
 [Best in hindsight],[5,601],[93],[0],bot),
 caption:[Selection on 93 held-out graphs. Loss is the sum of shortfalls from the larger observed median on each graph. Ties count for both solvers.]) <choice>
The two solvers tied on 81 graphs.
The rule gained five vertices over #fox across the 93 graphs, or about 0.054 per graph.
Even perfect foreknowledge of these particular medians could have gained only nine.
@choice excludes the cost of choosing a program and preparing its input.

== Fresh seeds on the 12 disagreements
We repeated the 12 disagreements using 11 new seeds per graph, 301 through 311.
Seven became ties.
#fox still led on `brock400_3`, `frb100-40`, and `p_hat1500-1`.
NuMVC retained one-vertex advantages on `frb50-23-3` and `keller6`.
The rule and #fox each totaled 560, compared with 554 for NuMVC.
The repeat measures stability conditional on an initial disagreement.
It tells us nothing about new disagreements among the 81 original ties.

== Withholding entire families
We also left out each of the 13 name prefixes in turn.
On the other families, we fitted a single split on size, density, or the coefficient of variation of degrees, with at least four graphs per leaf.
We also selected one fixed solver from the same training data.
The tree totaled 6,660, the fold-specific fixed choices 6,652, and always choosing #fox 6,666.
The tree lost 14 vertices on the two `brock` graphs from @results.
We kept the existing default because the observed advantage of switching did not persist across these checks.

#pg
= Do parallel workers duplicate the search? <workers>
Four workers might visit very different sets of vertices and still finish with the same clique.
Conversely, they might spend much of the allotted time near the same solution and diverge just before the deadline.
To distinguish these possibilities we examined a separate set of 324 four-worker #fox runs.

We compared independent, cooperative, and adaptive modes on 12 graphs with nine seed groups per graph.
Each group gave the four workers distinct consecutive seeds.
The budget was 0.5 seconds except for `frb59-26-3` and `frb100-40`, which received one and three seconds, respectively.
The diagnostic logs distinguish a worker's current set, which can contain conflicts during repair, from its best feasible clique.

#figure(canvas(length:1.13cm, {
  import draw: *
  let lab(pos, s, a, col:ink) = content(pos,text(font:"Liberation Sans",size:9pt,fill:col,s),anchor:a)
  for t in (0,25,50,75,100) {
    let x=t*0.103
    line((x,0.35),(x,3.55),stroke:0.4pt + linecol)
    lab((x,0.1),str(t)+"%","north")
  }
  for (i,(mode,cur,fin)) in (("Independent",12.1,21.1),("Cooperative",13.9,97.8),("Adaptive",10.3,64.2)).enumerate() {
    let y=3-i*1.08
    let a=cur*0.103
    let b=fin*0.103
    lab((-0.29,y),mode,"east")
    line((a,y),(b,y),stroke:1.5pt + linecol)
    circle((a,y),radius:0.105,fill:blue,stroke:none)
    rect((b - 0.1,y - 0.1),(b+0.1,y+0.1),fill:gold,stroke:none)
    lab((a,y+0.18),str(cur)+"%","south",col:blue)
    lab((b,y - 0.17),str(fin)+"%","north",col:gold)
  }
}),kind:image,caption:[Mean pairwise overlap of current sets (blue circles) and final best cliques (orange squares). Each mode has 108 runs. The segments connect two summaries of the same mode.]) <overlap>

== What we measured
For two sets we used the Jaccard similarity, the size of their intersection divided by the size of their union.
At each tenth of the budget from 10% through 90%, we averaged the six pairwise similarities.
We retained a sample only if every worker reported within 2% of the budget on either side of its scheduled time.
This retained 2,784 of 2,916 sample times.
We averaged first within runs and then across runs.
The final measure compares the four best feasible cliques.

== What agreement tells us
All four final cliques were identical in 99 of 108 cooperative runs, 27 adaptive runs, and nine independent runs.
Yet the mean overlap of current sets for cooperative workers was only 13.9% (@overlap).
On `frb100-40` the cooperative workers agreed at the end in all nine runs and averaged just 4.0% overlap during the search.

Cooperation beat independent search in 11 paired runs, tied in 85, and lost in 12.
The high final agreement shows that the workers often shared a result.
The samples cannot tell us how many distinct states they visited between observations, or whether communication paid for itself in elapsed time.

#pg
= How to compare results across studies <evaluate>
Suppose a paper reports an average of five seconds to find a clique of size 80.
Before using this number, we need the target, number of attempts, number of successes, cutoff, and treatment of unsuccessful runs.
The BLS results discussed in @solvers give the mean for successful trials.
If every trial succeeds, this distinction vanishes.
Otherwise it can determine which method looks faster.

== Time to a target
Assume ten trials run with a 60-second cutoff.
Two meet the target at five and seven seconds.
Their conditional mean is six seconds.
If the other eight use their entire budget, the experiment has spent 492 seconds and returned two successes.
The other eight observations tell us that the time to target exceeded 60 seconds, leaving the eventual hitting time unknown.
This is right censoring.

Run-time distributions describe the probability of success by each deadline~@runtime.
With a common cutoff, the fraction of all trials that have succeeded by a given earlier time gives a direct estimate.
For a sequence of possible targets, recording a timestamp for every improvement also lets us reconstruct the quality at different deadlines.
Reporting only the final clique loses that information.

== Comparing many instances
A cumulative solved-count plot shows how many inputs a solver has completed by time $t$.
For exact algorithms, completion should include any required proof.
A performance profile~@profiles instead shows the fraction of problems on which a solver comes within a given factor of the fastest time in a comparison set.
Adding a new competitor can change the denominator on many inputs.
A report should state how it handles timeouts, zero times, and inputs where no competitor succeeds.

For heuristic results, differences in clique size have an immediate interpretation on each input.
Across inputs, totals, normalized gaps, win counts, and target hits assign different importance to the same pair of solutions.
On a graph where the target is a lower bound, a shortfall of two from that target implies a shortfall of at least two from the optimum.
The actual loss remains unknown.

== What counts as another observation?
Extra seeds on one graph measure variation conditional on that graph.
Extra graphs from one generator measure variation within that generator.
Neither supplies independent evidence about a new application domain.
Intervals for a claim about a population of graphs should reflect the sampling of graphs and related families, as well as variation across trials.

The 605 runs per solver in @study have only 121 distinct inputs.
The five seeds are too few to estimate rare success probabilities precisely.
We report paired differences and sensitivity checks for this fixed suite and avoid inferring a population ranking from the two-target difference in @hits.

#pg
= Choosing a solver and interpreting the answer <practice>
The first choice is the output that the application can use.
In @example a list of four vertices and a four-coloring suffice.
On `C2000.9`, even a clique matching the catalog target leaves a substantial interval.
For a registration application, several mutually inconsistent candidate alignments can each justify further checking.
These cases call for different stopping rules and different evidence.

#figure(table(columns:(1.4fr,2fr,2.35fr),align:left,
 top,[Need],[Representative starting points],[What to preserve],mid,
 [One good clique by a deadline],[DLS-MC, BLS, NuMVC, AMC, #fox (@heur, @study)],[Witnesses, timestamps, seeds, and success frequencies at the requested deadline.],
 [An exact size on dense inputs],[Bit-parallel branch and bound, MoMC, CliSAT (@exact, @logic)],[Incumbent and upper bound, proof status, elapsed time to each, and memory use.],
 [An exact size on a large network],[PMC, MC-BRB, HP-MC (@sparse)],[Original and reduced sizes, input and reduction costs, peak memory, and thread counts.],
 [A weighted solution],[LSCC or FastWClq for feasible values, ULE-MWC for exact search (@solvers)],[Weights, objective convention, witness weight, and bound if available.],
 [All maximal cliques],[Bron–Kerbosch and sparse enumeration methods (@problem)],[Output definition, duplicates, delay, total output size, and time spent writing it.],
 [Independent verification],[A matching coloring or a checked proof (@logic, @records)],[Original graph, vertex mapping, solution, proof artifact, and checker version.],bot),
 caption:[Starting points for a comparison. The appropriate method depends on the output contract, input representation, and resource limit.]) <guide>

== Questions the evidence leaves open
*Which records are independently checkable?*
The two files and one vertex list in @records allowed a complete check.
For open graphs, maintaining the best witness and the strongest justified upper bound as separate, dated records would make incremental progress visible.

*When does specialization transfer?*
The two published selectors in @learn predict different kinds of performance.
Our smaller experiment in @select lost its advantage on fresh seeds.
A useful comparison should include unfamiliar graph sources, the cost of computing features, and the cost of choosing incorrectly.

*What does cooperation buy?*
@overlap shows that agreement at the deadline gives little information about earlier states.
The value of exchanging solutions remains an empirical question about time to target, success probability, and total processor time.

#note[*Conclusion.*
@guide returns to the distinction between a witness and a proof.
The size-100 result on `frb100-40` is easy to check and difficult to repeat.
The size-80 result on `C2000.9` is useful even though the reported bounds remain far apart.
A survey of solver performance needs to preserve both distinctions.]

#pg
#show bibliography: set text(size: 10pt)
#show bibliography: set par(leading: 0.48em, spacing: 0.52em, justify:false)
#bibliography("survey.bib",title:[References],style:"ieee")
