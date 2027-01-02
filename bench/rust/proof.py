"""Check clique upper bounds independently of the benchmark targets."""


def proof_fields(lines):
    reasons = [s.removeprefix("proven=") for s in lines if s.startswith("proven=")]
    if len(reasons) > 1:
        raise ValueError("Multiple proof labels")
    return {"proven": reasons[0]} if reasons else {}


def matching_bound(adj, vertices, clique):
    # Pair each outside vertex with a distinct nonneighbor in the clique.
    # Each pair contributes at most one vertex to any clique.
    inside = set(clique)
    if not inside <= vertices:
        return False
    mate = {}
    for start in vertices - inside:
        queue = [start]
        parent = {}
        for u in queue:
            for v in inside:
                if adj[u] >> v & 1 or v in parent:
                    continue
                parent[v] = u
                if v not in mate:
                    break
                queue.append(mate[v])
            else:
                continue
            # Flip the alternating path ending at the free vertex v.
            while v is not None:
                u = parent[v]
                mate[v] = u
                v, mate[u] = mate.get(u), v
            break
        else:
            return False
    return True


def partition_bound(adj, labels, k):
    if not k or len(labels) % k:
        return False
    width = len(labels) // k
    for i in range(0, len(labels), width):
        group = labels[i : i + width]
        mask = sum(1 << v for v in group)
        if any(adj[v] & mask for v in group):
            return False
    return True


def peel(adj, vertices, k):
    # Each removal preserves every clique larger than k.
    mask = (1 << len(adj)) - 2
    degree = [row.bit_count() for row in adj]
    queue = [v for v in vertices if degree[v] < k]
    for u in queue:
        mask ^= 1 << u
        neighbors = adj[u] & mask
        while neighbors:
            bit = neighbors & -neighbors
            neighbors ^= bit
            v = bit.bit_length() - 1
            degree[v] -= 1
            if degree[v] == k - 1:
                queue.append(v)
    return vertices.difference(queue)


def core_bound(adj, vertices, clique):
    k = len(clique)
    core = peel(adj, vertices, k)
    # A dense handoff may certify the remaining core separately.
    return not core or partition_bound(adj, sorted(core), k) or matching_bound(adj, core, clique)


def search_bound(adj, k):
    """Independently exclude a clique of size k+1 using integer masks."""
    # The input witness is checked separately. Any larger clique must
    # use only vertices of degree at least k.
    candidates = sum(1 << v for v in range(1, len(adj)) if adj[v].bit_count() >= k)
    stack = [(candidates, k)]
    nodes = 0
    while stack:
        vertices, limit = stack.pop()
        if vertices.bit_count() <= limit:
            continue
        if limit == 0:
            return False
        nodes += 1
        if nodes > 1_000_000:
            raise ValueError("Independent proof check exceeded its node limit")
        # Cover as much as possible with limit independent sets. Any
        # counterexample has to contain at least one uncovered vertex.
        uncovered = vertices
        for _ in range(limit):
            available = uncovered
            while available:
                bit = available & -available
                uncovered ^= bit
                available ^= bit
                available &= ~adj[bit.bit_length() - 1]
            if not uncovered:
                break
        while uncovered:
            bit = uncovered & -uncovered
            vertices ^= bit
            uncovered ^= bit
            stack.append((vertices & adj[bit.bit_length() - 1], limit - 1))
    return True


def check_proof(adj, answer, reason, order=None):
    """Use one-based adjacency masks. The caller verifies the clique separately."""
    if answer["status"] == "heuristic" and reason is None:
        return
    if answer["status"] != "optimal" or not reason:
        raise ValueError(("inconsistent status", answer, reason))
    n = len(adj) - 1
    k = answer["value"]
    vertices = set(range(1, n + 1))
    if reason == "empty":
        valid = n == k == 0
    elif reason == "edgeless":
        valid = n > 0 and k == 1 and not any(adj)
    elif reason == "complete":
        valid = n == k and all(row.bit_count() == n - 1 for row in adj[1:])
    elif reason == "degree-bound":
        valid = all(row.bit_count() < k for row in adj[1:])
        if not valid and n > 4096 and k:
            # Sparse workers may prove the bound on a compacted core.
            # Peeling at k-1 retains all k-cliques and any larger clique.
            core = peel(adj, vertices, k - 1)
            mask = sum(1 << v for v in core)
            valid = all((adj[v] & mask).bit_count() < k for v in core)
    elif reason == "partition":
        # FRB uses consecutive groups. Stress tests also supply shuffled labels.
        labels = order if order is not None else range(1, n + 1)
        valid = len(labels) == n and set(labels) == vertices and partition_bound(adj, labels, k)
    elif reason == "bipartite":
        valid = matching_bound(adj, vertices, answer["vertices"])
    elif reason == "branch-bound":
        valid = search_bound(adj, k)
    elif reason == "core-peeling":
        valid = core_bound(adj, vertices, answer["vertices"])
    else:
        valid = False
    if not valid:
        raise ValueError(("unverified optimality claim", reason, k, n))
