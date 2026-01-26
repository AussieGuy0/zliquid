const std = @import("std");
const Allocator = std.mem.Allocator;

/// Increment tag: {% increment name %}
/// Creates/increments a counter variable and outputs its value
pub const Increment = struct {
    variable_name: []const u8,

    pub fn getVariableName(self: Increment) []const u8 {
        return self.variable_name;
    }

    pub fn deinit(self: Increment, allocator: Allocator) void {
        allocator.free(self.variable_name);
    }
};

/// Decrement tag: {% decrement name %}
/// Creates/decrements a counter variable and outputs its value
pub const Decrement = struct {
    variable_name: []const u8,

    pub fn getVariableName(self: Decrement) []const u8 {
        return self.variable_name;
    }

    pub fn deinit(self: Decrement, allocator: Allocator) void {
        allocator.free(self.variable_name);
    }
};
