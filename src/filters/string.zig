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

/// Append string to the end
pub fn append(allocator: Allocator, value: Value, suffix: []const u8) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var result = try allocator.alloc(u8, str.len + suffix.len);
    @memcpy(result[0..str.len], str);
    @memcpy(result[str.len..], suffix);

    return Value{ .string = result };
}

/// Prepend string to the beginning
pub fn prepend(allocator: Allocator, value: Value, prefix: []const u8) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var result = try allocator.alloc(u8, prefix.len + str.len);
    @memcpy(result[0..prefix.len], prefix);
    @memcpy(result[prefix.len..], str);

    return Value{ .string = result };
}

/// Remove all occurrences of a substring
pub fn remove(allocator: Allocator, value: Value, needle: []const u8) !Value {
    return replace(allocator, value, needle, "");
}

/// Remove first occurrence of a substring
pub fn remove_first(allocator: Allocator, value: Value, needle: []const u8) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    if (std.mem.indexOf(u8, str, needle)) |pos| {
        const new_len = str.len - needle.len;
        var result = try allocator.alloc(u8, new_len);
        @memcpy(result[0..pos], str[0..pos]);
        @memcpy(result[pos..], str[pos + needle.len ..]);
        return Value{ .string = result };
    }

    return Value{ .string = try allocator.dupe(u8, str) };
}

/// Truncate string to specified length, adding ellipsis if truncated
pub fn truncate(allocator: Allocator, value: Value, length: usize, ellipsis: []const u8) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    if (str.len <= length) {
        return Value{ .string = try allocator.dupe(u8, str) };
    }

    const truncate_len = if (length > ellipsis.len) length - ellipsis.len else 0;
    var result = try allocator.alloc(u8, truncate_len + ellipsis.len);
    @memcpy(result[0..truncate_len], str[0..truncate_len]);
    @memcpy(result[truncate_len..], ellipsis);

    return Value{ .string = result };
}

/// Truncate string to specified number of words
pub fn truncatewords(allocator: Allocator, value: Value, word_count: usize, ellipsis: []const u8) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var words: usize = 0;
    var end_pos: usize = 0;
    var in_word = false;

    for (str, 0..) |c, i| {
        if (c == ' ' or c == '\t' or c == '\n' or c == '\r') {
            if (in_word) {
                words += 1;
                if (words >= word_count) {
                    end_pos = i;
                    break;
                }
            }
            in_word = false;
        } else {
            in_word = true;
        }
    }

    // Handle case where we didn't reach word_count
    if (end_pos == 0) {
        if (in_word) words += 1;
        if (words <= word_count) {
            return Value{ .string = try allocator.dupe(u8, str) };
        }
        end_pos = str.len;
    }

    var result = try allocator.alloc(u8, end_pos + ellipsis.len);
    @memcpy(result[0..end_pos], str[0..end_pos]);
    @memcpy(result[end_pos..], ellipsis);

    return Value{ .string = result };
}

/// Strip HTML tags from string
pub fn strip_html(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var result = std.ArrayListUnmanaged(u8){};
    var in_tag = false;

    for (str) |c| {
        if (c == '<') {
            in_tag = true;
        } else if (c == '>') {
            in_tag = false;
        } else if (!in_tag) {
            try result.append(allocator, c);
        }
    }

    return Value{ .string = try result.toOwnedSlice(allocator) };
}

/// Strip newlines from string
pub fn strip_newlines(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var result = std.ArrayListUnmanaged(u8){};

    for (str) |c| {
        if (c != '\n' and c != '\r') {
            try result.append(allocator, c);
        }
    }

    return Value{ .string = try result.toOwnedSlice(allocator) };
}

/// Convert newlines to HTML <br> tags
pub fn newline_to_br(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    // Count newlines
    var count: usize = 0;
    for (str) |c| {
        if (c == '\n') count += 1;
    }

    // <br /> is 6 chars, replacing 1 char (\n)
    const new_len = str.len + (count * 5);
    var result = try allocator.alloc(u8, new_len);
    var pos: usize = 0;

    for (str) |c| {
        if (c == '\n') {
            @memcpy(result[pos..][0..6], "<br />");
            pos += 6;
        } else {
            result[pos] = c;
            pos += 1;
        }
    }

    return Value{ .string = result[0..pos] };
}

/// HTML escape special characters
pub fn escape(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var result = std.ArrayListUnmanaged(u8){};

    for (str) |c| {
        switch (c) {
            '<' => try result.appendSlice(allocator, "&lt;"),
            '>' => try result.appendSlice(allocator, "&gt;"),
            '&' => try result.appendSlice(allocator, "&amp;"),
            '"' => try result.appendSlice(allocator, "&quot;"),
            '\'' => try result.appendSlice(allocator, "&#39;"),
            else => try result.append(allocator, c),
        }
    }

    return Value{ .string = try result.toOwnedSlice(allocator) };
}

/// URL escape special characters
pub fn url_encode(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var result = std.ArrayListUnmanaged(u8){};

    for (str) |c| {
        if ((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '-' or c == '_' or c == '.' or c == '~') {
            try result.append(allocator, c);
        } else if (c == ' ') {
            try result.append(allocator, '+');
        } else {
            try result.appendSlice(allocator, "%");
            const hex = "0123456789ABCDEF";
            try result.append(allocator, hex[c >> 4]);
            try result.append(allocator, hex[c & 0x0F]);
        }
    }

    return Value{ .string = try result.toOwnedSlice(allocator) };
}

/// URL decode special characters
pub fn url_decode(allocator: Allocator, value: Value) !Value {
    const str = try value.toString(allocator);
    defer allocator.free(str);

    var result = std.ArrayListUnmanaged(u8){};
    var i: usize = 0;

    while (i < str.len) {
        if (str[i] == '%' and i + 2 < str.len) {
            const hex_byte = std.fmt.parseInt(u8, str[i + 1 .. i + 3], 16) catch {
                try result.append(allocator, str[i]);
                i += 1;
                continue;
            };
            try result.append(allocator, hex_byte);
            i += 3;
        } else if (str[i] == '+') {
            try result.append(allocator, ' ');
            i += 1;
        } else {
            try result.append(allocator, str[i]);
            i += 1;
        }
    }

    return Value{ .string = try result.toOwnedSlice(allocator) };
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
