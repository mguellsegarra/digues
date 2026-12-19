#!/usr/bin/env python3
"""Check an unmodified dumpsys gfxinfo dev.ondori.digues framestats capture."""

import argparse
import math
from pathlib import Path
import re
import sys


def percentile(values, percentile):
    return sorted(values)[math.ceil(len(values) * (percentile / 100)) - 1]


def frames(report):
    columns = None
    for line in report.splitlines():
        if line.startswith("Flags,"):
            columns = line.rstrip(",").split(",")
        elif columns and line.startswith("---PROFILEDATA---"):
            columns = None
        elif columns and line[:1].isdigit():
            values = line.rstrip(",").split(",")
            if len(values) != len(columns):
                continue
            row = dict(zip(columns, map(int, values)))
            if row["Flags"] == 0 and row["FrameCompleted"] >= row["IntendedVsync"]:
                yield row


def summary(report):
    # The process totals precede the per-window counters and include transient windows.
    report = report.partition("\nWindow: ")[0]

    def read(field):
        matches = re.findall("^" + field + r": (\d+)", report, re.MULTILINE)
        if len(matches) != 1:
            raise ValueError(f"Expected a single {field} in the app report")
        return int(matches[0])

    recorded = read("Total frames rendered")
    missed = read("Janky frames")
    if recorded < 1:
        raise ValueError("No frames rendered")
    p90, p95 = read("90th percentile"), read("95th percentile")
    return recorded, missed, p90, p95


def check(path):
    report = path.read_text()
    total, janky, p90, p95 = summary(report)
    passed = 100 * janky < 5 * total and p90 < 16.6 and p95 < 16.6
    print(f"{path.name}  {janky}/{total} janky ({janky * 100 / total:.2f}%)  p90 {p90} ms  p95 {p95} ms  "
          + ("PASS" if passed else "FAIL"))
    # The per-window ring buffer may be shorter than the interval. Use it for diagnostics only.
    rows = list(frames(report))
    if not rows:
        return passed
    print(f"  {len(rows)} detailed frames               p50      p90      p95      p99 (ms)")
    for name, start, end in [
        ("start delay", "IntendedVsync", "FrameStartTime"),
        ("main thread", "FrameStartTime", "SyncQueued"),
        ("render thread wait", "SyncQueued", "SyncStart"),
        ("render thread", "SyncStart", "SwapBuffers"),
        ("submission to GPU finish", "SwapBuffers", "GpuCompleted"),
        ("full frame", "IntendedVsync", "FrameCompleted"),
    ]:
        times = [(r[end] - r[start]) / 1e6 for r in rows if 0 < r.get(start, 0) <= r.get(end, 0) <= r["FrameCompleted"]]
        if times:
            print(f"  {name:<30}" + "".join(f"{percentile(times, p):9.2f}" for p in (50, 90, 95, 99)))
    return passed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("captures", nargs="+", type=Path)
    args = parser.parse_args()
    passed = True
    for filename in args.captures:
        try:
            passed = check(filename) and passed
        except (ValueError, OSError, KeyError) as error:
            print(f"{filename.name}: {error}", file=sys.stderr)
            passed = False
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
