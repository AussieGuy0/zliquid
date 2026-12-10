const std = @import("std");
const liquid = @import("root.zig");
const Template = liquid.Template;
const Value = liquid.Value;
const Context = liquid.Context;
const Io = std.Io;

/// Upper bound on the size of a template or JSON context read from a file or stdin.
const max_input_size: Io.Limit = .limited(1024 * 1024 * 10);

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    const args = try init.minimal.args.toSlice(init.arena.allocator());

    if (args.len < 2) {
        try printUsage(io);
        return;
    }

    const command = args[1];
    if (std.mem.eql(u8, command, "render")) {
        try renderCommand(allocator, io, args[2..]);
    } else if (std.mem.eql(u8, command, "help") or std.mem.eql(u8, command, "--help") or std.mem.eql(u8, command, "-h")) {
        try printUsage(io);
    } else {
        std.debug.print("Unknown command: {s}\n", .{command});
        try printUsage(io);
    }
}

fn readStdinAlloc(allocator: std.mem.Allocator, io: Io) ![]u8 {
    var buffer: [4096]u8 = undefined;
    var stdin_reader = Io.File.stdin().readerStreaming(io, &buffer);
    return stdin_reader.interface.allocRemaining(allocator, max_input_size);
}

fn printUsage(io: Io) !void {
    try Io.File.stdout().writeStreamingAll(io,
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
        \\  --now <seconds>     Current time (Unix seconds) for 'now' in date filters
        \\  --inline-errors     Write render errors into the output and keep rendering
        \\  --strict            Parse like Ruby Liquid's strict2 mode (more syntax errors)
        \\  --check             Only parse the template and report syntax errors
        \\  --partials <dir>    Load include/render partials from <dir>/<name>.liquid
        \\  --partials-json <file>
        \\                      Load partials from a JSON object of name -> source
        \\                      (names match case-insensitively; "_error-message"
        \\                      sets the message for missing partials)
        \\
    );
}

fn renderCommand(allocator: std.mem.Allocator, io: Io, args: []const []const u8) !void {
    var template_file: ?[]const u8 = null;
    var context_file: ?[]const u8 = null;
    var template_from_stdin = false;
    var context_from_stdin = false;
    var now: i64 = @intCast(@divFloor(Io.Clock.real.now(io).nanoseconds, std.time.ns_per_s));
    var partials: Partials = .none;
    var inline_errors = false;
    var strict = false;
    var check = false;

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
        } else if (std.mem.eql(u8, args[i], "--inline-errors")) {
            inline_errors = true;
        } else if (std.mem.eql(u8, args[i], "--strict")) {
            strict = true;
        } else if (std.mem.eql(u8, args[i], "--check")) {
            check = true;
        } else if (std.mem.eql(u8, args[i], "--partials") and i + 1 < args.len) {
            partials = .{ .dir = args[i + 1] };
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--partials-json") and i + 1 < args.len) {
            partials = .{ .json = args[i + 1] };
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--now") and i + 1 < args.len) {
            now = std.fmt.parseInt(i64, args[i + 1], 10) catch {
                std.debug.print("Error: --now expects Unix seconds, got '{s}'\n", .{args[i + 1]});
                std.process.exit(1);
            };
            i += 1;
        }
    }

    // Read template source
    var template_source: []const u8 = undefined;
    var template_owned = false;

    if (template_from_stdin) {
        template_source = try readStdinAlloc(allocator, io);
        template_owned = true;

        // If context also from stdin, split on double newline
        if (context_from_stdin) {
            if (std.mem.indexOf(u8, template_source, "\n\n")) |idx| {
                defer allocator.free(template_source);
                try doRender(allocator, io, .{ .now = now, .partials = partials, .inline_errors = inline_errors, .strict = strict, .check = check }, template_source[0..idx], template_source[idx + 2 ..]);
                return;
            }
        }
    } else if (template_file) |file| {
        template_source = try Io.Dir.cwd().readFileAlloc(io, file, allocator, max_input_size);
        template_owned = true;
    } else {
        std.debug.print("Error: No template source specified\n", .{});
        try printUsage(io);
        return;
    }
    defer if (template_owned) allocator.free(template_source);

    // Read context JSON
    var json_source: []const u8 = "{}";
    var json_owned = false;

    if (context_from_stdin and !template_from_stdin) {
        json_source = try readStdinAlloc(allocator, io);
        json_owned = true;
    } else if (context_file) |file| {
        json_source = try Io.Dir.cwd().readFileAlloc(io, file, allocator, max_input_size);
        json_owned = true;
    }
    defer if (json_owned) allocator.free(json_source);

    try doRender(allocator, io, .{ .now = now, .partials = partials, .inline_errors = inline_errors, .strict = strict, .check = check }, template_source, json_source);
}

/// Where partials come from (`--partials` / `--partials-json`).
const Partials = union(enum) {
    none,
    dir: []const u8,
    json: []const u8,
};

/// Render settings from the command line.
const Options = struct {
    now: i64,
    partials: Partials,
    inline_errors: bool,
    strict: bool,
    /// Only parse the template (reporting syntax errors), don't render it.
    check: bool,
};

fn doRender(allocator: std.mem.Allocator, io: Io, options: Options, template_source: []const u8, json_source: []const u8) !void {
    // Parse template
    var tmpl = Template.init(allocator);
    defer tmpl.deinit();
    tmpl.inline_errors = options.inline_errors;
    tmpl.strict = options.strict;

    var dir_fs: liquid.DirFileSystem = undefined;
    var map_fs = liquid.MapFileSystem.init(allocator);
    defer map_fs.deinit();
    switch (options.partials) {
        .none => {},
        .dir => |dir| {
            dir_fs = .{ .io = io, .root = dir };
            tmpl.file_system = dir_fs.fileSystem();
        },
        .json => |file| {
            try loadPartialsJson(allocator, io, file, &map_fs);
            tmpl.file_system = map_fs.fileSystem();
        },
    }

    tmpl.parse(template_source) catch |err| {
        if (tmpl.parse_error) |message| {
            std.debug.print("{s}\n", .{message});
        } else {
            std.debug.print("Liquid syntax error: {s}\n", .{liquid.errorMessage(err)});
        }
        std.process.exit(1);
    };
    if (options.check) return;

    // Parse JSON and build context
    var render_arena = std.heap.ArenaAllocator.init(allocator);
    defer render_arena.deinit();
    const arena = render_arena.allocator();

    var ctx = try Context.init(arena);
    ctx.now = options.now;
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
        std.debug.print("Liquid error: {s}\n", .{ctx.error_detail.* orelse liquid.errorMessage(err)});
        std.process.exit(1);
    };
    defer allocator.free(output);

    try Io.File.stdout().writeStreamingAll(io, output);
}

/// Fill `map_fs` from a JSON object mapping partial names to sources.
fn loadPartialsJson(allocator: std.mem.Allocator, io: Io, file: []const u8, map_fs: *liquid.MapFileSystem) !void {
    const source = try Io.Dir.cwd().readFileAlloc(io, file, allocator, max_input_size);
    defer allocator.free(source);
    const parsed = std.json.parseFromSlice(std.json.Value, allocator, source, .{}) catch |err| {
        std.debug.print("Partials JSON parse error: {any}\n", .{err});
        return err;
    };
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidPartials;

    var it = parsed.value.object.iterator();
    while (it.next()) |entry| {
        if (entry.value_ptr.* != .string) continue;
        if (std.mem.eql(u8, entry.key_ptr.*, "_error-message")) {
            map_fs.not_found_message = try allocator.dupe(u8, entry.value_ptr.string);
        } else {
            try map_fs.put(entry.key_ptr.*, entry.value_ptr.string);
        }
    }
}

fn jsonToValue(allocator: std.mem.Allocator, json: std.json.Value) !Value {
    return switch (json) {
        .null => Value{ .nil = {} },
        .bool => |b| Value{ .bool = b },
        .integer => |n| Value{ .integer = n },
        .float => |n| Value{ .float = n },
        .string => |s| Value{ .string = try allocator.dupe(u8, s) },
        .array => |arr| blk: {
            var values = try allocator.alloc(Value, arr.items.len);
            for (arr.items, 0..) |item, i| {
                values[i] = try jsonToValue(allocator, item);
            }
            break :blk Value{ .array = values };
        },
        .object => |obj| blk: {
            var hash = Value.Object.init(allocator);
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
            break :blk Value{ .float = n };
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
