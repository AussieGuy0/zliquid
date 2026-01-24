const std = @import("std");
const liquid = @import("src/root.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var tmpl = liquid.Template.init(allocator);
    defer tmpl.deinit();

    const template =
        \\{% assign age = 25 %}
        \\{% if age >= 18 %}
        \\You are an adult.
        \\{% elsif age >= 13 %}
        \\You are a teenager.
        \\{% else %}
        \\You are a child.
        \\{% endif %}
    ;

    try tmpl.parse(template);

    const output = try tmpl.render(allocator, .{});
    defer allocator.free(output);

    std.debug.print("\n{s}\n", .{output});
}
