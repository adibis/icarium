// SPDX-License-Identifier: Apache-2.0

const std = @import("std");
const clock = @import("../clock.zig");
const context = @import("context.zig");
const finding = @import("finding.zig");
const ir = @import("../ir.zig");
const registry = @import("registry.zig");
const sdc = @import("../sdc.zig");

pub const rule = registry.Rule{
    .id = "CDC-010",
    .severity = .err,
    .title = "Clock mux or gate control that can emit a runt pulse",
    .doc =
    \\A clock mux select or gate enable can chop the output clock
    \\into runt pulses no sink synchronizer can heal. Two shapes
    \\fire. A control driven from a domain async to every clock the
    \\cell gates. And a plain mux switching between asynchronous
    \\clocks, whatever domain its select comes from: a select
    \\synchronous to one leg still lands mid-phase on the other.
    \\Use a glitch-free (break-before-make) mux, or mark the select
    \\cdc_static if it only changes while the clocks are stopped.
    ,
    .honors = &.{"cdc_static"},
    .check_all = checkAll,
};

// Control fanin must share a gated clock, or the async edge
// chops the output; untyped ports defer there. A plain mux of
// async clocks fires either way: sharing a leg is not enough.
pub fn checkAll(ctx: *context.Context) error{OutOfMemory}![]finding.Finding {
    const mod = ctx.mod;
    // Walks root here, never in tmp: the network walk is design-
    // wide and per-cell walks reset, so everything frees at return.
    var backing = ctx.table.workArena();
    defer backing.deinit();
    const parent = backing.allocator();
    var hood = std.heap.ArenaAllocator.init(parent);
    defer hood.deinit();
    const net = try context.clockNetwork(hood.allocator(), mod);
    const net_cells = net.cells;
    var scratch = std.heap.ArenaAllocator.init(parent);
    defer scratch.deinit();
    var out = std.ArrayListUnmanaged(finding.Finding).empty;
    for (mod.cells, 0..) |c, ci| {
        if (!net_cells.contains(ci)) continue;
        // Walks die per cell: clock cones span the design, and
        // retaining one per clock cell exhausts memory at full-chip scale.
        _ = scratch.reset(.retain_capacity);
        const alloc = scratch.allocator();
        const ctrls = controlPins(ctx, alloc, c);
        if (ctrls.len == 0) continue;
        const gated = try clockInputDomains(ctx, alloc, ci, ctrls, &net.bits);
        if (gated.cells.items.len == 0 and gated.clocks.items.len == 0) continue;
        for (ctrls) |cp| {
            const bits = c.portBits(cp) orelse continue;
            if (bits.len == 0) continue;
            if (anyGlitchless(ctx, bits)) continue;
            const before = out.items.len;
            const fanin = try context.backwardFlopFanin(alloc, ctx.mod, bits);
            std.mem.sort(usize, fanin.items, {}, struct {
                fn less(_: void, a: usize, b: usize) bool {
                    return a < b;
                }
            }.less);
            var prev: ?usize = null;
            for (fanin.items) |src| {
                if (prev == src) continue;
                prev = src;
                // A static source never moves while the clock runs.
                if (ctx.marks.hasStatic(mod.cells[src].name)) continue;
                const sdom = ctx.table.domainOf(src) orelse continue;
                if (std.mem.eql(u8, sdom.name, "unknown")) continue;
                if (!allAsync(ctx, sdom, gated)) continue;
                const doms = try describeDomains(ctx, gated);
                const message = try std.fmt.allocPrint(ctx.tmp, "clock-network cell {s} ({s}) control pin {s} is driven by flop {s} in domain {s}, asynchronous to the cell's clock-input domain(s) ({s}); an async control transition can chop the output clock into runt pulses on every downstream flop. Synchronize {s} into one of the gated-clock domains", .{ c.name, c.type, cp, mod.cells[src].name, sdom.name, doms, mod.cells[src].name });
                try out.append(ctx.tmp, .{
                    .rule = rule.id,
                    .severity = rule.severity,
                    .dst = c.name,
                    .message = message,
                });
            }
            try portDriven(ctx, alloc, c.name, c.type, cp, bits, gated, &out);
            if (out.items.len != before) continue;
            if (!clock.cells.isClockMux(c.type)) continue;
            const pair = asyncPair(ctx, gated) orelse continue;
            if (try staticSelect(ctx, alloc, bits, fanin.items)) continue;
            const message = try std.fmt.allocPrint(ctx.tmp, "clock mux {s} ({s}) switches between asynchronous clocks {s} and {s} on select pin {s}: whatever domain the select comes from, a switch lands mid-phase on at least one leg and can emit a runt pulse. Use a glitch-free (break-before-make) clock mux, or mark the select cdc_static if it only changes while the clocks are stopped", .{ c.name, c.type, pair[0], pair[1], cp });
            try out.append(ctx.tmp, .{
                .rule = rule.id,
                .severity = rule.severity,
                .dst = c.name,
                .message = message,
            });
        }
    }
    return out.toOwnedSlice(ctx.tmp);
}

// A port with a declared clock is a known domain, same as a
// flop; the single-leg Domain reuses the async test exactly.
fn portDriven(
    ctx: *context.Context,
    alloc: std.mem.Allocator,
    cname: []const u8,
    ctype: []const u8,
    cp: []const u8,
    bits: []ir.bits.Bit,
    gated: GatedDomains,
    out: *std.ArrayListUnmanaged(finding.Finding),
) error{OutOfMemory}!void {
    const pfan = try context.backwardPortFanin(alloc, ctx.mod, bits);
    defer alloc.free(pfan);
    std.mem.sort([]const u8, pfan, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    for (pfan) |pn| {
        if (ctx.marks.hasStatic(pn)) continue;
        const pclk = sdc.model.portClock(ctx.model, pn) orelse sdc.model.rootClock(ctx.model, pn) orelse continue;
        var legs = [_][]const u8{pclk};
        const sdom = clock.trace.Domain{
            .name = pclk,
            .root = pclk,
            .notes = &.{},
            .legs = legs[0..],
            .sels = &.{},
            .muxes = &.{},
        };
        if (!allAsync(ctx, sdom, gated)) continue;
        const doms = try describeDomains(ctx, gated);
        const message = try std.fmt.allocPrint(ctx.tmp, "clock-network cell {s} ({s}) control pin {s} is driven by port {s} in domain {s}, asynchronous to the cell's clock-input domain(s) ({s}); an async control transition can chop the output clock into runt pulses on every downstream flop. Synchronize {s} into one of the gated-clock domains", .{ cname, ctype, cp, pn, pclk, doms, pn });
        try out.append(ctx.tmp, .{
            .rule = rule.id,
            .severity = rule.severity,
            .dst = cname,
            .message = message,
        });
    }
}

// A latch in the clock network is a clock gate's enable latch: its
// EN pin carries the gated clock and D is the enable, the control.
const explicit_controls = std.StaticStringMap([]const []const u8).initComptime(.{
    .{ "$mux", &.{"S"} },
    .{ "$dffe", &.{"EN"} },
    .{ "$dlatch", &.{"D"} },
    .{ "$_MUX_", &.{"S"} },
    .{ "$_MUX4_", &.{ "S", "T" } },
    .{ "$_MUX8_", &.{ "S", "T", "U" } },
    .{ "$_MUX16_", &.{ "S", "T", "U", "V" } },
});

const heuristic_pins = std.StaticStringMap(void).initComptime(.{
    .{ "E", {} },
    .{ "EN", {} },
    .{ "CE", {} },
    .{ "GATE", {} },
    .{ "SE", {} },
});

// Explicit cell map, then gate-level prefixes, then pin-name
// guessing for library cells. Buffers fall through pinless.
fn controlPins(ctx: *context.Context, alloc: std.mem.Allocator, c: ir.types.Cell) []const []const u8 {
    if (explicit_controls.get(c.type)) |pins| return pins;
    if (std.mem.startsWith(u8, c.type, "$_DLATCH")) return &.{"D"};
    if (std.mem.startsWith(u8, c.type, "$_DFFE_") or
        std.mem.startsWith(u8, c.type, "$_SDFFE_")) return &.{"E"};
    if (!ctx.cfg.cdc010_heuristic) return &.{};
    var matches = std.ArrayListUnmanaged([]const u8).empty;
    for (c.ports) |p| {
        if (p.direction == .output or p.bits.len == 0) continue;
        var upper: [16]u8 = undefined;
        if (p.name.len > upper.len) continue;
        for (p.name, 0..) |ch, i| upper[i] = std.ascii.toUpper(ch);
        if (heuristic_pins.get(upper[0..p.name.len]) != null) {
            matches.append(alloc, p.name) catch return &.{};
        }
    }
    return matches.items;
}

const GatedDomains = struct {
    cells: std.ArrayListUnmanaged(usize),
    clocks: std.ArrayListUnmanaged([]const u8),
};

// Clock sources behind non-control inputs: flop cells plus SDC
// clock ports. Nothing classifiable means silence, not a guess.
// Only the cell's clock lanes count: a wide mux of structs also
// carries data, and its data sources are no clocks it switches.
fn clockInputDomains(
    ctx: *context.Context,
    alloc: std.mem.Allocator,
    ci: usize,
    ctrls: []const []const u8,
    net_bits: *const std.AutoHashMapUnmanaged(u32, void),
) error{OutOfMemory}!GatedDomains {
    const mod = ctx.mod;
    var cells = std.ArrayListUnmanaged(usize).empty;
    var clocks = std.ArrayListUnmanaged([]const u8).empty;
    var seen = std.AutoHashMapUnmanaged(u32, void).empty;
    var frontier = std.ArrayListUnmanaged(FrontierBit).empty;
    var step = std.ArrayListUnmanaged(u32).empty;
    for (mod.cells[ci].ports) |p| {
        if (p.direction != .output) continue;
        for (p.bits) |ob| {
            if (ob != .sig or !net_bits.contains(ob.sig)) continue;
            try context.clockInputBits(alloc, mod.cells[ci], ob.sig, ctrls, &step);
        }
    }
    for (step.items) |b| try frontier.append(alloc, .{ .bit = b, .depth = 0 });
    var head: usize = 0;
    while (head < frontier.items.len) : (head += 1) {
        const fb = frontier.items[head];
        if (seen.contains(fb.bit)) continue;
        try seen.put(alloc, fb.bit, {});
        const drv = mod.driver_of.get(fb.bit) orelse {
            if (context.portOfBit(mod, fb.bit)) |pn| {
                if (sdc.model.rootClock(ctx.model, pn)) |clk| try clocks.append(alloc, clk);
            }
            continue;
        };
        const sci = drv.cell orelse {
            if (context.portOfBit(mod, fb.bit)) |pn| {
                if (sdc.model.rootClock(ctx.model, pn)) |clk| try clocks.append(alloc, clk);
            }
            continue;
        };
        if (std.mem.eql(u8, drv.port, "Q")) {
            try cells.append(alloc, sci);
            continue;
        }
        if (fb.depth >= 12) continue;
        step.clearRetainingCapacity();
        try context.clockInputBits(alloc, mod.cells[sci], fb.bit, &.{}, &step);
        for (step.items) |b| try frontier.append(alloc, .{ .bit = b, .depth = fb.depth + 1 });
    }
    return .{ .cells = cells, .clocks = clocks };
}

// Async to every gated clock on every leg: one synchronous pair
// anywhere proves the control shares a clock and stays silent.
fn allAsync(ctx: *context.Context, sdom: clock.trace.Domain, gated: GatedDomains) bool {
    if (sdom.legs.len == 0) return false;
    for (sdom.legs) |sl| {
        for (gated.cells.items) |gc| {
            const gdom = ctx.table.domainOf(gc) orelse continue;
            for (gdom.legs) |gl| {
                if (!ctx.model.declaredAsync(sl, gl)) return false;
            }
        }
        for (gated.clocks.items) |gc| {
            if (!ctx.model.declaredAsync(sl, gc)) return false;
        }
    }
    return true;
}

// Two gated clocks the SDC declares asynchronous, if any. Only a
// declared relation counts: related clocks switch by design.
fn asyncPair(ctx: *context.Context, gated: GatedDomains) ?[2][]const u8 {
    var legs_buf: [32][]const u8 = undefined;
    var n: usize = 0;
    for (gated.cells.items) |gc| {
        const gdom = ctx.table.domainOf(gc) orelse continue;
        for (gdom.legs) |l| {
            if (n < legs_buf.len) {
                legs_buf[n] = l;
                n += 1;
            }
        }
    }
    for (gated.clocks.items) |gc| {
        if (n < legs_buf.len) {
            legs_buf[n] = gc;
            n += 1;
        }
    }
    const legs = legs_buf[0..n];
    for (legs, 0..) |a, i| {
        for (legs[i + 1 ..]) |b| {
            if (ctx.model.declaredAsync(a, b)) {
                return if (std.mem.lessThan(u8, a, b)) .{ a, b } else .{ b, a };
            }
        }
    }
    return null;
}

// Static when every flop and port behind the select carries the
// cdc_static promise. A select with no source at all is not.
fn staticSelect(ctx: *context.Context, alloc: std.mem.Allocator, bits: []ir.bits.Bit, flops: []const usize) error{OutOfMemory}!bool {
    const ports = try context.backwardPortFanin(alloc, ctx.mod, bits);
    if (flops.len == 0 and ports.len == 0) return false;
    for (flops) |f| {
        if (!ctx.marks.hasStatic(ctx.mod.cells[f].name)) return false;
    }
    for (ports) |p| {
        if (!ctx.marks.hasStatic(p)) return false;
    }
    return true;
}

fn anyGlitchless(ctx: *context.Context, bits: []ir.bits.Bit) bool {
    for (bits) |b| {
        if (b == .sig and ctx.marks.glitchlessBit(b.sig)) return true;
    }
    return false;
}

fn describeDomains(ctx: *context.Context, gated: GatedDomains) error{OutOfMemory}![]const u8 {
    var names = std.ArrayListUnmanaged([]const u8).empty;
    const add = struct {
        fn f(list: *std.ArrayListUnmanaged([]const u8), alloc: std.mem.Allocator, n: []const u8) error{OutOfMemory}!void {
            for (list.items) |o| {
                if (std.mem.eql(u8, o, n)) return;
            }
            try list.append(alloc, n);
        }
    }.f;
    for (gated.cells.items) |gc| {
        if (ctx.table.domainOf(gc)) |d| try add(&names, ctx.tmp, d.name);
    }
    for (gated.clocks.items) |c| try add(&names, ctx.tmp, c);
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    return std.mem.join(ctx.tmp, ", ", names.items);
}

const FrontierBit = struct { bit: u32, depth: u8 };
