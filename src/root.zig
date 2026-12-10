//! Liquid template engine for Zig
//! This is the main entry point for the library

const std = @import("std");

// Public API exports
pub const Template = @import("template.zig").Template;
pub const CustomFilterFn = @import("template.zig").CustomFilterFn;
pub const errorMessage = @import("template.zig").errorMessage;
pub const Value = @import("value.zig").Value;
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
}
