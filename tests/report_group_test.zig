// SPDX-License-Identifier: Apache-2.0

const std = @import("std");
const group = @import("icarium").report.group;

fn shown(s: group.Signal) ![]const u8 {
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    errdefer aw.deinit();
    try group.writeSignal(&aw.writer, s);
    return aw.toOwnedSlice();
}

test "signal bits print as runs, most significant first" {
    const cases = [_]struct { bits: []const i64, want: []const u8 }{
        .{ .bits = &.{}, .want = "q" },
        .{ .bits = &.{3}, .want = "q[3]" },
        .{ .bits = &.{ 0, 1, 2, 3 }, .want = "q[3:0]" },
        .{ .bits = &.{ 0, 1, 3, 8, 9, 10, 11, 12, 13, 14, 15 }, .want = "q[15:8,3,1:0]" },
        .{ .bits = &.{ -2, -1, 0 }, .want = "q[0:-2]" },
    };
    for (cases) |c| {
        const out = try shown(.{ .base = "q", .bits = c.bits });
        defer std.testing.allocator.free(out);
        try std.testing.expectEqualStrings(c.want, out);
    }
}
