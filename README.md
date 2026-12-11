# zliquid

A [Liquid template language](https://shopify.github.io/liquid/) implementation in Zig.

It targets Liquid 5, and is checked against Shopify's
[liquid-spec](https://github.com/Shopify/liquid-spec) conformance suite.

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

## Tests
Run tests:

```bash
zig build test
```

To run the liquid-spec suite (pinned to liquid-spec 2.0.0 and liquid 5.14.1),
see [liquid-specs/README.md](liquid-specs/README.md).

## Usage

```zig
const std = @import("std");
const liquid = @import("src/root.zig");

var gpa = std.heap.DebugAllocator(.{}).init;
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

## Errors

`parse` fails with `error.SyntaxError` on a syntax error, leaving Ruby
Liquid's message in `tmpl.parse_error` ("Liquid syntax error (line 3): ..."),
the message alone in `tmpl.parse_error_message`, and where it is in
`tmpl.parse_error_position` (`.line` and `.column`, from 1).

When `renderWithContext` fails, `ctx.takeErrorDetail()` gives the message,
`ctx.error_line` and `ctx.error_column` where it happened (0 when not known),
and `ctx.error_template` the partial it was in (null for the template
itself).

## Custom Filters

You can register custom filters to extend zliquid with your own functionality.

```zig
const std = @import("std");
const liquid = @import("zliquid");

// Define a custom filter that wraps a value in quotes
fn quote(
-   // Use this for any allocations in the filter
    allocator: std.mem.Allocator,
    // The template context (access variables with `ctx.get("name")`)
    ctx: *const liquid.Context,
    // value`: The input value being filtered (left side of the pipe)
    value: liquid.Value,
    // `args`: Filter arguments (e.g., for `| date: "%Y"`, args contains the format string)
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
    var gpa = std.heap.DebugAllocator(.{}).init;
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

## Custom Tags

Tags can be added too: a `CustomTag` gives the function that renders the tag,
and whether it is a block (with a body up to `{% end<name> %}`). The function
gets the text after the tag's name (`markup`) and, for a block, its rendered
body, and returns the tag's output. `data` is passed through to it.

```zig
// {% shout %}hello{% endshout %} renders HELLO!
fn shout(
    data: ?*anyopaque,
    allocator: std.mem.Allocator,
    ctx: *liquid.Context,
    markup: []const u8,
    body: ?[]const u8,
) anyerror![]const u8 {
    _ = data;
    _ = ctx;
    _ = markup;
    const upper = try std.ascii.allocUpperString(allocator, body orelse "");
    return std.fmt.allocPrint(allocator, "{s}!", .{upper});
}

try tmpl.registerTag("shout", .{ .block = true, .render = shout });
```

Partials rendered by `include` and `render` see the same custom tags and
filters as the template that renders them.

## Drops

A drop is a host object that templates read from on demand, like Ruby
Liquid's drops: instead of converting everything to `liquid.Value` before
rendering, properties are computed only when a template asks for them.
Give a pointer to a struct with a `liquidGet` method to `liquid.Drop.of`:

```zig
const Product = struct {
    db: *Db,
    id: u64,

    // `product.key` and `product['key']`. Return null for a missing property.
    // The result is zliquid's, which may free it: allocate it with
    // `allocator` (freed after rendering), never return borrowed data.
    pub fn liquidGet(self: *const Product, allocator: std.mem.Allocator, key: []const u8) !?liquid.Value {
        if (std.mem.eql(u8, key, "title")) return .{ .string = try self.db.title(allocator, self.id) };
        return null;
    }
};

const product: Product = .{ .db = &db, .id = 42 };
const output = try tmpl.render(allocator, .{ .product = liquid.Drop.of(&product) });
```

Optional methods add more behaviour:

| Method | Used for |
| --- | --- |
| `liquidWrite(self, w: *std.Io.Writer)` | `{{ product }}` and string filters (otherwise nothing is output) |
| `liquidValue(self, allocator) !Value` | conditions, `case` and comparisons, like Ruby's `to_liquid_value` (otherwise the drop is truthy and equal only to itself) |
| `liquidItems(self, allocator) ![]const Value` | `for` loops, array filters, `contains`, `drop[0]`, and `size`/`first`/`last` |

Errors returned from these methods fail the render (or are written inline
with `inline_errors`). Drops can be assigned, passed to `render`, and
returned from other drops' properties. For full control, fill in a
`liquid.Drop{ .ptr = ..., .vtable = ... }` yourself. The object must stay
valid while rendering. Liquid's `self` is a drop too.

## Partials (`include` and `render`)

`{% include %}` and `{% render %}` load partial templates through the
template's `file_system`. Without one, those tags fail with
`error.IncludesNotAllowed`.

```zig
// Partials held in memory: names match case-insensitively, and `.liquid`
// is optional ("Card" finds "card.liquid").
var partials = liquid.MapFileSystem.init(allocator);
defer partials.deinit();
try partials.put("card", "<b>{{ card }}</b>");

var tmpl = liquid.Template.init(allocator);
defer tmpl.deinit();
tmpl.file_system = partials.fileSystem();

try tmpl.parse("{% render 'card' for products %}");
```

`liquid.DirFileSystem{ .io = io, .root = "snippets" }` reads
`snippets/<name>.liquid` instead. For your own source, fill in a
`liquid.FileSystem` with a `readFn` that returns `error.TemplateNotFound`
for missing partials.

As in Ruby Liquid, `include` renders the partial with the caller's variables,
counters and `break`/`continue`, while `render` sees only what is passed to it.

From the command line, use `--partials <dir>` or `--partials-json <file>`
(a JSON object of name to source).

### `self`

As in Ruby Liquid, `self` gives access to variables by name:
`{{ self['product'] }}` or `{{ self[key] }}`. It sees variables assigned
after it was taken, and loop variables. Passed to `render`
(`{% render 'card', outer: self %}`), it still reads the caller's variables.
An assigned `self` variable takes precedence.

## Errors

By default a render error (such as `divided_by: 0`) fails the render, and
`liquid.errorMessage(err)` gives Liquid's message for it. Set
`tmpl.inline_errors = true` (or pass `--inline-errors` on the command line)
to render errors the way Ruby Liquid's `render` does: each failing tag or
output is replaced by `Liquid error (line 1): divided by 0`, naming the
partial when the error is inside one, and rendering continues.

### Syntax errors and strict mode

`tmpl.parse` returns `error.SyntaxError` for invalid templates, with Ruby
Liquid's message in `tmpl.parse_error`:

```
Liquid syntax error (line 3): Expected id but found end_of_string in "{{ foo | }}"
```

By default parsing is lenient where Ruby Liquid's lax mode is: unknown tags
are skipped, leftover tokens (`{{ a b }}`) are ignored, and `['name']`
looks up the variable `name`. Set `tmpl.strict = true` (or pass `--strict`)
to parse like Ruby Liquid's strict2 mode, where those are syntax errors, as
are unclosed blocks (`'if' tag was never closed`). Partials are parsed in
the same mode. `--check` parses a template without rendering it.
