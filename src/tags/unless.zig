const std = @import("std");
const Allocator = std.mem.Allocator;
const Condition = @import("../ast.zig").Condition;
const Context = @import("../context.zig").Context;

/// Unless tag (inverted if - executes when condition is false)
pub fn Unless(comptime NodeType: type) type {
    return struct {
        condition: Condition,
        unless_nodes: []NodeType,
        else_nodes: ?[]NodeType,
        /// Source line, for error messages.
        line: u32 = 0,
        /// Source column (1-based; 0 when not known).
        column: u32 = 0,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            self.condition.deinit(allocator);

            for (self.unless_nodes) |node| {
                var n = node;
                n.deinit(allocator);
            }
            allocator.free(self.unless_nodes);

            if (self.else_nodes) |else_n| {
                for (else_n) |node| {
                    var n = node;
                    n.deinit(allocator);
                }
                allocator.free(else_n);
            }
        }

        /// Execute the unless statement (returns which branch's nodes to render, if any)
        pub fn execute(self: Self, ctx: *const Context) !?[]const NodeType {
            // Check condition (inverted - execute if false)
            if (!(try ctx.evaluateCondition(self.condition))) {
                return self.unless_nodes;
            }

            // Else branch (executes if condition is true)
            if (self.else_nodes) |else_n| {
                return else_n;
            }

            // No branch matched
            return null;
        }
    };
}
