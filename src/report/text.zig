// SPDX-License-Identifier: Apache-2.0

const std = @import("std");
const common = @import("common.zig");
const group = @import("group.zig");
const ir = @import("../ir.zig");
const rule = @import("../rule.zig");

// Grouped human text: one rule header per firing rule, then one
// line per destination signal (see group.zig), bucketed by
// destination instance. Buckets collapse when a rule's items
// share one instance; silence stays silent.
pub const Options = struct {
    // Off lists every finding on its own line.
    fold: bool = true,
};

pub fn writeText(
    alloc: std.mem.Allocator,
    writer: *std.Io.Writer,
    mod: *const ir.types.Module,
    findings: []const rule.finding.Finding,
    carried_over: u32,
) error{ OutOfMemory, WriteFailed }!void {
    try writeTextOptions(alloc, writer, mod, findings, carried_over, .{});
}

pub fn writeTextOptions(
    alloc: std.mem.Allocator,
    writer: *std.Io.Writer,
    mod: *const ir.types.Module,
    findings: []const rule.finding.Finding,
    carried_over: u32,
    opts: Options,
) error{ OutOfMemory, WriteFailed }!void {
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const tmp = arena.allocator();

    const ordered = try tmp.dupe(rule.finding.Finding, findings);
    std.mem.sort(rule.finding.Finding, ordered, {}, rule.finding.Finding.less);
    const idx = try common.Index.buildFor(tmp, mod, ordered);
    const groups = try group.build(tmp, &idx, ordered, .{ .fold = opts.fold });

    var i: usize = 0;
    while (i < groups.len) {
        var j = i + 1;
        while (j < groups.len and std.mem.eql(u8, groups[j].rule, groups[i].rule)) j += 1;
        const slice = groups[i..j];
        var n: usize = 0;
        var sev = rule.registry.Severity.note;
        for (slice) |g| {
            n += g.members.len;
            if (@backingInt(g.severity) < @backingInt(sev)) sev = g.severity;
        }
        const noun: []const u8 = if (n == 1) "finding" else "findings";
        writer.print("{s} [{s}] {s} ({d} {s}", .{
            slice[0].rule,
            common.severityWord(sev),
            common.ruleTitle(slice[0].rule),
            n,
            noun,
        }) catch return error.WriteFailed;
        const dsts = group.destinations(slice);
        if (opts.fold and dsts < n) writer.print(" at {d} destination{s}", .{ dsts, if (dsts == 1) "" else "s" }) catch return error.WriteFailed;
        writer.writeAll(")\n") catch return error.WriteFailed;
        try writeRule(tmp, writer, mod, &idx, ordered, slice);
        i = j;
    }
    if (carried_over > 0) {
        const noun: []const u8 = if (carried_over == 1) "finding" else "findings";
        writer.print("carried over from baseline: {d} {s}\n", .{ carried_over, noun }) catch return error.WriteFailed;
    }
}

// Buckets earn headers only when a rule spans instances;
// single-bucket rules read flat.
fn writeRule(
    alloc: std.mem.Allocator,
    writer: *std.Io.Writer,
    mod: *const ir.types.Module,
    idx: *const common.Index,
    ordered: []const rule.finding.Finding,
    slice: []const group.Group,
) error{ OutOfMemory, WriteFailed }!void {
    if (slice.len == 0) return;
    // One resolve per group: per-bucket rescans go quadratic.
    const inst = try alloc.alloc([]const u8, slice.len);
    for (slice, 0..) |g, i| inst[i] = (try common.resolve(alloc, mod, idx, ordered[g.members[0]].dst)).instance;
    var multi = false;
    for (inst[1..]) |r| {
        if (!std.mem.eql(u8, r, inst[0])) {
            multi = true;
            break;
        }
    }
    if (!multi) {
        for (slice) |g| try writeGroup(alloc, writer, mod, idx, ordered, g, "  ");
        return;
    }
    // Buckets print first-seen, members in slice order,
    // matching the rescan's order without revisiting it.
    var order = std.ArrayListUnmanaged([]const u8).empty;
    var members = std.StringHashMapUnmanaged(std.ArrayListUnmanaged(usize)).empty;
    for (inst, 0..) |r, i| {
        const slot = try members.getOrPut(alloc, r);
        if (!slot.found_existing) {
            slot.value_ptr.* = .empty;
            try order.append(alloc, r);
        }
        try slot.value_ptr.append(alloc, i);
    }
    for (order.items) |r| {
        if (r.len == 0) {
            writer.writeAll("  [top]\n") catch return error.WriteFailed;
        } else {
            writer.print("  {s}\n", .{r}) catch return error.WriteFailed;
        }
        for (members.get(r).?.items) |i| try writeGroup(alloc, writer, mod, idx, ordered, slice[i], "    ");
    }
}

// A lone finding prints in full. A folded destination prints its
// signal, how many findings and which sources, then one member's
// message as an example: members differ only in the source named.
fn writeGroup(
    alloc: std.mem.Allocator,
    writer: *std.Io.Writer,
    mod: *const ir.types.Module,
    idx: *const common.Index,
    ordered: []const rule.finding.Finding,
    g: group.Group,
    indent: []const u8,
) error{ OutOfMemory, WriteFailed }!void {
    const first = ordered[g.members[0]];
    if (g.members.len == 1) return writeItem(alloc, writer, mod, idx, first, indent);
    const dst = try common.resolve(alloc, mod, idx, first.dst);
    writer.writeAll(indent) catch return error.WriteFailed;
    group.writeSignal(writer, g.dst) catch return error.WriteFailed;
    if (dst.src) |s| writer.print(" @ {s}", .{s}) catch return error.WriteFailed;
    writer.print(": {d} findings", .{g.members.len}) catch return error.WriteFailed;
    if (try group.sourcesText(alloc, g)) |s| writer.print(" from {s}", .{s}) catch return error.WriteFailed;
    if (g.waived) {
        writer.writeAll(" [waived") catch return error.WriteFailed;
        for (try group.waiverIds(alloc, ordered, g), 0..) |id, k| {
            writer.print("{s} {s}", .{ if (k == 0) "" else ",", id }) catch return error.WriteFailed;
        }
        writer.writeByte(']') catch return error.WriteFailed;
    }
    writer.print("\n{s}  e.g. {s}\n", .{ indent, try common.displayMessage(alloc, idx, ordered[g.example()].message) }) catch return error.WriteFailed;
}

fn writeItem(
    alloc: std.mem.Allocator,
    writer: *std.Io.Writer,
    mod: *const ir.types.Module,
    idx: *const common.Index,
    f: rule.finding.Finding,
    indent: []const u8,
) error{ OutOfMemory, WriteFailed }!void {
    const dst = try common.resolve(alloc, mod, idx, f.dst);
    writer.writeAll(indent) catch return error.WriteFailed;
    writer.writeAll(dst.signal) catch return error.WriteFailed;
    if (dst.src) |s| writer.print(" @ {s}", .{s}) catch return error.WriteFailed;
    if (f.driver) |d| {
        const drv = try common.resolve(alloc, mod, idx, d);
        writer.print(" <- {s}", .{drv.signal}) catch return error.WriteFailed;
        if (drv.src) |s| writer.print(" @ {s}", .{s}) catch return error.WriteFailed;
    }
    writer.print(": {s}", .{try common.displayMessage(alloc, idx, f.message)}) catch return error.WriteFailed;
    if (f.waiver) |w| {
        writer.print(" [waived {s}: {s}", .{ w.id, w.reason }) catch return error.WriteFailed;
        if (w.location) |l| writer.print(" @ {s}", .{l}) catch return error.WriteFailed;
        writer.writeByte(']') catch return error.WriteFailed;
    }
    writer.writeByte('\n') catch return error.WriteFailed;
}
