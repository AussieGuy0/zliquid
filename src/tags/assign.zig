const std = @import("std");
const Allocator = std.mem.Allocator;
const Expression = @import("../ast.zig").Expression;
const Filter = @import("../ast.zig").Filter;
const Lexer = @import("../lexer.zig").Lexer;
const Parser = @import("../parser.zig").Parser;
const Context = @import("../context.zig").Context;
const Value = @import("../value.zig").Value;

pub const AssignError = error{
    InvalidAssign,
};

/// Assign tag: {% assign name = expression %}
pub const Assign = struct {
    variable_name: []const u8,
    expression: Expression,
    filters: []Filter,
    /// Source position, for error messages (0 when not known).
    line: u32 = 0,
    column: u32 = 0,

    pub fn deinit(self: Assign, allocator: Allocator) void {
        allocator.free(self.variable_name);
        self.expression.deinit(allocator);
        for (self.filters) |*filter| {
            var f = filter.*;
            f.deinit(allocator);
        }
        allocator.free(self.filters);
    }

    /// Parse assign tag content: "name = expression | filter1 | filter2"
    pub fn parse(allocator: Allocator, content: []const u8) !Assign {
        // Trim whitespace
        const trimmed = std.mem.trim(u8, content, " \t\r\n");

        // Find the '=' sign
        const eq_pos = std.mem.indexOf(u8, trimmed, "=") orelse {
            return error.InvalidAssign;
        };

        // Extract variable name (before '=')
        const var_name = std.mem.trim(u8, trimmed[0..eq_pos], " \t\r\n");
        if (var_name.len == 0) {
            return error.InvalidAssign;
        }

        // Extract expression part (after '=')
        const expr_part = std.mem.trim(u8, trimmed[eq_pos + 1 ..], " \t\r\n");
        if (expr_part.len == 0) {
            return error.InvalidAssign;
        }

        // Tokenize and parse the expression
        const tokens = try Lexer.tokenize(expr_part, allocator);
        defer {
            // Free tokens after parsing
            for (tokens) |t| {
                switch (t.type) {
                    .identifier, .number, .string, .comparison => allocator.free(t.value),
                    else => {},
                }
            }
            allocator.free(tokens);
        }

        var parser = Parser.init(allocator, tokens);

        const expression = try parser.parseExpression();
        const filters = try parser.parseFilters();
        try parser.expectEnd();

        return Assign{
            .variable_name = try allocator.dupe(u8, var_name),
            .expression = expression,
            .filters = filters,
        };
    }

    /// Execute the assign tag (evaluate expression and set variable in context)
    pub fn execute(self: Assign, allocator: Allocator, ctx: *Context, template_self: anytype, applyFilter: anytype) !void {
        // Evaluate the expression
        var value = try ctx.evaluate(self.expression);

        // Apply filters
        for (self.filters) |filter| {
            value = try applyFilter(template_self, allocator, ctx, value, filter);
        }

        // Assigned variables live in the outermost scope, so they survive loops.
        try ctx.setGlobal(self.variable_name, value);
    }
};

// Tests
const testing = std.testing;

test "Assign - parse simple" {
    const content = "name = \"Alice\"";
    var assign = try Assign.parse(testing.allocator, content);
    defer assign.deinit(testing.allocator);

    try testing.expectEqualStrings("name", assign.variable_name);
    try testing.expect(assign.expression == .literal);
    try testing.expect(assign.expression.literal == .string);
    try testing.expectEqualStrings("Alice", assign.expression.literal.string);
    try testing.expectEqual(@as(usize, 0), assign.filters.len);
}

test "Assign - parse with filter" {
    const content = "greeting = \"hello\" | upcase";
    var assign = try Assign.parse(testing.allocator, content);
    defer assign.deinit(testing.allocator);

    try testing.expectEqualStrings("greeting", assign.variable_name);
    try testing.expect(assign.expression == .literal);
    try testing.expectEqual(@as(usize, 1), assign.filters.len);
    try testing.expectEqualStrings("upcase", assign.filters[0].name);
}

test "Assign - parse variable expression" {
    const content = "copy = original";
    var assign = try Assign.parse(testing.allocator, content);
    defer assign.deinit(testing.allocator);

    try testing.expectEqualStrings("copy", assign.variable_name);
    try testing.expect(assign.expression == .variable);
    try testing.expectEqualStrings("original", assign.expression.variable.name);
}

test "Assign - execute" {
    var ctx = try Context.init(testing.allocator);
    defer ctx.deinit();

    const content = "name = \"Bob\"";
    var assign = try Assign.parse(testing.allocator, content);
    defer assign.deinit(testing.allocator);

    // Dummy template and filter applier (not used in this test)
    const DummyTemplate = struct {};
    const DummyFilter = struct {
        fn apply(_: *const DummyTemplate, _: Allocator, _: *Context, value: Value, _: Filter) !Value {
            return value;
        }
    };

    const dummy_tmpl = DummyTemplate{};
    try assign.execute(testing.allocator, &ctx, &dummy_tmpl, DummyFilter.apply);

    const result = ctx.get("name");
    try testing.expect(result != null);
    try testing.expect(result.? == .string);
    try testing.expectEqualStrings("Bob", result.?.string);
}
