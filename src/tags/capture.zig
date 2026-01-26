const std = @import("std");
const Allocator = std.mem.Allocator;

/// Capture tag: {% capture name %}...{% endcapture %}
/// Captures the rendered content between the tags into a variable
pub fn Capture(comptime NodeType: type) type {
    return struct {
        variable_name: []const u8,
        body_nodes: []const NodeType,

        const Self = @This();

        pub fn getVariableName(self: Self) []const u8 {
            return self.variable_name;
        }

        pub fn getBodyNodes(self: Self) []const NodeType {
            return self.body_nodes;
        }

        pub fn deinit(self: Self, allocator: Allocator) void {
            allocator.free(self.variable_name);
            for (self.body_nodes) |node| {
                node.deinit(allocator);
            }
            allocator.free(self.body_nodes);
        }
    };
}
