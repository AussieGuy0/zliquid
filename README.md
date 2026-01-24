# zliquid

A [Liquid template language](https://shopify.github.io/liquid/) implementation in Zig.

## Installation

Add zliquid to your `build.zig.zon` dependencies:

```zig
.dependencies = .{
    .zliquid = .{
        .url = "git+https://github.com/AussieGuy0/zliquid",
        .hash = "<hash>",
    },
},
```

Then in your `build.zig`:

```zig
const zliquid = b.dependency("zliquid", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("zliquid", zliquid.module("zliquid"));
```

## Building

```bash
zig build
```

Run tests:

```bash
zig build test
```

## Usage

```zig
const std = @import("std");
const liquid = @import("src/root.zig");

var gpa = std.heap.GeneralPurposeAllocator(.{}){};
defer _ = gpa.deinit();
const allocator = gpa.allocator();

var tmpl = liquid.Template.init(allocator);
defer tmpl.deinit();

try tmpl.parse("<h1>{{ title }}</h1>");

const output = try tmpl.render(allocator, .{
    .title = "Hello World",
});
defer allocator.free(output);
```

## Examples

```zig
// Variables and filters
try tmpl.parse("{{ name | upcase }}");
const output = try tmpl.render(allocator, .{ .name = "alice" });
// Output: ALICE

// Conditionals
try tmpl.parse("{% if count > 5 %}Many{% else %}Few{% endif %}");

// Loops
try tmpl.parse("{% for i in (1..3) %}{{ i }}{% endfor %}");
// Output: 123

// Assign
try tmpl.parse("{% assign greeting = \"Hello\" %}{{ greeting }}");
```

## Custom Filters

You can register custom filters to extend zliquid with your own functionality.

```zig
const std = @import("std");
const liquid = @import("zliquid");

// Define a custom filter that wraps a value in quotes
fn quote(
    allocator: std.mem.Allocator,
    ctx: *const liquid.Context,
    value: liquid.Value,
    args: []liquid.Expression,
) anyerror!liquid.Value {
    _ = ctx;
    _ = args;

    const str = switch (value) {
        .string => |s| s,
        else => return try value.clone(allocator),
    };

    return liquid.Value{ .string = try std.fmt.allocPrint(allocator, "\"{s}\"", .{str}) };
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var tmpl = liquid.Template.init(allocator);
    defer tmpl.deinit();

    // Register the custom filter
    try tmpl.registerFilter("quote", quote);

    try tmpl.parse("{{ name | quote }}");

    const output = try tmpl.render(allocator, .{ .name = "Alice" });
    defer allocator.free(output);
    // Output: "Alice"
}
```

### Filter Function Signature

Custom filters must match this signature:

```zig
pub const CustomFilterFn = *const fn (
    allocator: std.mem.Allocator,
    ctx: *const Context,
    value: Value,
    args: []Expression,
) anyerror!Value;
```

- `allocator`: Use this for any allocations in the filter
- `ctx`: The template context (access variables with `ctx.get("name")`)
- `value`: The input value being filtered (left side of the pipe)
- `args`: Filter arguments (e.g., for `| date: "%Y"`, args contains the format string)
