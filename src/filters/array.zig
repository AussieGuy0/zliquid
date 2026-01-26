const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = @import("../value.zig").Value;
const Context = @import("../context.zig").Context;
const Parser = @import("../parser.zig").Parser;
const Expression = @import("../ast.zig").Expression;

/// Join array elements into a string with separator
pub fn join(allocator: Allocator, value: Value, separator: []const u8) !Value {
    if (value != .array) {
        return Value{ .string = try allocator.dupe(u8, "") };
    }

    const arr = value.array;
    if (arr.len == 0) {
        return Value{ .string = try allocator.dupe(u8, "") };
    }

    // Convert all elements to strings
    var parts = try allocator.alloc([]u8, arr.len);
    defer {
        for (parts) |part| allocator.free(part);
        allocator.free(parts);
    }

    for (arr, 0..) |item, i| {
        parts[i] = try item.toString(allocator);
    }

    // Calculate total length
    var total_len: usize = 0;
    for (parts) |part| {
        total_len += part.len;
    }
    if (arr.len > 1) {
        total_len += separator.len * (arr.len - 1);
    }

    // Build result
    var result = try allocator.alloc(u8, total_len);
    var pos: usize = 0;

    for (parts, 0..) |part, i| {
        @memcpy(result[pos..][0..part.len], part);
        pos += part.len;

        if (i < parts.len - 1) {
            @memcpy(result[pos..][0..separator.len], separator);
            pos += separator.len;
        }
    }

    return Value{ .string = result };
}

/// Reverse an array
pub fn reverse(allocator: Allocator, value: Value) !Value {
    if (value != .array) {
        return try value.clone(allocator);
    }

    const arr = value.array;
    var reversed = try allocator.alloc(Value, arr.len);

    for (arr, 0..) |item, i| {
        reversed[arr.len - 1 - i] = try item.clone(allocator);
    }

    return Value{ .array = reversed };
}

/// Sort an array (numbers ascending, strings alphabetically)
/// If property is provided, sorts objects by that property
pub fn sort(allocator: Allocator, value: Value, property: ?[]const u8) !Value {
    if (value != .array) {
        return try value.clone(allocator);
    }

    const arr = value.array;
    if (arr.len == 0) {
        return Value{ .array = try allocator.alloc(Value, 0) };
    }

    // Clone the array
    var sorted = try allocator.alloc(Value, arr.len);
    for (arr, 0..) |item, i| {
        sorted[i] = try item.clone(allocator);
    }

    // Simple bubble sort (good enough for MVP)
    var i: usize = 0;
    while (i < sorted.len) : (i += 1) {
        var j: usize = 0;
        while (j < sorted.len - 1 - i) : (j += 1) {
            const should_swap = blk: {
                // Get values to compare
                const val_j = if (property) |prop|
                    if (sorted[j] == .object) sorted[j].object.get(prop) orelse sorted[j] else sorted[j]
                else
                    sorted[j];

                const val_j_next = if (property) |prop|
                    if (sorted[j + 1] == .object) sorted[j + 1].object.get(prop) orelse sorted[j + 1] else sorted[j + 1]
                else
                    sorted[j + 1];

                // Compare based on type
                if (val_j == .number and val_j_next == .number) {
                    break :blk val_j.number > val_j_next.number;
                } else if (val_j == .string and val_j_next == .string) {
                    const cmp = std.mem.order(u8, val_j.string, val_j_next.string);
                    break :blk cmp == .gt;
                } else {
                    // Different types - don't swap
                    break :blk false;
                }
            };

            if (should_swap) {
                const temp = sorted[j];
                sorted[j] = sorted[j + 1];
                sorted[j + 1] = temp;
            }
        }
    }

    return Value{ .array = sorted };
}

/// Get the first element of an array, first character of a string, or first key+value of a hash
pub fn first(allocator: Allocator, value: Value) !Value {
    switch (value) {
        .array => |arr| {
            if (arr.len == 0) {
                return Value{ .nil = {} };
            }
            return try arr[0].clone(allocator);
        },
        .string => |s| {
            if (s.len == 0) {
                return Value{ .string = try allocator.dupe(u8, "") };
            }
            // Return first character
            return Value{ .string = try allocator.dupe(u8, s[0..1]) };
        },
        .object => |obj| {
            // For hash, return first key+value concatenated
            var it = obj.iterator();
            if (it.next()) |entry| {
                const key = entry.key_ptr.*;
                const val_str = try entry.value_ptr.*.toString(allocator);
                defer allocator.free(val_str);
                // Concatenate key and value
                const result = try allocator.alloc(u8, key.len + val_str.len);
                @memcpy(result[0..key.len], key);
                @memcpy(result[key.len..], val_str);
                return Value{ .string = result };
            }
            return Value{ .string = try allocator.dupe(u8, "") };
        },
        else => return Value{ .nil = {} },
    }
}

/// Get the last element of an array, last character of a string, or empty for hash
pub fn last(allocator: Allocator, value: Value) !Value {
    switch (value) {
        .array => |arr| {
            if (arr.len == 0) {
                return Value{ .nil = {} };
            }
            return try arr[arr.len - 1].clone(allocator);
        },
        .string => |s| {
            if (s.len == 0) {
                return Value{ .string = try allocator.dupe(u8, "") };
            }
            // Return last character
            return Value{ .string = try allocator.dupe(u8, s[s.len - 1 ..]) };
        },
        .object => {
            // For hash, return empty (Ruby quirk)
            return Value{ .string = try allocator.dupe(u8, "") };
        },
        else => return Value{ .nil = {} },
    }
}

/// Group array items by a property value
/// Returns array of objects with "name" and "items" keys
pub fn group_by(allocator: Allocator, value: Value, property: []const u8) !Value {
    if (value != .array) {
        return try value.clone(allocator);
    }

    const arr = value.array;
    if (arr.len == 0) {
        return Value{ .array = try allocator.alloc(Value, 0) };
    }

    // Use a hash map to collect groups
    var groups = std.StringHashMap(std.ArrayList(Value)).init(allocator);
    defer {
        var it = groups.iterator();
        while (it.next()) |entry| {
            entry.value_ptr.deinit(allocator);
            allocator.free(entry.key_ptr.*);
        }
        groups.deinit();
    }

    // Group items by property value
    for (arr) |item| {
        if (item != .object) continue;

        const prop_value = item.object.get(property) orelse continue;
        const key = try prop_value.toString(allocator);

        const gop = try groups.getOrPut(key);
        if (!gop.found_existing) {
            gop.value_ptr.* = std.ArrayList(Value){};
        } else {
            allocator.free(key);
        }

        try gop.value_ptr.append(allocator, try item.clone(allocator));
    }

    // Convert groups to array of {name, items} objects
    var result = try allocator.alloc(Value, groups.count());
    var it = groups.iterator();
    var idx: usize = 0;
    while (it.next()) |entry| : (idx += 1) {
        var group_obj = std.StringHashMap(Value).init(allocator);
        try group_obj.put("name", Value{ .string = try allocator.dupe(u8, entry.key_ptr.*) });

        const items = try entry.value_ptr.toOwnedSlice(allocator);
        try group_obj.put("items", Value{ .array = items });

        result[idx] = Value{ .object = group_obj };
    }

    return Value{ .array = result };
}

/// Map array elements to a property value
pub fn map(allocator: Allocator, value: Value, property: []const u8) !Value {
    if (value != .array) {
        return Value{ .array = try allocator.alloc(Value, 0) };
    }

    const arr = value.array;
    var result = try allocator.alloc(Value, arr.len);

    for (arr, 0..) |item, i| {
        if (item == .object) {
            if (item.object.get(property)) |prop_value| {
                result[i] = try prop_value.clone(allocator);
            } else {
                result[i] = Value{ .nil = {} };
            }
        } else {
            result[i] = Value{ .nil = {} };
        }
    }

    return Value{ .array = result };
}

/// Filter array to items where property matches value
pub fn where(allocator: Allocator, value: Value, property: []const u8, match_value: ?Value) !Value {
    if (value != .array) {
        return Value{ .array = try allocator.alloc(Value, 0) };
    }

    const arr = value.array;
    var result = std.ArrayListUnmanaged(Value){};

    for (arr) |item| {
        if (item != .object) continue;

        if (item.object.get(property)) |prop_value| {
            const matches = if (match_value) |mv|
                prop_value.equals(mv)
            else
                prop_value.isTruthy();

            if (matches) {
                try result.append(allocator, try item.clone(allocator));
            }
        }
    }

    return Value{ .array = try result.toOwnedSlice(allocator) };
}

/// Concatenate two arrays
pub fn concat(allocator: Allocator, value: Value, other: Value) !Value {
    const arr1 = if (value == .array) value.array else &[_]Value{};
    const arr2 = if (other == .array) other.array else &[_]Value{};

    var result = try allocator.alloc(Value, arr1.len + arr2.len);

    for (arr1, 0..) |item, i| {
        result[i] = try item.clone(allocator);
    }
    for (arr2, 0..) |item, i| {
        result[arr1.len + i] = try item.clone(allocator);
    }

    return Value{ .array = result };
}

/// Remove nil values from array
pub fn compact(allocator: Allocator, value: Value) !Value {
    if (value != .array) {
        return Value{ .array = try allocator.alloc(Value, 0) };
    }

    const arr = value.array;
    var result = std.ArrayListUnmanaged(Value){};

    for (arr) |item| {
        if (item != .nil) {
            try result.append(allocator, try item.clone(allocator));
        }
    }

    return Value{ .array = try result.toOwnedSlice(allocator) };
}

/// Remove duplicate values from array
pub fn uniq(allocator: Allocator, value: Value) !Value {
    if (value != .array) {
        return Value{ .array = try allocator.alloc(Value, 0) };
    }

    const arr = value.array;
    var result = std.ArrayListUnmanaged(Value){};

    for (arr) |item| {
        // Check if item already exists in result
        var found = false;
        for (result.items) |existing| {
            if (item.equals(existing)) {
                found = true;
                break;
            }
        }
        if (!found) {
            try result.append(allocator, try item.clone(allocator));
        }
    }

    return Value{ .array = try result.toOwnedSlice(allocator) };
}

/// Extract a slice from an array or string
pub fn slice(allocator: Allocator, value: Value, start: i64, length: ?usize) !Value {
    switch (value) {
        .array => |arr| {
            // Handle negative start index
            const actual_start: usize = if (start < 0)
                if (@as(usize, @intCast(-start)) > arr.len) 0 else arr.len - @as(usize, @intCast(-start))
            else
                @min(@as(usize, @intCast(start)), arr.len);

            const actual_length = if (length) |l| @min(l, arr.len - actual_start) else arr.len - actual_start;

            var result = try allocator.alloc(Value, actual_length);
            for (0..actual_length) |i| {
                result[i] = try arr[actual_start + i].clone(allocator);
            }
            return Value{ .array = result };
        },
        .string => |s| {
            // Handle negative start index
            const actual_start: usize = if (start < 0)
                if (@as(usize, @intCast(-start)) > s.len) 0 else s.len - @as(usize, @intCast(-start))
            else
                @min(@as(usize, @intCast(start)), s.len);

            const actual_length = if (length) |l| @min(l, s.len - actual_start) else s.len - actual_start;

            return Value{ .string = try allocator.dupe(u8, s[actual_start .. actual_start + actual_length]) };
        },
        else => return try value.clone(allocator),
    }
}
