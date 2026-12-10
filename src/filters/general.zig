//! General filters: `default` and the Jekyll date helpers.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = @import("../value.zig").Value;
const common = @import("common.zig");
const date_filter = @import("date.zig");
const FilterError = common.FilterError;

/// The default value when the input is nil, false, or empty (string, array, hash).
/// With `allow_false`, false is kept.
pub fn default(input: Value, default_value: Value, allow_false: bool) Value {
    const falsy = if (allow_false) input == .nil else !input.isTruthy();
    const empty = switch (input) {
        .string => |s| s.len == 0,
        .array => |arr| arr.len == 0,
        .object => |obj| obj.count() == 0,
        else => false,
    };
    return if (falsy or empty) default_value else input;
}

/// Jekyll's `date_to_string`: "05 Jun 2020"
pub fn date_to_string(allocator: Allocator, input: Value, now: ?i64) FilterError!Value {
    return date_filter.date(allocator, input, common.str("%d %b %Y"), now);
}

/// Jekyll's `date_to_long_string`: "5 June 2020"
pub fn date_to_long_string(allocator: Allocator, input: Value, now: ?i64) FilterError!Value {
    return date_filter.date(allocator, input, common.str("%-d %B %Y"), now);
}

const testing = std.testing;

test "default filter" {
    const fallback = common.str("x");
    try testing.expectEqualStrings("x", default(.nil, fallback, false).string);
    try testing.expectEqualStrings("x", default(.{ .bool = false }, fallback, false).string);
    try testing.expectEqual(false, default(.{ .bool = false }, fallback, true).bool);
    try testing.expectEqualStrings("x", default(common.str(""), fallback, false).string);
    try testing.expectEqual(@as(i64, 0), default(common.int(0), fallback, false).integer);
}
