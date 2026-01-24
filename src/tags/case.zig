const std = @import("std");
const Allocator = std.mem.Allocator;
const Expression = @import("../ast.zig").Expression;
const Context = @import("../context.zig").Context;
const Value = @import("../value.zig").Value;

/// When branch in a case statement
pub fn WhenBranch(comptime NodeType: type) type {
    return struct {
        value: Expression,
        nodes: []NodeType,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            self.value.deinit(allocator);
            for (self.nodes) |node| {
                var n = node;
                n.deinit(allocator);
            }
            allocator.free(self.nodes);
        }
    };
}

/// Case/when tag
pub fn Case(comptime NodeType: type) type {
    return struct {
        expression: Expression,
        when_branches: []WhenBranch(NodeType),
        else_nodes: ?[]NodeType,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            self.expression.deinit(allocator);

            for (self.when_branches) |branch| {
                var b = branch;
                b.deinit(allocator);
            }
            allocator.free(self.when_branches);

            if (self.else_nodes) |else_n| {
                for (else_n) |node| {
                    var n = node;
                    n.deinit(allocator);
                }
                allocator.free(else_n);
            }
        }

        /// Execute the case statement (returns which branch's nodes to render, if any)
        pub fn execute(self: Self, ctx: *const Context) !?[]const NodeType {
            // Evaluate the case expression once
            const case_value = try ctx.evaluate(self.expression);

            // Check each when branch
            for (self.when_branches) |branch| {
                const when_value = try ctx.evaluate(branch.value);

                // Check if values match using equality
                if (case_value.equals(when_value)) {
                    return branch.nodes;
                }
            }

            // Else branch (default case)
            if (self.else_nodes) |else_n| {
                return else_n;
            }

            // No branch matched
            return null;
        }
    };
}
