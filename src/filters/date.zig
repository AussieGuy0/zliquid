//! The `date` filter: Liquid's `Utils.to_date` (Ruby's `Time.at` / `Time.parse`
//! for the common formats) and Ruby's `Time#strftime`.
//!
//! Times without an explicit offset are taken as UTC; there is no time zone database.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = @import("../value.zig").Value;
const common = @import("common.zig");
const FilterError = common.FilterError;

/// A point in time plus the UTC offset it is displayed in.
pub const Time = struct {
    /// Seconds since 1970-01-01 00:00:00 UTC.
    epoch: i64,
    /// Offset from UTC in seconds (east positive).
    offset: i32 = 0,
    /// Whether the offset came from a named UTC zone (or none), so `%Z` prints "UTC".
    utc: bool = true,

    pub const Fields = struct {
        year: i64,
        month: u8, // 1-12
        day: u8, // 1-31
        hour: u8,
        minute: u8,
        second: u8,
        weekday: u8, // 0 = Sunday
        yday: u16, // 1-366
    };

    pub fn fields(self: Time) Fields {
        const local = self.epoch + self.offset;
        const days = @divFloor(local, 86400);
        const secs: u32 = @intCast(@mod(local, 86400));
        const c = civilFromDays(days);
        return .{
            .year = c.year,
            .month = c.month,
            .day = c.day,
            .hour = @intCast(secs / 3600),
            .minute = @intCast(secs / 60 % 60),
            .second = @intCast(secs % 60),
            .weekday = @intCast(@mod(days + 4, 7)), // 1970-01-01 was a Thursday
            .yday = @intCast(days - daysFromCivil(c.year, 1, 1) + 1),
        };
    }
};

// Howard Hinnant's civil date algorithms (proleptic Gregorian calendar).
fn daysFromCivil(year: i64, month: u8, day: u8) i64 {
    const y = if (month <= 2) year - 1 else year;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const m: i64 = month;
    const doy = @divFloor(153 * (if (m > 2) m - 3 else m + 9) + 2, 5) + day - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

fn civilFromDays(days: i64) struct { year: i64, month: u8, day: u8 } {
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const day: u8 = @intCast(doy - @divFloor(153 * mp + 2, 5) + 1);
    const month: u8 = @intCast(if (mp < 10) mp + 3 else mp - 9);
    return .{ .year = (yoe + era * 400) + @as(i64, if (month <= 2) 1 else 0), .month = month, .day = day };
}

fn isLeap(year: i64) bool {
    return @mod(year, 4) == 0 and (@mod(year, 100) != 0 or @mod(year, 400) == 0);
}

fn daysInMonth(year: i64, month: u8) u8 {
    return switch (month) {
        2 => if (isLeap(year)) 29 else 28,
        4, 6, 9, 11 => 30,
        else => 31,
    };
}

const month_names = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
const day_names = [_][]const u8{ "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" };

/// Liquid's `Utils.to_date`: "now"/"today", unix timestamps (integers or digit
/// strings), and date strings. Null when the input isn't a date.
pub fn toTime(input: Value, now: ?i64) ?Time {
    switch (input) {
        .integer => |n| return .{ .epoch = n },
        .string => |s| {
            if (s.len == 0) return null;
            if (std.ascii.eqlIgnoreCase(s, "now") or std.ascii.eqlIgnoreCase(s, "today")) {
                return .{ .epoch = now orelse return null };
            }
            if (allDigits(s)) return .{ .epoch = std.fmt.parseInt(i64, s, 10) catch return null };
            return parse(s, now orelse 0);
        },
        else => return null,
    }
}

fn allDigits(s: []const u8) bool {
    for (s) |c| if (!std.ascii.isDigit(c)) return false;
    return s.len > 0;
}

/// A subset of Ruby's `Time.parse`. Missing date parts come from `now`.
pub fn parse(s: []const u8, now: i64) ?Time {
    var year: ?i64 = null;
    var month: ?u8 = null;
    var day: ?u8 = null;
    var hour: u8 = 0;
    var minute: u8 = 0;
    var second: u8 = 0;
    var has_time = false;
    var pm: ?bool = null;
    var offset: i32 = 0;
    var utc = true;
    var found_anything = false;
    var loose_numbers: [3]i64 = undefined;
    var n_loose: usize = 0;

    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (std.ascii.isDigit(c)) {
            var j = i;
            while (j < s.len and std.ascii.isDigit(s[j])) j += 1;
            const num = std.fmt.parseInt(i64, s[i..j], 10) catch return null;
            const digits = j - i;

            if (j < s.len and s[j] == '-' and digits == 4) {
                // YYYY-MM-DD
                const d = parseDelimitedDate(s, i, '-') orelse return null;
                year, month, day = .{ d.a, @intCast(d.b), @intCast(d.c) };
                i = d.end;
            } else if (j < s.len and s[j] == '/') {
                // YYYY/MM/DD or DD/MM/YYYY
                const d = parseDelimitedDate(s, i, '/') orelse return null;
                if (digits == 4) {
                    year, month, day = .{ d.a, @intCast(d.b), @intCast(d.c) };
                } else {
                    year, month, day = .{ d.c, @intCast(d.b), @intCast(d.a) };
                }
                i = d.end;
            } else if (j < s.len and s[j] == ':' and !has_time) {
                // HH:MM[:SS[.frac]]
                hour = std.math.cast(u8, num) orelse return null;
                var k = j + 1;
                minute = readTwoDigits(s, &k) orelse return null;
                if (k < s.len and s[k] == ':') {
                    k += 1;
                    second = readTwoDigits(s, &k) orelse return null;
                    if (k < s.len and s[k] == '.') {
                        k += 1;
                        while (k < s.len and std.ascii.isDigit(s[k])) k += 1;
                    }
                }
                has_time = true;
                i = k;
            } else {
                if (n_loose == loose_numbers.len) return null;
                loose_numbers[n_loose] = num;
                n_loose += 1;
                i = j;
                // Ordinal suffixes: 1st, 2nd, 3rd, 4th
                if (i + 1 < s.len and isOrdinalSuffix(s[i .. i + 2])) i += 2;
            }
            found_anything = true;
        } else if (std.ascii.isAlphabetic(c)) {
            var j = i;
            while (j < s.len and std.ascii.isAlphabetic(s[j])) j += 1;
            const word = s[i..j];
            if (nameIndex(&month_names, word)) |m| {
                month = @intCast(m + 1);
            } else if (nameIndex(&day_names, word) != null) {
                // Weekday names don't change the date.
            } else if (std.ascii.eqlIgnoreCase(word, "am") or std.ascii.eqlIgnoreCase(word, "pm")) {
                pm = std.ascii.eqlIgnoreCase(word, "pm");
            } else if (std.ascii.eqlIgnoreCase(word, "utc") or std.ascii.eqlIgnoreCase(word, "gmt") or std.ascii.eqlIgnoreCase(word, "z")) {
                offset = 0;
                utc = true;
            } else if (std.ascii.eqlIgnoreCase(word, "t") and has_time == false) {
                // ISO 8601 date/time separator
            } else if (zoneOffset(word)) |z| {
                offset = z;
                utc = false;
            } else return null;
            found_anything = true;
            i = j;
        } else if ((c == '+' or c == '-') and i + 1 < s.len and std.ascii.isDigit(s[i + 1]) and (has_time or year != null)) {
            // Numeric offset: +HH, +HHMM, +HH:MM
            var k = i + 1;
            const hh = readTwoDigits(s, &k) orelse return null;
            var mm: u8 = 0;
            if (k < s.len and s[k] == ':') k += 1;
            if (k < s.len and std.ascii.isDigit(s[k])) mm = readTwoDigits(s, &k) orelse return null;
            const total: i32 = @as(i32, hh) * 3600 + @as(i32, mm) * 60;
            offset = if (c == '-') -total else total;
            utc = false;
            i = k;
        } else {
            i += 1;
        }
    }
    if (!found_anything) return null;

    // Loose numbers: a 4-digit (or > 31) number is the year, others the day.
    for (loose_numbers[0..n_loose]) |n| {
        if (n > 31) {
            if (year != null) return null;
            year = n;
        } else if (day == null) {
            if (n < 1) return null;
            day = @intCast(n);
        } else return null;
    }

    if (pm) |is_pm| {
        // 12-hour clock: 12am is midnight, 1pm..11pm add 12.
        if (is_pm and hour < 12) hour += 12;
        if (!is_pm and hour == 12) hour = 0;
    }

    const now_fields = (Time{ .epoch = now }).fields();
    const y = year orelse now_fields.year;
    // With only a month (e.g. "June 2020"), the day defaults to the 1st.
    const m = month orelse if (year == null and day == null) now_fields.month else 1;
    const d = day orelse if (month == null and year == null) now_fields.day else 1;

    if (m < 1 or m > 12 or d < 1 or d > daysInMonth(y, m)) return null;
    if (hour > 23 or minute > 59 or second > 60) return null;

    const local = daysFromCivil(y, m, d) * 86400 + @as(i64, hour) * 3600 + @as(i64, minute) * 60 + second;
    return .{ .epoch = local - offset, .offset = offset, .utc = utc };
}

fn isOrdinalSuffix(s: []const u8) bool {
    const suffixes = [_][]const u8{ "st", "nd", "rd", "th" };
    for (suffixes) |suf| if (std.ascii.eqlIgnoreCase(s, suf)) return true;
    return false;
}

fn parseDelimitedDate(s: []const u8, start: usize, sep: u8) ?struct { a: i64, b: i64, c: i64, end: usize } {
    var parts: [3]i64 = undefined;
    var i = start;
    for (0..3) |p| {
        const begin = i;
        while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
        if (i == begin) return null;
        parts[p] = std.fmt.parseInt(i64, s[begin..i], 10) catch return null;
        if (p < 2) {
            if (i >= s.len or s[i] != sep) return null;
            i += 1;
        }
    }
    return .{ .a = parts[0], .b = parts[1], .c = parts[2], .end = i };
}

fn readTwoDigits(s: []const u8, pos: *usize) ?u8 {
    const start = pos.*;
    var i = start;
    while (i < s.len and i < start + 2 and std.ascii.isDigit(s[i])) i += 1;
    if (i == start) return null;
    pos.* = i;
    return std.fmt.parseInt(u8, s[start..i], 10) catch null;
}

/// Index of `word` in `names`, matching the full name or its first three letters.
fn nameIndex(names: []const []const u8, word: []const u8) ?usize {
    for (names, 0..) |name, idx| {
        if (std.ascii.eqlIgnoreCase(word, name)) return idx;
        if (word.len == 3 and std.ascii.eqlIgnoreCase(word, name[0..3])) return idx;
        // "Sept"
        if (idx == 8 and std.ascii.eqlIgnoreCase(word, "sept")) return idx;
    }
    return null;
}

/// US zone abbreviations Ruby's parser knows.
fn zoneOffset(word: []const u8) ?i32 {
    const zones = [_]struct { []const u8, i32 }{
        .{ "est", -5 }, .{ "edt", -4 }, .{ "cst", -6 }, .{ "cdt", -5 },
        .{ "mst", -7 }, .{ "mdt", -6 }, .{ "pst", -8 }, .{ "pdt", -7 },
    };
    for (zones) |z| if (std.ascii.eqlIgnoreCase(word, z[0])) return z[1] * 3600;
    return null;
}

/// Format like Ruby's `Time#strftime`.
pub fn strftime(allocator: Allocator, t: Time, format: []const u8) Allocator.Error![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    writeStrftime(&out.writer, t, format) catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

const Spec = struct {
    no_pad: bool = false,
    space_pad: bool = false,
    zero_pad: bool = false,
    upper: bool = false,
    swap_case: bool = false,
    colons: u8 = 0,
    width: ?usize = null,
};

fn writeStrftime(w: *std.Io.Writer, t: Time, format: []const u8) std.Io.Writer.Error!void {
    const f = t.fields();
    var i: usize = 0;
    while (i < format.len) {
        if (format[i] != '%' or i + 1 >= format.len) {
            try w.writeByte(format[i]);
            i += 1;
            continue;
        }
        const start = i;
        i += 1;
        var spec: Spec = .{};
        // Flags
        while (i < format.len) : (i += 1) {
            switch (format[i]) {
                '-' => spec.no_pad = true,
                '_' => spec.space_pad = true,
                '0' => spec.zero_pad = true,
                '^' => spec.upper = true,
                '#' => spec.swap_case = true,
                ':' => spec.colons += 1,
                else => break,
            }
        }
        // Width
        const width_start = i;
        while (i < format.len and std.ascii.isDigit(format[i])) i += 1;
        if (i > width_start) spec.width = std.fmt.parseInt(usize, format[width_start..i], 10) catch null;
        // E and O modifiers are accepted and ignored before a valid conversion.
        if (i + 1 < format.len and (format[i] == 'E' or format[i] == 'O') and std.ascii.isAlphabetic(format[i + 1])) i += 1;
        if (i >= format.len) {
            try w.writeAll(format[start..]);
            break;
        }
        const conv = format[i];
        i += 1;
        if (!try writeConversion(w, t, f, conv, spec)) {
            // Unknown conversion: output it verbatim, as Ruby does.
            try w.writeAll(format[start..i]);
        }
    }
}

fn writeConversion(w: *std.Io.Writer, t: Time, f: Time.Fields, conv: u8, spec: Spec) std.Io.Writer.Error!bool {
    const hour12: u8 = if (f.hour % 12 == 0) 12 else f.hour % 12;
    switch (conv) {
        'Y' => try writeNumber(w, f.year, 4, '0', spec),
        'C' => try writeNumber(w, @divFloor(f.year, 100), 2, '0', spec),
        'y' => try writeNumber(w, @mod(f.year, 100), 2, '0', spec),
        'm' => try writeNumber(w, f.month, 2, '0', spec),
        'd' => try writeNumber(w, f.day, 2, '0', spec),
        'e' => try writeNumber(w, f.day, 2, ' ', spec),
        'j' => try writeNumber(w, f.yday, 3, '0', spec),
        'H' => try writeNumber(w, f.hour, 2, '0', spec),
        'k' => try writeNumber(w, f.hour, 2, ' ', spec),
        'I' => try writeNumber(w, hour12, 2, '0', spec),
        'l' => try writeNumber(w, hour12, 2, ' ', spec),
        'M' => try writeNumber(w, f.minute, 2, '0', spec),
        'S' => try writeNumber(w, f.second, 2, '0', spec),
        'L' => try writeNumber(w, 0, spec.width orelse 3, '0', .{}),
        'N' => try writeNumber(w, 0, spec.width orelse 9, '0', .{}),
        'u' => try writeNumber(w, if (f.weekday == 0) 7 else f.weekday, 1, '0', spec),
        'w' => try writeNumber(w, f.weekday, 1, '0', spec),
        's' => try writeNumber(w, t.epoch, 1, '0', spec),
        'U' => try writeNumber(w, @divFloor(@as(i64, f.yday) - 1 + 7 - f.weekday, 7), 2, '0', spec),
        'W' => try writeNumber(w, @divFloor(@as(i64, f.yday) - 1 + 7 - @mod(@as(i64, f.weekday) + 6, 7), 7), 2, '0', spec),
        'G' => try writeNumber(w, isoWeek(f).year, 4, '0', spec),
        'g' => try writeNumber(w, @mod(isoWeek(f).year, 100), 2, '0', spec),
        'V' => try writeNumber(w, isoWeek(f).week, 2, '0', spec),
        'B' => try writeText(w, month_names[f.month - 1], spec, false),
        'b', 'h' => try writeText(w, month_names[f.month - 1][0..3], spec, false),
        'A' => try writeText(w, day_names[f.weekday], spec, false),
        'a' => try writeText(w, day_names[f.weekday][0..3], spec, false),
        'p' => try writeText(w, if (f.hour < 12) "AM" else "PM", spec, true),
        'P' => try writeText(w, if (f.hour < 12) "am" else "pm", spec, false),
        'Z' => try writeText(w, if (t.utc) "UTC" else "", spec, false),
        'z' => try writeOffset(w, t.offset, spec.colons),
        'n' => try w.writeByte('\n'),
        't' => try w.writeByte('\t'),
        '%' => try w.writeByte('%'),
        'c' => try writeComposite(w, t, "%a %b %e %H:%M:%S %Y", spec),
        'D', 'x' => try writeComposite(w, t, "%m/%d/%y", spec),
        'F' => try writeComposite(w, t, "%Y-%m-%d", spec),
        'T', 'X' => try writeComposite(w, t, "%H:%M:%S", spec),
        'R' => try writeComposite(w, t, "%H:%M", spec),
        'r' => try writeComposite(w, t, "%I:%M:%S %p", spec),
        'v' => try writeComposite(w, t, "%e-%^b-%Y", spec),
        else => return false,
    }
    return true;
}

fn writeComposite(w: *std.Io.Writer, t: Time, format: []const u8, spec: Spec) std.Io.Writer.Error!void {
    if (spec.width == null and !spec.upper) return writeStrftime(w, t, format);
    var buf: [128]u8 = undefined;
    var fixed: std.Io.Writer = .fixed(&buf);
    writeStrftime(&fixed, t, format) catch {};
    try writeText(w, fixed.buffered(), spec, false);
}

fn writeNumber(w: *std.Io.Writer, n: i64, default_width: usize, default_pad: u8, spec: Spec) std.Io.Writer.Error!void {
    var buf: [24]u8 = undefined;
    const digits = std.fmt.bufPrint(&buf, "{d}", .{@abs(n)}) catch unreachable;
    const sign_len: usize = if (n < 0) 1 else 0;
    const width = if (spec.no_pad) 0 else spec.width orelse default_width;
    const pad: u8 = if (spec.space_pad) ' ' else if (spec.zero_pad) '0' else default_pad;
    const padding = width -| (digits.len + sign_len);
    if (pad == ' ') try w.splatByteAll(' ', padding);
    if (n < 0) try w.writeByte('-');
    if (pad == '0') try w.splatByteAll('0', padding);
    try w.writeAll(digits);
}

fn writeText(w: *std.Io.Writer, text: []const u8, spec: Spec, swap_lowers: bool) std.Io.Writer.Error!void {
    const width = if (spec.no_pad) 0 else spec.width orelse 0;
    const pad: u8 = if (spec.zero_pad) '0' else ' ';
    try w.splatByteAll(pad, width -| text.len);
    for (text) |c| {
        const out = if (spec.upper) std.ascii.toUpper(c) else if (spec.swap_case) (if (swap_lowers) std.ascii.toLower(c) else std.ascii.toUpper(c)) else c;
        try w.writeByte(out);
    }
}

fn writeOffset(w: *std.Io.Writer, offset: i32, colons: u8) std.Io.Writer.Error!void {
    const abs: u32 = @abs(offset);
    try w.writeByte(if (offset < 0) '-' else '+');
    const sep: []const u8 = if (colons > 0) ":" else "";
    try w.print("{d:0>2}{s}{d:0>2}", .{ abs / 3600, sep, abs / 60 % 60 });
    if (colons >= 2) try w.print(":{d:0>2}", .{abs % 60});
}

/// ISO 8601 week-based year and week number.
fn isoWeek(f: Time.Fields) struct { year: i64, week: i64 } {
    const iso_wday: i64 = if (f.weekday == 0) 7 else f.weekday; // Monday = 1
    const week = @divFloor(@as(i64, f.yday) - iso_wday + 10, 7);
    if (week < 1) {
        const prev_days: i64 = if (isLeap(f.year - 1)) 366 else 365;
        const prev = Time.Fields{ .year = f.year - 1, .month = 12, .day = 31, .hour = 0, .minute = 0, .second = 0, .weekday = @intCast(@mod(@as(i64, f.weekday) - @as(i64, f.yday), 7)), .yday = @intCast(prev_days) };
        return isoWeek(prev);
    }
    const days_in_year: i64 = if (isLeap(f.year)) 366 else 365;
    if (week == 53 and @as(i64, f.yday) - iso_wday + 4 > days_in_year) return .{ .year = f.year + 1, .week = 1 };
    return .{ .year = f.year, .week = week };
}

/// The `date` filter. Returns the input unchanged when the format is empty or the
/// input isn't a date.
pub fn date(allocator: Allocator, input: Value, format_value: Value, now: ?i64) FilterError!Value {
    const format = try common.toStr(allocator, format_value);
    if (format.len == 0) return input;
    const t = toTime(input, now) orelse return input;
    return .{ .string = try strftime(allocator, t, format) };
}

// Tests
const testing = std.testing;

fn expectFormat(expected: []const u8, input: []const u8, format: []const u8) !void {
    const t = parse(input, 1704067318) orelse return error.TestUnexpectedNull;
    const s = try strftime(testing.allocator, t, format);
    defer testing.allocator.free(s);
    try testing.expectEqualStrings(expected, s);
}

test "strftime matches Ruby" {
    const t = "2020-06-05 14:03:07";
    try expectFormat("2020|20|20|06|June|Jun|Jun|05| 5|157", t, "%Y|%C|%y|%m|%B|%b|%h|%d|%e|%j");
    try expectFormat("14|14|02| 2|pm|PM|03|07|000|000000000", t, "%H|%k|%I|%l|%P|%p|%M|%S|%L|%N");
    try expectFormat("+0000|+00:00|+00:00:00|UTC|Friday|Fri|5|5", t, "%z|%:z|%::z|%Z|%A|%a|%u|%w");
    try expectFormat("2020|20|23|22|22|1591365787", t, "%G|%g|%V|%U|%W|%s");
    try expectFormat("\n|\t|%|Fri Jun  5 14:03:07 2020|06/05/20|06/05/20|2020-06-05", t, "%n|%t|%%|%c|%D|%x|%F");
    try expectFormat("14:03:07|14:03:07|14:03|02:03:07 PM| 5-JUN-2020|%+|%Q", t, "%T|%X|%R|%r|%v|%+|%Q");
    try expectFormat(" 5|JUN|05|5|JUNE|0000002020|6|FRI|pm|2|20|%E", t, "%_d|%^b|%0d|%-d|%#B|%10Y|%-m|%^a|%#p|%-l|%Oy|%E");
    try expectFormat("2020 20 01 52 52", "2019-12-30", "%G %g %V %U %W");
    try expectFormat("01 00 01", "2020-01-05", "%U %W %V");
}

test "parse handles common formats and zones" {
    try expectFormat("2004-07-16 01:00:00", "Fri Jul 16 01:00:00 2004", "%F %T");
    try expectFormat("2004-07-16", "16/07/2004", "%F");
    try expectFormat("2004-07-16", "2004/07/16", "%F");
    try expectFormat("2004-07-16", "July 16, 2004", "%F");
    try expectFormat("2004-07-16", "16 July 2004", "%F");
    try expectFormat("2024-01-01 10:30", "10:30", "%F %R");
    try expectFormat("2024-07-16", "Jul 16", "%F");
    try expectFormat("2020-06-01", "June 2020", "%F");
    try expectFormat("14:30 UTC", "2020-06-15T14:30:00Z", "%R %Z");
    try expectFormat("14:30", "2020-06-15 2:30pm", "%R");
    try expectFormat("10|-0400||1152108000", "2006-07-05 10:00:00 -04:00", "%H|%z|%Z|%s");
    try expectFormat("14:30:45 -0400", "2020-06-15 14:30:45 -0400", "%T %z");
    try expectFormat("1592222400 UTC", "2020-06-15 12:00:00 UTC", "%s %Z");
    try testing.expect(parse("abc", 0) == null);
    try testing.expect(parse("2020-02-30", 0) == null);
}

test "toTime handles timestamps and now" {
    try testing.expectEqual(@as(i64, -86400), toTime(.{ .integer = -86400 }, null).?.epoch);
    try testing.expectEqual(@as(i64, 1152098955), toTime(.{ .string = "1152098955" }, null).?.epoch);
    try testing.expectEqual(@as(i64, 42), toTime(.{ .string = "Today" }, 42).?.epoch);
    try testing.expect(toTime(.{ .string = "now" }, null) == null);
    try testing.expect(toTime(.{ .float = 1.5 }, null) == null);
    try testing.expectEqual(@as(i64, 1900), (Time{ .epoch = toTime(.{ .string = "1900-01-01" }, 0).?.epoch }).fields().year);
}
