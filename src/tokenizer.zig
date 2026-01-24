const std = @import("std");
const Token = @import("token.zig").Token;
const TokenType = @import("token.zig").TokenType;
const Allocator = std.mem.Allocator;

pub const TokenizerError = error{
    OutOfMemory,
    UnterminatedVariable,
    UnterminatedTag,
};

/// Tokenizes a Liquid template source into tokens
pub const Tokenizer = struct {
    source: []const u8,
    pos: usize,
    line: usize,
    tokens: []Token,
    allocator: Allocator,

    pub fn init(allocator: Allocator, source: []const u8) !Tokenizer {
        var tokenizer = Tokenizer{
            .source = source,
            .pos = 0,
            .line = 1,
            .tokens = &[_]Token{},
            .allocator = allocator,
        };

        try tokenizer.tokenize();
        return tokenizer;
    }

    pub fn deinit(self: *Tokenizer) void {
        self.allocator.free(self.tokens);
    }

    pub fn getTokens(self: *const Tokenizer) []const Token {
        return self.tokens;
    }

    fn tokenize(self: *Tokenizer) !void {
        var token_list = std.ArrayListUnmanaged(Token){};

        while (self.pos < self.source.len) {
            const token = try self.nextToken();
            try token_list.append(self.allocator, token);
        }

        // Add EOF token
        try token_list.append(self.allocator, Token.init(.eof, "", self.pos, self.line));

        // Transfer ownership
        self.tokens = try token_list.toOwnedSlice(self.allocator);
    }

    fn nextToken(self: *Tokenizer) !Token {
        if (self.pos >= self.source.len) {
            return Token.init(.eof, "", self.pos, self.line);
        }

        // Check for {{ or {%
        if (self.peek() == '{' and self.pos + 1 < self.source.len) {
            const next_char = self.source[self.pos + 1];
            if (next_char == '{') {
                return try self.scanVariable();
            } else if (next_char == '%') {
                return try self.scanTag();
            }
        }

        // Otherwise it's text
        return try self.scanText();
    }

    fn scanText(self: *Tokenizer) !Token {
        const start_pos = self.pos;
        const start_line = self.line;

        while (self.pos < self.source.len) {
            const ch = self.source[self.pos];

            // Count newlines
            if (ch == '\n') {
                self.line += 1;
            }

            // Check if we're at the start of a variable or tag
            if (ch == '{' and self.pos + 1 < self.source.len) {
                const next_ch = self.source[self.pos + 1];
                if (next_ch == '{' or next_ch == '%') {
                    break;
                }
            }

            self.pos += 1;
        }

        const content = self.source[start_pos..self.pos];
        return Token.init(.text, content, start_pos, start_line);
    }

    fn scanVariable(self: *Tokenizer) !Token {
        const start_pos = self.pos;
        const start_line = self.line;

        // Skip {{
        self.pos += 2;

        // Check for whitespace control {{-
        const trim_left = self.peek() == '-';
        if (trim_left) {
            self.pos += 1;
        }

        // Find the closing }}
        const content_start = self.pos;
        var content_end: ?usize = null;
        var trim_right = false;

        while (self.pos < self.source.len) {
            const ch = self.source[self.pos];

            if (ch == '\n') {
                self.line += 1;
            }

            if (ch == '}' and self.pos + 1 < self.source.len and self.source[self.pos + 1] == '}') {
                content_end = self.pos;

                // Check for whitespace control -}}
                if (content_end.? > content_start and self.source[content_end.? - 1] == '-') {
                    trim_right = true;
                    content_end = content_end.? - 1;
                }

                self.pos += 2;
                break;
            }

            self.pos += 1;
        }

        if (content_end == null) {
            return TokenizerError.UnterminatedVariable;
        }

        const content = self.source[content_start..content_end.?];
        return Token.initWithTrim(.variable_start, content, start_pos, start_line, trim_left, trim_right);
    }

    fn scanTag(self: *Tokenizer) !Token {
        const start_pos = self.pos;
        const start_line = self.line;

        // Skip {%
        self.pos += 2;

        // Check for whitespace control {%-
        const trim_left = self.peek() == '-';
        if (trim_left) {
            self.pos += 1;
        }

        // Find the closing %}
        const content_start = self.pos;
        var content_end: ?usize = null;
        var trim_right = false;

        while (self.pos < self.source.len) {
            const ch = self.source[self.pos];

            if (ch == '\n') {
                self.line += 1;
            }

            if (ch == '%' and self.pos + 1 < self.source.len and self.source[self.pos + 1] == '}') {
                content_end = self.pos;

                // Check for whitespace control -%}
                if (content_end.? > content_start and self.source[content_end.? - 1] == '-') {
                    trim_right = true;
                    content_end = content_end.? - 1;
                }

                self.pos += 2;
                break;
            }

            self.pos += 1;
        }

        if (content_end == null) {
            return TokenizerError.UnterminatedTag;
        }

        const content = self.source[content_start..content_end.?];
        return Token.initWithTrim(.tag_start, content, start_pos, start_line, trim_left, trim_right);
    }

    fn peek(self: *const Tokenizer) ?u8 {
        if (self.pos >= self.source.len) {
            return null;
        }
        return self.source[self.pos];
    }
};

// Tests
const testing = std.testing;

test "Tokenizer - simple text" {
    const source = "Hello, World!";
    var tokenizer = try Tokenizer.init(testing.allocator, source);
    defer tokenizer.deinit();

    const tokens = tokenizer.getTokens();
    try testing.expectEqual(@as(usize, 2), tokens.len); // text + eof

    try testing.expectEqual(TokenType.text, tokens[0].type);
    try testing.expectEqualStrings("Hello, World!", tokens[0].content);
    try testing.expectEqual(TokenType.eof, tokens[1].type);
}

test "Tokenizer - variable" {
    const source = "Hello {{ name }}!";
    var tokenizer = try Tokenizer.init(testing.allocator, source);
    defer tokenizer.deinit();

    const tokens = tokenizer.getTokens();
    try testing.expectEqual(@as(usize, 4), tokens.len); // text + variable + text + eof

    try testing.expectEqual(TokenType.text, tokens[0].type);
    try testing.expectEqualStrings("Hello ", tokens[0].content);

    try testing.expectEqual(TokenType.variable_start, tokens[1].type);
    try testing.expectEqualStrings(" name ", tokens[1].content);

    try testing.expectEqual(TokenType.text, tokens[2].type);
    try testing.expectEqualStrings("!", tokens[2].content);
}

test "Tokenizer - tag" {
    const source = "{% if true %}yes{% endif %}";
    var tokenizer = try Tokenizer.init(testing.allocator, source);
    defer tokenizer.deinit();

    const tokens = tokenizer.getTokens();
    try testing.expectEqual(@as(usize, 4), tokens.len);

    try testing.expectEqual(TokenType.tag_start, tokens[0].type);
    try testing.expectEqualStrings(" if true ", tokens[0].content);

    try testing.expectEqual(TokenType.text, tokens[1].type);
    try testing.expectEqualStrings("yes", tokens[1].content);

    try testing.expectEqual(TokenType.tag_start, tokens[2].type);
    try testing.expectEqualStrings(" endif ", tokens[2].content);
}

test "Tokenizer - whitespace control" {
    const source = "  {{- name -}}  ";
    var tokenizer = try Tokenizer.init(testing.allocator, source);
    defer tokenizer.deinit();

    const tokens = tokenizer.getTokens();
    try testing.expectEqual(@as(usize, 4), tokens.len);

    try testing.expectEqual(TokenType.text, tokens[0].type);
    try testing.expectEqualStrings("  ", tokens[0].content);

    try testing.expectEqual(TokenType.variable_start, tokens[1].type);
    try testing.expectEqualStrings(" name ", tokens[1].content);
    try testing.expectEqual(true, tokens[1].trim_left);
    try testing.expectEqual(true, tokens[1].trim_right);

    try testing.expectEqual(TokenType.text, tokens[2].type);
    try testing.expectEqualStrings("  ", tokens[2].content);
}

test "Tokenizer - mixed content" {
    const source = "Hello {{ user.name | upcase }}! {% if admin %}(Admin){% endif %}";
    var tokenizer = try Tokenizer.init(testing.allocator, source);
    defer tokenizer.deinit();

    const tokens = tokenizer.getTokens();
    try testing.expectEqual(@as(usize, 7), tokens.len); // Fixed: no trailing text after endif

    try testing.expectEqual(TokenType.text, tokens[0].type);
    try testing.expectEqualStrings("Hello ", tokens[0].content);
    try testing.expectEqual(TokenType.variable_start, tokens[1].type);
    try testing.expectEqualStrings(" user.name | upcase ", tokens[1].content);
    try testing.expectEqual(TokenType.text, tokens[2].type);
    try testing.expectEqualStrings("! ", tokens[2].content);
    try testing.expectEqual(TokenType.tag_start, tokens[3].type);
    try testing.expectEqualStrings(" if admin ", tokens[3].content);
    try testing.expectEqual(TokenType.text, tokens[4].type);
    try testing.expectEqualStrings("(Admin)", tokens[4].content);
    try testing.expectEqual(TokenType.tag_start, tokens[5].type);
    try testing.expectEqualStrings(" endif ", tokens[5].content);
    try testing.expectEqual(TokenType.eof, tokens[6].type);
}

test "Tokenizer - line counting" {
    const source = "Line 1\n{{ var }}\nLine 3";
    var tokenizer = try Tokenizer.init(testing.allocator, source);
    defer tokenizer.deinit();

    const tokens = tokenizer.getTokens();
    try testing.expectEqual(@as(usize, 4), tokens.len); // text, var, text, eof

    try testing.expectEqual(@as(usize, 1), tokens[0].line); // "Line 1\n" starts on line 1
    try testing.expectEqualStrings("Line 1\n", tokens[0].content);

    try testing.expectEqual(@as(usize, 2), tokens[1].line); // variable on line 2
    try testing.expectEqualStrings(" var ", tokens[1].content);

    // The text "\nLine 3" starts on line 2 (where \n is), even though "Line 3" is on line 3
    // This is correct behavior - the token records where it starts in the source
    try testing.expectEqual(@as(usize, 2), tokens[2].line);
    try testing.expectEqualStrings("\nLine 3", tokens[2].content);
}
