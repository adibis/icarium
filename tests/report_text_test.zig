// SPDX-License-Identifier: Apache-2.0

const std = @import("std");
const ir = @import("icarium").ir;
const report = @import("icarium").report;
const rule = @import("icarium").rule;

const netlist =
    \\{
    \\  "modules": {
    \\    "top": {
    \\      "ports": {
    \\        "clk": {"direction": "input", "bits": [2]},
    \\        "d": {"direction": "input", "bits": [3]},
    \\        "q": {"direction": "output", "bits": [12]}
    \\      },
    \\      "cells": {
    \\        "u_blk.$procdff$1": {
    \\          "type": "$dff",
    \\          "attributes": {"src": "top.sv:10.3-10.20"},
    \\          "port_directions": {"CLK": "input", "D": "input", "Q": "output"},
    \\          "connections": {"CLK": [2], "D": [3], "Q": [11]}
    \\        },
    \\        "$procdff$2": {
    \\          "type": "$dff",
    \\          "port_directions": {"CLK": "input", "D": "input", "Q": "output"},
    \\          "connections": {"CLK": [2], "D": [11], "Q": [12]}
    \\        }
    \\      }
    \\    }
    \\  }
    \\}
;

fn render(mod: *const ir.types.Module, fs: []rule.finding.Finding) ![]u8 {
    return renderOptions(mod, fs, .{});
}

fn renderOptions(mod: *const ir.types.Module, fs: []rule.finding.Finding, opts: report.text.Options) ![]u8 {
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try report.text.writeTextOptions(std.testing.allocator, &aw.writer, mod, fs, 0, opts);
    return std.testing.allocator.dupe(u8, aw.written());
}

test "grouped text buckets by instance" {
    var mod = try ir.load.loadFromSlice(std.testing.allocator, netlist, null);
    defer mod.deinit();
    var fs = [_]rule.finding.Finding{
        .{ .rule = "CDC-001", .severity = .err, .dst = "u_blk.$procdff$1", .driver = "$procdff$2", .message = "m1" },
        .{ .rule = "CDC-001", .severity = .err, .dst = "$procdff$2", .message = "m2" },
    };
    const out = try render(&mod, &fs);
    defer std.testing.allocator.free(out);
    const want =
        \\CDC-001 [error] Unsynchronized control crossing (2 findings)
        \\  [top]
        \\    $procdff$2: m2
        \\  u_blk
        \\    u_blk.$procdff$1 @ top.sv:10.3-10.20 <- $procdff$2: m1
        \\
    ;
    try std.testing.expectEqualStrings(want, out);
}

test "ungrouped text orders buckets first-seen, members sorted" {
    var mod = try ir.load.loadFromSlice(std.testing.allocator, netlist, null);
    defer mod.deinit();
    var fs = [_]rule.finding.Finding{
        .{ .rule = "CDC-001", .severity = .err, .dst = "u_blk.$procdff$1", .message = "m3" },
        .{ .rule = "CDC-001", .severity = .err, .dst = "$procdff$2", .message = "m2" },
        .{ .rule = "CDC-001", .severity = .err, .dst = "u_blk.$procdff$1", .driver = "$procdff$2", .message = "m1" },
    };
    const out = try renderOptions(&mod, &fs, .{ .fold = false });
    defer std.testing.allocator.free(out);
    const want =
        \\CDC-001 [error] Unsynchronized control crossing (3 findings)
        \\  [top]
        \\    $procdff$2: m2
        \\  u_blk
        \\    u_blk.$procdff$1 @ top.sv:10.3-10.20: m3
        \\    u_blk.$procdff$1 @ top.sv:10.3-10.20 <- $procdff$2: m1
        \\
    ;
    try std.testing.expectEqualStrings(want, out);
}

test "grouped text collapses single-bucket groups" {
    var mod = try ir.load.loadFromSlice(std.testing.allocator, netlist, null);
    defer mod.deinit();
    var fs = [_]rule.finding.Finding{
        .{ .rule = "RDC-006", .severity = .warn, .dst = "$procdff$2", .driver = "d", .message = "m3" },
    };
    const out = try render(&mod, &fs);
    defer std.testing.allocator.free(out);
    const want =
        \\RDC-006 [warning] Muxed async reset without a local synchronizer (1 finding)
        \\  $procdff$2 <- d: m3
        \\
    ;
    try std.testing.expectEqualStrings(want, out);
}

test "grouped text stays silent when clean" {
    var mod = try ir.load.loadFromSlice(std.testing.allocator, netlist, null);
    defer mod.deinit();
    const out = try render(&mod, &.{});
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("", out);
}

const named_netlist =
    \\{
    \\  "modules": {
    \\    "top": {
    \\      "ports": {
    \\        "clk": {"direction": "input", "bits": [2]},
    \\        "d": {"direction": "input", "bits": [3]},
    \\        "q": {"direction": "output", "bits": [12]}
    \\      },
    \\      "cells": {
    \\        "$flatten\\u_blk.$procdff$1": {
    \\          "type": "$dff",
    \\          "attributes": {"src": "top.sv:10.3-10.20"},
    \\          "port_directions": {"CLK": "input", "D": "input", "Q": "output"},
    \\          "connections": {"CLK": [2], "D": [3], "Q": [11]}
    \\        },
    \\        "$procdff$2": {
    \\          "type": "$dff",
    \\          "port_directions": {"CLK": "input", "D": "input", "Q": "output"},
    \\          "connections": {"CLK": [2], "D": [11], "Q": [12]}
    \\        }
    \\      },
    \\      "netnames": {
    \\        "$flatten\\u_blk.$0\\state[0:0]": {"hide_name": 1, "bits": [3], "attributes": {}},
    \\        "u_blk.state": {"hide_name": 0, "bits": [11], "attributes": {}},
    \\        "q": {"hide_name": 0, "bits": [12], "attributes": {}}
    \\      }
    \\    }
    \\  }
    \\}
;

test "grouped text names RTL signals, not Yosys cells" {
    var mod = try ir.load.loadFromSlice(std.testing.allocator, named_netlist, null);
    defer mod.deinit();
    var fs = [_]rule.finding.Finding{
        .{ .rule = "CDC-001", .severity = .err, .dst = "$procdff$2", .driver = "$flatten\\u_blk.$procdff$1", .message = "m1" },
    };
    const out = try render(&mod, &fs);
    defer std.testing.allocator.free(out);
    const want =
        \\CDC-001 [error] Unsynchronized control crossing (1 finding)
        \\  q <- u_blk.state @ top.sv:10.3-10.20: m1
        \\
    ;
    try std.testing.expectEqualStrings(want, out);
}

test "messages show RTL signals too, and leave near-miss names alone" {
    var mod = try ir.load.loadFromSlice(std.testing.allocator, named_netlist, null);
    defer mod.deinit();
    var fs = [_]rule.finding.Finding{
        .{ .rule = "CDC-001", .severity = .err, .dst = "$procdff$2", .message = "head $procdff$2, fed by $flatten\\u_blk.$procdff$1. Not $procdff$20." },
    };
    const out = try render(&mod, &fs);
    defer std.testing.allocator.free(out);
    const want =
        \\CDC-001 [error] Unsynchronized control crossing (1 finding)
        \\  q: head q, fed by u_blk.state. Not $procdff$20.
        \\
    ;
    try std.testing.expectEqualStrings(want, out);
}

const bus_netlist =
    \\{
    \\  "modules": {
    \\    "top": {
    \\      "ports": {"clk": {"direction": "input", "bits": [2]}},
    \\      "cells": {
    \\        "$procdff$10": {"type": "$dff", "attributes": {"src": "top.sv:7.3-7.20"}, "port_directions": {"CLK": "input", "D": "input", "Q": "output"}, "connections": {"CLK": [2], "D": [30], "Q": [20]}},
    \\        "$procdff$11": {"type": "$dff", "attributes": {"src": "top.sv:7.3-7.20"}, "port_directions": {"CLK": "input", "D": "input", "Q": "output"}, "connections": {"CLK": [2], "D": [31], "Q": [21]}},
    \\        "$procdff$12": {"type": "$dff", "port_directions": {"CLK": "input", "D": "input", "Q": "output"}, "connections": {"CLK": [2], "D": [2], "Q": [30]}},
    \\        "$procdff$13": {"type": "$dff", "port_directions": {"CLK": "input", "D": "input", "Q": "output"}, "connections": {"CLK": [2], "D": [2], "Q": [31]}},
    \\        "$procdff$14": {"type": "$dff", "port_directions": {"CLK": "input", "D": "input", "Q": "output"}, "connections": {"CLK": [2], "D": [2], "Q": [32]}}
    \\      },
    \\      "netnames": {
    \\        "data": {"hide_name": 0, "bits": [20, 21], "attributes": {}},
    \\        "src_bus": {"hide_name": 0, "bits": [30, 31], "attributes": {}},
    \\        "cfg": {"hide_name": 0, "bits": [32], "attributes": {}}
    \\      }
    \\    }
    \\  }
    \\}
;

test "grouped text folds a destination's bits and sources, waived apart from open" {
    var mod = try ir.load.loadFromSlice(std.testing.allocator, bus_netlist, null);
    defer mod.deinit();
    var fs = [_]rule.finding.Finding{
        .{ .rule = "CDC-001", .severity = .err, .dst = "$procdff$11", .driver = "$procdff$14", .message = "d" },
        .{ .rule = "CDC-001", .severity = .err, .dst = "$procdff$10", .driver = "$procdff$13", .message = "b" },
        .{ .rule = "CDC-001", .severity = .err, .dst = "$procdff$11", .driver = "$procdff$12", .message = "c" },
        .{ .rule = "CDC-001", .severity = .err, .dst = "$procdff$10", .driver = "$procdff$12", .message = "a", .waiver = .{ .id = "w1", .reason = "r", .location = null } },
    };
    const out = try render(&mod, &fs);
    defer std.testing.allocator.free(out);
    const want =
        \\CDC-001 [error] Unsynchronized control crossing (4 findings at 1 destination)
        \\  data[1:0] @ top.sv:7.3-7.20: 3 findings from cfg, src_bus[1:0]
        \\    e.g. d
        \\  data[0] @ top.sv:7.3-7.20 <- src_bus[0]: a [waived w1: r]
        \\
    ;
    try std.testing.expectEqualStrings(want, out);
}
