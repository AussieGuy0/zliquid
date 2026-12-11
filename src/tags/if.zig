const std = @import("std");
const Allocator = std.mem.Allocator;
const Condition = @import("../ast.zig").Condition;
const Context = @import("../context.zig").Context;

/// Elsif branch in an if statement
pub fn ElsifBranch(comptime NodeType: type) type {
    return struct {
        condition: Condition,
        nodes: []NodeType,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            self.condition.deinit(allocator);
            for (self.nodes) |node| {
                var n = node;
                n.deinit(allocator);
            }
            allocator.free(self.nodes);
        }
    };
}

/// If/elsif/else tag
pub fn If(comptime NodeType: type) type {
    return struct {
        condition: Condition,
        then_nodes: []NodeType,
        elsif_branches: []ElsifBranch(NodeType),
        else_nodes: ?[]NodeType,
        /// Source line, for error messages.
        line: u32 = 0,
        /// Source column (1-based; 0 when not known).
        column: u32 = 0,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            self.condition.deinit(allocator);

            for (self.then_nodes) |node| {
                var n = node;
                n.deinit(allocator);
            }
            allocator.free(self.then_nodes);

            for (self.elsif_branches) |branch| {
                var b = branch;
                b.deinit(allocator);
            }
            allocator.free(self.elsif_branches);

            if (self.else_nodes) |else_n| {
                for (else_n) |node| {
                    var n = node;
                    n.deinit(allocator);
                }
                allocator.free(else_n);
            }
        }

        /// Execute the if statement (returns which branch's nodes to render, if any)
        pub fn execute(self: Self, ctx: *const Context) !?[]const NodeType {
            // Check main condition
            if (try ctx.evaluateCondition(self.condition)) {
                return self.then_nodes;
            }

            // Check elsif branches
            for (self.elsif_branches) |branch| {
                if (try ctx.evaluateCondition(branch.condition)) {
                    return branch.nodes;
                }
            }

            // Else branch
            if (self.else_nodes) |else_n| {
                return else_n;
            }

            // No branch matched
            return null;
        }
    };
}
