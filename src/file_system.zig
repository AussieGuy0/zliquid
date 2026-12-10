//! Loading partial templates for `{% include %}` and `{% render %}`.

const std = @import("std");
const Allocator = std.mem.Allocator;

/// Where partials come from. `readFn` returns the source of the named partial,
/// allocated with `allocator`, or `error.TemplateNotFound`.
pub const FileSystem = struct {
    context: ?*anyopaque = null,
    readFn: *const fn (context: ?*anyopaque, allocator: Allocator, name: []const u8) anyerror![]const u8,
    /// The error message for a missing partial; "Could not find asset <name>" when null.
    not_found_message: ?[]const u8 = null,

    pub fn read(self: FileSystem, allocator: Allocator, name: []const u8) anyerror![]const u8 {
        return self.readFn(self.context, allocator, name);
    }
};

/// Append `.liquid` to a partial name unless it already ends with it.
fn withExtension(allocator: Allocator, name: []const u8) ![]u8 {
    if (std.mem.endsWith(u8, name, ".liquid")) return allocator.dupe(u8, name);
    return std.mem.concat(allocator, u8, &.{ name, ".liquid" });
}

/// Partials held in memory, matched like Liquid's test file system: names are
/// compared case-insensitively, with `.liquid` appended when missing, and with
/// no path normalization.
pub const MapFileSystem = struct {
    /// Keys are normalized names (lowercase, ending in `.liquid`).
    templates: std.array_hash_map.String([]const u8) = .empty,
    allocator: Allocator,
    not_found_message: ?[]const u8 = null,

    pub fn init(allocator: Allocator) MapFileSystem {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *MapFileSystem) void {
        var it = self.templates.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.*);
        }
        self.templates.deinit(self.allocator);
        if (self.not_found_message) |m| self.allocator.free(m);
    }

    /// Add (or replace) a partial. The name and source are copied.
    pub fn put(self: *MapFileSystem, name: []const u8, source: []const u8) !void {
        const key = try withExtension(self.allocator, name);
        errdefer self.allocator.free(key);
        _ = std.ascii.lowerString(key, key);
        const copy = try self.allocator.dupe(u8, source);
        errdefer self.allocator.free(copy);
        const entry = try self.templates.getOrPut(self.allocator, key);
        if (entry.found_existing) {
            self.allocator.free(key);
            self.allocator.free(entry.value_ptr.*);
        }
        entry.value_ptr.* = copy;
    }

    pub fn fileSystem(self: *MapFileSystem) FileSystem {
        return .{ .context = self, .readFn = read, .not_found_message = self.not_found_message };
    }

    fn read(context: ?*anyopaque, allocator: Allocator, name: []const u8) anyerror![]const u8 {
        const self: *MapFileSystem = @ptrCast(@alignCast(context.?));
        const path = try withExtension(allocator, name);
        defer allocator.free(path);
        var it = self.templates.iterator();
        while (it.next()) |entry| {
            if (std.ascii.eqlIgnoreCase(entry.key_ptr.*, path)) return allocator.dupe(u8, entry.value_ptr.*);
        }
        return error.TemplateNotFound;
    }
};

/// Partials read from `<root>/<name>.liquid`. Names that are absolute or
/// contain a `..` segment are not found.
pub const DirFileSystem = struct {
    io: std.Io,
    root: []const u8,

    pub fn fileSystem(self: *DirFileSystem) FileSystem {
        return .{ .context = self, .readFn = read };
    }

    fn read(context: ?*anyopaque, allocator: Allocator, name: []const u8) anyerror![]const u8 {
        const self: *DirFileSystem = @ptrCast(@alignCast(context.?));
        if (name.len == 0 or name[0] == '/' or name[0] == '\\') return error.TemplateNotFound;
        var segments = std.mem.tokenizeAny(u8, name, "/\\");
        while (segments.next()) |segment| {
            if (std.mem.eql(u8, segment, "..")) return error.TemplateNotFound;
        }

        const file_name = try withExtension(allocator, name);
        defer allocator.free(file_name);
        const path = try std.fs.path.join(allocator, &.{ self.root, file_name });
        defer allocator.free(path);
        return std.Io.Dir.cwd().readFileAlloc(self.io, path, allocator, .limited(10 * 1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound, error.NotDir, error.IsDir => error.TemplateNotFound,
            else => err,
        };
    }
};

const testing = std.testing;

test "MapFileSystem - case-insensitive names with optional .liquid" {
    var map = MapFileSystem.init(testing.allocator);
    defer map.deinit();
    try map.put("Snippets/Card", "card");
    try map.put("foo.liquid", "foo");
    const fs = map.fileSystem();

    for ([_][]const u8{ "snippets/card", "SNIPPETS/CARD.liquid" }) |name| {
        const src = try fs.read(testing.allocator, name);
        defer testing.allocator.free(src);
        try testing.expectEqualStrings("card", src);
    }
    const foo = try fs.read(testing.allocator, "Foo");
    defer testing.allocator.free(foo);
    try testing.expectEqualStrings("foo", foo);

    try testing.expectError(error.TemplateNotFound, fs.read(testing.allocator, "missing"));
    // No path normalization.
    try testing.expectError(error.TemplateNotFound, fs.read(testing.allocator, "x/../foo"));
}
