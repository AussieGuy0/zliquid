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
/// The first word of a tag's markup (after whitespace).
fn tagName(markup: []const u8) []const u8 {
    const trimmed = std.mem.trimStart(u8, markup, " \t\r\n\x0b\x0c");
    var i: usize = 0;
    while (i < trimmed.len and isWordChar(trimmed[i])) i += 1;
    return trimmed[0..i];
}

fn isWordChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n' or c == 0x0b or c == 0x0c;
}

/// A tag token for the complete tag text `{%...%}`.
fn tagToken(text: []const u8, pos: usize, line: usize) Token {
    var inner = text[2 .. text.len - 2];
    const trim_left = inner.len > 0 and inner[0] == '-';
    if (trim_left) inner = inner[1..];
    const trim_right = inner.len > 0 and inner[inner.len - 1] == '-';
    if (trim_right) inner = inner[0 .. inner.len - 1];
    return Token.initWithTrim(.tag_start, inner, pos, line, trim_left, trim_right);
}

const RubyToken = struct {
    /// End of the token's text.
    end: usize,
    /// Where the next token starts (past `end` for an unterminated `{{`).
    next: usize,
};

/// The next token from `pos`, split the way Ruby Liquid's tokenizer does:
/// a `{{` that runs into `{%` becomes one token ending at the next `%}`, and
/// unterminated `{{` / `{%` are tokens of their own.
fn rubyToken(src: []const u8, pos: usize) RubyToken {
    if (src[pos] == '{' and pos + 1 < src.len) {
        if (src[pos + 1] == '%') {
            if (std.mem.indexOfPos(u8, src, pos + 2, "%}")) |i| return .{ .end = i + 2, .next = i + 2 };
            return .{ .end = pos + 2, .next = pos + 2 };
        }
        if (src[pos + 1] == '{') return rubyVariableToken(src, pos);
    }
    var i = pos;
    while (i + 1 < src.len) : (i += 1) {
        if (src[i] == '{' and (src[i + 1] == '{' or src[i + 1] == '%') and i > pos) {
            return .{ .end = i, .next = i };
        }
    }
    return .{ .end = src.len, .next = src.len };
}

fn rubyVariableToken(src: []const u8, start: usize) RubyToken {
    var i = start + 2;
    const unterminated: RubyToken = .{ .end = start + 2, .next = src.len };
    if (i >= src.len) return .{ .end = start + 2, .next = i };
    var a: ?u8 = src[i];
    i += 1;
    while (true) {
        while (a) |c| {
            if (c == '}' or c == '{') break;
            if (i < src.len) {
                a = src[i];
                i += 1;
            } else a = null;
        }
        const ca = a orelse return unterminated;
        if (i >= src.len) {
            return if (ca == '}') .{ .end = i, .next = i } else .{ .end = start + 2, .next = i };
        }
        const b = src[i];
        i += 1;
        if (ca == '}') {
            if (b == '}') return .{ .end = i, .next = i };
            return .{ .end = i - 1, .next = i - 1 };
        }
        if (ca == '{' and b == '%') {
            if (std.mem.indexOfPos(u8, src, i, "%}")) |j| return .{ .end = j + 2, .next = j + 2 };
            return .{ .end = i, .next = i };
        }
        a = b;
    }
}

const EndTag = struct {
    /// Length of the text before the tag.
    prefix_len: usize,
    name: []const u8,
};

/// Ruby Liquid's `FullTokenPossiblyInvalid`: a token ending in a tag, with
/// anything before it. Returns the tag's name and where the tag starts.
fn endTag(text: []const u8) ?EndTag {
    if (text.len < 4 or !std.mem.endsWith(u8, text, "%}")) return null;
    const limit = text.len - 2;
    var idx = std.mem.lastIndexOf(u8, text[0..limit], "{%") orelse return null;
    while (true) {
        var i = idx + 2;
        if (i < limit and text[i] == '-') i += 1;
        while (i < limit and isSpace(text[i])) i += 1;
        const word_start = i;
        while (i < limit and isWordChar(text[i])) i += 1;
        if (i > word_start) return .{ .prefix_len = idx, .name = text[word_start..i] };
        if (idx == 0) return null;
        idx = std.mem.lastIndexOf(u8, text[0..idx], "{%") orelse return null;
    }
}

pub const Tokenizer = struct {
    source: []const u8,
    pos: usize,
    line: usize,
    tokens: []Token,
    allocator: Allocator,
    /// Where the unterminated tag or variable starts, after such an error.
    error_offset: usize = 0,

    pub fn init(allocator: Allocator, source: []const u8) !Tokenizer {
        var error_offset: usize = 0;
        return initReportingError(allocator, source, &error_offset);
    }

    /// Like `init`; when a tag or variable is not terminated, `error_offset`
    /// is set to where it starts.
    pub fn initReportingError(allocator: Allocator, source: []const u8, error_offset: *usize) !Tokenizer {
        var tokenizer = Tokenizer{
            .source = source,
            .pos = 0,
            .line = 1,
            .tokens = &[_]Token{},
            .allocator = allocator,
        };

        tokenizer.tokenize() catch |err| {
            error_offset.* = tokenizer.error_offset;
            return err;
        };
        return tokenizer;
    }

    pub fn deinit(self: *Tokenizer) void {
        self.allocator.free(self.tokens);
    }

    pub fn getTokens(self: *const Tokenizer) []const Token {
        return self.tokens;
    }

    fn tokenize(self: *Tokenizer) !void {
        var token_list = std.ArrayList(Token).empty;

        while (self.pos < self.source.len) {
            const token = try self.nextToken();
            try token_list.append(self.allocator, token);
            if (token.type == .tag_start) {
                const name = tagName(token.content);
                if (std.mem.eql(u8, name, "raw") or std.mem.eql(u8, name, "doc")) {
                    try self.scanVerbatim(&token_list, name);
                } else if (std.mem.eql(u8, name, "comment")) {
                    try self.scanComment(&token_list);
                }
            }
        }

        // Add EOF token
        try token_list.append(self.allocator, Token.init(.eof, "", self.pos, self.line));

        // Transfer ownership
        self.tokens = try token_list.toOwnedSlice(self.allocator);
    }

    /// The body of `raw` or `doc`, which ends at the first token (as Ruby
    /// Liquid's tokenizer splits them) that ends in `{% endraw %}`: emits the
    /// body as one text token, then the end tag.
    fn scanVerbatim(self: *Tokenizer, list: *std.ArrayList(Token), name: []const u8) !void {
        var end_name_buf: [8]u8 = undefined;
        const end_name = std.fmt.bufPrint(&end_name_buf, "end{s}", .{name}) catch unreachable;
        const body_start = self.pos;
        const body_line = self.line;
        var body_end = self.source.len;
        var end_tag: ?Token = null;
        while (self.pos < self.source.len) {
            const token_start = self.pos;
            const token = rubyToken(self.source, self.pos);
            self.advanceTo(token.next);
            const text = self.source[token_start..token.end];
            if (endTag(text)) |end| {
                if (std.mem.eql(u8, end.name, end_name)) {
                    body_end = token_start + end.prefix_len;
                    const tag_text = text[end.prefix_len..];
                    end_tag = tagToken(tag_text, token_start + end.prefix_len, self.line);
                    break;
                }
            }
        }
        if (body_end > body_start) {
            try list.append(self.allocator, Token.init(.text, self.source[body_start..body_end], body_start, body_line));
        }
        if (end_tag) |tag| try list.append(self.allocator, tag);
    }

    /// The body of `comment`, skipped like Ruby Liquid does: nested
    /// `comment`s must be closed, and a nested `raw` is skipped to its
    /// `endraw`. Emits only the closing `endcomment` tag.
    fn scanComment(self: *Tokenizer, list: *std.ArrayList(Token)) !void {
        var depth: usize = 1;
        while (self.pos < self.source.len) {
            const token_start = self.pos;
            const token = rubyToken(self.source, self.pos);
            self.advanceTo(token.next);
            const text = self.source[token_start..token.end];
            if (!std.mem.startsWith(u8, text, "{%") or !std.mem.endsWith(u8, text, "%}") or text.len < 4) continue;
            var markup = text[2 .. text.len - 2];
            if (markup.len > 0 and markup[0] == '-') markup = markup[1..];
            const name = tagName(markup);
            if (std.mem.eql(u8, name, "raw")) {
                while (self.pos < self.source.len) {
                    const start = self.pos;
                    const inner = rubyToken(self.source, self.pos);
                    self.advanceTo(inner.next);
                    if (endTag(self.source[start..inner.end])) |end| {
                        if (std.mem.eql(u8, end.name, "endraw")) break;
                    }
                }
            } else if (std.mem.eql(u8, name, "comment")) {
                depth += 1;
            } else if (std.mem.eql(u8, name, "endcomment")) {
                depth -= 1;
                if (depth == 0) {
                    try list.append(self.allocator, tagToken(text, token_start, self.line));
                    return;
                }
            }
        }
    }

    fn advanceTo(self: *Tokenizer, pos: usize) void {
        self.line += std.mem.count(u8, self.source[self.pos..pos], "\n");
        self.pos = pos;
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

                // Check for whitespace control -}} (in `{{-}}` the `-` trims both sides)
                if (content_end.? > start_pos + 2 and self.source[content_end.? - 1] == '-') {
                    trim_right = true;
                    content_end = @max(content_start, content_end.? - 1);
                }

                self.pos += 2;
                break;
            }

            self.pos += 1;
        }

        if (content_end == null) {
            self.error_offset = start_pos;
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
            self.error_offset = start_pos;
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
