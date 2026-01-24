const std = @import("std");
const Allocator = std.mem.Allocator;
const Expression = @import("../ast.zig").Expression;
const Context = @import("../context.zig").Context;
const Value = @import("../value.zig").Value;

/// For loop parameters
pub const ForParams = struct {
    limit: ?usize = null,
    offset: usize = 0,
    reversed: bool = false,
};

/// For loop tag
pub fn For(comptime NodeType: type) type {
    return struct {
        variable_name: []const u8,
        collection: Expression,
        params: ForParams,
        body_nodes: []NodeType,
        else_nodes: ?[]NodeType,

        const Self = @This();

        pub fn deinit(self: Self, allocator: Allocator) void {
            allocator.free(self.variable_name);
            self.collection.deinit(allocator);

            for (self.body_nodes) |node| {
                var n = node;
                n.deinit(allocator);
            }
            allocator.free(self.body_nodes);

            if (self.else_nodes) |else_n| {
                for (else_n) |node| {
                    var n = node;
                    n.deinit(allocator);
                }
                allocator.free(else_n);
            }
        }

        /// Execute result - either loop iteration info or signal
        pub const ExecuteResult = union(enum) {
            iterate: struct {
                items: []Value,
                start_index: usize,
                end_index: usize,
                reversed: bool,
            },
            empty: ?[]const NodeType, // else nodes if empty
        };

        /// Execute the for loop setup (returns iteration parameters)
        pub fn execute(self: Self, ctx: *const Context, allocator: Allocator) !ExecuteResult {
            // Evaluate the collection
            const collection_value = try ctx.evaluate(self.collection);

            // Get array from collection
            const items = switch (collection_value) {
                .array => |arr| arr,
                else => {
                    // Not an array - execute else branch or return empty
                    return ExecuteResult{ .empty = self.else_nodes };
                },
            };

            // If array is empty, execute else branch
            if (items.len == 0) {
                return ExecuteResult{ .empty = self.else_nodes };
            }

            // Calculate iteration range
            const start_index = self.params.offset;
            var end_index = items.len;

            // Apply limit if specified
            if (self.params.limit) |limit| {
                const max_end = @min(start_index + limit, items.len);
                end_index = max_end;
            }

            // If start is beyond array length, execute else
            if (start_index >= items.len) {
                return ExecuteResult{ .empty = self.else_nodes };
            }

            return ExecuteResult{
                .iterate = .{
                    .items = try allocator.dupe(Value, items),
                    .start_index = start_index,
                    .end_index = end_index,
                    .reversed = self.params.reversed,
                },
            };
        }

        /// Get the loop body nodes
        pub fn getBodyNodes(self: Self) []const NodeType {
            return self.body_nodes;
        }

        /// Get the variable name
        pub fn getVariableName(self: Self) []const u8 {
            return self.variable_name;
        }
    };
}

/// Forloop special variable
pub const ForloopVar = struct {
    index: usize, // 1-based
    index0: usize, // 0-based
    first: bool,
    last: bool,
    length: usize,
    rindex: usize, // reverse 1-based
    rindex0: usize, // reverse 0-based

    pub fn toValue(self: ForloopVar, allocator: Allocator) !Value {
        var obj = std.StringHashMap(Value).init(allocator);

        try obj.put("index", Value{ .number = @as(f64, @floatFromInt(self.index)) });
        try obj.put("index0", Value{ .number = @as(f64, @floatFromInt(self.index0)) });
        try obj.put("first", Value{ .bool = self.first });
        try obj.put("last", Value{ .bool = self.last });
        try obj.put("length", Value{ .number = @as(f64, @floatFromInt(self.length)) });
        try obj.put("rindex", Value{ .number = @as(f64, @floatFromInt(self.rindex)) });
        try obj.put("rindex0", Value{ .number = @as(f64, @floatFromInt(self.rindex0)) });

        return Value{ .object = obj };
    }
};
