"""Choose complete, independently measured routines for this build host."""

import csv
from pathlib import Path
from statistics import median
import sys

NAMES = {
    "256": "areion256",
    "256-inverse": "areion256_inverse",
    "512": "areion512",
    "512-inverse": "areion512_inverse",
}
SEPARATOR = "\n.p2align 4\n"


def paired_ratios(rows):
    # Trust only complete, alternating pairs. Recompute from raw nanoseconds,
    # independently of the text formatting of Risp's floating-point output.
    samples = {name: [] for name in NAMES}
    for row in rows:
        pairs = samples[row["name"]]
        if row["sample"] == "median":
            continue
        index = len(pairs)
        if (int(row["sample"]) != index + 1 or
                row["order"] != ("ab", "ba")[index % 2]):
            raise ValueError("missing, repeated or out-of-order timing pair")
        fast = int(row["asm_ns"])
        base = int(row["baseline_ns"])
        if min(fast, base, int(row["calls"])) <= 0:
            raise ValueError("invalid timing counter")
        pairs.append(base / fast)
    if any(len(pairs) != 10 for pairs in samples.values()):
        raise ValueError("expected ten paired measurements per operation")
    return samples


def winners(rows):
    return {name for name, pairs in paired_ratios(rows).items()
            if median(pairs) >= 1.02 and sum(ratio > 1 for ratio in pairs) >= 8}


def select(baseline, candidate, chosen, *, separator=SEPARATOR, suffix=""):
    # The emitter delimits each full ABI routine and the shared constant pool.
    # Never splice instructions inside a routine or change a relative label.
    old, new = (source.split(separator) for source in (baseline, candidate))
    if (len(old) != len(NAMES) + 2 or len(new) != len(old) or
            old[0] != new[0] or old[-1] != new[-1]):
        raise ValueError("incompatible assembly layouts or constant pools")
    for i, (key, symbol) in enumerate(NAMES.items(), 1):
        symbol += suffix
        header = f".globl SYM({symbol})\nSYM({symbol}):\n"
        if not all(parts[i].startswith(header) and parts[i].endswith("    ret\n")
                   for parts in (old, new)):
            raise ValueError(f"unexpected routine layout for {symbol}")
        if key in chosen:
            old[i] = new[i]
    return separator.join(old)


def main(base, candidate, timings, out):
    with Path(timings).open(newline="") as stream:
        chosen = winners(csv.DictReader(stream))
    left, right = Path(base), Path(candidate)
    result = select(left.read_text(), right.read_text(), chosen)
    Path(out).write_text(result)
    for key, symbol in NAMES.items():
        print(f"{symbol:20} {(right if key in chosen else left).stem}")


if __name__ == "__main__":
    main(*sys.argv[1:])
