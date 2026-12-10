//! Array filters. Following Liquid's `InputIterator`, most of them accept any input:
//! nested arrays are flattened, and a hash or scalar acts as a one-item array.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = @import("../value.zig").Value;
const common = @import("common.zig");
const math = @import("math.zig");
const FilterError = common.FilterError;
const toStr = common.toStr;

const nil: Value = .{ .nil = {} };

/// Join items with `glue` (default " ")
pub fn join(allocator: Allocator, input: Value, glue_value: ?Value) FilterError!Value {
    const glue = if (glue_value) |g| try toStr(allocator, g) else " ";
    var out = std.ArrayList(u8).empty;
    for (try common.inputList(allocator, input), 0..) |item, i| {
        if (i > 0) try out.appendSlice(allocator, glue);
        try out.appendSlice(allocator, try toStr(allocator, item));
    }
    return .{ .string = try out.toOwnedSlice(allocator) };
}

/// First item of an array, first character of a string, or first [key, value] of a hash.
pub fn first(allocator: Allocator, input: Value) FilterError!Value {
    switch (input) {
        .array => |arr| return if (arr.len > 0) arr[0] else nil,
        .string => |s| return .{ .string = if (s.len > 0) s[0..common.utf8CharLen(s, 0)] else "" },
        .object => |obj| {
            var it = obj.iterator();
            const entry = it.next() orelse return nil;
            const pair = try allocator.alloc(Value, 2);
            pair[0] = .{ .string = entry.key_ptr.* };
            pair[1] = entry.value_ptr.*;
            return .{ .array = pair };
        },
        else => return nil,
    }
}

/// Last item of an array or last character of a string.
pub fn last(input: Value) Value {
    switch (input) {
        .array => |arr| return if (arr.len > 0) arr[arr.len - 1] else nil,
        .string => |s| {
            if (s.len == 0) return .{ .string = "" };
            // Step back to the start of the last UTF-8 character.
            var i = s.len - 1;
            while (i > 0 and s[i] & 0xC0 == 0x80) i -= 1;
            return .{ .string = s[i..] };
        },
        else => return nil,
    }
}

/// Reverse the (flattened) items
pub fn reverse(allocator: Allocator, input: Value) FilterError!Value {
    const items = try common.inputList(allocator, input);
    const out = try allocator.alloc(Value, items.len);
    for (items, 0..) |item, i| out[items.len - 1 - i] = item;
    return .{ .array = out };
}

/// Concatenate another array onto the (flattened) input
pub fn concat(allocator: Allocator, input: Value, other: Value) FilterError!Value {
    if (other != .array) return error.ConcatRequiresArray;
    const items = try common.inputList(allocator, input);
    return .{ .array = try std.mem.concat(allocator, Value, &.{ items, other.array }) };
}

const SortContext = struct {
    keys: []const Value,
    natural: bool,
    incompatible: bool = false,

    fn lessThan(ctx: *SortContext, a: usize, b: usize) bool {
        const x = ctx.keys[a];
        const y = ctx.keys[b];
        // nil sorts after everything else.
        if (x == .nil or y == .nil) return x != .nil and y == .nil;
        if (ctx.natural) return caseCompare(ctx.keys[a], ctx.keys[b]) == .lt;
        const ord = x.compare(y) orelse {
            ctx.incompatible = true;
            return false;
        };
        return ord == .lt;
    }
};

/// Ruby's `a.to_s.casecmp(b.to_s)` for the values `sort_natural` compares.
fn caseCompare(a: Value, b: Value) std.math.Order {
    var buf_a: [64]u8 = undefined;
    var buf_b: [64]u8 = undefined;
    const sa = scalarString(a, &buf_a);
    const sb = scalarString(b, &buf_b);
    for (sa[0..@min(sa.len, sb.len)], sb[0..@min(sa.len, sb.len)]) |ca, cb| {
        const ord = std.math.order(std.ascii.toLower(ca), std.ascii.toLower(cb));
        if (ord != .eq) return ord;
    }
    return std.math.order(sa.len, sb.len);
}

fn scalarString(v: Value, buf: []u8) []const u8 {
    if (v == .string) return v.string;
    var w: std.Io.Writer = .fixed(buf);
    v.writeString(&w) catch {};
    return w.buffered();
}

fn sortImpl(allocator: Allocator, input: Value, property: ?Value, natural: bool) FilterError!Value {
    const items = try common.inputList(allocator, input);
    if (items.len == 0) return .{ .array = &.{} };

    const keys = try allocator.alloc(Value, items.len);
    for (items, 0..) |item, i| {
        if (property) |p| {
            // Sorting by a property needs every item to support `[]`.
            keys[i] = (try common.lookupProperty(allocator, item, p)) orelse return nil;
        } else {
            keys[i] = item;
        }
    }

    const order = try allocator.alloc(usize, items.len);
    for (order, 0..) |*o, i| o.* = i;
    var ctx: SortContext = .{ .keys = keys, .natural = natural };
    std.sort.block(usize, order, &ctx, SortContext.lessThan);
    if (ctx.incompatible) return error.IncompatibleSort;

    const out = try allocator.alloc(Value, items.len);
    for (order, 0..) |idx, i| out[i] = items[idx];
    return .{ .array = out };
}

/// Sort items (or items by a property); nil sorts last; mixing types is an error.
pub fn sort(allocator: Allocator, input: Value, property: ?Value) FilterError!Value {
    return sortImpl(allocator, input, property, false);
}

/// Case-insensitive sort; nil sorts last.
pub fn sort_natural(allocator: Allocator, input: Value, property: ?Value) FilterError!Value {
    return sortImpl(allocator, input, property, true);
}

/// Ruby `eql?`: like `equals`, but 1 and 1.0 differ.
fn strictEql(a: Value, b: Value) bool {
    if (@as(std.meta.Tag(Value), a) != @as(std.meta.Tag(Value), b)) return false;
    return switch (a) {
        .array => |x| blk: {
            if (x.len != b.array.len) break :blk false;
            for (x, b.array) |p, q| if (!strictEql(p, q)) break :blk false;
            break :blk true;
        },
        else => a.equals(b),
    };
}

/// Remove duplicates (by value, or by a property). nil when an item doesn't support `[]`.
pub fn uniq(allocator: Allocator, input: Value, property: ?Value) FilterError!Value {
    const items = try common.inputList(allocator, input);
    var out = std.ArrayList(Value).empty;
    var seen = std.ArrayList(Value).empty;
    for (items) |item| {
        const key = if (property) |p| (try common.lookupProperty(allocator, item, p)) orelse return nil else item;
        for (seen.items) |s| {
            if (strictEql(s, key)) break;
        } else {
            try seen.append(allocator, key);
            try out.append(allocator, item);
        }
    }
    return .{ .array = try out.toOwnedSlice(allocator) };
}

/// Remove nil items (or items whose property is nil). nil when an item doesn't support `[]`.
pub fn compact(allocator: Allocator, input: Value, property: ?Value) FilterError!Value {
    const items = try common.inputList(allocator, input);
    var out = std.ArrayList(Value).empty;
    for (items) |item| {
        const key = if (property) |p| (try common.lookupProperty(allocator, item, p)) orelse return nil else item;
        if (key != .nil) try out.append(allocator, item);
    }
    return .{ .array = try out.toOwnedSlice(allocator) };
}

/// Each item's property (nil for items that don't support `[]`).
pub fn map(allocator: Allocator, input: Value, property: Value) FilterError!Value {
    const items = try common.inputList(allocator, input);
    const out = try allocator.alloc(Value, items.len);
    const to_liquid = property == .string and std.mem.eql(u8, property.string, "to_liquid");
    for (items, 0..) |item, i| {
        out[i] = if (to_liquid) item else (try common.lookupProperty(allocator, item, property)) orelse nil;
    }
    return .{ .array = out };
}

/// Sum the items (or their property), with Liquid's number coercion.
pub fn sum(allocator: Allocator, input: Value, property: ?Value) FilterError!Value {
    const items = try common.inputList(allocator, input);
    var values = std.ArrayList(Value).empty;
    for (items) |item| {
        if (property) |p| {
            try values.append(allocator, (try common.lookupProperty(allocator, item, p)) orelse common.int(0));
        } else {
            try values.append(allocator, item);
        }
    }
    var total: Value = common.int(0);
    for (try common.inputList(allocator, .{ .array = values.items })) |v| {
        total = try math.plus(total, v);
    }
    return total;
}

const Match = enum { select, reject, any, find, find_index };

/// Shared by where/reject/has/find/find_index (Liquid's `filter_array`). An item
/// matches when its property is truthy or, with a target, equals the target.
fn filterArray(allocator: Allocator, input: Value, property: Value, target: ?Value, mode: Match) FilterError!Value {
    const items = try common.inputList(allocator, input);
    var out = std.ArrayList(Value).empty;
    for (items, 0..) |item, i| {
        const prop = (try common.lookupProperty(allocator, item, property)) orelse return nil;
        const matches = if (target) |t| (if (t == .nil) prop.isTruthy() else prop.equals(t)) else prop.isTruthy();
        switch (mode) {
            .select => if (matches) try out.append(allocator, item),
            .reject => if (!matches) try out.append(allocator, item),
            .any => if (matches) return .{ .bool = true },
            .find => if (matches) return item,
            .find_index => if (matches) return common.int(i),
        }
    }
    return switch (mode) {
        .select, .reject => .{ .array = try out.toOwnedSlice(allocator) },
        .any => .{ .bool = false },
        .find, .find_index => nil,
    };
}

/// Items whose property is truthy, or equals `target`.
pub fn where(allocator: Allocator, input: Value, property: Value, target: ?Value) FilterError!Value {
    return filterArray(allocator, input, property, target, .select);
}

/// Items whose property is falsy, or doesn't equal `target`.
pub fn reject(allocator: Allocator, input: Value, property: Value, target: ?Value) FilterError!Value {
    return filterArray(allocator, input, property, target, .reject);
}

/// Whether any item matches (see `where`).
pub fn has(allocator: Allocator, input: Value, property: Value, target: ?Value) FilterError!Value {
    return filterArray(allocator, input, property, target, .any);
}

/// The first matching item (see `where`), or nil.
pub fn find(allocator: Allocator, input: Value, property: Value, target: ?Value) FilterError!Value {
    return filterArray(allocator, input, property, target, .find);
}

/// The index of the first matching item (see `where`), or nil.
pub fn find_index(allocator: Allocator, input: Value, property: Value, target: ?Value) FilterError!Value {
    return filterArray(allocator, input, property, target, .find_index);
}

/// Group array items by a property value (Jekyll's `group_by`).
/// Returns an array of `{"name" => ..., "items" => [...]}` hashes, in order of first appearance.
pub fn group_by(allocator: Allocator, input: Value, property: Value) FilterError!Value {
    const items = try common.inputList(allocator, input);
    var groups: std.array_hash_map.String(std.ArrayList(Value)) = .empty;
    for (items) |item| {
        if (item != .object) continue;
        const prop = (try common.lookupProperty(allocator, item, property)) orelse continue;
        const key = try toStr(allocator, prop);
        const gop = try groups.getOrPut(allocator, key);
        if (!gop.found_existing) gop.value_ptr.* = .empty;
        try gop.value_ptr.append(allocator, item);
    }

    const out = try allocator.alloc(Value, groups.count());
    for (groups.keys(), groups.values(), 0..) |key, *members, i| {
        var group = Value.Object.init(allocator);
        try group.put("name", .{ .string = key });
        try group.put("items", .{ .array = try members.toOwnedSlice(allocator) });
        out[i] = .{ .object = group };
    }
    return .{ .array = out };
}

// Tests
const testing = std.testing;

fn expectOutput(expected: []const u8, result: FilterError!Value) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const v = try result;
    const s = try v.toString(arena.allocator());
    try testing.expectEqualStrings(expected, s);
}

fn makeObject(a: Allocator, key: []const u8, v: Value) !Value {
    var o = Value.Object.init(a);
    try o.put(key, v);
    return .{ .object = o };
}

test "join, first, last, reverse" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const nums = [_]Value{ common.int(1), common.int(2), common.int(3) };
    try expectOutput("1 2 3", join(a, .{ .array = &nums }, null));
    try expectOutput("1-2-3", join(a, .{ .array = &nums }, common.str("-")));
    try expectOutput("true", join(a, .{ .bool = true }, null));
    try expectOutput("1", first(a, .{ .array = &nums }));
    try expectOutput("3", last(.{ .array = &nums }));
    try expectOutput("[3, 2, 1]", reverse(a, .{ .array = &nums }));
}

test "sort and sort_natural" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const words = [_]Value{ common.str("b"), common.str("A"), nil, common.str("c") };
    try expectOutput("[\"A\", \"b\", \"c\", nil]", sort(a, .{ .array = &words }, null));
    const mixed = [_]Value{ common.str("b"), common.str("a"), common.str("C") };
    try expectOutput("[\"a\", \"b\", \"C\"]", sort_natural(a, .{ .array = &mixed }, null));
    const bad = [_]Value{ common.str("b"), common.int(1) };
    try testing.expectError(error.IncompatibleSort, sort(a, .{ .array = &bad }, null));
}

test "uniq, compact, map, sum, where" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dupes = [_]Value{ common.int(1), common.int(1), .{ .float = 1.0 }, nil, common.str("1") };
    try expectOutput("[1, 1.0, nil, \"1\"]", uniq(a, .{ .array = &dupes }, null));
    try expectOutput("[1, 1, 1.0, \"1\"]", compact(a, .{ .array = &dupes }, null));

    const people = [_]Value{
        try makeObject(a, "name", common.str("x")),
        try makeObject(a, "age", common.int(3)),
        try makeObject(a, "name", common.str("y")),
    };
    try expectOutput("[\"x\", nil, \"y\"]", map(a, .{ .array = &people }, common.str("name")));
    try expectOutput("[{\"name\"=>\"y\"}]", where(a, .{ .array = &people }, common.str("name"), common.str("y")));
    try expectOutput("true", has(a, .{ .array = &people }, common.str("age"), null));
    try expectOutput("1", find_index(a, .{ .array = &people }, common.str("age"), null));

    const amounts = [_]Value{ .{ .float = 0.1 }, common.str("0.2"), .{ .float = -0.3 }, common.str("x") };
    try expectOutput("0.0", sum(a, .{ .array = &amounts }, null));
    try expectOutput("3", sum(a, .{ .array = &people }, common.str("age")));
}
