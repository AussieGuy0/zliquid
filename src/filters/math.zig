//! Math filters, following Liquid's semantics: operands go through `Utils.to_number`
//! (see `Value.toNumeric`), integer operands give integer results, and float
//! arithmetic is done on the floats' decimal representations like Ruby's BigDecimal,
//! so `0.1 | plus: 0.2` is `0.3`.
const std = @import("std");
const Value = @import("../value.zig").Value;
const Decimal = @import("../value.zig").Decimal;

pub const MathError = error{
    /// Integer division or modulo by zero ("divided by 0").
    ZeroDivision,
    /// Rounding NaN or Infinity to an integer.
    FloatDomain,
};

const Op = enum { add, sub, mul, div, mod };

fn toFloat(v: Value) f64 {
    return switch (v) {
        .integer => |n| @floatFromInt(n),
        .float => |f| f,
        else => unreachable,
    };
}

/// Round a float result to the number of decimal places the exact decimal answer
/// can have, so binary rounding noise (0.30000000000000004) disappears.
fn exactDecimal(result: f64, places: u32) f64 {
    if (!std.math.isFinite(result) or places > 15) return result;
    var d = Decimal.fromFloat(result);
    d.round(@intCast(places));
    return d.toFloat();
}

fn decimalPlaces(v: Value) u32 {
    return switch (v) {
        .integer => 0,
        .float => |f| if (std.math.isFinite(f)) Decimal.fromFloat(f).scale() else 0,
        else => unreachable,
    };
}

fn apply(input: Value, operand: Value, op: Op) MathError!Value {
    const a = input.toNumeric();
    const b = operand.toNumeric();

    if (a == .integer and b == .integer) {
        const x = a.integer;
        const y = b.integer;
        const result: ?i64 = switch (op) {
            .add => std.math.add(i64, x, y) catch null,
            .sub => std.math.sub(i64, x, y) catch null,
            .mul => std.math.mul(i64, x, y) catch null,
            .div => blk: {
                if (y == 0) return error.ZeroDivision;
                if (x == std.math.minInt(i64) and y == -1) break :blk null;
                break :blk @divFloor(x, y);
            },
            .mod => blk: {
                if (y == 0) return error.ZeroDivision;
                if (y == -1) break :blk 0;
                break :blk flooredMod(i64, x, y);
            },
        };
        if (result) |r| return .{ .integer = r };
        // Overflow: Ruby would switch to a bignum; fall back to a float.
    }

    const x = toFloat(a);
    const y = toFloat(b);
    return .{ .float = switch (op) {
        .add => exactDecimal(x + y, @max(decimalPlaces(a), decimalPlaces(b))),
        .sub => exactDecimal(x - y, @max(decimalPlaces(a), decimalPlaces(b))),
        .mul => exactDecimal(x * y, decimalPlaces(a) + decimalPlaces(b)),
        .div => x / y,
        .mod => blk: {
            if (y == 0) return error.ZeroDivision;
            break :blk exactDecimal(flooredMod(f64, x, y), @max(decimalPlaces(a), decimalPlaces(b)));
        },
    } };
}

/// Modulo with the sign of the divisor, like Ruby's `%`.
fn flooredMod(comptime T: type, x: T, y: T) T {
    const r = @rem(x, y);
    return if (r != 0 and ((r < 0) != (y < 0))) r + y else r;
}

/// Add a number to a value
pub fn plus(input: Value, operand: Value) MathError!Value {
    return apply(input, operand, .add);
}

/// Subtract a number from a value
pub fn minus(input: Value, operand: Value) MathError!Value {
    return apply(input, operand, .sub);
}

/// Multiply a value by a number
pub fn times(input: Value, operand: Value) MathError!Value {
    return apply(input, operand, .mul);
}

/// Divide a value by a number. Integer division floors; integer division by zero is an error.
pub fn divided_by(input: Value, operand: Value) MathError!Value {
    return apply(input, operand, .div);
}

/// Modulo with the sign of the divisor. Modulo by zero is an error.
pub fn modulo(input: Value, operand: Value) MathError!Value {
    return apply(input, operand, .mod);
}

/// Get the absolute value
pub fn abs(input: Value) Value {
    return switch (input.toNumeric()) {
        .integer => |n| if (n == std.math.minInt(i64)) .{ .float = -@as(f64, @floatFromInt(n)) } else .{ .integer = if (n < 0) -n else n },
        .float => |f| .{ .float = @abs(f) },
        else => unreachable,
    };
}

fn floatToInteger(f: f64) MathError!Value {
    if (!std.math.isFinite(f)) return error.FloatDomain;
    // Beyond i64, keep the (already integral) float rather than overflow.
    if (f >= 9.2233720368547758e18 or f < -9.2233720368547758e18) return .{ .float = f };
    return .{ .integer = @intFromFloat(f) };
}

/// Round up to the nearest integer
pub fn ceil(input: Value) MathError!Value {
    return switch (input.toNumeric()) {
        .integer => |n| .{ .integer = n },
        .float => |f| floatToInteger(@ceil(f)),
        else => unreachable,
    };
}

/// Round down to the nearest integer
pub fn floor(input: Value) MathError!Value {
    return switch (input.toNumeric()) {
        .integer => |n| .{ .integer = n },
        .float => |f| floatToInteger(@floor(f)),
        else => unreachable,
    };
}

/// Round half away from zero. With no (or zero or negative) `places` the result is
/// an integer; otherwise a float input stays a float.
pub fn round(input: Value, places_value: ?Value) MathError!Value {
    const places: i64 = if (places_value) |p| switch (p.toNumeric()) {
        .integer => |n| n,
        .float => |f| if (std.math.isFinite(f)) @intFromFloat(@trunc(@max(@min(f, 1e6), -1e6))) else 0,
        else => unreachable,
    } else 0;
    const clamped: i32 = @intCast(std.math.clamp(places, -400, 400));

    switch (input.toNumeric()) {
        .integer => |n| {
            if (clamped >= 0) return .{ .integer = n };
            // Integer#round with negative digits: round half away from zero.
            if (clamped < -18) return .{ .integer = 0 };
            const unit = std.math.powi(i64, 10, @intCast(-clamped)) catch unreachable;
            const half = @divTrunc(unit, 2);
            const rem = @rem(n, unit);
            var base = n - rem;
            if (@abs(rem) >= half) {
                base = if (n < 0) (std.math.sub(i64, base, unit) catch return .{ .float = @floatFromInt(base - unit) }) else (std.math.add(i64, base, unit) catch return .{ .float = @as(f64, @floatFromInt(base)) + @as(f64, @floatFromInt(unit)) });
            }
            return .{ .integer = base };
        },
        .float => |f| {
            if (!std.math.isFinite(f)) {
                if (clamped <= 0) return error.FloatDomain;
                return .{ .float = f };
            }
            var d = Decimal.fromFloat(f);
            d.round(clamped);
            const rounded = d.toFloat();
            if (clamped <= 0) return floatToInteger(rounded);
            return .{ .float = rounded };
        },
        else => unreachable,
    }
}

fn compareNumbers(a: Value, b: Value) std.math.Order {
    if (a == .integer and b == .integer) return std.math.order(a.integer, b.integer);
    return std.math.order(toFloat(a), toFloat(b));
}

/// The larger of the input and `minimum`.
pub fn at_least(input: Value, minimum: Value) Value {
    const a = input.toNumeric();
    const b = minimum.toNumeric();
    return if (compareNumbers(b, a) == .gt) b else a;
}

/// The smaller of the input and `maximum`.
pub fn at_most(input: Value, maximum: Value) Value {
    const a = input.toNumeric();
    const b = maximum.toNumeric();
    return if (compareNumbers(b, a) == .lt) b else a;
}

// Tests
const testing = std.testing;

fn int(n: i64) Value {
    return .{ .integer = n };
}

fn flt(f: f64) Value {
    return .{ .float = f };
}

fn str(s: []const u8) Value {
    return .{ .string = s };
}

test "plus/minus/times keep integers and use exact decimals for floats" {
    try testing.expectEqual(int(5), try plus(int(2), int(3)));
    try testing.expectEqual(flt(0.3), try plus(flt(0.1), flt(0.2)));
    try testing.expectEqual(flt(5.0), try plus(str("3.5"), flt(1.5)));
    try testing.expectEqual(flt(2.0), try plus(str("1"), str("1.0")));
    try testing.expectEqual(int(1), try plus(int(1), .nil));
    try testing.expectEqual(flt(0.0), try plus(try plus(flt(0.1), flt(0.2)), flt(-0.3)));
    try testing.expectEqual(flt(7.25), try times(flt(0.0725), int(100)));
    try testing.expectEqual(flt(-7.25), try times(str("-0.0725"), int(100)));
    try testing.expectEqual(flt(3.3), try times(flt(1.1), int(3)));
    try testing.expectEqual(flt(0.01), try times(flt(0.1), flt(0.1)));
    try testing.expectEqual(int(-1), try minus(int(2), int(3)));
}

test "divided_by and modulo" {
    try testing.expectEqual(int(-4), try divided_by(int(-7), int(2)));
    try testing.expectEqual(int(5), try divided_by(int(10), str("2")));
    try testing.expectEqual(flt(3.5), try divided_by(flt(7.0), int(2)));
    try testing.expectEqual(flt(2.857142857142857), try divided_by(int(20), flt(7.0)));
    try testing.expectEqual(flt(2.0), try divided_by(int(3), flt(1.5)));
    try testing.expectError(error.ZeroDivision, divided_by(int(10), int(0)));
    try testing.expect(std.math.isPositiveInf((try divided_by(flt(10.0), int(0))).float));
    try testing.expectEqual(int(2), try modulo(int(-7), int(3)));
    try testing.expectEqual(flt(1.5), try modulo(flt(7.5), int(2)));
    try testing.expectError(error.ZeroDivision, modulo(int(10), int(0)));
    try testing.expectError(error.ZeroDivision, modulo(int(10), flt(0.0)));
}

test "abs, ceil, floor, round, at_least, at_most" {
    try testing.expectEqual(int(0), abs(.{ .bool = true }));
    try testing.expectEqual(int(3), abs(int(-3)));
    try testing.expectEqual(flt(0.0), abs(flt(0.0)));
    try testing.expectEqual(int(2), try ceil(flt(1.5)));
    try testing.expectEqual(int(-2), try floor(flt(-1.5)));
    try testing.expectEqual(int(0), try ceil(.{ .bool = true }));
    try testing.expectEqual(int(3), try round(flt(2.5), null));
    try testing.expectEqual(int(-3), try round(flt(-2.5), null));
    try testing.expectEqual(flt(1.26), try round(flt(1.255), int(2)));
    try testing.expectEqual(int(5), try round(int(5), int(2)));
    try testing.expectEqual(int(1200), try round(flt(1234.5678), int(-2)));
    try testing.expectEqual(int(1300), try round(int(1250), int(-2)));
    try testing.expectEqual(int(2), try round(int(2), flt(1.5)));
    try testing.expectEqual(flt(5.5), at_least(int(4), flt(5.5)));
    try testing.expectEqual(flt(4.0), at_most(flt(4.0), int(5)));
}
