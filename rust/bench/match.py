"""Full matched comparison on Taco, one archive for each worker count."""

import argparse
import os
from concurrent.futures import ThreadPoolExecutor

import report
import run


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("workers", type=int, choices=[1, 4, 8, 16])
    parser.add_argument(
        "--run", action="store_true", help="Collect measurements before checking them"
    )
    args = parser.parse_args()
    if not os.getenv("BENCH_DIR"):
        parser.error("Set BENCH_DIR to a separate directory per worker count.")
    suite = (args.workers, 1, run.NAMES, range(910001, 910161, 32))
    if args.run:
        if report.ARCHIVE.exists():
            parser.error("Use a new BENCH_DIR to rerun a completed comparison.")
        run.RAW.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(len(run.CPUS) // args.workers) as pool:
            list(pool.map(run.lane, run.schedule(*suite)))
    elif not report.ARCHIVE.is_file():
        parser.error("No archive to verify. Use --run for new measurements.")
    report.main([suite])


if __name__ == "__main__":
    main()
