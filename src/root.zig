//! Liquid template engine for Zig
//! This is the main entry point for the library

const std = @import("std");

// Public API exports
pub const Template = @import("template.zig").Template;
pub const CustomFilterFn = @import("template.zig").CustomFilterFn;
pub const CustomTag = @import("template.zig").CustomTag;
/// Date parsing and Ruby-style strftime, as used by the `date` filter.
pub const date = @import("filters/date.zig");
pub const errorMessage = @import("template.zig").errorMessage;
pub const FileSystem = @import("file_system.zig").FileSystem;
pub const MapFileSystem = @import("file_system.zig").MapFileSystem;
pub const DirFileSystem = @import("file_system.zig").DirFileSystem;
pub const Value = @import("value.zig").Value;
pub const Drop = Value.Drop;
pub const Context = @import("context.zig").Context;
pub const Expression = @import("ast.zig").Expression;
pub const Filter = @import("ast.zig").Filter;
pub const Lexer = @import("lexer.zig").Lexer;
pub const Parser = @import("parser.zig").Parser;

// Import all test files to ensure they're discovered
test {
    std.testing.refAllDecls(@This());
    _ = @import("value.zig");
    _ = @import("token.zig");
    _ = @import("tokenizer.zig");
    _ = @import("lexer.zig");
    _ = @import("parser.zig");
    _ = @import("ast.zig");
    _ = @import("context.zig");
    _ = @import("template.zig");
    _ = @import("filters/string.zig");
    _ = @import("filters/array.zig");
    _ = @import("filters/math.zig");
    _ = @import("filters/general.zig");
    _ = @import("filters/date.zig");
    _ = @import("filters/common.zig");
    _ = @import("tags/tablerow.zig");
    _ = @import("tags/for.zig");
    _ = @import("file_system.zig");
}
