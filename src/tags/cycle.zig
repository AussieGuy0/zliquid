const std = @import("std");
const Allocator = std.mem.Allocator;
const Expression = @import("../ast.zig").Expression;

/// Cycle tag: {% cycle 'one', 'two', 'three' %}
/// Or with group: {% cycle 'group': 'one', 'two', 'three' %}
pub const Cycle = struct {
    group: ?[]const u8,
    values: []Expression,
    /// Source line, for error messages.
    line: u32 = 0,
    /// Source column (1-based; 0 when not known).
    column: u32 = 0,

    pub fn getGroup(self: Cycle) ?[]const u8 {
        return self.group;
    }

    pub fn getValues(self: Cycle) []Expression {
        return self.values;
    }

    pub fn deinit(self: Cycle, allocator: Allocator) void {
        if (self.group) |g| allocator.free(g);
        for (self.values) |*v| {
            var val = v.*;
            val.deinit(allocator);
        }
        allocator.free(self.values);
    }
};
