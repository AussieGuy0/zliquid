const std = @import("std");
const Allocator = std.mem.Allocator;
const Lexer = @import("lexer.zig").Lexer;
const LexerToken = @import("lexer.zig").LexerToken;
const LexerTokenType = @import("lexer.zig").LexerTokenType;
const ast = @import("ast.zig");
const Expression = ast.Expression;
const VariablePath = ast.VariablePath;
const Lookup = ast.Lookup;
const Range = ast.Range;
const Condition = ast.Condition;
const Filter = ast.Filter;
const Value = @import("value.zig").Value;

pub const ParserError = error{
    UnexpectedToken,
    UnexpectedEndOfString,
    InvalidExpression,
    InvalidNumber,
    OutOfMemory,
};

/// Recursive descent parser for Liquid expressions
/// Settings and error details for the template parse in progress on this
/// thread (set by `Template.parse`).
pub const ParseState = struct {
    /// Reject what Ruby Liquid's strict2 mode rejects (e.g. bare `['x']`).
    strict: bool = false,
    /// A Ruby-style description of the last parse error ("Expected id but
    /// found end_of_string"), allocated by the failing parser.
    message: ?[]const u8 = null,
};

pub threadlocal var state: ParseState = .{};

/// Ruby Liquid's name for a token type, for error messages.
pub fn tokenTypeName(t: LexerTokenType) []const u8 {
    return switch (t) {
        .identifier => "id",
        else => @tagName(t),
    };
}

pub const Parser = struct {
    tokens: []const LexerToken,
    pos: usize,
    allocator: Allocator,

    pub fn init(allocator: Allocator, tokens: []const LexerToken) Parser {
        return .{
            .tokens = tokens,
            .pos = 0,
            .allocator = allocator,
        };
    }

    /// Parse an expression
    pub fn parseExpression(self: *Parser) ParserError!Expression {
        if (self.pos >= self.tokens.len or self.tokens[self.pos].type == .end_of_string) {
            state.message = "Expected expression but found end_of_string";
            return ParserError.UnexpectedEndOfString;
        }

        const token = self.tokens[self.pos];

        switch (token.type) {
            // Variable: user or user.name or user[0]
            // OR boolean/nil literals: true, false, nil
            .identifier => {
                // A keyword followed by `.` or `[` is a variable (`nil.foo`).
                if (self.lookAhead(.dot, 1) or self.lookAhead(.open_square, 1)) return try self.parseVariable();
                // Check for boolean and nil keywords
                if (std.mem.eql(u8, token.value, "true")) {
                    self.pos += 1;
                    return Expression{ .literal = Value{ .bool = true } };
                } else if (std.mem.eql(u8, token.value, "false")) {
                    self.pos += 1;
                    return Expression{ .literal = Value{ .bool = false } };
                } else if (std.mem.eql(u8, token.value, "nil") or std.mem.eql(u8, token.value, "null")) {
                    self.pos += 1;
                    return Expression{ .literal = Value{ .nil = {} } };
                }
                return try self.parseVariable();
            },
            // String literal: "hello"
            .string => {
                self.pos += 1;
                const str = try self.allocator.dupe(u8, token.value);
                return Expression{ .literal = Value{ .string = str } };
            },
            // Number literal: 42 or 3.14
            .number => {
                self.pos += 1;
                if (std.mem.indexOfScalar(u8, token.value, '.') == null) {
                    const int = std.fmt.parseInt(i64, token.value, 10) catch {
                        return ParserError.InvalidNumber;
                    };
                    return Expression{ .literal = Value{ .integer = int } };
                }
                const num = std.fmt.parseFloat(f64, token.value) catch {
                    return ParserError.InvalidNumber;
                };
                return Expression{ .literal = Value{ .float = num } };
            },
            // Range: (1..5)
            .open_round => {
                return try self.parseRange();
            },
            .open_square => return try self.parseBareBracket(),
            else => {
                state.message = std.fmt.allocPrint(self.allocator, "[:{s}, \"{s}\"] is not a valid expression", .{ tokenTypeName(token.type), token.value }) catch null;
                return ParserError.InvalidExpression;
            },
        }
    }

    /// Parse a variable with property access: user.name[0]
    /// Record "Expected <what> but found <next token>" and fail.
    pub fn fail(self: *Parser, expected: []const u8) ParserError {
        const found: LexerTokenType = if (self.pos < self.tokens.len) self.tokens[self.pos].type else .end_of_string;
        state.message = std.fmt.allocPrint(self.allocator, "Expected {s} but found {s}", .{ expected, tokenTypeName(found) }) catch null;
        return ParserError.UnexpectedToken;
    }

    /// Fail unless every token has been used (strict mode only).
    pub fn expectEnd(self: *Parser) ParserError!void {
        if (!state.strict) return;
        if (self.pos < self.tokens.len and self.tokens[self.pos].type != .end_of_string) {
            return self.fail("end_of_string");
        }
    }

    /// `['name']`: a variable named by an expression, the same as
    /// `self['name']`. Strict mode rejects it, as Ruby Liquid's strict2 does.
    fn parseBareBracket(self: *Parser) ParserError!Expression {
        if (state.strict) {
            state.message = "Bare bracket access is not allowed. Use self['...'] instead";
            return ParserError.InvalidExpression;
        }
        const lookups = try self.parseVariableLookups();
        return Expression{ .variable = .{ .name = try self.allocator.dupe(u8, "self"), .lookups = lookups } };
    }

    fn parseVariable(self: *Parser) ParserError!Expression {
        const name_token = self.tokens[self.pos];
        self.pos += 1;

        const name = try self.allocator.dupe(u8, name_token.value);
        const lookups = try self.parseVariableLookups();

        return Expression{
            .variable = VariablePath{
                .name = name,
                .lookups = lookups,
            },
        };
    }

    /// Parse variable lookups like .name or [0]
    fn parseVariableLookups(self: *Parser) ParserError![]Lookup {
        var lookups = std.ArrayList(Lookup).empty;

        while (self.pos < self.tokens.len) {
            const token = self.tokens[self.pos];

            if (token.type == .dot) {
                // Property access: .name
                self.pos += 1;
                if (self.pos >= self.tokens.len or self.tokens[self.pos].type != .identifier) {
                    return self.fail("id");
                }
                const prop_name = try self.allocator.dupe(u8, self.tokens[self.pos].value);
                self.pos += 1;
                try lookups.append(self.allocator, Lookup{ .property = prop_name });
            } else if (token.type == .open_square) {
                // Index access: [0] or [variable]
                self.pos += 1;
                const expr = try self.allocator.create(Expression);
                expr.* = try self.parseExpression();

                if (self.pos >= self.tokens.len or self.tokens[self.pos].type != .close_square) {
                    return self.fail("close_square");
                }
                self.pos += 1;
                try lookups.append(self.allocator, Lookup{ .index = expr });
            } else {
                break;
            }
        }

        return try lookups.toOwnedSlice(self.allocator);
    }

    /// Parse a range: (1..5)
    fn parseRange(self: *Parser) ParserError!Expression {
        // Consume (
        self.pos += 1;

        // Parse start expression
        const start = try self.allocator.create(Expression);
        start.* = try self.parseExpression();

        // Consume ..
        if (self.pos >= self.tokens.len or self.tokens[self.pos].type != .dotdot) {
            return self.fail("dotdot");
        }
        self.pos += 1;

        // Parse end expression
        const end = try self.allocator.create(Expression);
        end.* = try self.parseExpression();

        // Consume )
        if (self.pos >= self.tokens.len or self.tokens[self.pos].type != .close_round) {
            return self.fail("close_round");
        }
        self.pos += 1;

        return Expression{
            .range = Range{
                .start = start,
                .end = end,
            },
        };
    }

    /// Parse a condition: age >= 18 or name == "bob"
    pub fn parseCondition(self: *Parser) ParserError!Condition {
        const left = try self.parseExpression();

        var condition = Condition{
            .left = left,
            .operator = null, // null means a plain truthiness check
            .right = null,
            .next = null,
            .is_or = false,
        };

        // Check for comparison operator
        if (self.pos < self.tokens.len and self.tokens[self.pos].type == .comparison) {
            condition.operator = try self.allocator.dupe(u8, self.tokens[self.pos].value);
            self.pos += 1;
            condition.right = try self.parseExpression();
        }

        // Chain `and` / `or`. The rest of the expression is parsed recursively, which
        // makes the chain right-associative like Ruby Liquid: `a and b or c` is
        // evaluated as `a and (b or c)`.
        if (self.pos < self.tokens.len and self.tokens[self.pos].type == .identifier) {
            const keyword = self.tokens[self.pos].value;
            const is_or = std.mem.eql(u8, keyword, "or");
            if (is_or or std.mem.eql(u8, keyword, "and")) {
                self.pos += 1;
                const next = try self.allocator.create(Condition);
                next.* = try self.parseCondition();
                condition.next = next;
                condition.is_or = is_or;
            }
        }

        return condition;
    }

    /// Parse filters: | upcase | replace: 'a', 'b'
    pub fn parseFilters(self: *Parser) ParserError![]Filter {
        var filters = std.ArrayList(Filter).empty;

        while (self.pos < self.tokens.len and self.tokens[self.pos].type == .pipe) {
            self.pos += 1; // consume |

            // Filter name
            if (self.pos >= self.tokens.len or self.tokens[self.pos].type != .identifier) {
                return self.fail("id");
            }
            const filter_name = try self.allocator.dupe(u8, self.tokens[self.pos].value);
            self.pos += 1;

            // Optional arguments after `:`, separated by commas. `name: value`
            // arguments are keyword arguments.
            var args = std.ArrayList(Expression).empty;
            var named_args = std.ArrayList(Filter.NamedArg).empty;
            if (self.pos < self.tokens.len and self.tokens[self.pos].type == .colon) {
                self.pos += 1; // consume :

                while (self.pos < self.tokens.len and self.tokens[self.pos].type != .pipe and self.tokens[self.pos].type != .end_of_string) {
                    const is_named = self.pos + 1 < self.tokens.len and
                        self.tokens[self.pos].type == .identifier and
                        self.tokens[self.pos + 1].type == .colon;
                    if (is_named) {
                        const name = try self.allocator.dupe(u8, self.tokens[self.pos].value);
                        self.pos += 2; // consume name and :
                        try named_args.append(self.allocator, .{ .name = name, .value = try self.parseExpression() });
                    } else {
                        try args.append(self.allocator, try self.parseExpression());
                    }

                    if (self.pos < self.tokens.len and self.tokens[self.pos].type == .comma) {
                        self.pos += 1; // consume ,
                    } else break;
                }
            }

            try filters.append(self.allocator, Filter{
                .name = filter_name,
                .args = try args.toOwnedSlice(self.allocator),
                .named_args = try named_args.toOwnedSlice(self.allocator),
            });
        }

        return try filters.toOwnedSlice(self.allocator);
    }

    /// Check if current token matches type
    pub fn look(self: *const Parser, token_type: LexerTokenType) bool {
        if (self.pos >= self.tokens.len) {
            return false;
        }
        return self.tokens[self.pos].type == token_type;
    }

    /// Check if token at offset matches type
    pub fn lookAhead(self: *const Parser, token_type: LexerTokenType, offset: usize) bool {
        const pos = self.pos + offset;
        if (pos >= self.tokens.len) {
            return false;
        }
        return self.tokens[pos].type == token_type;
    }
};

// Tests
const testing = std.testing;

fn freeTokens(tokens: []const LexerToken, allocator: Allocator) void {
    for (tokens) |t| {
        switch (t.type) {
            .identifier, .number, .string, .comparison => allocator.free(t.value),
            else => {},
        }
    }
    allocator.free(tokens);
}

test "Parser - simple variable" {
    const tokens = try Lexer.tokenize("user", testing.allocator);
    defer freeTokens(tokens, testing.allocator);

    var parser = Parser.init(testing.allocator, tokens);
    var expr = try parser.parseExpression();
    defer expr.deinit(testing.allocator);

    try testing.expect(expr == .variable);
    try testing.expectEqualStrings("user", expr.variable.name);
    try testing.expectEqual(@as(usize, 0), expr.variable.lookups.len);
}

test "Parser - property access" {
    const tokens = try Lexer.tokenize("user.name", testing.allocator);
    defer freeTokens(tokens, testing.allocator);

    var parser = Parser.init(testing.allocator, tokens);
    var expr = try parser.parseExpression();
    defer expr.deinit(testing.allocator);

    try testing.expect(expr == .variable);
    try testing.expectEqualStrings("user", expr.variable.name);
    try testing.expectEqual(@as(usize, 1), expr.variable.lookups.len);
    try testing.expect(expr.variable.lookups[0] == .property);
    try testing.expectEqualStrings("name", expr.variable.lookups[0].property);
}

test "Parser - string literal" {
    const tokens = try Lexer.tokenize("\"hello\"", testing.allocator);
    defer freeTokens(tokens, testing.allocator);

    var parser = Parser.init(testing.allocator, tokens);
    var expr = try parser.parseExpression();
    defer expr.deinit(testing.allocator);

    try testing.expect(expr == .literal);
    try testing.expect(expr.literal == .string);
    try testing.expectEqualStrings("hello", expr.literal.string);
}

test "Parser - number literal" {
    const tokens = try Lexer.tokenize("42", testing.allocator);
    defer freeTokens(tokens, testing.allocator);

    var parser = Parser.init(testing.allocator, tokens);
    var expr = try parser.parseExpression();
    defer expr.deinit(testing.allocator);

    try testing.expect(expr == .literal);
    try testing.expect(expr.literal == .integer);
    try testing.expectEqual(@as(i64, 42), expr.literal.integer);
}

test "Parser - range" {
    const tokens = try Lexer.tokenize("(1..5)", testing.allocator);
    defer freeTokens(tokens, testing.allocator);

    var parser = Parser.init(testing.allocator, tokens);
    var expr = try parser.parseExpression();
    defer expr.deinit(testing.allocator);

    try testing.expect(expr == .range);
    try testing.expect(expr.range.start.* == .literal);
    try testing.expect(expr.range.end.* == .literal);
    try testing.expectEqual(@as(i64, 1), expr.range.start.literal.integer);
    try testing.expectEqual(@as(i64, 5), expr.range.end.literal.integer);
}

test "Parser - condition" {
    const tokens = try Lexer.tokenize("age >= 18", testing.allocator);
    defer freeTokens(tokens, testing.allocator);

    var parser = Parser.init(testing.allocator, tokens);
    var cond = try parser.parseCondition();
    defer cond.deinit(testing.allocator);

    try testing.expect(cond.left == .variable);
    try testing.expectEqualStrings("age", cond.left.variable.name);
    try testing.expectEqualStrings(">=", cond.operator.?);
    try testing.expect(cond.right.? == .literal);
    try testing.expectEqual(@as(i64, 18), cond.right.?.literal.integer);
}

test "Parser - filters" {
    const tokens = try Lexer.tokenize("| upcase | replace: 'a', 'b'", testing.allocator);
    defer freeTokens(tokens, testing.allocator);

    var parser = Parser.init(testing.allocator, tokens);
    const filters = try parser.parseFilters();
    defer {
        for (filters) |*f| {
            var filter = f.*;
            filter.deinit(testing.allocator);
        }
        testing.allocator.free(filters);
    }

    try testing.expectEqual(@as(usize, 2), filters.len);

    try testing.expectEqualStrings("upcase", filters[0].name);
    try testing.expectEqual(@as(usize, 0), filters[0].args.len);

    try testing.expectEqualStrings("replace", filters[1].name);
    try testing.expectEqual(@as(usize, 2), filters[1].args.len);
}
