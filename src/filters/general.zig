const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = @import("../value.zig").Value;

/// Return value or default if value is nil or empty
pub fn default(allocator: Allocator, value: Value, default_value: []const u8) !Value {
    // Check if value is nil or empty
    const is_empty = switch (value) {
        .nil => true,
        .string => |s| s.len == 0,
        .array => |arr| arr.len == 0,
        .bool => |b| !b,
        else => false,
    };

    if (is_empty) {
        return Value{ .string = try allocator.dupe(u8, default_value) };
    }

    return try value.clone(allocator);
}

/// Format a date string according to a format string
/// Expects input in ISO format: YYYY-MM-DD or YYYY-MM-DD HH:MM:SS
/// Supports basic strftime-like format codes:
///   %Y - 4-digit year (2024)
///   %y - 2-digit year (24)
///   %m - month with zero padding (01-12)
///   %-m - month without zero padding (1-12)
///   %B - full month name (January)
///   %b - abbreviated month name (Jan)
///   %d - day with zero padding (01-31)
///   %-d - day without zero padding (1-31)
pub fn date(allocator: Allocator, value: Value, format: []const u8) !Value {
    const date_str = switch (value) {
        .string => |s| s,
        else => return Value{ .string = try allocator.dupe(u8, "") },
    };

    // Special case: %s format with a Unix timestamp string - return as-is
    if (std.mem.eql(u8, format, "%s")) {
        // If the value is already a numeric string (Unix timestamp), return it
        var is_numeric = date_str.len > 0;
        for (date_str) |c| {
            if (c < '0' or c > '9') {
                is_numeric = false;
                break;
            }
        }
        if (is_numeric) {
            return Value{ .string = try allocator.dupe(u8, date_str) };
        }
    }

    if (date_str.len < 10) {
        return Value{ .string = try allocator.dupe(u8, "") };
    }

    // Parse ISO date: YYYY-MM-DD
    const year_str = date_str[0..4];
    const month_str = date_str[5..7];
    const day_str = date_str[8..10];

    const month_num = std.fmt.parseInt(u8, month_str, 10) catch return Value{ .string = try allocator.dupe(u8, "") };

    const month_names = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
    const month_abbrev = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

    // Build output by processing format string
    var result = std.ArrayList(u8){};
    defer result.deinit(allocator);

    var i: usize = 0;
    while (i < format.len) {
        if (format[i] == '%' and i + 1 < format.len) {
            // Check for %-x (no padding) format
            const no_padding = (i + 2 < format.len and format[i + 1] == '-');
            const format_char = if (no_padding) format[i + 2] else format[i + 1];

            switch (format_char) {
                'Y' => try result.appendSlice(allocator, year_str),
                'y' => try result.appendSlice(allocator, year_str[2..4]),
                'm' => {
                    if (no_padding) {
                        const m = std.fmt.parseInt(u8, month_str, 10) catch 0;
                        try result.writer(allocator).print("{d}", .{m});
                    } else {
                        try result.appendSlice(allocator, month_str);
                    }
                },
                'B' => {
                    if (month_num >= 1 and month_num <= 12) {
                        try result.appendSlice(allocator, month_names[month_num - 1]);
                    }
                },
                'b' => {
                    if (month_num >= 1 and month_num <= 12) {
                        try result.appendSlice(allocator, month_abbrev[month_num - 1]);
                    }
                },
                'd' => {
                    if (no_padding) {
                        const d = std.fmt.parseInt(u8, day_str, 10) catch 0;
                        try result.writer(allocator).print("{d}", .{d});
                    } else {
                        try result.appendSlice(allocator, day_str);
                    }
                },
                else => {
                    try result.append(allocator, '%');
                    if (no_padding) try result.append(allocator, '-');
                    try result.append(allocator, format_char);
                },
            }

            i += if (no_padding) 3 else 2;
        } else {
            try result.append(allocator, format[i]);
            i += 1;
        }
    }

    return Value{ .string = try result.toOwnedSlice(allocator) };
}

/// Format a date to a long string format: "01 Dec 2024"
/// Jekyll's date_to_string filter
pub fn date_to_string(allocator: Allocator, value: Value) !Value {
    return date(allocator, value, "%d %b %Y");
}

/// Format a date to a long string format: "15 December 2024"
/// Jekyll's date_to_long_string filter
pub fn date_to_long_string(allocator: Allocator, value: Value) !Value {
    return date(allocator, value, "%-d %B %Y");
}
