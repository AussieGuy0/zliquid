const std = @import("std");
const Allocator = std.mem.Allocator;

/// Lexer token types for expressions
pub const LexerTokenType = enum {
    identifier, // variable names, keywords
    number, // integer or float
    string, // quoted string
    dot, // .
    open_square, // [
    close_square, // ]
    open_round, // (
    close_round, // )
    pipe, // |
    colon, // :
    comma, // ,
    comparison, // ==, !=, <, >, <=, >=, <>, contains
    dotdot, // ..
    dash, // -
    question, // ?
    end_of_string,
};

/// A lexer token
pub const LexerToken = struct {
    type: LexerTokenType,
    value: []const u8,

    pub fn init(token_type: LexerTokenType, value: []const u8) LexerToken {
        return .{
            .type = token_type,
            .value = value,
        };
    }
};

pub const LexerError = error{
    UnexpectedCharacter,
    UnterminatedString,
    OutOfMemory,
};

/// Expression lexer
pub const Lexer = struct {
    source: []const u8,
    pos: usize,

    pub fn init(source: []const u8) Lexer {
        return .{
            .source = source,
            .pos = 0,
        };
    }

    pub fn tokenize(source: []const u8, allocator: Allocator) ![]LexerToken {
        var lexer = init(source);
        var tokens = std.ArrayList(LexerToken).empty;

        while (lexer.pos < lexer.source.len) {
            lexer.skipWhitespace();
            if (lexer.pos >= lexer.source.len) break;

            const token = try lexer.nextToken(allocator);
            try tokens.append(allocator, token);
        }

        try tokens.append(allocator, LexerToken.init(.end_of_string, ""));
        return try tokens.toOwnedSlice(allocator);
    }

    /// The character that `tokenize` fails on (for "Unexpected character"
    /// messages), or null if `source` lexes.
    pub fn errorChar(source: []const u8, allocator: Allocator) ?u8 {
        var lexer = init(source);
        while (lexer.pos < lexer.source.len) {
            lexer.skipWhitespace();
            if (lexer.pos >= lexer.source.len) break;
            const start = lexer.pos;
            _ = lexer.nextToken(allocator) catch return source[start];
        }
        return null;
    }

    fn nextToken(self: *Lexer, allocator: Allocator) !LexerToken {
        const ch = self.peek();

        // Special single-character tokens
        switch (ch) {
            '|' => {
                self.pos += 1;
                return LexerToken.init(.pipe, "|");
            },
            ':' => {
                self.pos += 1;
                return LexerToken.init(.colon, ":");
            },
            ',' => {
                self.pos += 1;
                return LexerToken.init(.comma, ",");
            },
            '[' => {
                self.pos += 1;
                return LexerToken.init(.open_square, "[");
            },
            ']' => {
                self.pos += 1;
                return LexerToken.init(.close_square, "]");
            },
            '(' => {
                self.pos += 1;
                return LexerToken.init(.open_round, "(");
            },
            ')' => {
                self.pos += 1;
                return LexerToken.init(.close_round, ")");
            },
            '?' => {
                self.pos += 1;
                return LexerToken.init(.question, "?");
            },
            '.' => {
                self.pos += 1;
                // Check for ..
                if (self.peek() == '.') {
                    self.pos += 1;
                    return LexerToken.init(.dotdot, "..");
                }
                return LexerToken.init(.dot, ".");
            },
            '-' => {
                // Check if it's a negative number
                if (self.pos + 1 < self.source.len and std.ascii.isDigit(self.source[self.pos + 1])) {
                    return try self.scanNumber(allocator);
                }
                self.pos += 1;
                return LexerToken.init(.dash, "-");
            },
            else => {},
        }

        // Comparison operators (2 chars)
        if (ch == '=' or ch == '!' or ch == '<' or ch == '>') {
            return try self.scanComparison(allocator);
        }

        // Numbers
        if (std.ascii.isDigit(ch)) {
            return try self.scanNumber(allocator);
        }

        // Strings
        if (ch == '\'' or ch == '"') {
            return try self.scanString(allocator);
        }

        // Identifiers
        if (std.ascii.isAlphabetic(ch) or ch == '_') {
            return try self.scanIdentifier(allocator);
        }

        return LexerError.UnexpectedCharacter;
    }

    fn scanComparison(self: *Lexer, allocator: Allocator) !LexerToken {
        const first = self.peek();
        self.pos += 1;

        const second = self.peek();

        const value = switch (first) {
            '=' => blk: {
                if (second == '=') {
                    self.pos += 1;
                    break :blk "==";
                }
                // Single '=' is not valid in Liquid
                return LexerError.UnexpectedCharacter;
            },
            '!' => blk: {
                if (second == '=') {
                    self.pos += 1;
                    break :blk "!=";
                }
                return LexerError.UnexpectedCharacter;
            },
            '<' => blk: {
                if (second == '=') {
                    self.pos += 1;
                    break :blk "<=";
                } else if (second == '>') {
                    self.pos += 1;
                    break :blk "<>";
                }
                break :blk "<";
            },
            '>' => blk: {
                if (second == '=') {
                    self.pos += 1;
                    break :blk ">=";
                }
                break :blk ">";
            },
            else => return LexerError.UnexpectedCharacter,
        };

        const value_copy = try allocator.dupe(u8, value);
        return LexerToken.init(.comparison, value_copy);
    }

    fn scanNumber(self: *Lexer, allocator: Allocator) !LexerToken {
        const start = self.pos;

        // Optional negative sign
        if (self.peek() == '-') {
            self.pos += 1;
        }

        // Scan digits
        while (self.pos < self.source.len and std.ascii.isDigit(self.source[self.pos])) {
            self.pos += 1;
        }

        // Optional decimal part - but only if followed by a digit
        if (self.pos < self.source.len and self.source[self.pos] == '.') {
            // Check if next char is a digit (not another '.')
            if (self.pos + 1 < self.source.len and std.ascii.isDigit(self.source[self.pos + 1])) {
                self.pos += 1; // consume '.'
                while (self.pos < self.source.len and std.ascii.isDigit(self.source[self.pos])) {
                    self.pos += 1;
                }
            }
        }

        const value = try allocator.dupe(u8, self.source[start..self.pos]);
        return LexerToken.init(.number, value);
    }

    fn scanString(self: *Lexer, allocator: Allocator) !LexerToken {
        const quote = self.peek();
        self.pos += 1; // Skip opening quote

        const start = self.pos;

        // Scan until closing quote
        while (self.pos < self.source.len and self.source[self.pos] != quote) {
            self.pos += 1;
        }

        if (self.pos >= self.source.len) {
            return LexerError.UnterminatedString;
        }

        const value = try allocator.dupe(u8, self.source[start..self.pos]);
        self.pos += 1; // Skip closing quote

        return LexerToken.init(.string, value);
    }

    fn scanIdentifier(self: *Lexer, allocator: Allocator) !LexerToken {
        const start = self.pos;

        // First character: letter or underscore (already checked)
        self.pos += 1;

        // Subsequent characters: letter, digit, underscore, hyphen, or question mark
        while (self.pos < self.source.len) {
            const ch = self.source[self.pos];
            if (std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '-' or ch == '?') {
                self.pos += 1;
            } else {
                break;
            }
        }

        const value = self.source[start..self.pos];

        // Special case: "contains" is a comparison operator
        if (std.mem.eql(u8, value, "contains")) {
            const value_copy = try allocator.dupe(u8, value);
            return LexerToken.init(.comparison, value_copy);
        }

        const value_copy = try allocator.dupe(u8, value);
        return LexerToken.init(.identifier, value_copy);
    }

    fn skipWhitespace(self: *Lexer) void {
        while (self.pos < self.source.len) {
            const ch = self.source[self.pos];
            if (ch == ' ' or ch == '\t' or ch == '\r' or ch == '\n') {
                self.pos += 1;
            } else {
                break;
            }
        }
    }

    fn peek(self: *const Lexer) u8 {
        if (self.pos >= self.source.len) {
            return 0;
        }
        return self.source[self.pos];
    }
};

// Tests
const testing = std.testing;

test "Lexer - identifier" {
    const tokens = try Lexer.tokenize("user", testing.allocator);
    defer {
        for (tokens) |t| {
            if (t.value.len > 0 and t.type != .end_of_string) {
                testing.allocator.free(t.value);
            }
        }
        testing.allocator.free(tokens);
    }

    try testing.expectEqual(@as(usize, 2), tokens.len); // identifier + eos
    try testing.expectEqual(LexerTokenType.identifier, tokens[0].type);
    try testing.expectEqualStrings("user", tokens[0].value);
}

test "Lexer - number" {
    const tokens = try Lexer.tokenize("42", testing.allocator);
    defer {
        for (tokens) |t| {
            if (t.value.len > 0 and t.type != .end_of_string) {
                testing.allocator.free(t.value);
            }
        }
        testing.allocator.free(tokens);
    }

    try testing.expectEqual(@as(usize, 2), tokens.len);
    try testing.expectEqual(LexerTokenType.number, tokens[0].type);
    try testing.expectEqualStrings("42", tokens[0].value);
}

test "Lexer - string" {
    const tokens = try Lexer.tokenize("\"hello\"", testing.allocator);
    defer {
        for (tokens) |t| {
            if (t.value.len > 0 and t.type != .end_of_string) {
                testing.allocator.free(t.value);
            }
        }
        testing.allocator.free(tokens);
    }

    try testing.expectEqual(@as(usize, 2), tokens.len);
    try testing.expectEqual(LexerTokenType.string, tokens[0].type);
    try testing.expectEqualStrings("hello", tokens[0].value);
}

test "Lexer - comparison operators" {
    const tokens = try Lexer.tokenize("== != < > <= >= <>", testing.allocator);
    defer {
        for (tokens) |t| {
            if (t.value.len > 0 and t.type != .end_of_string) {
                testing.allocator.free(t.value);
            }
        }
        testing.allocator.free(tokens);
    }

    try testing.expectEqual(@as(usize, 8), tokens.len); // 7 comparisons + eos
    try testing.expectEqualStrings("==", tokens[0].value);
    try testing.expectEqualStrings("!=", tokens[1].value);
    try testing.expectEqualStrings("<", tokens[2].value);
    try testing.expectEqualStrings(">", tokens[3].value);
    try testing.expectEqualStrings("<=", tokens[4].value);
    try testing.expectEqualStrings(">=", tokens[5].value);
    try testing.expectEqualStrings("<>", tokens[6].value);
}

test "Lexer - property access" {
    const tokens = try Lexer.tokenize("user.name", testing.allocator);
    defer {
        for (tokens) |t| {
            // Only free tokens that were allocated (identifiers, numbers, strings, comparisons)
            switch (t.type) {
                .identifier, .number, .string, .comparison => testing.allocator.free(t.value),
                else => {},
            }
        }
        testing.allocator.free(tokens);
    }

    try testing.expectEqual(@as(usize, 4), tokens.len); // user, ., name, eos
    try testing.expectEqual(LexerTokenType.identifier, tokens[0].type);
    try testing.expectEqualStrings("user", tokens[0].value);
    try testing.expectEqual(LexerTokenType.dot, tokens[1].type);
    try testing.expectEqual(LexerTokenType.identifier, tokens[2].type);
    try testing.expectEqualStrings("name", tokens[2].value);
}

test "Lexer - filter pipeline" {
    const tokens = try Lexer.tokenize("name | upcase", testing.allocator);
    defer {
        for (tokens) |t| {
            switch (t.type) {
                .identifier, .number, .string, .comparison => testing.allocator.free(t.value),
                else => {},
            }
        }
        testing.allocator.free(tokens);
    }

    try testing.expectEqual(@as(usize, 4), tokens.len); // name, |, upcase, eos
    try testing.expectEqual(LexerTokenType.identifier, tokens[0].type);
    try testing.expectEqual(LexerTokenType.pipe, tokens[1].type);
    try testing.expectEqual(LexerTokenType.identifier, tokens[2].type);
}

test "Lexer - range" {
    const tokens = try Lexer.tokenize("(1..5)", testing.allocator);
    defer {
        for (tokens) |t| {
            switch (t.type) {
                .identifier, .number, .string, .comparison => testing.allocator.free(t.value),
                else => {},
            }
        }
        testing.allocator.free(tokens);
    }

    try testing.expectEqual(@as(usize, 6), tokens.len); // (, 1, .., 5, ), eos (was 5, should be 6!)
    try testing.expectEqual(LexerTokenType.open_round, tokens[0].type);
    try testing.expectEqual(LexerTokenType.number, tokens[1].type);
    try testing.expectEqual(LexerTokenType.dotdot, tokens[2].type);
    try testing.expectEqual(LexerTokenType.number, tokens[3].type);
    try testing.expectEqual(LexerTokenType.close_round, tokens[4].type);
}

test "Lexer - contains operator" {
    const tokens = try Lexer.tokenize("name contains 'bob'", testing.allocator);
    defer {
        for (tokens) |t| {
            switch (t.type) {
                .identifier, .number, .string, .comparison => testing.allocator.free(t.value),
                else => {},
            }
        }
        testing.allocator.free(tokens);
    }

    try testing.expectEqual(@as(usize, 4), tokens.len);
    try testing.expectEqual(LexerTokenType.identifier, tokens[0].type);
    try testing.expectEqual(LexerTokenType.comparison, tokens[1].type);
    try testing.expectEqualStrings("contains", tokens[1].value);
    try testing.expectEqual(LexerTokenType.string, tokens[2].type);
}
