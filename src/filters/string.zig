const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = @import("../value.zig").Value;

/// Convert string to uppercase
pub fn upcase(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    const upper = try allocator.alloc(u8, str.len);
    for (str, 0..) |ch, i| {
        upper[i] = std.ascii.toUpper(ch);
    }

    return Value{ .string = upper };
}

/// Convert string to lowercase
pub fn downcase(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    const lower = try allocator.alloc(u8, str.len);
    for (str, 0..) |ch, i| {
        lower[i] = std.ascii.toLower(ch);
    }

    return Value{ .string = lower };
}

/// Capitalize first character of string
pub fn capitalize(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    if (str.len == 0) {
        return Value{ .string = try allocator.dupe(u8, "") };
    }

    const result = try allocator.alloc(u8, str.len);
    result[0] = std.ascii.toUpper(str[0]);
    for (str[1..], 0..) |ch, i| {
        result[i + 1] = std.ascii.toLower(ch);
    }

    return Value{ .string = result };
}

/// Get size/length of value
pub fn size(allocator: Allocator, value: Value) !Value {
    _ = allocator;

    const len = value.size();
    return Value{ .number = @as(f64, @floatFromInt(len)) };
}

/// Strip whitespace from both sides
pub fn strip(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    const trimmed = std.mem.trim(u8, str, " \t\r\n");
    return Value{ .string = try allocator.dupe(u8, trimmed) };
}

/// Strip whitespace from left side
pub fn lstrip(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    const trimmed = std.mem.trimLeft(u8, str, " \t\r\n");
    return Value{ .string = try allocator.dupe(u8, trimmed) };
}

/// Strip whitespace from right side
pub fn rstrip(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    const trimmed = std.mem.trimRight(u8, str, " \t\r\n");
    return Value{ .string = try allocator.dupe(u8, trimmed) };
}

/// Replace occurrences of a string
pub fn replace(allocator: Allocator, value: Value, from: []const u8, to: []const u8) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    // Count occurrences
    var count: usize = 0;
    var pos: usize = 0;
    while (pos < str.len) {
        if (std.mem.startsWith(u8, str[pos..], from)) {
            count += 1;
            pos += from.len;
        } else {
            pos += 1;
        }
    }

    // Allocate result
    const new_len = str.len - (count * from.len) + (count * to.len);
    const result = try allocator.alloc(u8, new_len);

    // Perform replacement
    var src_pos: usize = 0;
    var dst_pos: usize = 0;
    while (src_pos < str.len) {
        if (std.mem.startsWith(u8, str[src_pos..], from)) {
            @memcpy(result[dst_pos .. dst_pos + to.len], to);
            src_pos += from.len;
            dst_pos += to.len;
        } else {
            result[dst_pos] = str[src_pos];
            src_pos += 1;
            dst_pos += 1;
        }
    }

    return Value{ .string = result };
}

/// Split string into array
pub fn split(allocator: Allocator, value: Value, delimiter: []const u8) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var parts = std.ArrayListUnmanaged(Value){};

    var iter = std.mem.splitSequence(u8, str, delimiter);
    while (iter.next()) |part| {
        const part_copy = try allocator.dupe(u8, part);
        try parts.append(allocator, Value{ .string = part_copy });
    }

    return Value{ .array = try parts.toOwnedSlice(allocator) };
}

// Tests
const testing = std.testing;

test "upcase filter" {
    const str = try testing.allocator.dupe(u8, "hello");
    defer testing.allocator.free(str);

    const input = Value{ .string = str };
    var result = try upcase(testing.allocator, input);
    defer result.deinit(testing.allocator);

    try testing.expect(result == .string);
    try testing.expectEqualStrings("HELLO", result.string);
}

test "downcase filter" {
    const str = try testing.allocator.dupe(u8, "HELLO");
    defer testing.allocator.free(str);

    const input = Value{ .string = str };
    var result = try downcase(testing.allocator, input);
    defer result.deinit(testing.allocator);

    try testing.expect(result == .string);
    try testing.expectEqualStrings("hello", result.string);
}

test "capitalize filter" {
    const str = try testing.allocator.dupe(u8, "hello WORLD");
    defer testing.allocator.free(str);

    const input = Value{ .string = str };
    var result = try capitalize(testing.allocator, input);
    defer result.deinit(testing.allocator);

    try testing.expect(result == .string);
    try testing.expectEqualStrings("Hello world", result.string);
}

test "size filter" {
    const str = try testing.allocator.dupe(u8, "hello");
    defer testing.allocator.free(str);

    const input = Value{ .string = str };
    var result = try size(testing.allocator, input);
    defer result.deinit(testing.allocator);

    try testing.expect(result == .number);
    try testing.expectEqual(@as(f64, 5), result.number);
}

test "strip filter" {
    const str = try testing.allocator.dupe(u8, "  hello  ");
    defer testing.allocator.free(str);

    const input = Value{ .string = str };
    var result = try strip(testing.allocator, input);
    defer result.deinit(testing.allocator);

    try testing.expect(result == .string);
    try testing.expectEqualStrings("hello", result.string);
}

test "replace filter" {
    const str = try testing.allocator.dupe(u8, "hello world");
    defer testing.allocator.free(str);

    const input = Value{ .string = str };
    var result = try replace(testing.allocator, input, "world", "zig");
    defer result.deinit(testing.allocator);

    try testing.expect(result == .string);
    try testing.expectEqualStrings("hello zig", result.string);
}

test "split filter" {
    const str = try testing.allocator.dupe(u8, "a,b,c");
    defer testing.allocator.free(str);

    const input = Value{ .string = str };
    var result = try split(testing.allocator, input, ",");
    defer result.deinit(testing.allocator);

    try testing.expect(result == .array);
    try testing.expectEqual(@as(usize, 3), result.array.len);
    try testing.expectEqualStrings("a", result.array[0].string);
    try testing.expectEqualStrings("b", result.array[1].string);
    try testing.expectEqualStrings("c", result.array[2].string);
}
