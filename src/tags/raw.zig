const std = @import("std");
const Allocator = std.mem.Allocator;

/// Raw tag: {% raw %}...{% endraw %}
/// Outputs content verbatim without processing Liquid tags
pub const Raw = struct {
    content: []const u8,

    pub fn getContent(self: Raw) []const u8 {
        return self.content;
    }

    pub fn deinit(self: Raw, allocator: Allocator) void {
        allocator.free(self.content);
    }
};

/// Comment tag: {% comment %}...{% endcomment %}
/// Ignores all content between the tags
pub const Comment = struct {
    pub fn deinit(_: Comment, _: Allocator) void {
        // Nothing to free
    }
};
