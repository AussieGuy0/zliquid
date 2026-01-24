const std = @import("std");
const liquid = @import("src/root.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var tmpl = liquid.Template.init(allocator);
    defer tmpl.deinit();

    const template =
        \\{% assign name = "Anthony Bruno" %}
        \\{% assign role = "software engineer" %}
        \\{% assign country = "Australia" %}
        \\{% assign greeting = "Hello" | upcase %}
        \\
        \\{{ greeting }}! I'm {{ name }}, a {{ role }} from {{ country }}.
    ;

    try tmpl.parse(template);

    const output = try tmpl.render(allocator, .{});
    defer allocator.free(output);

    std.debug.print("\n{s}\n", .{output});
}
