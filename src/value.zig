const std = @import("std");
const Allocator = std.mem.Allocator;

/// Represents a Liquid value. Integers and floats are kept apart because Liquid
/// (following Ruby) renders and computes with them differently: `4.0` stays `4.0`,
/// and `7 | divided_by: 2` is integer division.
pub const Value = union(enum) {
    nil,
    bool: bool,
    integer: i64,
    float: f64,
    string: []const u8,
    array: []const Value,
    object: Object,
    /// A value provided by the host program through callbacks (Ruby
    /// Liquid's drops): properties computed on demand, and optionally its
    /// own output, condition value and items. See `Drop`.
    drop: Drop,

    pub const Object = ObjectMap;

    /// A host object seen by templates, like a Ruby Liquid drop: properties
    /// are looked up when a template asks for them (`{{ product.price }}`),
    /// instead of being converted up front. Make one with `Drop.of(&thing)`
    /// or fill in a `VTable`. The pointer must stay valid while rendering.
    pub const Drop = struct {
        ptr: *const anyopaque,
        vtable: *const VTable,

        /// Errors a drop's callbacks may return; any error fails the render
        /// (or is written inline), with its name as the message unless
        /// `liquid.errorMessage` knows it.
        pub const Error = anyerror;

        pub const VTable = struct {
            /// `drop.name` and `drop['name']`. Return null for a missing
            /// property (nil). The result is the caller's: allocate it with
            /// `allocator` (the render arena) or return static data.
            get: *const fn (ptr: *const anyopaque, allocator: Allocator, key: []const u8) Error!?Value,
            /// The drop's output and string form (`{{ drop }}`, string
            /// filters). Without it, a drop renders as nothing.
            write: ?*const fn (ptr: *const anyopaque, w: *std.Io.Writer) std.Io.Writer.Error!void = null,
            /// The value conditions, `case` and comparisons use (Ruby's
            /// `to_liquid_value`), e.g. a number or bool. Without it, the drop
            /// itself: truthy, and equal only to itself.
            value: ?*const fn (ptr: *const anyopaque, allocator: Allocator) Error!Value = null,
            /// The drop's items, for `for` loops and array filters, and its
            /// `size`, `first` and `last` (unless `get` returns them). Without
            /// it, the drop is a single item.
            items: ?*const fn (ptr: *const anyopaque, allocator: Allocator) Error![]const Value = null,
        };

        /// A drop for a pointer to a struct with these methods (only
        /// `liquidGet` is required):
        ///
        ///     pub fn liquidGet(self: *const T, allocator: Allocator, key: []const u8) !?Value
        ///     pub fn liquidWrite(self: *const T, w: *std.Io.Writer) std.Io.Writer.Error!void
        ///     pub fn liquidValue(self: *const T, allocator: Allocator) !Value
        ///     pub fn liquidItems(self: *const T, allocator: Allocator) ![]const Value
        pub fn of(ptr: anytype) Drop {
            const P = @TypeOf(ptr);
            const T = @typeInfo(P).pointer.child;
            const gen = struct {
                fn cast(p: *const anyopaque) *const T {
                    return @ptrCast(@alignCast(p));
                }
                fn get(p: *const anyopaque, allocator: Allocator, key: []const u8) Error!?Value {
                    return cast(p).liquidGet(allocator, key);
                }
                fn write(p: *const anyopaque, w: *std.Io.Writer) std.Io.Writer.Error!void {
                    return cast(p).liquidWrite(w);
                }
                fn value(p: *const anyopaque, allocator: Allocator) Error!Value {
                    return cast(p).liquidValue(allocator);
                }
                fn itemsOf(p: *const anyopaque, allocator: Allocator) Error![]const Value {
                    return cast(p).liquidItems(allocator);
                }
                const vtable: VTable = .{
                    .get = get,
                    .write = if (@hasDecl(T, "liquidWrite")) write else null,
                    .value = if (@hasDecl(T, "liquidValue")) value else null,
                    .items = if (@hasDecl(T, "liquidItems")) itemsOf else null,
                };
            };
            return .{ .ptr = ptr, .vtable = &gen.vtable };
        }

        /// `drop.key`: the property, or for `size`/`first`/`last` the drop's
        /// items when `get` has none. Null means nil.
        pub fn property(self: Drop, allocator: Allocator, key: []const u8) Error!?Value {
            if (try self.vtable.get(self.ptr, allocator, key)) |v| return v;
            if (self.vtable.items) |itemsFn| {
                const list = try itemsFn(self.ptr, allocator);
                if (std.mem.eql(u8, key, "size")) return .{ .integer = @intCast(list.len) };
                if (std.mem.eql(u8, key, "first") and list.len > 0) return list[0];
                if (std.mem.eql(u8, key, "last") and list.len > 0) return list[list.len - 1];
            }
            return null;
        }

        /// The value for conditions (see `VTable.value`).
        pub fn conditionValue(self: Drop, allocator: Allocator) Error!Value {
            if (self.vtable.value) |valueFn| return valueFn(self.ptr, allocator);
            return .{ .drop = self };
        }

        /// The drop's items, or null if it isn't a collection.
        pub fn items(self: Drop, allocator: Allocator) Error!?[]const Value {
            if (self.vtable.items) |itemsFn| return try itemsFn(self.ptr, allocator);
            return null;
        }
    };

    /// Convert value to boolean following Liquid truthiness rules:
    /// - false and nil are falsy
    /// - everything else is truthy
    pub fn toBool(self: Value) bool {
        return self.isTruthy();
    }

    /// Check if value is truthy (in Liquid, only false and nil are falsy)
    pub fn isTruthy(self: Value) bool {
        return switch (self) {
            .nil => false,
            .bool => |b| b,
            else => true,
        };
    }

    /// Convert value to its string form, like Liquid's `Utils.to_s`. Arrays and
    /// hashes use Ruby's inspect format (`["a", 1]`, `{"k"=>"v"}`).
    /// Allocates memory that caller must free.
    pub fn toString(self: Value, allocator: Allocator) ![]u8 {
        switch (self) {
            .nil => return allocator.dupe(u8, ""),
            .string => |s| return allocator.dupe(u8, s),
            else => {
                var out: std.Io.Writer.Allocating = .init(allocator);
                defer out.deinit();
                self.writeString(&out.writer) catch return error.OutOfMemory;
                return out.toOwnedSlice();
            },
        }
    }

    /// Render the value as template output, like `{{ value }}`: nil renders as
    /// nothing and arrays render their elements one after another (recursively).
    pub fn toOutput(self: Value, allocator: Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(allocator);
        defer out.deinit();
        self.writeOutput(&out.writer) catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    pub fn writeOutput(self: Value, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .nil => {},
            .array => |arr| for (arr) |item| try item.writeOutput(w),
            else => try self.writeString(w),
        }
    }

    /// Write the `Utils.to_s` form of the value.
    pub fn writeString(self: Value, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .nil => {},
            .bool => |b| try w.writeAll(if (b) "true" else "false"),
            .integer => |n| try w.print("{d}", .{n}),
            .float => |f| try writeFloat(w, f),
            .string => |s| try w.writeAll(s),
            .array, .object => try self.writeInspect(w),
            .drop => |d| if (d.vtable.write) |writeFn| try writeFn(d.ptr, w),
        }
    }

    /// Write the value in Ruby's `inspect` format.
    pub fn writeInspect(self: Value, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .nil => try w.writeAll("nil"),
            .string => |s| try writeStringInspect(w, s),
            .array => |arr| {
                try w.writeByte('[');
                for (arr, 0..) |item, i| {
                    if (i > 0) try w.writeAll(", ");
                    try item.writeInspect(w);
                }
                try w.writeByte(']');
            },
            .object => |obj| {
                try w.writeByte('{');
                var it = obj.iterator();
                var first = true;
                while (it.next()) |entry| {
                    if (!first) try w.writeAll(", ");
                    first = false;
                    try writeStringInspect(w, entry.key_ptr.*);
                    try w.writeAll("=>");
                    try entry.value_ptr.*.writeInspect(w);
                }
                try w.writeByte('}');
            },
            else => try self.writeString(w),
        }
    }

    /// Convert to a number like Liquid's `Utils.to_number`: integers and floats pass
    /// through, decimal strings ("1.5") become floats, other strings use Ruby's
    /// `String#to_i` (leading integer, else 0), and everything else is 0.
    pub fn toNumeric(self: Value) Value {
        return switch (self) {
            .integer, .float => self,
            .string => |s| parseNumericString(s),
            else => .{ .integer = 0 },
        };
    }

    /// Convert value to an f64 (see `toNumeric`).
    pub fn toNumber(self: Value) !f64 {
        return switch (self.toNumeric()) {
            .integer => |n| @floatFromInt(n),
            .float => |f| f,
            else => unreachable,
        };
    }

    /// Liquid's `blank`: nil, false, whitespace-only strings, and empty
    /// arrays and hashes.
    pub fn isBlank(self: Value) bool {
        return switch (self) {
            .nil => true,
            .bool => |b| !b,
            .integer, .float => false,
            .string => |s| std.mem.trim(u8, s, " \t\n\r\x0b\x0c").len == 0,
            .array => |arr| arr.len == 0,
            .object => |obj| obj.count() == 0,
            .drop => false,
        };
    }

    /// Liquid's `empty`: an empty string, array or hash (nil is not empty).
    pub fn isEmpty(self: Value) bool {
        return switch (self) {
            .string => |s| s.len == 0,
            .array => |arr| arr.len == 0,
            .object => |obj| obj.count() == 0,
            else => false,
        };
    }

    /// Get size of value: characters in a string, items in an array or hash,
    /// 8 for an integer (Ruby's Integer#size), 0 otherwise.
    pub fn size(self: Value) usize {
        return switch (self) {
            .integer => 8,
            .string => |s| utf8Length(s),
            .array => |arr| arr.len,
            .object => |obj| obj.count(),
            else => 0,
        };
    }

    /// Deep equality comparison. Integers and floats compare by numeric value, as in Ruby.
    pub fn equals(self: Value, other: Value) bool {
        switch (self) {
            .integer, .float => switch (other) {
                .integer, .float => {
                    if (self == .integer and other == .integer) return self.integer == other.integer;
                    return (self.toNumber() catch unreachable) == (other.toNumber() catch unreachable);
                },
                else => return false,
            },
            else => {},
        }

        if (@as(std.meta.Tag(Value), self) != @as(std.meta.Tag(Value), other)) {
            return false;
        }

        return switch (self) {
            .nil => true,
            .bool => |a| a == other.bool,
            .integer, .float => unreachable,
            .string => |a| std.mem.eql(u8, a, other.string),
            // The same host object.
            .drop => |a| a.ptr == other.drop.ptr and a.vtable == other.drop.vtable,
            .array => |a| blk: {
                const b = other.array;
                if (a.len != b.len) break :blk false;
                for (a, b) |item_a, item_b| {
                    if (!item_a.equals(item_b)) break :blk false;
                }
                break :blk true;
            },
            .object => |a| blk: {
                const b = other.object;
                if (a.count() != b.count()) break :blk false;
                var it = a.iterator();
                while (it.next()) |entry| {
                    const other_value = b.get(entry.key_ptr.*) orelse break :blk false;
                    if (!entry.value_ptr.*.equals(other_value)) break :blk false;
                }
                break :blk true;
            },
        };
    }

    /// Ruby's `<=>`: numbers compare with numbers, strings with strings (bytewise),
    /// booleans and nil only with equal values. Returns null when not comparable.
    pub fn compare(self: Value, other: Value) ?std.math.Order {
        switch (self) {
            .integer, .float => switch (other) {
                .integer, .float => {
                    if (self == .integer and other == .integer) return std.math.order(self.integer, other.integer);
                    const a = self.toNumber() catch unreachable;
                    const b = other.toNumber() catch unreachable;
                    if (std.math.isNan(a) or std.math.isNan(b)) return null;
                    return std.math.order(a, b);
                },
                else => return null,
            },
            .string => |a| return if (other == .string) std.mem.order(u8, a, other.string) else null,
            .array => |a| {
                if (other != .array) return null;
                const b = other.array;
                for (a[0..@min(a.len, b.len)], b[0..@min(a.len, b.len)]) |x, y| {
                    const ord = x.compare(y) orelse return null;
                    if (ord != .eq) return ord;
                }
                return std.math.order(a.len, b.len);
            },
            else => return if (self.equals(other)) .eq else null,
        }
    }

    /// Clone a value using the provided allocator
    pub fn clone(self: Value, allocator: Allocator) !Value {
        return switch (self) {
            .nil, .bool, .integer, .float, .drop => self,
            .string => |s| .{ .string = try allocator.dupe(u8, s) },
            .array => |arr| blk: {
                var new_arr = try allocator.alloc(Value, arr.len);
                for (arr, 0..) |item, i| {
                    new_arr[i] = try item.clone(allocator);
                }
                break :blk .{ .array = new_arr };
            },
            .object => |obj| blk: {
                var new_obj = Object.init(allocator);
                try new_obj.ensureTotalCapacity(obj.count());
                var it = obj.iterator();
                while (it.next()) |entry| {
                    const key = try allocator.dupe(u8, entry.key_ptr.*);
                    const value = try entry.value_ptr.*.clone(allocator);
                    new_obj.putAssumeCapacity(key, value);
                }
                break :blk .{ .object = new_obj };
            },
        };
    }

    /// Free memory associated with this value (for strings, arrays, objects)
    pub fn deinit(self: Value, allocator: Allocator) void {
        switch (self) {
            .string => |s| allocator.free(s),
            .array => |arr| {
                // Recursively deinit each array element
                for (arr) |item| {
                    var val = item;
                    val.deinit(allocator);
                }
                allocator.free(arr);
            },
            .object => |obj| {
                // Note: obj is a copy, can't mutate it directly
                // For proper cleanup, use deinitObject helper
                _ = obj;
            },
            else => {},
        }
    }

    /// Helper to properly deinit an object value
    pub fn deinitObject(obj: *Object, allocator: Allocator) void {
        var it = obj.iterator();
        while (it.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            entry.value_ptr.*.deinit(allocator);
        }
        obj.deinit();
    }
};

/// A Liquid hash: string keys mapped to values, keeping insertion order like Ruby
/// hashes. A managed wrapper (it stores its allocator) around `std.array_hash_map.String`.
pub const ObjectMap = struct {
    map: Map = .empty,
    allocator: Allocator,

    const Map = std.array_hash_map.String(Value);
    pub const Iterator = Map.Iterator;
    pub const GetOrPutResult = Map.GetOrPutResult;

    pub fn init(allocator: Allocator) ObjectMap {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ObjectMap) void {
        self.map.deinit(self.allocator);
    }

    pub fn put(self: *ObjectMap, key: []const u8, value: Value) Allocator.Error!void {
        return self.map.put(self.allocator, key, value);
    }

    pub fn putAssumeCapacity(self: *ObjectMap, key: []const u8, value: Value) void {
        self.map.putAssumeCapacity(key, value);
    }

    pub fn getOrPut(self: *ObjectMap, key: []const u8) Allocator.Error!GetOrPutResult {
        return self.map.getOrPut(self.allocator, key);
    }

    pub fn ensureTotalCapacity(self: *ObjectMap, n: usize) Allocator.Error!void {
        return self.map.ensureTotalCapacity(self.allocator, n);
    }

    pub fn get(self: ObjectMap, key: []const u8) ?Value {
        return self.map.get(key);
    }

    pub fn contains(self: ObjectMap, key: []const u8) bool {
        return self.map.contains(key);
    }

    pub fn count(self: ObjectMap) usize {
        return self.map.count();
    }

    pub fn iterator(self: *const ObjectMap) Iterator {
        return self.map.iterator();
    }

    pub fn keys(self: ObjectMap) [][]const u8 {
        return self.map.keys();
    }

    pub fn values(self: ObjectMap) []Value {
        return self.map.values();
    }
};

/// Number of UTF-8 characters in `s`. Invalid bytes count as one character each.
pub fn utf8Length(s: []const u8) usize {
    var count: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (count += 1) {
        i += utf8CharLen(s, i);
    }
    return count;
}

/// Byte length of the UTF-8 character starting at `s[i]` (1 for invalid bytes).
pub fn utf8CharLen(s: []const u8, i: usize) usize {
    const len = std.unicode.utf8ByteSequenceLength(s[i]) catch return 1;
    if (i + len > s.len) return 1;
    _ = std.unicode.utf8Decode(s[i .. i + len]) catch return 1;
    return len;
}

/// Parse a string the way Liquid's `Utils.to_number` does.
fn parseNumericString(raw: []const u8) Value {
    const s = std.mem.trim(u8, raw, " \t\r\n\x0b\x0c\x00");
    if (isDecimalString(s)) {
        return .{ .float = std.fmt.parseFloat(f64, s) catch 0 };
    }
    return .{ .integer = rubyToI(raw) };
}

/// Matches Ruby's `/\A-?\d+\.\d+\z/`.
fn isDecimalString(s: []const u8) bool {
    var i: usize = 0;
    if (i < s.len and s[i] == '-') i += 1;
    const int_start = i;
    while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
    if (i == int_start or i >= s.len or s[i] != '.') return false;
    i += 1;
    const frac_start = i;
    while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
    return i > frac_start and i == s.len;
}

/// Ruby's `String#to_i`: optional leading whitespace and sign, then digits
/// (underscores allowed between digits). Anything else gives 0.
pub fn rubyToI(s: []const u8) i64 {
    var i: usize = 0;
    while (i < s.len and std.ascii.isWhitespace(s[i])) i += 1;
    var negative = false;
    if (i < s.len and (s[i] == '-' or s[i] == '+')) {
        negative = s[i] == '-';
        i += 1;
    }
    var result: i64 = 0;
    var any_digit = false;
    while (i < s.len) : (i += 1) {
        const c = s[i];
        if (std.ascii.isDigit(c)) {
            any_digit = true;
            result = std.math.mul(i64, result, 10) catch std.math.maxInt(i64);
            result = std.math.add(i64, result, c - '0') catch std.math.maxInt(i64);
        } else if (c == '_' and any_digit and i + 1 < s.len and std.ascii.isDigit(s[i + 1])) {
            continue;
        } else break;
    }
    return if (negative) -result else result;
}

/// The shortest decimal digits that round-trip a finite float:
/// `|value| = 0.<digits> * 10^decpt`.
pub const Decimal = struct {
    buf: [32]u8 = undefined,
    len: usize = 0,
    decpt: i32 = 0,
    negative: bool = false,

    pub fn fromFloat(f: f64) Decimal {
        var d: Decimal = .{ .negative = std.math.signbit(f) };
        if (f == 0) {
            d.buf[0] = '0';
            d.len = 1;
            d.decpt = 1;
            return d;
        }
        // Shortest round-trip digits via scientific formatting, e.g. "1.2345e3".
        var sci_buf: [64]u8 = undefined;
        const sci = std.fmt.bufPrint(&sci_buf, "{e}", .{@abs(f)}) catch unreachable;
        const e_pos = std.mem.indexOfScalar(u8, sci, 'e').?;
        const exponent = std.fmt.parseInt(i32, sci[e_pos + 1 ..], 10) catch unreachable;
        for (sci[0..e_pos]) |c| {
            if (c != '.') {
                d.buf[d.len] = c;
                d.len += 1;
            }
        }
        // Drop trailing zeros so the digits are the minimal significand.
        while (d.len > 1 and d.buf[d.len - 1] == '0') d.len -= 1;
        d.decpt = exponent + 1;
        return d;
    }

    pub fn digits(self: *const Decimal) []const u8 {
        return self.buf[0..self.len];
    }

    /// Number of digits after the decimal point.
    pub fn scale(self: *const Decimal) u32 {
        const n: i32 = @intCast(self.len);
        return @intCast(@max(0, n - self.decpt));
    }

    pub fn toFloat(self: *const Decimal) f64 {
        var buf: [64]u8 = undefined;
        const s = std.fmt.bufPrint(&buf, "{s}0.{s}e{d}", .{
            if (self.negative) "-" else "",
            self.digits(),
            self.decpt,
        }) catch unreachable;
        return std.fmt.parseFloat(f64, s) catch unreachable;
    }

    /// Round to `places` digits after the decimal point (negative rounds to tens,
    /// hundreds, ...), half away from zero, on the decimal digits rather than the
    /// binary value, so `1.255` rounds to `1.26` as with Ruby's BigDecimal.
    pub fn round(self: *Decimal, places: i32) void {
        const keep = self.decpt + places;
        if (keep >= @as(i32, @intCast(self.len))) return;
        if (keep < 0) {
            self.setZero();
            return;
        }
        const k: usize = @intCast(keep);
        const round_up = self.buf[k] >= '5';
        self.len = k;
        if (round_up) {
            var i = k;
            while (i > 0) {
                i -= 1;
                if (self.buf[i] == '9') {
                    self.buf[i] = '0';
                } else {
                    self.buf[i] += 1;
                    break;
                }
            } else {
                // Carried out of the most significant digit (or there were no digits).
                std.mem.copyBackwards(u8, self.buf[1 .. self.len + 1], self.buf[0..self.len]);
                self.buf[0] = '1';
                self.len += 1;
                self.decpt += 1;
            }
        }
        while (self.len > 1 and self.buf[self.len - 1] == '0') self.len -= 1;
        if (self.len == 0 or (self.len == 1 and self.buf[0] == '0')) self.setZero();
    }

    fn setZero(self: *Decimal) void {
        self.buf[0] = '0';
        self.len = 1;
        self.decpt = 1;
    }
};

/// Write a float like Ruby's `Float#to_s`: shortest round-trip digits, always with a
/// fractional part ("4.0"), and exponent form for very large or small magnitudes
/// ("1.0e+16", "1.0e-05").
pub fn writeFloat(w: *std.Io.Writer, f: f64) std.Io.Writer.Error!void {
    if (std.math.isNan(f)) return w.writeAll("NaN");
    if (std.math.isInf(f)) return w.writeAll(if (f > 0) "Infinity" else "-Infinity");
    if (f == 0) return w.writeAll(if (std.math.signbit(f)) "-0.0" else "0.0");

    const dec = Decimal.fromFloat(f);
    const digits = dec.digits();
    const decpt = dec.decpt;
    const exponent = decpt - 1;

    if (f < 0) try w.writeByte('-');

    const integral = @floor(f) == f;
    const use_exponent = decpt < -3 or (decpt > 15 and integral) or decpt > 16;
    if (use_exponent) {
        try w.writeByte(digits[0]);
        try w.writeByte('.');
        if (digits.len > 1) try w.writeAll(digits[1..]) else try w.writeByte('0');
        const sign: u8 = if (exponent < 0) '-' else '+';
        try w.print("e{c}{d:0>2}", .{ sign, @abs(exponent) });
    } else if (decpt <= 0) {
        try w.writeAll("0.");
        try w.splatByteAll('0', @intCast(-decpt));
        try w.writeAll(digits);
    } else {
        const int_len: usize = @intCast(decpt);
        if (digits.len <= int_len) {
            try w.writeAll(digits);
            try w.splatByteAll('0', int_len - digits.len);
            try w.writeAll(".0");
        } else {
            try w.writeAll(digits[0..int_len]);
            try w.writeByte('.');
            try w.writeAll(digits[int_len..]);
        }
    }
}

/// Write a string in Ruby's `String#inspect` format.
fn writeStringInspect(w: *std.Io.Writer, s: []const u8) std.Io.Writer.Error!void {
    try w.writeByte('"');
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        switch (c) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\t' => try w.writeAll("\\t"),
            '\r' => try w.writeAll("\\r"),
            0x1b => try w.writeAll("\\e"),
            0x07 => try w.writeAll("\\a"),
            0x08 => try w.writeAll("\\b"),
            0x0b => try w.writeAll("\\v"),
            0x0c => try w.writeAll("\\f"),
            '#' => {
                // Ruby escapes `#` only where it would start interpolation.
                if (i + 1 < s.len and (s[i + 1] == '{' or s[i + 1] == '$' or s[i + 1] == '@')) {
                    try w.writeAll("\\#");
                } else {
                    try w.writeByte('#');
                }
            },
            else => {
                if (c < 0x20 or c == 0x7f) {
                    try w.print("\\u{X:0>4}", .{c});
                } else if (c >= 0x80) {
                    const len = utf8CharLen(s, i);
                    if (len == 1) {
                        try w.print("\\x{X:0>2}", .{c});
                    } else {
                        try w.writeAll(s[i .. i + len]);
                    }
                    i += len;
                    continue;
                } else {
                    try w.writeByte(c);
                }
            },
        }
        i += 1;
    }
    try w.writeByte('"');
}

// Tests
const testing = std.testing;

const nil_value = Value{ .nil = {} };

fn expectString(expected: []const u8, value: Value) !void {
    const s = try value.toString(testing.allocator);
    defer testing.allocator.free(s);
    try testing.expectEqualStrings(expected, s);
}

test "Value.toBool - truthiness" {
    try testing.expectEqual(false, nil_value.toBool());
    try testing.expectEqual(false, (Value{ .bool = false }).toBool());
    try testing.expectEqual(true, (Value{ .bool = true }).toBool());
    try testing.expectEqual(true, (Value{ .integer = 0 }).toBool());
    try testing.expectEqual(true, (Value{ .string = "" }).toBool());
    try testing.expectEqual(true, (Value{ .string = "hello" }).toBool());
}

test "Value.toString - basic types" {
    try expectString("", nil_value);
    try expectString("true", .{ .bool = true });
    try expectString("false", .{ .bool = false });
    try expectString("42", .{ .integer = 42 });
    try expectString("-7", .{ .integer = -7 });
    try expectString("hello", .{ .string = "hello" });
}

test "Value.toString - floats match Ruby" {
    try expectString("4.0", .{ .float = 4.0 });
    try expectString("0.0", .{ .float = 0.0 });
    try expectString("-0.0", .{ .float = -0.0 });
    try expectString("3.14", .{ .float = 3.14 });
    try expectString("0.30000000000000004", .{ .float = 0.30000000000000004 });
    try expectString("1234.3838300038383", .{ .float = 1234.3838300038383 });
    try expectString("100.0", .{ .float = 100.0 });
    try expectString("0.0001", .{ .float = 0.0001 });
    try expectString("1.0e-05", .{ .float = 0.00001 });
    try expectString("2.5e-05", .{ .float = 0.000025 });
    try expectString("100000000000000.0", .{ .float = 1e14 });
    try expectString("1.0e+15", .{ .float = 1e15 });
    try expectString("1000000000000000.5", .{ .float = 1000000000000000.5 });
    try expectString("1.2345678901234568e+16", .{ .float = 12345678901234567.0 });
    try expectString("1.5e+300", .{ .float = 1.5e300 });
}

test "Value.toString - arrays and hashes use Ruby inspect" {
    const items = [_]Value{ .{ .string = "a" }, .{ .integer = 1 }, nil_value, .{ .string = "q\"uote" } };
    try expectString("[\"a\", 1, nil, \"q\\\"uote\"]", .{ .array = &items });

    var obj = Value.Object.init(testing.allocator);
    defer obj.deinit();
    try obj.put("b", .{ .integer = 2 });
    try obj.put("a", .{ .string = "x" });
    try expectString("{\"b\"=>2, \"a\"=>\"x\"}", .{ .object = obj });
}

test "Decimal.round - half away from zero on decimal digits" {
    const cases = [_]struct { f64, i32, f64 }{
        .{ 1.255, 2, 1.26 },
        .{ 3.14159, 2, 3.14 },
        .{ 2.5, 0, 3.0 },
        .{ -2.5, 0, -3.0 },
        .{ 9.99, 1, 10.0 },
        .{ 1234.5678, -2, 1200.0 },
        .{ 0.004, 2, 0.0 },
        .{ 0.005, 2, 0.01 },
        .{ 99.5, -3, 0.0 },
        .{ 950.0, -3, 1000.0 },
    };
    for (cases) |c| {
        var d = Decimal.fromFloat(c[0]);
        d.round(c[1]);
        try testing.expectEqual(c[2], d.toFloat());
    }
}

test "Value.toOutput - arrays render their elements" {
    const inner = [_]Value{ .{ .integer = 2 }, nil_value, .{ .float = 3.5 } };
    const items = [_]Value{ .{ .string = "a" }, .{ .array = &inner } };
    const out = try (Value{ .array = &items }).toOutput(testing.allocator);
    defer testing.allocator.free(out);
    try testing.expectEqualStrings("a23.5", out);
}

test "Value.toNumeric - follows Liquid's to_number" {
    try testing.expectEqual(Value{ .integer = 0 }, nil_value.toNumeric());
    try testing.expectEqual(Value{ .integer = 0 }, (Value{ .bool = true }).toNumeric());
    try testing.expectEqual(Value{ .integer = 42 }, (Value{ .string = "42" }).toNumeric());
    try testing.expectEqual(Value{ .integer = 3 }, (Value{ .string = "3abc" }).toNumeric());
    try testing.expectEqual(Value{ .integer = 1 }, (Value{ .string = "1e5" }).toNumeric());
    try testing.expectEqual(Value{ .float = 1.5 }, (Value{ .string = " 1.5 " }).toNumeric());
    try testing.expectEqual(Value{ .integer = 0 }, (Value{ .string = "invalid" }).toNumeric());
    try testing.expectEqual(@as(f64, 42.0), try (Value{ .integer = 42 }).toNumber());
}

test "Value.isBlank and isEmpty" {
    try testing.expect(nil_value.isBlank());
    try testing.expect((Value{ .string = "" }).isBlank());
    try testing.expect((Value{ .string = " \n\t" }).isBlank());
    try testing.expect(!(Value{ .string = " x " }).isBlank());
    try testing.expect((Value{ .bool = false }).isBlank());
    try testing.expect(!(Value{ .integer = 0 }).isBlank());
    const empty_arr: []Value = &.{};
    try testing.expect((Value{ .array = empty_arr }).isBlank());

    try testing.expect(!nil_value.isEmpty());
    try testing.expect(!(Value{ .bool = false }).isEmpty());
    try testing.expect(!(Value{ .string = " " }).isEmpty());
    try testing.expect((Value{ .string = "" }).isEmpty());
    try testing.expect((Value{ .array = empty_arr }).isEmpty());
}

test "Value.size" {
    try testing.expectEqual(@as(usize, 0), nil_value.size());
    try testing.expectEqual(@as(usize, 5), (Value{ .string = "hello" }).size());
    try testing.expectEqual(@as(usize, 4), (Value{ .string = "고스트빈" }).size());

    const items: [3]Value = @splat(nil_value);
    try testing.expectEqual(@as(usize, 3), (Value{ .array = &items }).size());
}

test "Value.equals" {
    try testing.expect(nil_value.equals(nil_value));
    try testing.expect((Value{ .bool = true }).equals(Value{ .bool = true }));
    try testing.expect(!(Value{ .bool = true }).equals(Value{ .bool = false }));
    try testing.expect((Value{ .integer = 42 }).equals(Value{ .integer = 42 }));
    try testing.expect((Value{ .integer = 42 }).equals(Value{ .float = 42.0 }));
    try testing.expect(!(Value{ .integer = 42 }).equals(Value{ .integer = 43 }));
    try testing.expect(!(Value{ .integer = 1 }).equals(Value{ .string = "1" }));
    try testing.expect((Value{ .string = "hello" }).equals(Value{ .string = "hello" }));
    try testing.expect(!(Value{ .string = "hello" }).equals(Value{ .string = "world" }));
}

test "Value.clone and deinit" {
    const allocator = testing.allocator;

    var original = Value{ .string = "hello" };
    const str_copy = try allocator.dupe(u8, "hello");
    original.string = str_copy;

    var cloned = try original.clone(allocator);
    defer cloned.deinit(allocator);

    // Verify clone is equal but separate
    try testing.expect(original.equals(cloned));
    try testing.expect(original.string.ptr != cloned.string.ptr);

    // Clean up original
    allocator.free(str_copy);
}
