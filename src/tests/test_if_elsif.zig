const std = @import("std");
const liquid = @import("src/root.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Test 1: elsif branch
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign age = 15 %}
            \\{% if age >= 18 %}
            \\Adult
            \\{% elsif age >= 13 %}
            \\Teenager
            \\{% else %}
            \\Child
            \\{% endif %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("\nTest 1 (age=15): {s}\n", .{output});
    }

    // Test 2: else branch
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign age = 10 %}
            \\{% if age >= 18 %}
            \\Adult
            \\{% elsif age >= 13 %}
            \\Teenager
            \\{% else %}
            \\Child
            \\{% endif %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 2 (age=10): {s}\n", .{output});
    }

    // Test 3: simple truthiness check (no operator)
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign name = "Alice" %}
            \\{% if name %}
            \\Hello {{ name }}!
            \\{% else %}
            \\No name provided.
            \\{% endif %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 3 (truthiness): {s}\n", .{output});
    }
}
