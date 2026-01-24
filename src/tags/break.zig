const std = @import("std");
const Allocator = std.mem.Allocator;

/// Break tag - exits the current loop
pub const Break = struct {
    pub fn deinit(_: Break, _: Allocator) void {
        // No cleanup needed
    }
};
