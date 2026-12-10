//! Helpers shared by the filter implementations, mirroring Liquid's `Utils` module.
//!
//! Filters allocate their results (and any scratch memory) from the allocator they
//! are given; during rendering that is the render arena, which frees everything at once.
const std = @import("std");
const Allocator = std.mem.Allocator;
const value_mod = @import("../value.zig");
const Value = value_mod.Value;

/// Errors a filter can raise: the known ones below, or an error from a
/// drop's callbacks.
pub const FilterError = anyerror;

/// The errors filters raise themselves. Each maps to a Liquid error message
/// in `template.errorMessage`.
pub const KnownFilterError = error{
    OutOfMemory,
    /// "divided by 0"
    ZeroDivision,
    /// Rounding NaN or Infinity to an integer.
    FloatDomain,
    /// "invalid integer": a numeric argument that isn't an integer.
    InvalidInteger,
    /// "invalid base64 provided to base64_decode"
    InvalidBase64,
    /// "invalid base64 provided to base64_url_safe_decode"
    InvalidUrlSafeBase64,
    /// "invalid byte sequence in UTF-8"
    InvalidByteSequence,
    /// "cannot sort values of incompatible types"
    IncompatibleSort,
    /// "concat filter requires an array argument"
    ConcatRequiresArray,
};

/// Liquid's `Utils.to_s`. Strings are returned as-is (not copied).
pub fn toStr(allocator: Allocator, v: Value) Allocator.Error![]const u8 {
    return switch (v) {
        .string => |s| s,
        else => v.toString(allocator),
    };
}

pub fn str(s: []const u8) Value {
    return .{ .string = s };
}

pub fn emptyString() Value {
    return .{ .string = "" };
}

pub fn int(n: anytype) Value {
    return .{ .integer = @intCast(n) };
}

/// Liquid's `Utils.to_integer`: integers pass through, strings must be an integer
/// literal (as Ruby's `Integer()` accepts), and anything else is an error.
pub fn toInteger(v: Value) FilterError!i64 {
    switch (v) {
        .integer => |n| return n,
        .string => |s| return parseStrictInteger(s) orelse error.InvalidInteger,
        // Integers beyond i64 (Ruby bignums) arrive as floats; Liquid clamps
        // such indices, so clamp them too.
        .float => |f| {
            if (f >= 9.2233720368547758e18) return std.math.maxInt(i64);
            if (f <= -9.2233720368547758e18) return std.math.minInt(i64);
            return error.InvalidInteger;
        },
        else => return error.InvalidInteger,
    }
}

fn parseStrictInteger(raw: []const u8) ?i64 {
    const s = std.mem.trim(u8, raw, " \t\r\n\x0b\x0c");
    if (s.len == 0) return null;
    var i: usize = 0;
    var negative = false;
    if (s[0] == '-' or s[0] == '+') {
        negative = s[0] == '-';
        i = 1;
    }
    if (i >= s.len) return null;
    var result: i64 = 0;
    var prev_digit = false;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (std.ascii.isDigit(c)) {
            result = std.math.mul(i64, result, 10) catch return null;
            result = std.math.add(i64, result, c - '0') catch return null;
            prev_digit = true;
        } else if (c == '_' and prev_digit and i + 1 < s.len and std.ascii.isDigit(s[i + 1])) {
            prev_digit = false;
        } else return null;
    }
    return if (negative) -result else result;
}

/// Liquid's `InputIterator`: arrays are flattened recursively, a hash becomes a
/// one-item list, nil becomes empty, and any other value becomes a one-item list.
pub fn inputList(allocator: Allocator, v: Value) FilterError![]const Value {
    switch (v) {
        .nil => return &.{},
        .drop => |drop| {
            if (try drop.items(allocator)) |list| return inputList(allocator, .{ .array = list });
            const one = try allocator.alloc(Value, 1);
            one[0] = v;
            return one;
        },
        .array => |arr| {
            var nested = false;
            for (arr) |item| {
                if (item == .array) nested = true;
            }
            if (!nested) return arr;
            var out = std.ArrayList(Value).empty;
            try flattenInto(allocator, &out, arr);
            return out.toOwnedSlice(allocator);
        },
        else => {
            const one = try allocator.alloc(Value, 1);
            one[0] = v;
            return one;
        },
    }
}

fn flattenInto(allocator: Allocator, out: *std.ArrayList(Value), arr: []const Value) Allocator.Error!void {
    for (arr) |item| {
        if (item == .array) {
            try flattenInto(allocator, out, item.array);
        } else {
            try out.append(allocator, item);
        }
    }
}

/// Ruby's `item[property]` for the values Liquid filters see: hash lookup for
/// hashes, integer index for arrays, substring match for strings; other values
/// don't respond to `[]` (null).
pub fn lookupProperty(allocator: Allocator, item: Value, property: Value) FilterError!?Value {
    switch (item) {
        .object => |obj| {
            const key = try toStr(allocator, property);
            return obj.get(key) orelse Value{ .nil = {} };
        },
        .array => |arr| {
            if (property != .integer) return Value{ .nil = {} };
            const len: i64 = @intCast(arr.len);
            var idx = property.integer;
            if (idx < 0) idx += len;
            if (idx < 0 or idx >= len) return Value{ .nil = {} };
            return arr[@intCast(idx)];
        },
        .string => |s| {
            // String#[] with a string argument returns it if it occurs, else nil.
            if (property != .string) return Value{ .nil = {} };
            if (std.mem.indexOf(u8, s, property.string) != null) return property;
            return Value{ .nil = {} };
        },
        .drop => |drop| return (try drop.vtable.get(drop.ptr, allocator, try toStr(allocator, property))) orelse Value{ .nil = {} },
        else => return null,
    }
}

/// Byte offset of the `char_index`-th UTF-8 character (clamped to `s.len`).
pub fn charOffset(s: []const u8, char_index: usize) usize {
    var i: usize = 0;
    var n: usize = 0;
    while (i < s.len and n < char_index) : (n += 1) {
        i += value_mod.utf8CharLen(s, i);
    }
    return i;
}

pub const utf8Length = value_mod.utf8Length;
pub const utf8CharLen = value_mod.utf8CharLen;

/// Ruby's whitespace for `strip` and friends: space, \t, \n, \v, \f, \r and NUL.
pub const ruby_strip_whitespace = " \t\n\x0b\x0c\r\x00";
/// Ruby's whitespace for `split(" ")` and `\s` in regexes.
pub const ruby_space = " \t\n\x0b\x0c\r";

pub fn isRubySpace(c: u8) bool {
    return std.mem.indexOfScalar(u8, ruby_space, c) != null;
}

const testing = std.testing;

test "toInteger is strict like Ruby's Integer()" {
    try testing.expectEqual(@as(i64, 5), try toInteger(.{ .integer = 5 }));
    try testing.expectEqual(@as(i64, -12), try toInteger(str(" -12 ")));
    try testing.expectEqual(@as(i64, 1000), try toInteger(str("1_000")));
    try testing.expectError(error.InvalidInteger, toInteger(str("5.5")));
    try testing.expectError(error.InvalidInteger, toInteger(str("abc")));
    try testing.expectError(error.InvalidInteger, toInteger(.{ .float = 5.0 }));
    try testing.expectEqual(@as(i64, std.math.maxInt(i64)), try toInteger(.{ .float = 9223372036854775808.0 }));
    try testing.expectError(error.InvalidInteger, toInteger(.nil));
}

test "inputList flattens and wraps" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const inner = [_]Value{ int(2), int(3) };
    const nested = [_]Value{ int(1), .{ .array = &inner } };
    const flat = try inputList(a, .{ .array = &nested });
    try testing.expectEqual(@as(usize, 3), flat.len);
    try testing.expectEqual(@as(usize, 0), (try inputList(a, .nil)).len);
    try testing.expectEqual(@as(usize, 1), (try inputList(a, str("x"))).len);
}
