"""Measure callers of the same in-place Areion ABI, checking every final byte."""

import argparse
import csv
import hashlib
from pathlib import Path
import platform
import re
from statistics import median
import subprocess
import sys
import tempfile

WIDTH = {"256": 32, "256-inverse": 32, "512": 64, "512-inverse": 64}


def processor():
    if platform.system() == "Darwin":
        return subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    path = Path("/proc/cpuinfo")
    if path.exists():
        for line in path.read_text().splitlines():
            if line.startswith("model name"):
                return line.partition(":")[2].strip()
    return platform.processor() or platform.machine()


def named(items):
    result = {}
    for item in items:
        name, sep, value = item.partition("=")
        if not sep or not value or not re.fullmatch("[a-zA-Z][a-zA-Z0-9_.-]*", name) or name in result:
            raise ValueError(f"expected unique NAME=VALUE, got {item!r}")
        result[name] = value
    return result


def parse(line, op, batch, rounds):
    match = re.fullmatch(rb"([0-9]+) ([0-9]+) ([0-9a-f]+)\n?", line)
    if not match or len(match[3]) != 2 * WIDTH[op] * batch:
        raise ValueError("expected state count, nanoseconds and full lowercase hex output")
    if int(match[1]) != batch * rounds or int(match[2]) <= 0:
        raise ValueError("wrong state count or nonpositive duration")
    return int(match[2]), match[3]


def compare(probes, order, op, batch, rounds):
    results = {}
    for name in order:
        cmd = [probes[name], op, str(batch), str(rounds)]
        try:
            data = subprocess.check_output(cmd, timeout=120)
            results[name] = parse(data, op, batch, rounds)
        except (ValueError, OSError, subprocess.SubprocessError) as err:
            raise ValueError(f"{name} {op} batch={batch} rounds={rounds} failed, {err}") from err
    reference = results["c"][1]
    for name, (_, output) in results.items():
        if output != reference:
            raise ValueError(f"{name} disagrees with C for {op} batch={batch} rounds={rounds}")
    digest = hashlib.sha256(bytes.fromhex(reference.decode("ascii"))).hexdigest()
    return {name: pair[0] for name, pair in results.items()}, digest


def measure(args, probes, versions, batches):
    names = list(probes)
    meta = dict(cpu=processor(), system=platform.system(), machine=platform.machine(), profile=args.profile)
    rows = []
    print("operation  batch  caller      ns/state     ns/call       MB/s")
    for op in args.operations:
        # Check small tails, full groups and mixed calls before accepting samples.
        for batch in (1, 7, 8, 9, 17):
            compare(probes, names, op, batch, 257)
        for batch in batches:
            rounds = (args.states + batch - 1) // batch
            total = batch * rounds
            samples = {name: [] for name in names}
            expected = None
            for i in range(args.samples):
                offset = i % len(names)
                order = names[offset:] + names[:offset]
                times, digest = compare(probes, order, op, batch, rounds)
                if expected is not None and digest != expected:
                    raise ValueError("inconsistent results between samples")
                expected = digest
                for position, name in enumerate(order, 1):
                    samples[name].append(times[name])
                    rows.append(dict(**meta, caller=name, version=versions.get(name, ""),
                                     operation=op, batch=batch, rounds=rounds, sample=i + 1,
                                     position=position, ns=times[name], sha256=digest))
            for name in names:
                t = median(samples[name])
                per = t / total
                print(f"{op:11} {batch:4}  {name:10} {per:9.3f} {t / rounds:11.3f} {1000 * WIDTH[op] / per:10.1f}")
                rows.append(dict(**meta, caller=name, version=versions.get(name, ""),
                                 operation=op, batch=batch, rounds=rounds, sample="median",
                                 position="", ns=t, sha256=expected))
    for row in rows:
        per = row["ns"] / (row["batch"] * row["rounds"])
        row.update(ns_per_state=per, ns_per_call=row["ns"] / row["rounds"],
                   MB_per_s=1000 * WIDTH[row["operation"]] / per)
    return rows


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--probe", action="append", required=True, metavar="NAME=EXECUTABLE")
    p.add_argument("--version", action="append", default=[], metavar="NAME=VERSION")
    p.add_argument("--profile", default="custom")
    p.add_argument("--output", type=Path, default=Path("env.csv"))
    p.add_argument("--samples", type=int, default=9)
    p.add_argument("--states", type=int, default=524288, help="minimum states per sample")
    p.add_argument("--batches", default="1,8,256")
    p.add_argument("--operations", nargs="+", choices=list(WIDTH), default=list(WIDTH))
    args = p.parse_args()
    try:
        probes, versions = named(args.probe), named(args.version)
        if "c" not in probes or len(probes) < 2 or versions.keys() - probes.keys():
            raise ValueError("supply c and another probe, with versions only for supplied probes")
        batches = list(map(int, args.batches.split(",")))
        if len(set(batches)) != len(batches) or not all(1 <= b <= 4096 for b in batches):
            raise ValueError("use distinct batch sizes from 1 to 4096")
        if not 1 <= args.samples <= 1000 or not 1 <= args.states <= 10000000:
            raise ValueError("expected 1..1000 samples and 1..10000000 states")
        if len(set(args.operations)) != len(args.operations):
            raise ValueError("use distinct operations")
        rows = measure(args, probes, versions, batches)
        with tempfile.NamedTemporaryFile(mode="w", newline="", dir=args.output.parent, delete=False) as f:
            writer = csv.DictWriter(f, fieldnames=list(rows[0]), lineterminator="\n")
            writer.writeheader()
            writer.writerows(rows)
        Path(f.name).replace(args.output)
        print(f"Verified {len(rows)} rows in {args.output}")
    except (OSError, ValueError, subprocess.SubprocessError) as err:
        sys.exit(str(err))


if __name__ == "__main__":
    main()
