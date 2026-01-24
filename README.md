# zliquid

A [Liquid template language](https://shopify.github.io/liquid/) implementation in Zig.

## Installation

Add zliquid to your `build.zig.zon` dependencies:

```zig
.dependencies = .{
    .zliquid = .{
        .url = "https://github.com/yourusername/zliquid/archive/<commit-hash>.tar.gz",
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
