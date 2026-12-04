// SPDX-License-Identifier: Apache-2.0

const std = @import("std");
const common = @import("common.zig");
const rule = @import("../rule.zig");

// Findings folded to one per rule and destination signal. A
// destination fed by hundreds of sources is one thing to fix
// (synchronize it, or declare its sources static), so reporters
// show it once and summarize the sources; bits of one register
// fold together on both ends. Grouping runs after suppression:
// waivers, pragmas and the exit status still judge each finding,
// and waived findings fold apart from open ones, so a group's
// sources are all still to fix or all excused.
pub const Signal = struct {
    base: []const u8,
    // Sorted, distinct; empty when some member named the whole signal.
    bits: []const i64,
};

pub const Source = struct {
    signal: Signal,
    // The first finding naming this source, for locating it and
    // for quoting as an example.
    first: usize,
    findings: u32,
};

// Source signals a report names for one destination before "and N
// more"; the JSON report lists them all.
pub const shown_sources = 8;

pub const Group = struct {
    rule: []const u8,
    severity: rule.registry.Severity,
    dst: Signal,
    // Indices into the sorted findings the groups were built from.
    members: []const usize,
    sources: []const Source,
    waived: bool,

    // The member a report quotes: the one from the first source it
    // lists, so the example and the list agree.
    pub fn example(g: Group) usize {
        return if (g.sources.len > 0) g.sources[0].first else g.members[0];
    }
};

pub const Options = struct {
    // Off gives one group per finding, for reports that list each.
    fold: bool = true,
};

// `ordered` must already be sorted with Finding.less; groups come
// back sorted by rule, then destination signal.
pub fn build(
    alloc: std.mem.Allocator,
    idx: *const common.Index,
    ordered: []const rule.finding.Finding,
    opts: Options,
) error{OutOfMemory}![]Group {
    var builders = std.ArrayListUnmanaged(Builder).empty;
    var by_key = std.StringHashMapUnmanaged(usize).empty;
    var key = std.ArrayListUnmanaged(u8).empty;
    for (ordered, 0..) |f, i| {
        const dst = split(common.signalOf(idx, f.dst));
        const bi = if (opts.fold) blk: {
            key.clearRetainingCapacity();
            try key.print(alloc, "{s}\x00{d}\x00{s}", .{ f.rule, @intFromBool(f.waiver != null), dst.base });
            const slot = try by_key.getOrPut(alloc, key.items);
            if (!slot.found_existing) {
                slot.key_ptr.* = try alloc.dupe(u8, key.items);
                slot.value_ptr.* = builders.items.len;
                try builders.append(alloc, .{ .rule = f.rule, .severity = f.severity, .dst = .{ .base = dst.base }, .waived = f.waiver != null });
            }
            break :blk slot.value_ptr.*;
        } else blk: {
            try builders.append(alloc, .{ .rule = f.rule, .severity = f.severity, .dst = .{ .base = dst.base }, .waived = f.waiver != null });
            break :blk builders.items.len - 1;
        };
        const b = &builders.items[bi];
        // Enum order is severity rank (err < warn < note).
        if (@backingInt(f.severity) < @backingInt(b.severity)) b.severity = f.severity;
        try b.dst.add(alloc, dst.bit);
        try b.members.append(alloc, i);
        if (f.driver) |d| {
            const drv = split(common.signalOf(idx, d));
            const slot = try b.sources.getOrPut(alloc, drv.base);
            if (!slot.found_existing) slot.value_ptr.* = .{ .base = drv.base, .first = i };
            try slot.value_ptr.add(alloc, drv.bit);
            slot.value_ptr.findings += 1;
        }
    }

    const out = try alloc.alloc(Group, builders.items.len);
    for (builders.items, out) |*b, *g| {
        var srcs = try alloc.alloc(Source, b.sources.count());
        var it = b.sources.valueIterator();
        var k: usize = 0;
        while (it.next()) |s| : (k += 1) srcs[k] = .{ .signal = try s.finish(alloc), .first = s.first, .findings = s.findings };
        std.mem.sort(Source, srcs, {}, sourceLess);
        g.* = .{
            .rule = b.rule,
            .severity = b.severity,
            .dst = try b.dst.finish(alloc),
            .members = b.members.items,
            .sources = srcs,
            .waived = b.waived,
        };
    }
    std.mem.sort(Group, out, {}, groupLess);
    return out;
}

// One signal's bits as findings name them, folded later.
const Bits = struct {
    base: []const u8,
    first: usize = 0,
    bits: std.ArrayListUnmanaged(i64) = .empty,
    whole: bool = false,
    findings: u32 = 0,

    fn add(self: *Bits, alloc: std.mem.Allocator, bit: Bit) error{OutOfMemory}!void {
        switch (bit) {
            .whole => self.whole = true,
            .range => |r| {
                var n = r.lsb;
                while (n <= r.msb) : (n += 1) try self.bits.append(alloc, n);
            },
        }
    }

    fn finish(self: *Bits, alloc: std.mem.Allocator) error{OutOfMemory}!Signal {
        if (self.whole) return .{ .base = self.base, .bits = &.{} };
        const xs = self.bits.items;
        std.mem.sort(i64, xs, {}, std.sort.asc(i64));
        var n: usize = 0;
        for (xs) |x| {
            if (n > 0 and xs[n - 1] == x) continue;
            xs[n] = x;
            n += 1;
        }
        return .{ .base = self.base, .bits = try alloc.dupe(i64, xs[0..n]) };
    }
};

const Builder = struct {
    rule: []const u8,
    severity: rule.registry.Severity,
    dst: Bits,
    members: std.ArrayListUnmanaged(usize) = .empty,
    sources: std.StringHashMapUnmanaged(Bits) = .empty,
    waived: bool,
};

const Bit = union(enum) {
    whole,
    range: struct { msb: i64, lsb: i64 },
};

const Split = struct { base: []const u8, bit: Bit };

// Undoes the `[n]` or `[msb:lsb]` suffix ir/names.zig renders for
// a cell covering part of a register. A net whose own name ends
// in an index, an unpacked array element, folds with its siblings
// the same way, which is how the array reads in source anyway.
fn split(signal: []const u8) Split {
    const whole: Split = .{ .base = signal, .bit = .whole };
    if (signal.len < 3 or signal[signal.len - 1] != ']') return whole;
    const open = std.mem.lastIndexOfScalar(u8, signal, '[') orelse return whole;
    if (open == 0) return whole;
    const inner = signal[open + 1 .. signal.len - 1];
    const colon = std.mem.indexOfScalar(u8, inner, ':');
    const hi = std.fmt.parseInt(i64, if (colon) |c| inner[0..c] else inner, 10) catch return whole;
    const lo = if (colon) |c| std.fmt.parseInt(i64, inner[c + 1 ..], 10) catch return whole else hi;
    return .{ .base = signal[0..open], .bit = .{ .range = .{ .msb = @max(hi, lo), .lsb = @min(hi, lo) } } };
}

fn sourceLess(_: void, a: Source, b: Source) bool {
    return std.mem.order(u8, a.signal.base, b.signal.base) == .lt;
}

fn groupLess(_: void, a: Group, b: Group) bool {
    const r = std.mem.order(u8, a.rule, b.rule);
    if (r != .eq) return r == .lt;
    const d = std.mem.order(u8, a.dst.base, b.dst.base);
    if (d != .eq) return d == .lt;
    if (a.waived != b.waived) return !a.waived;
    // Unfolded groups can share a signal; finding order breaks ties.
    return a.members[0] < b.members[0];
}

// Distinct destination signals among sorted groups: a signal with
// open and waived findings is two groups but one destination.
pub fn destinations(groups: []const Group) usize {
    var n: usize = 0;
    for (groups, 0..) |g, i| {
        if (i > 0 and std.mem.eql(u8, g.rule, groups[i - 1].rule) and std.mem.eql(u8, g.dst.base, groups[i - 1].dst.base)) continue;
        n += 1;
    }
    return n;
}

// `base[15:8,3,1:0]`: runs most significant first, as declarations
// read; the bare base when the whole signal is meant.
pub fn writeSignal(writer: *std.Io.Writer, s: Signal) error{WriteFailed}!void {
    try writer.writeAll(s.base);
    if (s.bits.len == 0) return;
    try writer.writeByte('[');
    var hi = s.bits.len;
    var first = true;
    while (hi > 0) {
        var lo = hi - 1;
        while (lo > 0 and s.bits[lo - 1] + 1 == s.bits[lo]) lo -= 1;
        if (!first) try writer.writeByte(',');
        first = false;
        if (lo == hi - 1) {
            try writer.print("{d}", .{s.bits[lo]});
        } else {
            try writer.print("{d}:{d}", .{ s.bits[hi - 1], s.bits[lo] });
        }
        hi = lo;
    }
    try writer.writeByte(']');
}

// What a report says for a group: a lone finding's own message, or
// for a folded destination how many findings and which sources,
// then one member's message as an example (members differ only in
// the source they name).
pub fn message(
    alloc: std.mem.Allocator,
    idx: *const common.Index,
    ordered: []const rule.finding.Finding,
    g: Group,
) error{OutOfMemory}![]const u8 {
    const first = try common.displayMessage(alloc, idx, ordered[g.example()].message);
    if (g.members.len == 1) return first;
    const dst = try signalText(alloc, g.dst);
    if (try sourcesText(alloc, g)) |srcs| {
        return std.fmt.allocPrint(alloc, "{s}: {d} findings from {s}. e.g. {s}", .{ dst, g.members.len, srcs, first });
    }
    return std.fmt.allocPrint(alloc, "{s}: {d} findings. e.g. {s}", .{ dst, g.members.len, first });
}

// Distinct waiver IDs across a group's members, first-seen order.
pub fn waiverIds(alloc: std.mem.Allocator, ordered: []const rule.finding.Finding, g: Group) error{OutOfMemory}![]const []const u8 {
    var seen = std.StringHashMapUnmanaged(void).empty;
    var ids = std.ArrayListUnmanaged([]const u8).empty;
    for (g.members) |m| {
        const w = ordered[m].waiver orelse continue;
        if ((try seen.getOrPut(alloc, w.id)).found_existing) continue;
        try ids.append(alloc, w.id);
    }
    return ids.items;
}

pub fn signalText(alloc: std.mem.Allocator, s: Signal) error{OutOfMemory}![]const u8 {
    var aw = std.Io.Writer.Allocating.init(alloc);
    writeSignal(&aw.writer, s) catch return error.OutOfMemory;
    return aw.written();
}

// The sources clause readers see: the first few signals, then how
// many more. Null when no member named a driver.
pub fn sourcesText(alloc: std.mem.Allocator, g: Group) error{OutOfMemory}!?[]const u8 {
    if (g.sources.len == 0) return null;
    var aw = std.Io.Writer.Allocating.init(alloc);
    const w = &aw.writer;
    const shown = @min(g.sources.len, shown_sources);
    for (g.sources[0..shown], 0..) |s, k| {
        if (k > 0) w.writeAll(", ") catch return error.OutOfMemory;
        writeSignal(w, s.signal) catch return error.OutOfMemory;
    }
    if (shown < g.sources.len) w.print(" and {d} more", .{g.sources.len - shown}) catch return error.OutOfMemory;
    return aw.written();
}
