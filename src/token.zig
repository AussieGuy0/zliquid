const std = @import("std");

/// Token types for template tokenization
pub const TokenType = enum {
    /// Plain text content
    text,
    /// Variable start delimiter: {{
    variable_start,
    /// Variable end delimiter: }}
    variable_end,
    /// Tag start delimiter: {%
    tag_start,
    /// Tag end delimiter: %}
    tag_end,
    /// End of file
    eof,
};

/// A token in the template source
pub const Token = struct {
    type: TokenType,
    /// The content of the token (excluding delimiters for special tokens)
    content: []const u8,
    /// Position in source where this token starts
    pos: usize,
    /// Line number (1-indexed)
    line: usize,
    /// Whether this token has whitespace control on the left ({{-, {%-)
    trim_left: bool,
    /// Whether this token has whitespace control on the right (-}}, -%})
    trim_right: bool,

    pub fn init(token_type: TokenType, content: []const u8, pos: usize, line: usize) Token {
        return .{
            .type = token_type,
            .content = content,
            .pos = pos,
            .line = line,
            .trim_left = false,
            .trim_right = false,
        };
    }

    pub fn initWithTrim(
        token_type: TokenType,
        content: []const u8,
        pos: usize,
        line: usize,
        trim_left: bool,
        trim_right: bool,
    ) Token {
        return .{
            .type = token_type,
            .content = content,
            .pos = pos,
            .line = line,
            .trim_left = trim_left,
            .trim_right = trim_right,
        };
    }
};

// Tests
const testing = std.testing;

test "Token.init" {
    const token = Token.init(.text, "hello", 0, 1);
    try testing.expectEqual(TokenType.text, token.type);
    try testing.expectEqualStrings("hello", token.content);
    try testing.expectEqual(@as(usize, 0), token.pos);
    try testing.expectEqual(@as(usize, 1), token.line);
    try testing.expectEqual(false, token.trim_left);
    try testing.expectEqual(false, token.trim_right);
}

test "Token.initWithTrim" {
    const token = Token.initWithTrim(.variable_start, "name", 0, 1, true, false);
    try testing.expectEqual(TokenType.variable_start, token.type);
    try testing.expectEqual(true, token.trim_left);
    try testing.expectEqual(false, token.trim_right);
}
