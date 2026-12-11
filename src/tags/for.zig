const std = @import("std");
const Allocator = std.mem.Allocator;
const Expression = @import("../ast.zig").Expression;
const Value = @import("../value.zig").Value;

/// Where a `for` loop starts: at index 0, at an expression, or where the
/// previous loop with the same name stopped (`offset: continue`).
pub const Offset = union(enum) {
    none,
    @"continue",
    expr: Expression,
};

pub fn For(comptime NodeType: type) type {
    return struct {
        variable_name: []const u8,
        collection: Expression,
        /// `variable-collection`, the key for `offset: continue`.
        name: []const u8,
        limit: ?Expression = null,
        offset: Offset = .none,
        reversed: bool = false,
        body_nodes: []NodeType,
        else_nodes: ?[]NodeType,
        /// Source line, for error messages.
        line: u32 = 0,
        /// Source column (1-based; 0 when not known).
        column: u32 = 0,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            allocator.free(self.variable_name);
            allocator.free(self.name);
            self.collection.deinit(allocator);
            if (self.limit) |l| l.deinit(allocator);
            if (self.offset == .expr) self.offset.expr.deinit(allocator);

            for (self.body_nodes) |node| {
                var n = node;
                n.deinit(allocator);
            }
            allocator.free(self.body_nodes);

            if (self.else_nodes) |else_n| {
                for (else_n) |node| {
                    var n = node;
                    n.deinit(allocator);
                }
                allocator.free(else_n);
            }
        }
    };
}

/// The items Ruby's `each` yields for a loop over `value`: an array's items,
/// a hash's `[key, value]` pairs, or a non-empty string as one item. Other
/// values have no items.
pub fn collectionItems(allocator: Allocator, value: Value) ![]const Value {
    return switch (value) {
        .array => |arr| arr,
        .string => |s| if (s.len == 0) &.{} else try allocator.dupe(Value, &.{value}),
        .object => |obj| blk: {
            const pairs = try allocator.alloc(Value, obj.count());
            var it = obj.iterator();
            var n: usize = 0;
            while (it.next()) |entry| : (n += 1) {
                const pair = try allocator.alloc(Value, 2);
                pair[0] = .{ .string = entry.key_ptr.* };
                pair[1] = entry.value_ptr.*;
                pairs[n] = .{ .array = pair };
            }
            break :blk pairs;
        },
        // A collection drop's items; other drops have none.
        .drop => |drop| (try drop.items(allocator)) orelse &.{},
        else => &.{},
    };
}

/// The items with `from <= index < to` (Ruby's `slice_collection`). A string
/// is always its single item.
pub fn sliceItems(collection: Value, items: []const Value, from: i64, to: ?i64) []const Value {
    if (collection == .string) return items;
    const len: i64 = @intCast(items.len);
    const start: usize = @intCast(std.math.clamp(from, 0, len));
    const end: usize = @intCast(std.math.clamp(to orelse len, @as(i64, @intCast(start)), len));
    return items[start..end];
}

pub const ForloopVar = struct {
    index: usize, // 1-based
    index0: usize, // 0-based
    first: bool,
    last: bool,
    length: usize,
    rindex: usize, // reverse 1-based
    rindex0: usize, // reverse 0-based

    pub fn toValue(self: ForloopVar, allocator: Allocator) !Value {
        var obj = Value.Object.init(allocator);

        try obj.put("index", Value{ .integer = @intCast(self.index) });
        try obj.put("index0", Value{ .integer = @intCast(self.index0) });
        try obj.put("first", Value{ .bool = self.first });
        try obj.put("last", Value{ .bool = self.last });
        try obj.put("length", Value{ .integer = @intCast(self.length) });
        try obj.put("rindex", Value{ .integer = @intCast(self.rindex) });
        try obj.put("rindex0", Value{ .integer = @intCast(self.rindex0) });

        return Value{ .object = obj };
    }
};

const testing = std.testing;

test "sliceItems - Ruby slice_collection bounds" {
    const items = [_]Value{ .{ .integer = 1 }, .{ .integer = 2 }, .{ .integer = 3 } };
    const arr = Value{ .array = @constCast(&items) };
    try testing.expectEqual(@as(usize, 2), sliceItems(arr, &items, 1, null).len);
    try testing.expectEqual(@as(usize, 1), sliceItems(arr, &items, 1, 2).len);
    try testing.expectEqual(@as(usize, 0), sliceItems(arr, &items, 5, null).len);
    try testing.expectEqual(@as(usize, 2), sliceItems(arr, &items, -1, 2).len);
    try testing.expectEqual(@as(usize, 0), sliceItems(arr, &items, 2, 1).len);
}
