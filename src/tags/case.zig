const std = @import("std");
const Allocator = std.mem.Allocator;
const Expression = @import("../ast.zig").Expression;

/// `{% when a, b or c %}`: matches if the case value equals any of `values`.
pub fn WhenBranch(comptime NodeType: type) type {
    return struct {
        values: []Expression,
        nodes: []NodeType,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            for (self.values) |v| v.deinit(allocator);
            allocator.free(self.values);
            for (self.nodes) |node| {
                var n = node;
                n.deinit(allocator);
            }
            allocator.free(self.nodes);
        }
    };
}

/// `{% case x %}{% when ... %}...{% else %}...{% endcase %}`. As in Ruby
/// Liquid, every matching `when` renders, in order, and `else` renders only
/// when none matched. Several `else` branches are allowed.
pub fn Case(comptime NodeType: type) type {
    return struct {
        expression: Expression,
        branches: []Branch,
        /// Source line, for error messages.
        line: u32 = 0,
        /// Source column (1-based; 0 when not known).
        column: u32 = 0,

        pub const Branch = union(enum) {
            when: WhenBranch(NodeType),
            @"else": []NodeType,
        };

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            self.expression.deinit(allocator);
            for (self.branches) |branch| switch (branch) {
                .when => |w| w.deinit(allocator),
                .@"else" => |nodes| {
                    for (nodes) |node| {
                        var n = node;
                        n.deinit(allocator);
                    }
                    allocator.free(nodes);
                },
            };
            allocator.free(self.branches);
        }
    };
}
