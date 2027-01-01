// Independent implementation of the periodic operators in arXiv:2609.02804, III-B.
// Included after Rosin's init(). Use the first minimum and preserve core timestamps.
static int forbidden(int x, int a, int y, int b) {
    return (whichconstraint[x][a][y] >> b) & 1ULL;
}

static void group_repair(int width) {
    if (!numviolations) return;
    int edge = random() % numviolations;
    int x = violations[edge][0], y = violations[edge][1], z = -1;
    if (width == 3) {
        for (int i = 0; i < 8; ++i) {
            int e = random() % numviolations;
            z = violations[e][random() % 2];
            if (z != x && z != y) break;
        }
        if (z == x || z == y) {
            do { z = random() % vars; } while (z == x || z == y);
        }
    }
    int group[] = {x, y, z};
    int cost[3][MAXDOMAIN] = {{0}};
    for (int i = 0; i < width; ++i) {
        int u = group[i];
        for (int j = 0; j < numvarneighbors[u]; ++j) {
            int v = varneighbors[u][j];
            if (v == x || v == y || v == z) continue;
            for (int a = 0; a < domain; ++a)
                cost[i][a] += forbidden(u, a, v, varval[v]);
        }
    }
    int old = 0;
    for (int i = 0; i < numviolations; ++i) {
        int u = violations[i][0], v = violations[i][1];
        old += u == x || u == y || u == z || v == x || v == y || v == z;
    }
    int best = old, values[3] = {0};
    for (int a = 0; a < domain; ++a)
        for (int b = 0; b < domain; ++b) {
            int pair = cost[0][a] + cost[1][b] + forbidden(x,a,y,b);
            if (pair >= best) continue;
            for (int c = 0; c < (width == 3 ? domain : 1); ++c) {
                int score = pair;
                if (width == 3)
                    score += cost[2][c] + forbidden(x,a,z,c) + forbidden(y,b,z,c);
                if (score < best) {
                    best = score;
                    values[0] = a;
                    values[1] = b;
                    values[2] = c;
                }
            }
        }
    if (best == old) return;
    int expected = numviolations - old + best;
    int count = 0;
    for (int i = 0; i < numviolations; ++i) {
        int u = violations[i][0], v = violations[i][1];
        if (u == x || u == y || u == z || v == x || v == y || v == z) continue;
        violations[count][0] = u;
        violations[count++][1] = v;
    }
    numviolations = count;
    for (int i = 0; i < width; ++i) varval[group[i]] = -1;
    for (int i = 0; i < width; ++i) setvar(group[i], values[i]);
    if (numviolations != expected) abort();
}
