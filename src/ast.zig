const std = @import("std");
const Value = @import("value.zig").Value;
const Allocator = std.mem.Allocator;

/// Expression nodes in the AST
pub const Expression = union(enum) {
    literal: Value,
    variable: VariablePath,
    range: Range,

    pub fn deinit(self: Expression, allocator: Allocator) void {
        switch (self) {
            .literal => |v| {
                var val = v;
                val.deinit(allocator);
            },
            .variable => |v| v.deinit(allocator),
            .range => |r| r.deinit(allocator),
        }
    }
};

/// Variable path like `user.name` or `items[0]`
pub const VariablePath = struct {
    name: []const u8,
    lookups: []Lookup,

    pub fn deinit(self: VariablePath, allocator: Allocator) void {
        allocator.free(self.name);
        for (self.lookups) |*lookup| {
            lookup.deinit(allocator);
        }
        allocator.free(self.lookups);
    }
};

/// Property or index lookup
pub const Lookup = union(enum) {
    property: []const u8, // .name
    index: *Expression, // [0] or [variable]

    pub fn deinit(self: *Lookup, allocator: Allocator) void {
        switch (self.*) {
            .property => |p| allocator.free(p),
            .index => |e| {
                e.deinit(allocator);
                allocator.destroy(e);
            },
        }
    }
};

/// Range expression like (1..5)
pub const Range = struct {
    start: *Expression,
    end: *Expression,

    pub fn deinit(self: Range, allocator: Allocator) void {
        self.start.deinit(allocator);
        allocator.destroy(self.start);
        self.end.deinit(allocator);
        allocator.destroy(self.end);
    }
};

/// Condition for if/unless/case
pub const Condition = struct {
    left: Expression,
    operator: ?[]const u8, // null for truthiness check
    right: ?Expression,
    next: ?*Condition, // for 'and'/'or' chains
    is_or: bool, // true if linked with 'or', false for 'and'

    pub fn deinit(self: *Condition, allocator: Allocator) void {
        self.left.deinit(allocator);
        if (self.operator) |op| {
            allocator.free(op);
        }
        if (self.right) |r| {
            var right = r;
            right.deinit(allocator);
        }
        if (self.next) |n| {
            n.deinit(allocator);
            allocator.destroy(n);
        }
    }
};

/// Filter with arguments
pub const Filter = struct {
    name: []const u8,
    args: []Expression,
    /// Keyword arguments, e.g. `allow_false: true` in `default: 'x', allow_false: true`.
    named_args: []NamedArg = &.{},

    pub const NamedArg = struct {
        name: []const u8,
        value: Expression,
    };

    /// The keyword argument called `name`, if given.
    pub fn namedArg(self: Filter, name: []const u8) ?Expression {
        for (self.named_args) |arg| {
            if (std.mem.eql(u8, arg.name, name)) return arg.value;
        }
        return null;
    }

    pub fn deinit(self: *Filter, allocator: Allocator) void {
        allocator.free(self.name);
        for (self.args) |*arg| {
            arg.deinit(allocator);
        }
        allocator.free(self.args);
        for (self.named_args) |*arg| {
            allocator.free(arg.name);
            arg.value.deinit(allocator);
        }
        allocator.free(self.named_args);
    }
};

// Tests
const testing = std.testing;

test "Expression - literal" {
    var expr = Expression{ .literal = Value{ .integer = 42 } };
    defer expr.deinit(testing.allocator);
}

test "VariablePath - simple" {
    const name = try testing.allocator.dupe(u8, "user");
    const path = VariablePath{
        .name = name,
        .lookups = &[_]Lookup{},
    };
    defer path.deinit(testing.allocator);
}

test "Range - basic" {
    const start = try testing.allocator.create(Expression);
    start.* = Expression{ .literal = Value{ .integer = 1 } };

    const end = try testing.allocator.create(Expression);
    end.* = Expression{ .literal = Value{ .integer = 5 } };

    const range = Range{
        .start = start,
        .end = end,
    };
    defer range.deinit(testing.allocator);
}
