# Release notes

## Unreleased

- **One line per destination.** Text, SARIF and TOON reports fold every finding that
  lands on one destination signal into one entry, with bits of a register together on
  both ends, and name the sources (`data[7:0] @ ...: 12 findings from cfg_q[7:0], ...`).
  On OpenTitan's spi_device, 39,290 findings become 770 lines. Waived findings fold
  apart from open ones. `--ungrouped` lists every finding as before. Waivers, pragmas,
  baselines and the exit status still judge each finding, and `--format ids` is unchanged.
- **Findings schema 1.2** keeps one JSON item per finding, now ordered by destination,
  and adds each rule's `destinations`: the folded view, naming its items by `first` and
  `count`, with its sources. `summary.destinations` counts them.
- A rule's header in the text report takes the most severe of its findings, as JSON
  already did.
- **CDC-010 stops calling data muxes clock muxes.** A latch-based clock gate pulled its
  whole enable cone (register fields, FSMs) into the clock network, and a clock carried
  in a struct made every other field of it a clock, so data muxes there were judged as
  clock muxes switching between their data sources' domains. The clock network now
  stops at flops and latches and follows one lane through buffers, gates and muxes. On
  the full EarlGrey top, CDC-010 drops from 102,418 findings to 2.
- **CDC-010 judges a clock gate's enable latch by its enable.** It used to take the
  latch's clock pin as the control, so an enable fed partly from an asynchronous domain
  went unreported. A `cdc_static` enable source now excuses the gate.
- **CDC-008 sees clocks read as data behind flops.** The same over-wide network hid
  them; on EarlGrey it now reports the I3C detectors that sample SCL on SDA edges. A
  divider reading its own output to count stays silent.
- **CDC-001 and friends skip clock legs that never meet.** Flops behind two clock muxes
  on one select always share a clock and are no longer flagged async. CDC-026 still
  records those leg pairs as exclusive.

## v0.2.0

- **One command.** `icarium check --top T --sdc c.sdc rtl/*.sv` elaborates with Yosys
  and checks in one step, with `-I`, `-D` and `--frontend slang`. Yosys comes from
  `PATH`, or `YOSYS`. `--yosys-json` still checks a saved netlist. An argument Yosys
  would misread, such as an include directory with a space, is refused rather than
  passed through.
- **`check --help`** prints the check options instead of "bad argument", and without
  `--top` the module Yosys marked top is chosen even when blackboxes sit beside it.
- **Findings name your RTL.** Every report shows the register or net a flop came from
  (`dst_q`, `u_a.q_reg`, `bus[5:4]`) instead of the Yosys cell (`$procdff$3`), in the
  endpoint and in the message. JSON and TOON keep the netlist name beside it: findings
  schema 1.1 adds `signal` to each endpoint, and `name` is unchanged.
- **Waivers may name signals.** A `dst` or `driver` pattern matches the RTL signal or the
  netlist name, so waivers written from a report work, and existing ones keep matching.
- **Baselines** match the messages reports now print, and still accept a 0.1 baseline.
- **Instance paths** drop Yosys's `$flatten\` and `\` spellings (`u_mid/u_leaf`, not
  `$flatten\u_mid/\u_leaf`), and a gate's generated name no longer splits on the dot in
  its source path.
- **CDC-018** states its contract: it warns at depth >= threshold (default 4), as it
  always did, and its message names the threshold.

## v0.1.0

First public release: a structural CDC/RDC checker for elaborated SystemVerilog.

- **36 rules:** CDC-001 to CDC-026 (CDC-007 reserved) and RDC-001 to RDC-011, each with
  failing and passing fixtures. `icarium rules` lists them.
- **Binaries** for Linux and macOS (x86_64, arm64), with `elaborate.sh` beside
  `icarium` in `bin/`.
- **Input:** a Yosys JSON netlist from `scripts/elaborate.sh` (stock `read_verilog -sv` or
  the slang front end) plus an SDC subset: clocks, generated clocks, asynchronous clock
  groups, and port typing with `set_input_delay`/`set_output_delay`.
- **Output:** text, JSON, SARIF and TOON reports, plus clock and reset maps. Exit status 1
  when error-severity findings remain.
- **Suppressions:** waiver files, source attributes and pragmas; `import-meridian` converts
  Meridian `set_rule_status` waivers.
- **Full-chip mode:** `--stream` checks designs too large to hold at once. OpenTitan's full
  EarlGrey top checks in about an hour.
- **Measured against OpenTitan's own waivers:** every waived violation in five OpenTitan
  blocks gets a verdict, with none missed; see the Benchmarks page for endpoint recall.

Known limitations, planned for the next releases:

- Findings name Yosys cells (`$procdff$3`) rather than your RTL signals.
- Each bit of a bus is its own crossing, so wide buses produce many findings.
- Elaboration and checking are two commands.
