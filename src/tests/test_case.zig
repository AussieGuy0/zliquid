const std = @import("std");
const liquid = @import("src/root.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Test 1: case with string matching
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign status = "active" %}
            \\{% case status %}
            \\  {% when "active" %}
            \\Account is active
            \\  {% when "pending" %}
            \\Account is pending
            \\  {% when "suspended" %}
            \\Account is suspended
            \\  {% else %}
            \\Unknown status
            \\{% endcase %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("\nTest 1 (status='active'): {s}\n", .{output});
    }

    // Test 2: case with number matching
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign day = 3 %}
            \\{% case day %}
            \\  {% when 1 %}
            \\Monday
            \\  {% when 2 %}
            \\Tuesday
            \\  {% when 3 %}
            \\Wednesday
            \\  {% else %}
            \\Other day
            \\{% endcase %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 2 (day=3): {s}\n", .{output});
    }

    // Test 3: case with else (no match)
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign color = "purple" %}
            \\{% case color %}
            \\  {% when "red" %}
            \\Red color
            \\  {% when "blue" %}
            \\Blue color
            \\  {% else %}
            \\Other color: {{ color }}
            \\{% endcase %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 3 (color='purple', else branch): {s}\n", .{output});
    }

    // Test 4: case with variable expression
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        const template =
            \\{% assign x = 10 %}
            \\{% assign y = 10 %}
            \\{% case x %}
            \\  {% when y %}
            \\x equals y
            \\  {% else %}
            \\x does not equal y
            \\{% endcase %}
        ;

        try tmpl.parse(template);
        const output = try tmpl.render(allocator, .{});
        defer allocator.free(output);

        std.debug.print("Test 4 (x=10, y=10, variable match): {s}\n", .{output});
    }
}
