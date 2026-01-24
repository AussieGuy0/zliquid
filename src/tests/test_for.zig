const std = @import("std");
const liquid = @import("src/root.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Test 1: Basic for loop with range
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% for i in (1..5) %}{{ i }} {% endfor %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("\nTest 1 (range 1..5): {s}\n", .{output});
    }

    // Test 2: For loop with forloop.index
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% for i in (1..3) %}[{{ forloop.index }}]{% endfor %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 2 (forloop.index): {s}\n", .{output});
    }

    // Test 3: For loop with first/last
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% for i in (1..3) %}{% if forloop.first %}FIRST{% elsif forloop.last %}LAST{% else %}{{ i }}{% endif %} {% endfor %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 3 (first/last): {s}\n", .{output});
    }

    // Test 4: For loop with limit
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% for i in (1..10) limit:3 %}{{ i }} {% endfor %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 4 (limit:3): {s}\n", .{output});
    }

    // Test 5: For loop with offset
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% for i in (1..10) offset:5 %}{{ i }} {% endfor %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 5 (offset:5): {s}\n", .{output});
    }

    // Test 6: For loop with reversed
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% for i in (1..5) reversed %}{{ i }} {% endfor %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 6 (reversed): {s}\n", .{output});
    }

    // Test 7: For loop with break
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% for i in (1..10) %}{% if i == 4 %}{% break %}{% endif %}{{ i }} {% endfor %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 7 (break at 4): {s}\n", .{output});
    }

    // Test 8: For loop with continue
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% for i in (1..5) %}{% if i == 3 %}{% continue %}{% endif %}{{ i }} {% endfor %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 8 (continue skip 3): {s}\n", .{output});
    }
}
