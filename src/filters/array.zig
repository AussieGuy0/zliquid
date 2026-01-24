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
