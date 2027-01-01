"""Build one-change variants of the frozen CliqueFox solver in a separate directory."""
from concurrent.futures import ThreadPoolExecutor
import subprocess

from frontier import BIN, WORK
from study import ROOT

REVISION = '2d28777'
EDITS = {
    'nogroup': ('groups.detect(graph, deadline);', '{}'),
    'notriples': ('&& triples.detect(graph)', '&& false'),
    'nomatching': ('&& solve_bipartite(head, nbr_v)', '&& false'),
    'nooverlap': ('overlap = overlap_rank(graph, now + (deadline - now) / 8);', '(void)now;'),
    'rankonly': ('if (reduced) stats.report("triples");', 'overlap.clear(); if (reduced) stats.report("triples");'),
    'noswappair': ('if (c1sz >= 2 && c1sz <= 96)', 'if (false)'),
    'norepair': ('const bool dense = !fresh && use_repair;', 'const bool dense = false;'),
    'norescue': ('if (__builtin_expect(conflicts.size() <= 2, 0))', 'if (false)'),
    'nocover': ('if (conflicts.size() <= 24 && !conflicts.empty())', 'if (false)'),
    'noshare': ('const bool share = opts.threads > 1', 'const bool share = false'),
    'nofresh': ('automatic && !groups.width && index > 0', 'false && index > 0'),
    'scalar': None,
}


def build(variant):
    folder = WORK / 'variants' / variant
    folder.mkdir(parents=True, exist_ok=True)
    edit = EDITS.get(variant)
    matches = 0
    for name in ('cliquefox.cpp', 'parallel.hpp'):
        text = subprocess.check_output(['git', 'show', f'{REVISION}:cliquefox/{name}'],
                                       text=True, cwd=ROOT)
        if edit:
            matches += text.count(edit[0])
            text = text.replace(*edit)
        (folder / name).write_text(text)
    if edit and matches != 1:
        raise ValueError(variant)
    flags = ['-mno-avx2', '-mno-bmi2'] if variant == 'scalar' else []
    subprocess.run(['g++', '-O3', '-march=native', *flags, '-std=c++17', '-pthread',
                    folder / 'cliquefox.cpp', '-o', BIN / variant], check=True)


if __name__ == '__main__':
    BIN.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(build, EDITS))
