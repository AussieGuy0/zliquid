const std = @import("std");
const Allocator = std.mem.Allocator;
const Expression = @import("../ast.zig").Expression;

/// `{% include name [with|for value] [as alias], key: value... %}` and the same
/// for `{% render %}`, whose name must be a string literal.
pub const Partial = struct {
    kind: Kind,
    name: Expression,
    variable: ?Expression = null,
    is_for: bool = false,
    alias: ?[]const u8 = null,
    attributes: []Attribute = &.{},
    /// Source line, for error messages.
    line: u32 = 0,
    /// Source column (1-based; 0 when not known).
    column: u32 = 0,

    pub const Kind = enum { include, render };

    pub const Attribute = struct {
        name: []const u8,
        value: Expression,
    };

    pub fn deinit(self: Partial, allocator: Allocator) void {
        self.name.deinit(allocator);
        if (self.variable) |v| v.deinit(allocator);
        if (self.alias) |a| allocator.free(a);
        for (self.attributes) |attr| {
            allocator.free(attr.name);
            attr.value.deinit(allocator);
        }
        allocator.free(self.attributes);
    }
};
