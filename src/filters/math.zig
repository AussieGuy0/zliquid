const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = @import("../value.zig").Value;

/// Add a number to a value
pub fn plus(allocator: Allocator, value: Value, operand: f64) !Value {
    _ = allocator;
    const num = try value.toNumber();
    return Value{ .number = num + operand };
}

/// Subtract a number from a value
pub fn minus(allocator: Allocator, value: Value, operand: f64) !Value {
    _ = allocator;
    const num = try value.toNumber();
    return Value{ .number = num - operand };
}

/// Multiply a value by a number
pub fn times(allocator: Allocator, value: Value, operand: f64) !Value {
    _ = allocator;
    const num = try value.toNumber();
    return Value{ .number = num * operand };
}

/// Divide a value by a number
pub fn divided_by(allocator: Allocator, value: Value, operand: f64) !Value {
    _ = allocator;
    const num = try value.toNumber();
    if (operand == 0) {
        return Value{ .number = 0 };
    }
    // Integer division if both are integers
    const result = num / operand;
    // Check if both operands are integers for integer division
    if (@floor(num) == num and @floor(operand) == operand) {
        return Value{ .number = @floor(result) };
    }
    return Value{ .number = result };
}

/// Get the modulo of a value
pub fn modulo(allocator: Allocator, value: Value, operand: f64) !Value {
    _ = allocator;
    const num = try value.toNumber();
    if (operand == 0) {
        return Value{ .number = 0 };
    }
    return Value{ .number = @mod(num, operand) };
}

/// Get the absolute value
pub fn abs(allocator: Allocator, value: Value) !Value {
    _ = allocator;
    const num = try value.toNumber();
    return Value{ .number = @abs(num) };
}

/// Round up to the nearest integer
pub fn ceil(allocator: Allocator, value: Value) !Value {
    _ = allocator;
    const num = try value.toNumber();
    return Value{ .number = @ceil(num) };
}

/// Round down to the nearest integer
pub fn floor(allocator: Allocator, value: Value) !Value {
    _ = allocator;
    const num = try value.toNumber();
    return Value{ .number = @floor(num) };
}

/// Round to the nearest integer or to a specific number of decimal places
pub fn round(allocator: Allocator, value: Value, decimals: ?usize) !Value {
    _ = allocator;
    const num = try value.toNumber();
    const places = decimals orelse 0;

    if (places == 0) {
        return Value{ .number = @round(num) };
    }

    // Round to specified decimal places
    const multiplier = std.math.pow(f64, 10.0, @as(f64, @floatFromInt(places)));
    return Value{ .number = @round(num * multiplier) / multiplier };
}

/// Get at least value
pub fn at_least(allocator: Allocator, value: Value, minimum: f64) !Value {
    _ = allocator;
    const num = try value.toNumber();
    return Value{ .number = @max(num, minimum) };
}

/// Get at most value
pub fn at_most(allocator: Allocator, value: Value, maximum: f64) !Value {
    _ = allocator;
    const num = try value.toNumber();
    return Value{ .number = @min(num, maximum) };
}
