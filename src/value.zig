const std = @import("std");
const Allocator = std.mem.Allocator;

/// Represents a Liquid value - can be nil, bool, number, string, array, or object
pub const Value = union(enum) {
    nil,
    bool: bool,
    number: f64,
    string: []const u8,
    array: []const Value,
    object: std.StringHashMap(Value),

    /// Convert value to boolean following Liquid truthiness rules:
    /// - false and nil are falsy
    /// - everything else is truthy
    pub fn toBool(self: Value) bool {
        return switch (self) {
            .nil => false,
            .bool => |b| b,
            .number, .string, .array, .object => true,
        };
    }

    /// Convert value to string representation
    /// Allocates memory that caller must free
    pub fn toString(self: Value, allocator: Allocator) ![]u8 {
        return switch (self) {
            .nil => try allocator.dupe(u8, ""),
            .bool => |b| try allocator.dupe(u8, if (b) "true" else "false"),
            .number => |n| blk: {
                // Format number, removing trailing .0 for whole numbers
                const max_safe_int: f64 = 9007199254740992.0; // 2^53
                if (@floor(n) == n and n >= -max_safe_int and n <= max_safe_int) {
                    // Integer representation
                    break :blk try std.fmt.allocPrint(allocator, "{d}", .{@as(i64, @intFromFloat(n))});
                } else {
                    // Float representation
                    break :blk try std.fmt.allocPrint(allocator, "{d}", .{n});
                }
            },
            .string => |s| try allocator.dupe(u8, s),
            .array => |arr| blk: {
                // Concatenate all array elements
                // First calculate total length
                var total_len: usize = 0;
                var temp_strs = try allocator.alloc([]u8, arr.len);
                defer {
                    for (temp_strs) |s| allocator.free(s);
                    allocator.free(temp_strs);
                }

                for (arr, 0..) |item, i| {
                    temp_strs[i] = try item.toString(allocator);
                    total_len += temp_strs[i].len;
                }

                // Allocate and concatenate
                var result = try allocator.alloc(u8, total_len);
                var pos: usize = 0;
                for (temp_strs) |s| {
                    @memcpy(result[pos..][0..s.len], s);
                    pos += s.len;
                }

                break :blk result;
            },
            .object => |obj| blk: {
                // Render object in Ruby inspect format: {"key"=>value}
                var result = std.ArrayListUnmanaged(u8){};
                defer result.deinit(allocator);

                try result.append(allocator, '{');
                var first_entry = true;
                var it = obj.iterator();
                while (it.next()) |entry| {
                    if (!first_entry) {
                        try result.appendSlice(allocator, ", ");
                    }
                    first_entry = false;

                    // Key with quotes
                    try result.append(allocator, '"');
                    try result.appendSlice(allocator, entry.key_ptr.*);
                    try result.appendSlice(allocator, "\"=>");

                    // Value
                    const val_str = try entry.value_ptr.*.toString(allocator);
                    defer allocator.free(val_str);
                    try result.appendSlice(allocator, val_str);
                }
                try result.append(allocator, '}');

                break :blk try result.toOwnedSlice(allocator);
            },
        };
    }

    /// Convert value to number
    pub fn toNumber(self: Value) !f64 {
        return switch (self) {
            .nil => 0.0,
            .bool => |b| if (b) 1.0 else 0.0,
            .number => |n| n,
            .string => |s| std.fmt.parseFloat(f64, s) catch 0.0,
            .array => 0.0,
            .object => 0.0,
        };
    }

    /// Check if value is "blank" (nil, empty string, or empty array)
    pub fn isBlank(self: Value) bool {
        return switch (self) {
            .nil => true,
            .string => |s| s.len == 0,
            .array => |arr| arr.len == 0,
            else => false,
        };
    }

    /// Check if value is truthy (in Liquid, only false and nil are falsy)
    pub fn isTruthy(self: Value) bool {
        return switch (self) {
            .nil => false,
            .bool => |b| b,
            else => true,
        };
    }

    /// Check if value is "empty" (nil, false, empty string, or empty array)
    pub fn isEmpty(self: Value) bool {
        return switch (self) {
            .nil => true,
            .bool => |b| !b,
            .string => |s| s.len == 0,
            .array => |arr| arr.len == 0,
            else => false,
        };
    }

    /// Get size of value (string length, array length, or 0)
    pub fn size(self: Value) usize {
        return switch (self) {
            .string => |s| s.len,
            .array => |arr| arr.len,
            .object => |obj| obj.count(),
            else => 0,
        };
    }

    /// Deep equality comparison
    pub fn equals(self: Value, other: Value) bool {
        if (@as(std.meta.Tag(Value), self) != @as(std.meta.Tag(Value), other)) {
            return false;
        }

        return switch (self) {
            .nil => true,
            .bool => |a| a == other.bool,
            .number => |a| a == other.number,
            .string => |a| std.mem.eql(u8, a, other.string),
            .array => |a| blk: {
                const b = other.array;
                if (a.len != b.len) break :blk false;
                for (a, b) |item_a, item_b| {
                    if (!item_a.equals(item_b)) break :blk false;
                }
                break :blk true;
            },
            .object => false, // Object equality is complex, punt for now
        };
    }

    /// Clone a value using the provided allocator
    pub fn clone(self: Value, allocator: Allocator) !Value {
        return switch (self) {
            .nil => .nil,
            .bool => |b| .{ .bool = b },
            .number => |n| .{ .number = n },
            .string => |s| .{ .string = try allocator.dupe(u8, s) },
            .array => |arr| blk: {
                var new_arr = try allocator.alloc(Value, arr.len);
                for (arr, 0..) |item, i| {
                    new_arr[i] = try item.clone(allocator);
                }
                break :blk .{ .array = new_arr };
            },
            .object => |obj| blk: {
                var new_obj = std.StringHashMap(Value).init(allocator);
                var it = obj.iterator();
                while (it.next()) |entry| {
                    const key = try allocator.dupe(u8, entry.key_ptr.*);
                    const value = try entry.value_ptr.*.clone(allocator);
                    try new_obj.put(key, value);
                }
                break :blk .{ .object = new_obj };
            },
        };
    }

    /// Free memory associated with this value (for strings, arrays, objects)
    pub fn deinit(self: Value, allocator: Allocator) void {
        switch (self) {
            .string => |s| allocator.free(s),
            .array => |arr| {
                // Recursively deinit each array element
                for (arr) |item| {
                    var val = item;
                    val.deinit(allocator);
                }
                allocator.free(arr);
            },
            .object => |obj| {
                // Note: obj is a copy, can't mutate it directly
                // For proper cleanup, use deinitObject helper
                _ = obj;
            },
            else => {},
        }
    }

    /// Helper to properly deinit an object value
    pub fn deinitObject(obj: *std.StringHashMap(Value), allocator: Allocator) void {
        var it = obj.iterator();
        while (it.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            entry.value_ptr.*.deinit(allocator);
        }
        obj.deinit();
    }
};

// Tests
const testing = std.testing;

const nil_value = Value{ .nil = {} };

test "Value.toBool - truthiness" {
    try testing.expectEqual(false, nil_value.toBool());
    try testing.expectEqual(false, (Value{ .bool = false }).toBool());
    try testing.expectEqual(true, (Value{ .bool = true }).toBool());
    try testing.expectEqual(true, (Value{ .number = 0 }).toBool());
    try testing.expectEqual(true, (Value{ .string = "" }).toBool());
    try testing.expectEqual(true, (Value{ .string = "hello" }).toBool());
}

test "Value.toString - basic types" {
    const allocator = testing.allocator;

    const nil_str = try nil_value.toString(allocator);
    defer allocator.free(nil_str);
    try testing.expectEqualStrings("", nil_str);

    const true_str = try (Value{ .bool = true }).toString(allocator);
    defer allocator.free(true_str);
    try testing.expectEqualStrings("true", true_str);

    const false_str = try (Value{ .bool = false }).toString(allocator);
    defer allocator.free(false_str);
    try testing.expectEqualStrings("false", false_str);

    const int_str = try (Value{ .number = 42 }).toString(allocator);
    defer allocator.free(int_str);
    try testing.expectEqualStrings("42", int_str);

    const float_str = try (Value{ .number = 3.14 }).toString(allocator);
    defer allocator.free(float_str);
    try testing.expect(std.mem.startsWith(u8, float_str, "3.14"));

    const string_str = try (Value{ .string = "hello" }).toString(allocator);
    defer allocator.free(string_str);
    try testing.expectEqualStrings("hello", string_str);
}

test "Value.toString - array concatenation" {
    const allocator = testing.allocator;

    const items = [_]Value{
        .{ .string = "a" },
        .{ .string = "b" },
        .{ .string = "c" },
    };
    const arr_val = Value{ .array = &items };

    const result = try arr_val.toString(allocator);
    defer allocator.free(result);
    try testing.expectEqualStrings("abc", result);
}

test "Value.toNumber - conversions" {
    try testing.expectEqual(@as(f64, 0.0), try nil_value.toNumber());
    try testing.expectEqual(@as(f64, 1.0), try (Value{ .bool = true }).toNumber());
    try testing.expectEqual(@as(f64, 0.0), try (Value{ .bool = false }).toNumber());
    try testing.expectEqual(@as(f64, 42.0), try (Value{ .number = 42 }).toNumber());
    try testing.expectEqual(@as(f64, 42.0), try (Value{ .string = "42" }).toNumber());
    try testing.expectEqual(@as(f64, 0.0), try (Value{ .string = "invalid" }).toNumber());
}

test "Value.isBlank and isEmpty" {
    try testing.expect(nil_value.isBlank());
    try testing.expect((Value{ .string = "" }).isBlank());
    try testing.expect(!(Value{ .string = "  " }).isBlank()); // Whitespace is not blank

    const empty_arr: []const Value = &[_]Value{};
    try testing.expect((Value{ .array = empty_arr }).isBlank());

    try testing.expect(nil_value.isEmpty());
    try testing.expect((Value{ .bool = false }).isEmpty());
    try testing.expect(!(Value{ .bool = true }).isEmpty());
}

test "Value.size" {
    try testing.expectEqual(@as(usize, 0), nil_value.size());
    try testing.expectEqual(@as(usize, 5), (Value{ .string = "hello" }).size());

    const items = [_]Value{nil_value} ** 3;
    try testing.expectEqual(@as(usize, 3), (Value{ .array = &items }).size());
}

test "Value.equals" {
    try testing.expect(nil_value.equals(nil_value));
    try testing.expect((Value{ .bool = true }).equals(Value{ .bool = true }));
    try testing.expect(!(Value{ .bool = true }).equals(Value{ .bool = false }));
    try testing.expect((Value{ .number = 42 }).equals(Value{ .number = 42 }));
    try testing.expect(!(Value{ .number = 42 }).equals(Value{ .number = 43 }));
    try testing.expect((Value{ .string = "hello" }).equals(Value{ .string = "hello" }));
    try testing.expect(!(Value{ .string = "hello" }).equals(Value{ .string = "world" }));
}

test "Value.clone and deinit" {
    const allocator = testing.allocator;

    var original = Value{ .string = "hello" };
    const str_copy = try allocator.dupe(u8, "hello");
    original.string = str_copy;

    var cloned = try original.clone(allocator);
    defer cloned.deinit(allocator);

    // Verify clone is equal but separate
    try testing.expect(original.equals(cloned));
    try testing.expect(original.string.ptr != cloned.string.ptr);

    // Clean up original
    allocator.free(str_copy);
}
