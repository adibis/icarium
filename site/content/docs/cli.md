---
title: CLI reference
weight: 10
---

`check` is the main entry point: it takes SystemVerilog sources,
elaborates them with Yosys, and checks the result against an
optional SDC file (`--sdc`). It also reads a netlist saved by
`scripts/elaborate.sh` (`--yosys-json`), which skips elaboration
when the same design is checked again. `domains`, `resets`, and `crossings` read
the same inputs to expose the intermediate models for debugging —
which flop belongs to which clock, which reset releases it,
and which signal paths cross domains. `stats` takes the
netlist alone, `clocks` takes only an SDC file, `rules`
documents the catalog without inputs, and `import-meridian`
converts Tcl waiver files.

## Exit codes

| Code | Meaning                                            |
| ---- | -------------------------------------------------- |
| 0    | clean (or a map-only/info command finished)        |
| 1    | error-severity findings present; report printed    |
| 2    | bad arguments                                      |
| 3    | I/O or internal error                              |

## Output formats (`check --format`)

| Format | Shape                                              |
| ------ | -------------------------------------------------- |
| text   | human report, one line per destination (default)   |
| ids    | one rule id per finding, for diffing               |
| json   | every finding, plus a per-destination view         |
| sarif  | SARIF 2.1.0, one result per destination            |
| toon   | token-efficient tabular emit, one row per destination |

Text, SARIF and TOON fold every finding that lands on one
destination signal into one entry, bits of a register together,
and name the sources. `--ungrouped` lists each finding instead.

## Streaming large designs

`crossings` and `check` accept `--stream --stream-chunk N
--pair-budget M --progress`: the walker consumes each chunk
through the rules and keeps only findings, so billion-pair
designs fit in RAM. Chunk edges snap to cell runs, so
streamed output matches the materialized run.

## Full help

```text
icarium: open-source structural CDC/RDC checker

usage: icarium <command>

  help              show this text
  version           show version
  stats             summarize a Yosys JSON netlist
      --yosys-json FILE   input from scripts/elaborate.sh
      --top TOP           top module (default: the one Yosys marks top)
  clocks            show clocks parsed from an SDC file
      --sdc FILE          constraints file
  domains           show clock domain per sequential cell
      --yosys-json FILE   input from scripts/elaborate.sh
      --top TOP           top module (default: the one Yosys marks top)
      --sdc FILE          constraints file (optional)
  resets            show reset source per sequential cell
      --yosys-json FILE   input from scripts/elaborate.sh
      --top TOP           top module (default: the one Yosys marks top)
      --sdc FILE          constraints file (optional)
  crossings         enumerate structural crossings
      --yosys-json FILE   input from scripts/elaborate.sh
      --top TOP           top module (default: the one Yosys marks top)
      --sdc FILE          constraints file (optional)
      --format FMT        text (default) or toon
      --stream            walk in chunks, keep findings only
      --stream-chunk N    sources per chunk (default 256)
      --pair-budget N     pairs per chunk (default 2000000)
      --progress          per-chunk counts on stderr
  check             run CDC/RDC rules over RTL or a netlist
      FILE...             SystemVerilog sources, elaborated with Yosys
      -I DIR              include directory (repeatable)
      -D NAME[=VALUE]     preprocessor define (repeatable)
      --frontend FE       stock (default) or slang (needs yosys-slang)
                          Yosys is `yosys` on PATH, or $YOSYS if set
      --yosys-json FILE   netlist from scripts/elaborate.sh, instead of FILE...
      --top TOP           top module (default: the one Yosys marks top)
      --sdc FILE          constraints file (optional)
      --only IDS          comma-separated rule allowlist
      --skip IDS          comma-separated rule blocklist
      --format FMT        text (default), ids, json, sarif, or toon
      --minify            minified json (with --format json)
      --ungrouped         one entry per finding in text, sarif and toon,
                          not one per destination signal
      --emit-domain-map FILE  write clock-domain map alongside (no --stream)
      --emit-reset-domain-map FILE  write reset-domain map alongside
      --waivers FILE        native waivers to apply
      --strict-waivers      unmatched waivers fail the run
      --baseline FILE       carry over matching prior findings
      --ignore-scan-mode    waive scan-tagged clock/reset paths
      --reset-hints FILE    external reset polarity/sync hints (JSON)
      --no-findings       skip rules; maps only (exit 0)
      --sync-depth N      required chain depth (default 2)
      --cdc-010-no-heuristic  disable library pin-name guessing
      --cdc-018-depth-threshold N  cascade warn depth (default 4)
      --sync-primitive NAME   site CDC macro (repeatable)
      --stream            walk in chunks, keep findings only
      --stream-chunk N    sources per chunk (default 256)
      --pair-budget N     pairs per chunk (default 2000000)
      --progress          per-chunk counts on stderr
      --work              crossing-walk work counts on stderr, for
                          performance tests that must not time
  rules             list rules (--list) or show docs (--doc)
  import-meridian   convert set_rule_status Tcl to waivers.json
      --in FILE           input Tcl file
      --map FILE          JSON Meridian-to-icarium rule map
      --out FILE          output native waivers file
```

The dump above is pinned by `tests/snapshots/help.txt` and
regenerated by `site/scripts/gen-cli.py`.
