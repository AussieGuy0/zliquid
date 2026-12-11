const std = @import("std");
const Allocator = std.mem.Allocator;
const Expression = @import("../ast.zig").Expression;
const value_mod = @import("../value.zig");
const Value = value_mod.Value;

/// `{% tablerow item in collection cols:2 limit:3 offset:1 %}...{% endtablerow %}`
pub fn TableRow(comptime NodeType: type) type {
    return struct {
        variable_name: []const u8,
        collection: Expression,
        cols: ?Expression = null,
        limit: ?Expression = null,
        offset: ?Expression = null,
        body_nodes: []NodeType,
        /// Source line, for error messages.
        line: u32 = 0,
        /// Source column (1-based; 0 when not known).
        column: u32 = 0,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            allocator.free(self.variable_name);
            self.collection.deinit(allocator);
            inline for (.{ self.cols, self.limit, self.offset }) |attr| {
                if (attr) |e| e.deinit(allocator);
            }
            for (self.body_nodes) |node| {
                var n = node;
                n.deinit(allocator);
            }
            allocator.free(self.body_nodes);
        }
    };
}

/// Ruby's `to_i`, as tablerow applies it to its attributes: nil is 0, strings
/// parse a leading integer, and values without `to_i` are an error.
pub fn attributeInteger(v: Value) error{InvalidInteger}!i64 {
    return switch (v) {
        .nil => 0,
        .integer => |n| n,
        .float => |f| if (std.math.isNan(f))
            error.InvalidInteger
        else
            @intFromFloat(std.math.clamp(@trunc(f), -9.2e18, 9.2e18)),
        .string => |s| value_mod.rubyToI(s),
        else => error.InvalidInteger,
    };
}

/// The `tablerowloop` object for the current cell.
pub const TablerowloopVar = struct {
    length: usize,
    cols: i64,
    index: usize = 0,
    row: i64 = 1,
    col: i64 = 1,

    pub fn colLast(self: TablerowloopVar) bool {
        return self.col == self.cols;
    }

    pub fn isLast(self: TablerowloopVar) bool {
        return self.index + 1 == self.length;
    }

    pub fn increment(self: *TablerowloopVar) void {
        self.index += 1;
        if (self.col == self.cols) {
            self.col = 1;
            self.row += 1;
        } else {
            self.col += 1;
        }
    }

    pub fn toValue(self: TablerowloopVar, allocator: Allocator) !Value {
        var obj = Value.Object.init(allocator);
        const len: i64 = @intCast(self.length);
        const idx: i64 = @intCast(self.index);
        try obj.put("length", .{ .integer = len });
        try obj.put("col", .{ .integer = self.col });
        try obj.put("row", .{ .integer = self.row });
        try obj.put("index", .{ .integer = idx + 1 });
        try obj.put("index0", .{ .integer = idx });
        try obj.put("col0", .{ .integer = self.col - 1 });
        try obj.put("rindex", .{ .integer = len - idx });
        try obj.put("rindex0", .{ .integer = len - idx - 1 });
        try obj.put("first", .{ .bool = idx == 0 });
        try obj.put("last", .{ .bool = self.isLast() });
        try obj.put("col_first", .{ .bool = self.col == 1 });
        try obj.put("col_last", .{ .bool = self.colLast() });
        return .{ .object = obj };
    }
};

const testing = std.testing;

test "TablerowloopVar - wraps columns into rows" {
    var loop = TablerowloopVar{ .length = 5, .cols = 2 };
    try testing.expect(!loop.colLast());
    loop.increment();
    try testing.expect(loop.colLast());
    loop.increment();
    try testing.expectEqual(@as(i64, 2), loop.row);
    try testing.expectEqual(@as(i64, 1), loop.col);
}

test "attributeInteger - Ruby to_i" {
    try testing.expectEqual(@as(i64, 0), try attributeInteger(.nil));
    try testing.expectEqual(@as(i64, 3), try attributeInteger(.{ .string = "3abc" }));
    try testing.expectEqual(@as(i64, 2), try attributeInteger(.{ .float = 2.9 }));
    try testing.expectError(error.InvalidInteger, attributeInteger(.{ .bool = true }));
}
