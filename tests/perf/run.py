#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Work-count guard: catches algorithms that grow faster than the design.

Each shape is generated at three sizes and checked with `check --work`,
which counts the crossing walk's work instead of timing it. A shape
that is linear in its size must cost exactly a*n + b, so the step from
the middle size to the largest equals the step below it scaled by the
size ratio. Counts are deterministic, so the test holds on any machine,
and a quadratic walk fails it however fast the machine is.

Exit: 0 all linear, 1 a shape is not, 3 yosys or the binary missing.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BIN = os.environ.get("ICARIUM_BIN") or os.path.join(ROOT, "zig-out", "bin", "icarium")
SIZES = (32, 64, 128)

SDC = """create_clock -name ca -period 10 [get_ports ca]
create_clock -name cb -period 7 [get_ports cb]
set_clock_groups -asynchronous -group {ca} -group {cb}
set_input_delay -clock ca 1.0 [get_ports d]
set_input_delay -clock cb 1.0 [get_ports e]
"""


def chains(n):
    # n independent 2FF synchronizers, one per bit.
    return f"""module top (input logic ca, cb, input logic [{n-1}:0] d, output logic [{n-1}:0] q);
  for (genvar i = 0; i < {n}; i++) begin : g
    logic a, s;
    always_ff @(posedge ca) a <= d[i];
    always_ff @(posedge cb) s <= a;
    always_ff @(posedge cb) q[i] <= s;
  end
endmodule
"""


def broadcast(n):
    # One source flop fanning out to n destination synchronizers.
    return f"""module top (input logic ca, cb, input logic d, output logic [{n-1}:0] q);
  logic a;
  always_ff @(posedge ca) a <= d;
  for (genvar i = 0; i < {n}; i++) begin : g
    logic s;
    always_ff @(posedge cb) s <= a;
    always_ff @(posedge cb) q[i] <= s;
  end
endmodule
"""


def cone(n):
    # One source whose walk crosses n gates before reaching n flops:
    # a single cone of size n, where per-step costs compound.
    return f"""module top (input logic ca, cb, input logic d, input logic [{n-1}:0] e, output logic [{n-1}:0] q);
  logic a;
  always_ff @(posedge ca) a <= d;
  for (genvar i = 0; i < {n}; i++) begin : g
    logic s;
    always_ff @(posedge cb) s <= a & e[i];
    always_ff @(posedge cb) q[i] <= s;
  end
endmodule
"""


SHAPES = {"chains": chains, "broadcast": broadcast, "cone": cone}


def work(tmp, src):
    sv = os.path.join(tmp, "top.sv")
    sdc = os.path.join(tmp, "top.sdc")
    open(sv, "w").write(src)
    open(sdc, "w").write(SDC)
    r = subprocess.run([BIN, "check", "--top", "top", "--sdc", sdc, "--format", "ids", "--work", sv],
                       capture_output=True, text=True)
    m = re.search(r"^work: bits=(\d+) edges=(\d+) pairs=(\d+)$", r.stderr, re.M)
    if not m:
        sys.exit(f"perf: no work line from icarium (exit {r.returncode}):\n{r.stderr[-400:]}")
    return dict(zip(("bits", "edges", "pairs"), map(int, m.groups())))


def main():
    if not os.access(BIN, os.X_OK):
        print(f"perf: build first (zig build): {BIN} missing", file=sys.stderr)
        return 3
    if shutil.which("yosys") is None:
        print("perf: SKIP, yosys not on PATH", file=sys.stderr)
        return 3
    fail = 0
    with tempfile.TemporaryDirectory() as tmp:
        for name, gen in SHAPES.items():
            w = [work(tmp, gen(n)) for n in SIZES]
            for key in ("bits", "edges", "pairs"):
                lo, mid, hi = (x[key] for x in w)
                ratio = (SIZES[2] - SIZES[1]) // (SIZES[1] - SIZES[0])
                ok = hi - mid == ratio * (mid - lo)
                print(f"{'PASS' if ok else 'FAIL'} {name} {key}: {lo} {mid} {hi} at sizes {SIZES}")
                fail |= not ok
    return 1 if fail else 0


if __name__ == "__main__":
    sys.exit(main())
