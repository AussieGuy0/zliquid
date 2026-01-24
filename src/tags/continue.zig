const std = @import("std");
const Allocator = std.mem.Allocator;

/// Continue tag - skips to next iteration of current loop
pub const Continue = struct {
    pub fn deinit(_: Continue, _: Allocator) void {
        // No cleanup needed
    }
};
