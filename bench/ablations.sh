#!/bin/sh
# Run from the repository root after compiling the variants with ablate.py.
set -eu
cpus=${CPUS:-16,17,18,19,20,21,22,23}
run() {
    python3 bench/frontier.py ablate --cpus "$cpus" --variants cliquefox "$@"
}
run nooverlap rankonly noswappair --graphs brock400_1 brock800_1 C4000.5
run nogroup norescue nocover scalar --graphs frb50-23-2 frb59-26-3 frb100-40
run norepair --graphs keller6 C2000.9
run notriples --graphs MANN_a45 MANN_a81
run nomatching --graphs hamming8-2 hamming10-2
run noshare nofresh --threads 4 --graphs keller6 C2000.9 brock800_1
