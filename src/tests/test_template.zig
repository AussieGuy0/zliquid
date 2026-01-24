const std = @import("std");
const liquid = @import("src/root.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Test 1: Simple variable rendering (WORKS NOW)
    std.debug.print("\n=== Test 1: Simple Variables ===\n", .{});
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        try tmpl.parse("<h1>{{ title }}</h1>\n<p>By {{ author }}</p>");

        const output = try tmpl.render(allocator, .{
            .title = "Hello World",
            .author = "Anthony Bruno",
        });
        defer allocator.free(output);

        std.debug.print("{s}\n", .{output});
    }

    // Test 2: Filters (WORKS NOW)
    std.debug.print("\n=== Test 2: Filters ===\n", .{});
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        try tmpl.parse("<h1>{{ title | upcase }}</h1>\n<p>{{ description | capitalize }}</p>");

        const output = try tmpl.render(allocator, .{
            .title = "hello world",
            .description = "THIS IS A TEST",
        });
        defer allocator.free(output);

        std.debug.print("{s}\n", .{output});
    }

    // Test 3: The user's template (PARTIALLY WORKS)
    std.debug.print("\n=== Test 3: User's Template (Simplified) ===\n", .{});
    {
        var tmpl = liquid.Template.init(allocator);
        defer tmpl.deinit();

        // Simplified version without loops and assign
        const template =
            \\<section class="main-page-section">
            \\    <img src="/media/avatar.png" alt="Anthony Bruno">
            \\    <div class="main-page-section__content">
            \\        <h1>Hey there!</h1>
            \\        <p>I'm {{ name }}, a {{ profession }} from {{ country }}.</p>
            \\    </div>
            \\</section>
            \\
            \\<h1 class="page-title">{{ page_title }}</h1>
        ;

        try tmpl.parse(template);

        const output = try tmpl.render(allocator, .{
            .name = "Anthony Bruno",
            .profession = "software engineer",
            .country = "Australia",
            .page_title = "Articles",
        });
        defer allocator.free(output);

        std.debug.print("{s}\n", .{output});
    }

    // Show what DOESN'T work yet
    std.debug.print("\n=== Features NOT Yet Implemented ===\n", .{});
    std.debug.print("X assign tag - Phase 4\n", .{});
    std.debug.print("X for loops - Phase 5\n", .{});
    std.debug.print("X if conditionals - Phase 4\n", .{});
    std.debug.print("X Filters: group_by_exp, date - Phase 6\n", .{});
    std.debug.print("\nYour full template requires Phase 4 and 5!\n", .{});
}
