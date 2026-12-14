"""Select an x8 kernel per routine from freshly measured compatible profiles."""

import csv
from pathlib import Path
from statistics import median
import sys

from tune import NAMES, paired_ratios, select

PROFILES = ("x86_avx2", "x86_vaes256", "x86_vaes512")


def choices(measurements):
    # Compare against the same tuned single-state functions in each run.
    # Keep the narrower implementation if within 2% of the highest ratio.
    if not measurements or not measurements.keys() <= set(PROFILES):
        raise ValueError("expected known x8 profiles")
    chosen = {}
    for key in NAMES:
        scores = {p: median(measurements[p][key]) for p in PROFILES if p in measurements}
        best = max(scores.values())
        chosen[key] = next(p for p, score in scores.items() if score * 1.02 >= best)
    return chosen


def assemble(chosen):
    profiles = sorted(set(chosen.values()))
    source = Path(f"asm/{profiles[0]}.S").read_text()
    for p in profiles:
        source = select(source, Path(f"asm/{p}.S").read_text(),
                        {k for k, v in chosen.items() if v == p},
                        separator="\n.p2align 6\n", suffix="_x8")
    return source


def main(profiles):
    results = {}
    for p in profiles:
        if p not in PROFILES:
            raise ValueError("unknown x8 profile")
        with Path(f"build/{p}/compare-x8.csv").open(newline="") as stream:
            results[p] = paired_ratios(csv.DictReader(stream))
    chosen = choices(results)
    Path("build/tuned/areion_x8.S").write_text(assemble(chosen))
    for k, p in chosen.items():
        ratio = median(results[p][k])
        print(f"{NAMES[k] + '_x8':24} {p:12} {ratio:.3f}x vs tuned scalar")


if __name__ == "__main__":
    main(sys.argv[1:])
