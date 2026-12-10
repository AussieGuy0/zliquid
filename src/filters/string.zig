//! String filters. Each follows Liquid's `StandardFilters` (liquid 5.x): the input
//! (and string arguments) go through `Utils.to_s`, and lengths and offsets count
//! UTF-8 characters, not bytes.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = @import("../value.zig").Value;
const common = @import("common.zig");
const FilterError = common.FilterError;
const toStr = common.toStr;
const str = common.str;

/// Convert string to uppercase (ASCII letters)
pub fn upcase(allocator: Allocator, input: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    const out = try allocator.alloc(u8, s.len);
    for (s, 0..) |c, i| out[i] = std.ascii.toUpper(c);
    return str(out);
}

/// Convert string to lowercase (ASCII letters)
pub fn downcase(allocator: Allocator, input: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    const out = try allocator.alloc(u8, s.len);
    for (s, 0..) |c, i| out[i] = std.ascii.toLower(c);
    return str(out);
}

/// Uppercase the first character and lowercase the rest
pub fn capitalize(allocator: Allocator, input: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    const out = try allocator.alloc(u8, s.len);
    for (s, 0..) |c, i| out[i] = if (i == 0) std.ascii.toUpper(c) else std.ascii.toLower(c);
    return str(out);
}

/// Number of characters in a string, items in an array, or pairs in a hash; 0 otherwise.
pub fn size(input: Value) Value {
    return common.int(input.size());
}

/// Strip whitespace from both sides
pub fn strip(allocator: Allocator, input: Value) FilterError!Value {
    return str(std.mem.trim(u8, try toStr(allocator, input), common.ruby_strip_whitespace));
}

/// Strip whitespace from the left side
pub fn lstrip(allocator: Allocator, input: Value) FilterError!Value {
    return str(std.mem.trimStart(u8, try toStr(allocator, input), common.ruby_strip_whitespace));
}

/// Strip whitespace from the right side
pub fn rstrip(allocator: Allocator, input: Value) FilterError!Value {
    return str(std.mem.trimEnd(u8, try toStr(allocator, input), common.ruby_strip_whitespace));
}

/// Strip both ends and collapse runs of whitespace to a single space. nil stays nil.
pub fn squish(allocator: Allocator, input: Value) FilterError!Value {
    if (input == .nil) return input;
    const s = std.mem.trim(u8, try toStr(allocator, input), common.ruby_space);
    var out = std.ArrayList(u8).empty;
    var in_space = false;
    for (s) |c| {
        if (common.isRubySpace(c)) {
            if (!in_space) try out.append(allocator, ' ');
            in_space = true;
        } else {
            try out.append(allocator, c);
            in_space = false;
        }
    }
    return str(try out.toOwnedSlice(allocator));
}

/// Replace every occurrence of `search` (Ruby's `gsub`). An empty search inserts the
/// replacement before every character and at the end, as in Ruby.
pub fn replace(allocator: Allocator, input: Value, search: Value, replacement: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    const from = try toStr(allocator, search);
    const to = try toStr(allocator, replacement);

    if (from.len == 0) {
        var out = std.ArrayList(u8).empty;
        var i: usize = 0;
        while (i < s.len) {
            const next = i + common.utf8CharLen(s, i);
            try out.appendSlice(allocator, to);
            try out.appendSlice(allocator, s[i..next]);
            i = next;
        }
        try out.appendSlice(allocator, to);
        return str(try out.toOwnedSlice(allocator));
    }

    return str(try std.mem.replaceOwned(u8, allocator, s, from, to));
}

/// Replace the first occurrence of `search` (Ruby's `sub`).
pub fn replace_first(allocator: Allocator, input: Value, search: Value, replacement: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    const from = try toStr(allocator, search);
    const to = try toStr(allocator, replacement);
    const pos = std.mem.indexOf(u8, s, from) orelse return str(s);
    return str(try std.mem.concat(allocator, u8, &.{ s[0..pos], to, s[pos + from.len ..] }));
}

/// Replace the last occurrence of `search`.
pub fn replace_last(allocator: Allocator, input: Value, search: Value, replacement: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    const from = try toStr(allocator, search);
    const to = try toStr(allocator, replacement);
    const pos = std.mem.lastIndexOf(u8, s, from) orelse return str(s);
    return str(try std.mem.concat(allocator, u8, &.{ s[0..pos], to, s[pos + from.len ..] }));
}

pub fn remove(allocator: Allocator, input: Value, search: Value) FilterError!Value {
    return replace(allocator, input, search, common.emptyString());
}

pub fn remove_first(allocator: Allocator, input: Value, search: Value) FilterError!Value {
    return replace_first(allocator, input, search, common.emptyString());
}

pub fn remove_last(allocator: Allocator, input: Value, search: Value) FilterError!Value {
    return replace_last(allocator, input, search, common.emptyString());
}

/// Split into an array, like Ruby's `String#split`: a single-space pattern splits on
/// runs of whitespace (ignoring leading whitespace), an empty pattern splits into
/// characters, and trailing empty strings are dropped.
pub fn split(allocator: Allocator, input: Value, pattern: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    const sep = try toStr(allocator, pattern);
    var parts = std.ArrayList(Value).empty;

    if (std.mem.eql(u8, sep, " ")) {
        var it = std.mem.tokenizeAny(u8, s, common.ruby_space);
        while (it.next()) |word| try parts.append(allocator, str(word));
    } else if (sep.len == 0) {
        var i: usize = 0;
        while (i < s.len) {
            const next = i + common.utf8CharLen(s, i);
            try parts.append(allocator, str(s[i..next]));
            i = next;
        }
    } else {
        var it = std.mem.splitSequence(u8, s, sep);
        while (it.next()) |part| try parts.append(allocator, str(part));
        // Ruby drops trailing empty fields.
        while (parts.items.len > 0 and parts.items[parts.items.len - 1].string.len == 0) {
            _ = parts.pop();
        }
    }

    return .{ .array = try parts.toOwnedSlice(allocator) };
}

/// Append a string to the end
pub fn append(allocator: Allocator, input: Value, suffix: Value) FilterError!Value {
    return str(try std.mem.concat(allocator, u8, &.{ try toStr(allocator, input), try toStr(allocator, suffix) }));
}

/// Prepend a string to the beginning
pub fn prepend(allocator: Allocator, input: Value, prefix: Value) FilterError!Value {
    return str(try std.mem.concat(allocator, u8, &.{ try toStr(allocator, prefix), try toStr(allocator, input) }));
}

/// Substring of a string (by characters) or sub-array, starting at `offset`
/// (negative counts from the end) and `length` items long (default 1).
pub fn slice(allocator: Allocator, input: Value, offset_value: Value, length_value: ?Value) FilterError!Value {
    const offset = try common.toInteger(offset_value);
    const length = if (length_value) |l| try common.toInteger(l) else 1;

    if (input == .array) {
        const arr = input.array;
        const range = sliceRange(arr.len, offset, length) orelse return .{ .array = &.{} };
        return .{ .array = arr[range.start..range.end] };
    }

    const s = try toStr(allocator, input);
    const range = sliceRange(common.utf8Length(s), offset, length) orelse return common.emptyString();
    return str(s[common.charOffset(s, range.start)..common.charOffset(s, range.end)]);
}

/// Ruby's `slice(start, length)` bounds; null where Ruby returns nil.
fn sliceRange(len: usize, offset: i64, length: i64) ?struct { start: usize, end: usize } {
    if (length < 0) return null;
    const size_i: i64 = @intCast(len);
    const start = if (offset < 0) offset + size_i else offset;
    if (start < 0 or start > size_i) return null;
    const end = @min(size_i, start +| length);
    return .{ .start = @intCast(start), .end = @intCast(end) };
}

/// Truncate to `length` characters including the ellipsis. nil stays nil.
pub fn truncate(allocator: Allocator, input: Value, length_value: ?Value, ellipsis_value: ?Value) FilterError!Value {
    if (input == .nil) return input;
    const s = try toStr(allocator, input);
    const length = if (length_value) |l| try common.toInteger(l) else 50;
    const ellipsis = if (ellipsis_value) |e| try toStr(allocator, e) else "...";

    if (@as(i64, @intCast(common.utf8Length(s))) <= length) return str(s);
    const keep: usize = @intCast(@max(0, length -| @as(i64, @intCast(common.utf8Length(ellipsis)))));
    return str(try std.mem.concat(allocator, u8, &.{ s[0..common.charOffset(s, keep)], ellipsis }));
}

/// Truncate to `words` words (joined by single spaces) plus the ellipsis. nil stays nil.
pub fn truncatewords(allocator: Allocator, input: Value, words_value: ?Value, ellipsis_value: ?Value) FilterError!Value {
    if (input == .nil) return input;
    const s = try toStr(allocator, input);
    var words = if (words_value) |w| try common.toInteger(w) else 15;
    if (words <= 0) words = 1;
    const ellipsis = if (ellipsis_value) |e| try toStr(allocator, e) else "...";

    var out = std.ArrayList(u8).empty;
    var it = std.mem.tokenizeAny(u8, s, common.ruby_space);
    var count: i64 = 0;
    while (it.next()) |word| {
        if (count == words) {
            // More words than allowed: truncate.
            try out.appendSlice(allocator, ellipsis);
            return str(try out.toOwnedSlice(allocator));
        }
        if (count > 0) try out.append(allocator, ' ');
        try out.appendSlice(allocator, word);
        count += 1;
    }
    return str(s);
}

/// Remove `<script>`/`<style>` blocks, HTML comments, and then all tags.
pub fn strip_html(allocator: Allocator, input: Value) FilterError!Value {
    const s = try toStr(allocator, input);

    // Pass 1: blocks whose content is dropped along with the tags.
    var without_blocks = std.ArrayList(u8).empty;
    var i: usize = 0;
    outer: while (i < s.len) {
        if (s[i] == '<') {
            const blocks = [_]struct { []const u8, []const u8 }{
                .{ "<script", "</script>" },
                .{ "<!--", "-->" },
                .{ "<style", "</style>" },
            };
            for (blocks) |b| {
                if (std.mem.startsWith(u8, s[i..], b[0])) {
                    if (std.mem.indexOfPos(u8, s, i + b[0].len, b[1])) |close| {
                        i = close + b[1].len;
                        continue :outer;
                    }
                }
            }
        }
        try without_blocks.append(allocator, s[i]);
        i += 1;
    }

    // Pass 2: remove `<...>` tags (shortest match).
    const t = without_blocks.items;
    var out = std.ArrayList(u8).empty;
    i = 0;
    while (i < t.len) {
        if (t[i] == '<') {
            if (std.mem.indexOfScalarPos(u8, t, i + 1, '>')) |close| {
                i = close + 1;
                continue;
            }
        }
        try out.append(allocator, t[i]);
        i += 1;
    }
    return str(try out.toOwnedSlice(allocator));
}

/// Remove "\n" and "\r\n" line breaks
pub fn strip_newlines(allocator: Allocator, input: Value) FilterError!Value {
    return replaceNewlines(allocator, try toStr(allocator, input), "");
}

/// Insert `<br />` before every "\n" / "\r\n" line break (which becomes "\n")
pub fn newline_to_br(allocator: Allocator, input: Value) FilterError!Value {
    return replaceNewlines(allocator, try toStr(allocator, input), "<br />\n");
}

/// Replace every `\r?\n` with `replacement`.
fn replaceNewlines(allocator: Allocator, s: []const u8, replacement: []const u8) FilterError!Value {
    var out = std.ArrayList(u8).empty;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] == '\n') {
            try out.appendSlice(allocator, replacement);
        } else if (s[i] == '\r' and i + 1 < s.len and s[i + 1] == '\n') {
            try out.appendSlice(allocator, replacement);
            i += 1;
        } else {
            try out.append(allocator, s[i]);
        }
    }
    return str(try out.toOwnedSlice(allocator));
}

fn htmlEscapeChar(c: u8) ?[]const u8 {
    return switch (c) {
        '&' => "&amp;",
        '<' => "&lt;",
        '>' => "&gt;",
        '"' => "&quot;",
        '\'' => "&#39;",
        else => null,
    };
}

/// HTML-escape `& < > " '`. nil stays nil.
pub fn escape(allocator: Allocator, input: Value) FilterError!Value {
    if (input == .nil) return input;
    const s = try toStr(allocator, input);
    var out = std.ArrayList(u8).empty;
    for (s) |c| {
        if (htmlEscapeChar(c)) |e| try out.appendSlice(allocator, e) else try out.append(allocator, c);
    }
    return str(try out.toOwnedSlice(allocator));
}

/// HTML-escape, leaving existing entities (`&amp;`, `&#39;`, ...) alone.
pub fn escape_once(allocator: Allocator, input: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    var out = std.ArrayList(u8).empty;
    for (s, 0..) |c, i| {
        if (c == '&' and isEntityAt(s, i + 1)) {
            try out.append(allocator, c);
        } else if (htmlEscapeChar(c)) |e| {
            try out.appendSlice(allocator, e);
        } else {
            try out.append(allocator, c);
        }
    }
    return str(try out.toOwnedSlice(allocator));
}

/// Whether `s[start..]` begins with `[a-zA-Z]+;` or `#\d+;`.
fn isEntityAt(s: []const u8, start: usize) bool {
    var i = start;
    if (i < s.len and s[i] == '#') {
        i += 1;
        const digits_start = i;
        while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
        return i > digits_start and i < s.len and s[i] == ';';
    }
    const letters_start = i;
    while (i < s.len and std.ascii.isAlphabetic(s[i])) i += 1;
    return i > letters_start and i < s.len and s[i] == ';';
}

/// Percent-encode like Ruby's `CGI.escape` (space becomes "+"). nil stays nil.
pub fn url_encode(allocator: Allocator, input: Value) FilterError!Value {
    if (input == .nil) return input;
    const s = try toStr(allocator, input);
    var out = std.ArrayList(u8).empty;
    for (s) |c| {
        if (std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.' or c == '~') {
            try out.append(allocator, c);
        } else if (c == ' ') {
            try out.append(allocator, '+');
        } else {
            const hex = "0123456789ABCDEF";
            try out.appendSlice(allocator, &.{ '%', hex[c >> 4], hex[c & 0x0F] });
        }
    }
    return str(try out.toOwnedSlice(allocator));
}

/// Decode like Ruby's `CGI.unescape` ("+" becomes a space). nil stays nil; a result
/// that isn't valid UTF-8 is an error.
pub fn url_decode(allocator: Allocator, input: Value) FilterError!Value {
    if (input == .nil) return input;
    const s = try toStr(allocator, input);
    var out = std.ArrayList(u8).empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '%' and i + 2 < s.len and std.ascii.isHex(s[i + 1]) and std.ascii.isHex(s[i + 2])) {
            try out.append(allocator, std.fmt.parseInt(u8, s[i + 1 .. i + 3], 16) catch unreachable);
            i += 3;
        } else {
            try out.append(allocator, if (s[i] == '+') ' ' else s[i]);
            i += 1;
        }
    }
    if (!std.unicode.utf8ValidateSlice(out.items)) return error.InvalidByteSequence;
    return str(try out.toOwnedSlice(allocator));
}

/// Standard Base64 with padding
pub fn base64_encode(allocator: Allocator, input: Value) FilterError!Value {
    return base64Encode(allocator, try toStr(allocator, input), std.base64.standard.Encoder);
}

/// URL-safe Base64 ("-" and "_") with padding
pub fn base64_url_safe_encode(allocator: Allocator, input: Value) FilterError!Value {
    return base64Encode(allocator, try toStr(allocator, input), std.base64.url_safe.Encoder);
}

fn base64Encode(allocator: Allocator, s: []const u8, encoder: std.base64.Base64Encoder) FilterError!Value {
    const out = try allocator.alloc(u8, encoder.calcSize(s.len));
    return str(encoder.encode(out, s));
}

/// Strict standard Base64 decoding (padding required).
pub fn base64_decode(allocator: Allocator, input: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    return str(strictBase64Decode(allocator, s) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidBase64,
    });
}

/// URL-safe Base64 decoding, like Ruby's `urlsafe_decode64`: padding may be omitted,
/// and "+"/"/" are accepted as well as "-"/"_".
pub fn base64_url_safe_decode(allocator: Allocator, input: Value) FilterError!Value {
    const s = try toStr(allocator, input);
    var normalized = std.ArrayList(u8).empty;
    for (s) |c| try normalized.append(allocator, switch (c) {
        '-' => '+',
        '_' => '/',
        else => c,
    });
    if (!std.mem.endsWith(u8, s, "=") and s.len % 4 != 0) {
        try normalized.appendNTimes(allocator, '=', 4 - s.len % 4);
    }
    return str(strictBase64Decode(allocator, normalized.items) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidUrlSafeBase64,
    });
}

fn strictBase64Decode(allocator: Allocator, s: []const u8) ![]u8 {
    if (s.len % 4 != 0) return error.InvalidPadding;
    const decoder = std.base64.standard.Decoder;
    const out = try allocator.alloc(u8, try decoder.calcSizeForSlice(s));
    try decoder.decode(out, s);
    return out;
}

// Tests
const testing = std.testing;

fn expectFilter(expected: []const u8, result: FilterError!Value) !void {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const out = try (try result).toOutput(arena.allocator());
    try testing.expectEqualStrings(expected, out);
}

test "case filters" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try expectFilter("HELLO", upcase(a, str("hello")));
    try expectFilter("hello", downcase(a, str("HELLO")));
    try expectFilter("Hello world", capitalize(a, str("hello WORLD")));
    const items = [_]Value{ str("foo"), str("bar") };
    try expectFilter("[\"FOO\", \"BAR\"]", upcase(a, .{ .array = &items }));
}

test "replace filters" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try expectFilter("hello zig", replace(a, str("hello world"), str("world"), str("zig")));
    try expectFilter("xhxix", replace(a, str("hi"), str(""), str("x")));
    try expectFilter("hi", remove(a, str("hi"), str("")));
    try expectFilter("a-b.c", replace_first(a, str("a.b.c"), str("."), str("-")));
    try expectFilter("a.b-c", replace_last(a, str("a.b.c"), str("."), str("-")));
    try expectFilter("ab", remove_last(a, str("abb"), str("b")));
}

test "split filter" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parts = (try split(a, str("a,b,,c,,"), str(","))).array;
    try testing.expectEqual(@as(usize, 4), parts.len);
    try testing.expectEqualStrings("c", parts[3].string);
    try testing.expectEqual(@as(usize, 2), (try split(a, str("  a \t b "), str(" "))).array.len);
    try testing.expectEqual(@as(usize, 3), (try split(a, str("abc"), str(""))).array.len);
    try testing.expectEqual(@as(usize, 0), (try split(a, str(""), str(","))).array.len);
}

test "slice and truncate count characters" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try expectFilter("고", slice(a, str("고스트빈"), common.int(0), null));
    try expectFilter("ell", slice(a, str("hello"), common.int(1), common.int(3)));
    try expectFilter("lo", slice(a, str("hello"), common.int(-2), common.int(5)));
    try expectFilter("", slice(a, str("hello"), common.int(9), null));
    try expectFilter("Ground...", truncate(a, str("Ground control to Major Tom."), common.int(9), null));
    try expectFilter("Ground control to...", truncatewords(a, str("Ground  control to Major Tom."), common.int(3), null));
    try expectFilter("one two", truncatewords(a, str("one two"), common.int(2), null));
}

test "html and url filters" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try expectFilter("&lt;b&gt; &amp; &quot;q&quot; &#39;", escape(a, str("<b> & \"q\" '")));
    try expectFilter("&amp;lt; &lt; &amp;", escape_once(a, str("&amp;lt; < &")));
    try expectFilter("text", strip_html(a, str("<script>x</script><!-- c --><b>te</b>xt")));
    try expectFilter("a<br />\nb<br />\n", newline_to_br(a, str("a\nb\r\n")));
    try expectFilter("ab\r", strip_newlines(a, str("a\r\nb\r")));
    try expectFilter("a+b%26c%2F", url_encode(a, str("a b&c/")));
    try expectFilter("a b&c/A", url_decode(a, str("a+b%26c%2F%41")));
    try expectFilter("a b", squish(a, str("  a \n\t b  ")));
}

test "base64 filters" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try expectFilter("b25lIHR3byB0aHJlZQ==", base64_encode(a, str("one two three")));
    try expectFilter("one two three", base64_decode(a, str("b25lIHR3byB0aHJlZQ==")));
    try expectFilter("Pz8_", base64_url_safe_encode(a, str("???")));
    try expectFilter("???", base64_url_safe_decode(a, str("Pz8_")));
    try expectFilter("one", base64_url_safe_decode(a, str("b25l")));
    try testing.expectError(error.InvalidBase64, base64_decode(a, str("b25lIHR3b")));
}
