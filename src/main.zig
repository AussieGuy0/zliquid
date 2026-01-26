const std = @import("std");
const liquid = @import("root.zig");
const Template = liquid.Template;
const Value = liquid.Value;
const Context = liquid.Context;

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len < 2) {
        try printUsage();
        return;
    }

    const command = args[1];
    if (std.mem.eql(u8, command, "render")) {
        try renderCommand(allocator, args[2..]);
    } else if (std.mem.eql(u8, command, "help") or std.mem.eql(u8, command, "--help") or std.mem.eql(u8, command, "-h")) {
        try printUsage();
    } else {
        std.debug.print("Unknown command: {s}\n", .{command});
        try printUsage();
    }
}

fn printUsage() !void {
    const stdout = std.fs.File.stdout();
    try stdout.writeAll(
        \\Usage: zliquid <command> [options]
        \\
        \\Commands:
        \\  render    Render a template with JSON context
        \\  help      Show this help message
        \\
        \\Render command:
        \\  zliquid render --template <file> --context <json-file>
        \\  zliquid render --template <file> --context-stdin
        \\  zliquid render --stdin --context <json-file>
        \\  zliquid render --stdin --context-stdin
        \\
        \\Options:
        \\  --template <file>   Read template from file
        \\  --stdin             Read template from stdin (reads until blank line, then JSON)
        \\  --context <file>    Read JSON context from file
        \\  --context-stdin     Read JSON context from stdin after template
        \\
    );
}

fn renderCommand(allocator: std.mem.Allocator, args: []const []const u8) !void {
    var template_file: ?[]const u8 = null;
    var context_file: ?[]const u8 = null;
    var template_from_stdin = false;
    var context_from_stdin = false;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--template") and i + 1 < args.len) {
            template_file = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--stdin")) {
            template_from_stdin = true;
        } else if (std.mem.eql(u8, args[i], "--context") and i + 1 < args.len) {
            context_file = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--context-stdin")) {
            context_from_stdin = true;
        }
    }

    // Read template source
    var template_source: []const u8 = undefined;
    var template_owned = false;

    if (template_from_stdin) {
        const stdin = std.fs.File.stdin();
        template_source = try stdin.readToEndAlloc(allocator, 1024 * 1024 * 10);
        template_owned = true;

        // If context also from stdin, split on double newline
        if (context_from_stdin) {
            if (std.mem.indexOf(u8, template_source, "\n\n")) |idx| {
                const json_part = template_source[idx + 2 ..];
                const tmpl_part = try allocator.dupe(u8, template_source[0..idx]);
                allocator.free(template_source);
                template_source = tmpl_part;

                try doRender(allocator, template_source, json_part);
                allocator.free(template_source);
                return;
            }
        }
    } else if (template_file) |file| {
        const f = try std.fs.cwd().openFile(file, .{});
        defer f.close();
        template_source = try f.readToEndAlloc(allocator, 1024 * 1024 * 10);
        template_owned = true;
    } else {
        std.debug.print("Error: No template source specified\n", .{});
        try printUsage();
        return;
    }
    defer if (template_owned) allocator.free(template_source);

    // Read context JSON
    var json_source: []const u8 = "{}";
    var json_owned = false;

    if (context_from_stdin and !template_from_stdin) {
        const stdin = std.fs.File.stdin();
        json_source = try stdin.readToEndAlloc(allocator, 1024 * 1024 * 10);
        json_owned = true;
    } else if (context_file) |file| {
        const f = try std.fs.cwd().openFile(file, .{});
        defer f.close();
        json_source = try f.readToEndAlloc(allocator, 1024 * 1024 * 10);
        json_owned = true;
    }
    defer if (json_owned) allocator.free(json_source);

    try doRender(allocator, template_source, json_source);
}

fn doRender(allocator: std.mem.Allocator, template_source: []const u8, json_source: []const u8) !void {
    const stdout = std.fs.File.stdout();

    // Parse template
    var tmpl = Template.init(allocator);
    defer tmpl.deinit();

    tmpl.parse(template_source) catch |err| {
        std.debug.print("Parse error: {any}\n", .{err});
        return err;
    };

    // Parse JSON and build context
    var render_arena = std.heap.ArenaAllocator.init(allocator);
    defer render_arena.deinit();
    const arena = render_arena.allocator();

    var ctx = try Context.init(arena);
    defer ctx.deinit();

    // Parse JSON context
    const parsed = std.json.parseFromSlice(std.json.Value, arena, json_source, .{}) catch |err| {
        std.debug.print("JSON parse error: {any}\n", .{err});
        return err;
    };

    // Convert JSON to context
    if (parsed.value == .object) {
        var it = parsed.value.object.iterator();
        while (it.next()) |entry| {
            const key = entry.key_ptr.*;
            const val = try jsonToValue(arena, entry.value_ptr.*);
            try ctx.set(key, val);
        }
    }

    // Render
    const output = tmpl.renderWithContext(allocator, &ctx) catch |err| {
        std.debug.print("Render error: {any}\n", .{err});
        return err;
    };
    defer allocator.free(output);

    try stdout.writeAll(output);
}

fn jsonToValue(allocator: std.mem.Allocator, json: std.json.Value) !Value {
    return switch (json) {
        .null => Value{ .nil = {} },
        .bool => |b| Value{ .bool = b },
        .integer => |n| Value{ .number = @floatFromInt(n) },
        .float => |n| Value{ .number = n },
        .string => |s| Value{ .string = try allocator.dupe(u8, s) },
        .array => |arr| blk: {
            var values = try allocator.alloc(Value, arr.items.len);
            for (arr.items, 0..) |item, i| {
                values[i] = try jsonToValue(allocator, item);
            }
            break :blk Value{ .array = values };
        },
        .object => |obj| blk: {
            var hash = std.StringHashMap(Value).init(allocator);
            var it = obj.iterator();
            while (it.next()) |entry| {
                const key = try allocator.dupe(u8, entry.key_ptr.*);
                const val = try jsonToValue(allocator, entry.value_ptr.*);
                try hash.put(key, val);
            }
            break :blk Value{ .object = hash };
        },
        .number_string => |s| blk: {
            const n = std.fmt.parseFloat(f64, s) catch 0.0;
            break :blk Value{ .number = n };
        },
    };
}

test "simple test" {
    const alloc = std.testing.allocator;
    var tmpl = Template.init(alloc);
    defer tmpl.deinit();

    try tmpl.parse("Hello {{ name }}!");
    const output = try tmpl.render(alloc, .{ .name = "World" });
    defer alloc.free(output);

    try std.testing.expectEqualStrings("Hello World!", output);
}
