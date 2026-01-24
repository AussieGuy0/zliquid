const std = @import("std");
const liquid = @import("src/root.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Test 1: unless branch (condition is false, so execute unless block)
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign logged_in = false %}
            \\{% unless logged_in %}
            \\Please log in.
            \\{% endunless %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("\nTest 1 (logged_in=false): {s}\n", .{output});
    }

    // Test 2: unless with else (condition is true, so execute else block)
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign logged_in = true %}
            \\{% unless logged_in %}
            \\Please log in.
            \\{% else %}
            \\Welcome back!
            \\{% endunless %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 2 (logged_in=true, with else): {s}\n", .{output});
    }

    // Test 3: unless with comparison
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign age = 15 %}
            \\{% unless age >= 18 %}
            \\You are not old enough.
            \\{% else %}
            \\You can proceed.
            \\{% endunless %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 3 (age < 18): {s}\n", .{output});
    }
}
