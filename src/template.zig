const std = @import("std");
const Allocator = std.mem.Allocator;
const Tokenizer = @import("tokenizer.zig").Tokenizer;
const Token = @import("token.zig").Token;
const TokenType = @import("token.zig").TokenType;
const Lexer = @import("lexer.zig").Lexer;
const LexerToken = @import("lexer.zig").LexerToken;
const Parser = @import("parser.zig").Parser;
const Expression = @import("ast.zig").Expression;
const Filter = @import("ast.zig").Filter;
const Condition = @import("ast.zig").Condition;
const Value = @import("value.zig").Value;
const Context = @import("context.zig").Context;
const Assign = @import("tags/assign.zig").Assign;
const AssignError = @import("tags/assign.zig").AssignError;
const IfTag = @import("tags/if.zig").If;
const ElsifBranch = @import("tags/if.zig").ElsifBranch;
const UnlessTag = @import("tags/unless.zig").Unless;
const CaseTag = @import("tags/case.zig").Case;
const WhenBranch = @import("tags/case.zig").WhenBranch;
const ForTag = @import("tags/for.zig").For;
const ForParams = @import("tags/for.zig").ForParams;
const ForloopVar = @import("tags/for.zig").ForloopVar;
const Break = @import("tags/break.zig").Break;
const Continue = @import("tags/continue.zig").Continue;
const CaptureTag = @import("tags/capture.zig").Capture;
const Raw = @import("tags/raw.zig").Raw;
const Comment = @import("tags/raw.zig").Comment;
const Increment = @import("tags/increment.zig").Increment;
const Decrement = @import("tags/increment.zig").Decrement;
const Cycle = @import("tags/cycle.zig").Cycle;
const LexerError = @import("lexer.zig").LexerError;
const ParserError = @import("parser.zig").ParserError;

pub const TemplateError = error{
    ParseError,
    RenderError,
    OutOfMemory,
};

const ParseError = Allocator.Error || TemplateError || LexerError || ParserError || AssignError;

/// Document node types
pub const Node = union(enum) {
    text: []const u8,
    variable: Variable,
    assign: Assign,
    if_block: IfTag(Node),
    unless_block: UnlessTag(Node),
    case_block: CaseTag(Node),
    for_loop: ForTag(Node),
    break_node: Break,
    continue_node: Continue,
    capture: CaptureTag(Node),
    raw: Raw,
    comment: Comment,
    increment: Increment,
    decrement: Decrement,
    cycle: Cycle,

    pub fn deinit(self: Node, allocator: Allocator) void {
        switch (self) {
            .text => {},
            .variable => |v| v.deinit(allocator),
            .assign => |a| a.deinit(allocator),
            .if_block => |i| i.deinit(allocator),
            .unless_block => |u| u.deinit(allocator),
            .case_block => |c| c.deinit(allocator),
            .for_loop => |f| f.deinit(allocator),
            .break_node => |b| b.deinit(allocator),
            .continue_node => |c| c.deinit(allocator),
            .capture => |cap| cap.deinit(allocator),
            .raw => |r| r.deinit(allocator),
            .comment => |com| com.deinit(allocator),
            .increment => |inc| inc.deinit(allocator),
            .decrement => |dec| dec.deinit(allocator),
            .cycle => |cyc| cyc.deinit(allocator),
        }
    }
};

/// Variable output node: {{ expression | filter1 | filter2 }}
pub const Variable = struct {
    expression: Expression,
    filters: []Filter,

    pub fn deinit(self: Variable, allocator: Allocator) void {
        self.expression.deinit(allocator);
        for (self.filters) |*filter| {
            var f = filter.*;
            f.deinit(allocator);
        }
        allocator.free(self.filters);
    }
};

/// All supported filter types
const FilterType = enum {
    // String filters
    upcase,
    downcase,
    capitalize,
    size,
    strip,
    lstrip,
    rstrip,
    replace,
    split,
    append,
    prepend,
    remove,
    remove_first,
    truncate,
    truncatewords,
    strip_html,
    strip_newlines,
    newline_to_br,
    escape,
    url_encode,
    url_decode,

    // Array filters
    join,
    reverse,
    sort,
    group_by,
    first,
    last,
    map,
    where,
    concat,
    compact,
    uniq,
    slice,

    // General filters
    default,
    date,
    date_to_string,
    date_to_long_string,

    // Math filters
    plus,
    minus,
    times,
    divided_by,
    modulo,
    abs,
    ceil,
    floor,
    round,
    at_least,
    at_most,

    // Unknown/unsupported filter
    unknown,

    /// Parse a filter name into a FilterType
    fn fromName(name: []const u8) FilterType {
        const map = std.StaticStringMap(FilterType).initComptime(.{
            // String filters
            .{ "upcase", .upcase },
            .{ "downcase", .downcase },
            .{ "capitalize", .capitalize },
            .{ "size", .size },
            .{ "strip", .strip },
            .{ "lstrip", .lstrip },
            .{ "rstrip", .rstrip },
            .{ "replace", .replace },
            .{ "split", .split },
            .{ "append", .append },
            .{ "prepend", .prepend },
            .{ "remove", .remove },
            .{ "remove_first", .remove_first },
            .{ "truncate", .truncate },
            .{ "truncatewords", .truncatewords },
            .{ "strip_html", .strip_html },
            .{ "strip_newlines", .strip_newlines },
            .{ "newline_to_br", .newline_to_br },
            .{ "escape", .escape },
            .{ "url_encode", .url_encode },
            .{ "url_decode", .url_decode },

            // Array filters
            .{ "join", .join },
            .{ "reverse", .reverse },
            .{ "sort", .sort },
            .{ "group_by", .group_by },
            .{ "first", .first },
            .{ "last", .last },
            .{ "map", .map },
            .{ "where", .where },
            .{ "concat", .concat },
            .{ "compact", .compact },
            .{ "uniq", .uniq },
            .{ "slice", .slice },

            // General filters
            .{ "default", .default },
            .{ "date", .date },
            .{ "date_to_string", .date_to_string },
            .{ "date_to_long_string", .date_to_long_string },

            // Math filters
            .{ "plus", .plus },
            .{ "minus", .minus },
            .{ "times", .times },
            .{ "divided_by", .divided_by },
            .{ "modulo", .modulo },
            .{ "abs", .abs },
            .{ "ceil", .ceil },
            .{ "floor", .floor },
            .{ "round", .round },
            .{ "at_least", .at_least },
            .{ "at_most", .at_most },
        });

        return map.get(name) orelse .unknown;
    }
};

/// Custom filter function signature
/// Allows external code to register custom filters
pub const CustomFilterFn = *const fn (
    allocator: Allocator,
    ctx: *const Context,
    value: Value,
    args: []Expression,
) anyerror!Value;

/// Main template struct
pub const Template = struct {
    allocator: Allocator,
    nodes: []Node,
    parse_arena: std.heap.ArenaAllocator,
    custom_filters: std.StringHashMapUnmanaged(CustomFilterFn),

    pub fn init(allocator: Allocator) Template {
        return .{
            .allocator = allocator,
            .nodes = &[_]Node{},
            .parse_arena = std.heap.ArenaAllocator.init(allocator),
            .custom_filters = .{},
        };
    }

    /// Register a custom filter function
    /// Custom filters take precedence over unknown filters but not built-in filters
    pub fn registerFilter(self: *Template, name: []const u8, filter_fn: CustomFilterFn) !void {
        try self.custom_filters.put(self.allocator, name, filter_fn);
    }

    pub fn deinit(self: *Template) void {
        self.custom_filters.deinit(self.allocator);
        self.parse_arena.deinit();
    }

    /// Parse a template string
    pub fn parse(self: *Template, source: []const u8) !void {
        const arena = self.parse_arena.allocator();

        // Tokenize the source
        var tokenizer = try Tokenizer.init(arena, source);
        defer tokenizer.deinit();

        const tokens = tokenizer.getTokens();

        // Parse tokens into nodes using index-based parsing
        var index: usize = 0;
        const nodes = try self.parseNodesUntil(arena, tokens, &index, null);

        self.nodes = nodes;
    }

    /// Parse nodes until we hit a stop tag (or EOF)
    fn parseNodesUntil(
        self: *Template,
        arena: Allocator,
        tokens: []const Token,
        index: *usize,
        stop_tags: ?[]const []const u8,
    ) ParseError![]Node {
        var nodes = std.ArrayList(Node).empty;
        var trim_next_text_left = false; // Whether to trim leading whitespace from next text

        while (index.* < tokens.len) {
            const token = tokens[index.*];

            switch (token.type) {
                .text => {
                    var text = token.content;

                    // Trim leading whitespace if previous token had trim_right
                    if (trim_next_text_left) {
                        text = std.mem.trimStart(u8, text, " \t\r\n");
                        trim_next_text_left = false;
                    }

                    // Check if next token has trim_left - if so, trim trailing whitespace
                    if (index.* + 1 < tokens.len) {
                        const next_token = tokens[index.* + 1];
                        if ((next_token.type == .variable_start or next_token.type == .tag_start) and next_token.trim_left) {
                            text = std.mem.trimEnd(u8, text, " \t\r\n");
                        }
                    }

                    // Only add non-empty text nodes
                    if (text.len > 0) {
                        try nodes.append(arena, Node{ .text = text });
                    }
                    index.* += 1;
                },
                .variable_start => {
                    const variable = try self.parseVariable(arena, token.content);
                    try nodes.append(arena, Node{ .variable = variable });

                    // Set flag if this token has trim_right
                    if (token.trim_right) {
                        trim_next_text_left = true;
                    }
                    index.* += 1;
                },
                .variable_end => {
                    index.* += 1;
                },
                .tag_start => {
                    // Check if this is a stop tag
                    if (stop_tags) |stops| {
                        const tag_name = try self.getTagName(arena, token.content);
                        for (stops) |stop| {
                            if (std.mem.eql(u8, tag_name, stop)) {
                                // Don't consume the token - let caller handle it
                                return try nodes.toOwnedSlice(arena);
                            }
                        }
                    }

                    // Parse the tag (might be a block tag)
                    const maybe_node = try self.parseTag(arena, tokens, index);
                    if (maybe_node) |node| {
                        try nodes.append(arena, node);
                    }

                    // Set flag if this token has trim_right
                    if (token.trim_right) {
                        trim_next_text_left = true;
                    }
                },
                .tag_end => {
                    index.* += 1;
                },
                .eof => break,
            }
        }

        return try nodes.toOwnedSlice(arena);
    }

    /// Parse a variable token: expression | filter1 | filter2
    fn parseVariable(_: *Template, arena: Allocator, content: []const u8) !Variable {
        // Trim whitespace
        const trimmed = std.mem.trim(u8, content, " \t\r\n");

        // Tokenize the expression
        const tokens = try Lexer.tokenize(trimmed, arena);

        // Parse expression and filters
        var parser = Parser.init(arena, tokens);
        const expression = try parser.parseExpression();
        const filters = try parser.parseFilters();

        return Variable{
            .expression = expression,
            .filters = filters,
        };
    }

    /// Get the tag name from tag content
    fn getTagName(_: *Template, arena: Allocator, content: []const u8) ![]const u8 {
        _ = arena;
        const trimmed = std.mem.trim(u8, content, " \t\r\n");
        const space_pos = std.mem.indexOfAny(u8, trimmed, " \t\r\n");
        return if (space_pos) |pos| trimmed[0..pos] else trimmed;
    }

    /// Parse a tag token: assign, if, for, etc.
    fn parseTag(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        const token = tokens[index.*];
        const content = token.content;
        const trimmed = std.mem.trim(u8, content, " \t\r\n");

        // Find the tag name
        const tag_name = try self.getTagName(arena, content);

        // Dispatch to appropriate tag parser
        if (std.mem.eql(u8, tag_name, "assign")) {
            index.* += 1; // Consume the tag
            const assign = try Assign.parse(arena, trimmed[6..]); // Skip "assign"
            return Node{ .assign = assign };
        } else if (std.mem.eql(u8, tag_name, "if")) {
            // Block tag - parse the entire if block
            return try self.parseIfBlock(arena, tokens, index);
        } else if (std.mem.eql(u8, tag_name, "unless")) {
            // Block tag - parse the entire unless block
            return try self.parseUnlessBlock(arena, tokens, index);
        } else if (std.mem.eql(u8, tag_name, "case")) {
            // Block tag - parse the entire case block
            return try self.parseCaseBlock(arena, tokens, index);
        } else if (std.mem.eql(u8, tag_name, "for")) {
            // Block tag - parse the entire for loop
            return try self.parseForLoop(arena, tokens, index);
        } else if (std.mem.eql(u8, tag_name, "break")) {
            index.* += 1; // Consume the tag
            return Node{ .break_node = Break{} };
        } else if (std.mem.eql(u8, tag_name, "continue")) {
            index.* += 1; // Consume the tag
            return Node{ .continue_node = Continue{} };
        } else if (std.mem.eql(u8, tag_name, "capture")) {
            return try self.parseCaptureBlock(arena, tokens, index);
        } else if (std.mem.eql(u8, tag_name, "raw")) {
            return try self.parseRawBlock(arena, tokens, index);
        } else if (std.mem.eql(u8, tag_name, "comment")) {
            return try self.parseCommentBlock(arena, tokens, index);
        } else if (std.mem.eql(u8, tag_name, "increment")) {
            index.* += 1; // Consume the tag
            const var_name = std.mem.trim(u8, trimmed[9..], " \t\r\n"); // Skip "increment"
            return Node{ .increment = Increment{ .variable_name = try arena.dupe(u8, var_name) } };
        } else if (std.mem.eql(u8, tag_name, "decrement")) {
            index.* += 1; // Consume the tag
            const var_name = std.mem.trim(u8, trimmed[9..], " \t\r\n"); // Skip "decrement"
            return Node{ .decrement = Decrement{ .variable_name = try arena.dupe(u8, var_name) } };
        } else if (std.mem.eql(u8, tag_name, "cycle")) {
            return try self.parseCycleTag(arena, tokens, index);
        }

        // Unknown tag - skip it
        index.* += 1;
        return null;
    }

    /// Parse an if block: {% if cond %}...{% elsif cond %}...{% else %}...{% endif %}
    fn parseIfBlock(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        // Parse the if condition
        const if_token = tokens[index.*];
        index.* += 1; // Consume "if" tag

        const if_content = std.mem.trim(u8, if_token.content, " \t\r\n");
        const cond_str = if_content[2..]; // Skip "if"
        const condition = try self.parseCondition(arena, cond_str);

        // Parse nodes until elsif/else/endif
        const stop_tags = [_][]const u8{ "elsif", "else", "endif" };
        const then_nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);

        // Parse elsif branches
        var elsif_list = std.ArrayList(ElsifBranch(Node)).empty;
        while (index.* < tokens.len) {
            const tag_token = tokens[index.*];
            const tag_name = try self.getTagName(arena, tag_token.content);

            if (std.mem.eql(u8, tag_name, "elsif")) {
                index.* += 1; // Consume elsif tag

                // Parse elsif condition
                const elsif_content = std.mem.trim(u8, tag_token.content, " \t\r\n");
                const elsif_cond_str = elsif_content[5..]; // Skip "elsif"
                const elsif_condition = try self.parseCondition(arena, elsif_cond_str);

                // Parse nodes until next elsif/else/endif
                const elsif_nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);

                try elsif_list.append(arena, ElsifBranch(Node){
                    .condition = elsif_condition,
                    .nodes = elsif_nodes,
                });
            } else {
                break;
            }
        }

        // Parse optional else branch
        var else_nodes: ?[]Node = null;
        if (index.* < tokens.len) {
            const tag_token = tokens[index.*];
            const tag_name = try self.getTagName(arena, tag_token.content);

            if (std.mem.eql(u8, tag_name, "else")) {
                index.* += 1; // Consume else tag

                // Parse nodes until endif
                const endif_tags = [_][]const u8{"endif"};
                else_nodes = try self.parseNodesUntil(arena, tokens, index, &endif_tags);
            }
        }

        // Consume endif tag
        if (index.* < tokens.len) {
            const tag_token = tokens[index.*];
            const tag_name = try self.getTagName(arena, tag_token.content);
            if (std.mem.eql(u8, tag_name, "endif")) {
                index.* += 1; // Consume endif
            }
        }

        return Node{
            .if_block = IfTag(Node){
                .condition = condition,
                .then_nodes = then_nodes,
                .elsif_branches = try elsif_list.toOwnedSlice(arena),
                .else_nodes = else_nodes,
            },
        };
    }

    /// Parse an unless block: {% unless cond %}...{% else %}...{% endunless %}
    fn parseUnlessBlock(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        // Parse the unless condition
        const unless_token = tokens[index.*];
        index.* += 1; // Consume "unless" tag

        const unless_content = std.mem.trim(u8, unless_token.content, " \t\r\n");
        const cond_str = unless_content[6..]; // Skip "unless"
        const condition = try self.parseCondition(arena, cond_str);

        // Parse nodes until we hit "else" or "endunless"
        const stop_tags = [_][]const u8{ "else", "endunless" };
        const unless_nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);

        // Check if we hit "else" or "endunless"
        var else_nodes: ?[]Node = null;
        if (index.* < tokens.len) {
            const next_tag = try self.getTagName(arena, tokens[index.*].content);
            if (std.mem.eql(u8, next_tag, "else")) {
                index.* += 1; // Consume "else" tag

                // Parse nodes until "endunless"
                const end_tags = [_][]const u8{"endunless"};
                else_nodes = try self.parseNodesUntil(arena, tokens, index, &end_tags);
            }

            // Consume "endunless" tag
            if (index.* < tokens.len) {
                const end_tag = try self.getTagName(arena, tokens[index.*].content);
                if (std.mem.eql(u8, end_tag, "endunless")) {
                    index.* += 1; // Consume "endunless"
                }
            }
        }

        return Node{
            .unless_block = UnlessTag(Node){
                .condition = condition,
                .unless_nodes = unless_nodes,
                .else_nodes = else_nodes,
            },
        };
    }

    /// Parse a case block: {% case expr %}{% when val1 %}...{% when val2 %}...{% else %}...{% endcase %}
    fn parseCaseBlock(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        // Parse the case expression
        const case_token = tokens[index.*];
        index.* += 1; // Consume "case" tag

        const case_content = std.mem.trim(u8, case_token.content, " \t\r\n");
        const expr_str = case_content[4..]; // Skip "case"

        // Parse the expression
        const expr_tokens = try Lexer.tokenize(std.mem.trim(u8, expr_str, " \t\r\n"), arena);
        defer {
            for (expr_tokens) |t| {
                switch (t.type) {
                    .identifier, .number, .string, .comparison => arena.free(t.value),
                    else => {},
                }
            }
            arena.free(expr_tokens);
        }

        var parser = Parser.init(arena, expr_tokens);
        const case_expr = try parser.parseExpression();

        // Parse when branches
        var when_list = std.ArrayList(WhenBranch(Node)).empty;

        while (index.* < tokens.len) {
            const tag_name = try self.getTagName(arena, tokens[index.*].content);

            if (std.mem.eql(u8, tag_name, "when")) {
                // Parse when value
                const when_token = tokens[index.*];
                index.* += 1; // Consume "when" tag

                const when_content = std.mem.trim(u8, when_token.content, " \t\r\n");
                const when_value_str = when_content[4..]; // Skip "when"

                // Parse the when value expression
                const when_tokens = try Lexer.tokenize(std.mem.trim(u8, when_value_str, " \t\r\n"), arena);
                defer {
                    for (when_tokens) |t| {
                        switch (t.type) {
                            .identifier, .number, .string, .comparison => arena.free(t.value),
                            else => {},
                        }
                    }
                    arena.free(when_tokens);
                }

                var when_parser = Parser.init(arena, when_tokens);
                const when_value = try when_parser.parseExpression();

                // Parse nodes until next "when", "else", or "endcase"
                const stop_tags = [_][]const u8{ "when", "else", "endcase" };
                const when_nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);

                try when_list.append(arena, WhenBranch(Node){
                    .value = when_value,
                    .nodes = when_nodes,
                });
            } else if (std.mem.eql(u8, tag_name, "else")) {
                break; // Exit to handle else below
            } else if (std.mem.eql(u8, tag_name, "endcase")) {
                break; // Exit to handle endcase below
            } else {
                // Unexpected tag
                index.* += 1;
            }
        }

        // Parse optional else branch
        var else_nodes: ?[]Node = null;
        if (index.* < tokens.len) {
            const next_tag = try self.getTagName(arena, tokens[index.*].content);
            if (std.mem.eql(u8, next_tag, "else")) {
                index.* += 1; // Consume "else" tag

                // Parse nodes until "endcase"
                const end_tags = [_][]const u8{"endcase"};
                else_nodes = try self.parseNodesUntil(arena, tokens, index, &end_tags);
            }

            // Consume "endcase" tag
            if (index.* < tokens.len) {
                const end_tag = try self.getTagName(arena, tokens[index.*].content);
                if (std.mem.eql(u8, end_tag, "endcase")) {
                    index.* += 1; // Consume "endcase"
                }
            }
        }

        return Node{
            .case_block = CaseTag(Node){
                .expression = case_expr,
                .when_branches = try when_list.toOwnedSlice(arena),
                .else_nodes = else_nodes,
            },
        };
    }

    /// Parse a for loop: {% for item in collection limit:5 offset:2 reversed %}
    fn parseForLoop(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        const for_token = tokens[index.*];
        index.* += 1; // Consume "for" tag

        const for_content = std.mem.trim(u8, for_token.content, " \t\r\n");
        const content_after_for = std.mem.trim(u8, for_content[3..], " \t\r\n"); // Skip "for"

        // Parse "variable in collection" part
        const in_pos = std.mem.indexOf(u8, content_after_for, " in ") orelse {
            return TemplateError.ParseError;
        };

        const variable_name = std.mem.trim(u8, content_after_for[0..in_pos], " \t\r\n");
        const rest_after_in = std.mem.trim(u8, content_after_for[in_pos + 4 ..], " \t\r\n");

        // Parse collection and parameters
        // Format: "collection" or "collection limit:5 offset:2 reversed"
        var collection_str = rest_after_in;
        var params = ForParams{};

        // Look for parameters (limit, offset, reversed)
        // Handle formats: "limit:4", "limit: 4", "limit: 4, offset: 2"
        if (std.mem.indexOf(u8, rest_after_in, " ")) |first_space| {
            collection_str = std.mem.trim(u8, rest_after_in[0..first_space], " \t\r\n");
            const params_str = std.mem.trim(u8, rest_after_in[first_space..], " \t\r\n");

            // Remove commas and parse parameters
            var i: usize = 0;
            while (i < params_str.len) {
                // Skip whitespace and commas
                while (i < params_str.len and (params_str[i] == ' ' or params_str[i] == '\t' or params_str[i] == ',' or params_str[i] == '\r' or params_str[i] == '\n')) : (i += 1) {}

                if (i >= params_str.len) break;

                // Check for "reversed" keyword
                if (std.mem.startsWith(u8, params_str[i..], "reversed")) {
                    params.reversed = true;
                    i += 8;
                    continue;
                }

                // Check for "limit:" or "limit :"
                if (std.mem.startsWith(u8, params_str[i..], "limit")) {
                    i += 5;
                    // Skip optional whitespace and colon
                    while (i < params_str.len and (params_str[i] == ' ' or params_str[i] == '\t' or params_str[i] == ':')) : (i += 1) {}
                    // Parse the number
                    const start = i;
                    while (i < params_str.len and params_str[i] >= '0' and params_str[i] <= '9') : (i += 1) {}
                    if (i > start) {
                        params.limit = std.fmt.parseInt(usize, params_str[start..i], 10) catch null;
                    }
                    continue;
                }

                // Check for "offset:" or "offset :"
                if (std.mem.startsWith(u8, params_str[i..], "offset")) {
                    i += 6;
                    // Skip optional whitespace and colon
                    while (i < params_str.len and (params_str[i] == ' ' or params_str[i] == '\t' or params_str[i] == ':')) : (i += 1) {}
                    // Parse the number
                    const start = i;
                    while (i < params_str.len and params_str[i] >= '0' and params_str[i] <= '9') : (i += 1) {}
                    if (i > start) {
                        params.offset = std.fmt.parseInt(usize, params_str[start..i], 10) catch 0;
                    }
                    continue;
                }

                // Skip unknown characters
                i += 1;
            }
        }

        // Parse collection expression
        const coll_tokens = try Lexer.tokenize(collection_str, arena);
        defer {
            for (coll_tokens) |t| {
                switch (t.type) {
                    .identifier, .number, .string, .comparison => arena.free(t.value),
                    else => {},
                }
            }
            arena.free(coll_tokens);
        }

        var parser = Parser.init(arena, coll_tokens);
        const collection_expr = try parser.parseExpression();

        // Parse loop body until "else" or "endfor"
        const stop_tags = [_][]const u8{ "else", "endfor" };
        const body_nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);

        // Parse optional else branch
        var else_nodes: ?[]Node = null;
        if (index.* < tokens.len) {
            const next_tag = try self.getTagName(arena, tokens[index.*].content);
            if (std.mem.eql(u8, next_tag, "else")) {
                index.* += 1; // Consume "else" tag

                // Parse nodes until "endfor"
                const end_tags = [_][]const u8{"endfor"};
                else_nodes = try self.parseNodesUntil(arena, tokens, index, &end_tags);
            }

            // Consume "endfor" tag
            if (index.* < tokens.len) {
                const end_tag = try self.getTagName(arena, tokens[index.*].content);
                if (std.mem.eql(u8, end_tag, "endfor")) {
                    index.* += 1; // Consume "endfor"
                }
            }
        }

        return Node{
            .for_loop = ForTag(Node){
                .variable_name = try arena.dupe(u8, variable_name),
                .collection = collection_expr,
                .params = params,
                .body_nodes = body_nodes,
                .else_nodes = else_nodes,
            },
        };
    }

    /// Parse a capture block: {% capture name %}...{% endcapture %}
    fn parseCaptureBlock(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        const capture_token = tokens[index.*];
        index.* += 1; // Consume "capture" tag

        const capture_content = std.mem.trim(u8, capture_token.content, " \t\r\n");
        const var_name = std.mem.trim(u8, capture_content[7..], " \t\r\n"); // Skip "capture"

        // Parse nodes until "endcapture"
        const stop_tags = [_][]const u8{"endcapture"};
        const body_nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);

        // Consume "endcapture" tag
        if (index.* < tokens.len) {
            const end_tag = try self.getTagName(arena, tokens[index.*].content);
            if (std.mem.eql(u8, end_tag, "endcapture")) {
                index.* += 1;
            }
        }

        return Node{
            .capture = CaptureTag(Node){
                .variable_name = try arena.dupe(u8, var_name),
                .body_nodes = body_nodes,
            },
        };
    }

    /// Parse a raw block: {% raw %}...{% endraw %}
    fn parseRawBlock(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        index.* += 1; // Consume "raw" tag

        // Collect all content until endraw
        var content = std.ArrayList(u8).empty;

        while (index.* < tokens.len) {
            const token = tokens[index.*];

            if (token.type == .tag_start) {
                const tag_name = try self.getTagName(arena, token.content);
                if (std.mem.eql(u8, tag_name, "endraw")) {
                    index.* += 1; // Consume endraw
                    break;
                }
            }

            // Add raw content (including tags as text)
            if (token.type == .text) {
                try content.appendSlice(arena, token.content);
            } else if (token.type == .variable_start) {
                try content.appendSlice(arena, "{{");
                try content.appendSlice(arena, token.content);
                try content.appendSlice(arena, "}}");
            } else if (token.type == .tag_start) {
                try content.appendSlice(arena, "{%");
                try content.appendSlice(arena, token.content);
                try content.appendSlice(arena, "%}");
            }
            index.* += 1;
        }

        return Node{
            .raw = Raw{ .content = try content.toOwnedSlice(arena) },
        };
    }

    /// Parse a cycle tag: {% cycle 'one', 'two' %} or {% cycle 'group': 'one', 'two' %}
    fn parseCycleTag(_: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        const cycle_token = tokens[index.*];
        index.* += 1; // Consume "cycle" tag

        const content = std.mem.trim(u8, cycle_token.content, " \t\r\n");
        const args_str = std.mem.trim(u8, content[5..], " \t\r\n"); // Skip "cycle"

        // Check for named group (contains ':')
        var group: ?[]const u8 = null;
        var values_str = args_str;

        // Look for group name (before colon)
        if (std.mem.indexOf(u8, args_str, ":")) |colon_pos| {
            // Check if the colon is part of a string literal
            var in_string = false;
            var quote_char: u8 = 0;
            var is_group_sep = true;
            for (args_str[0..colon_pos]) |c| {
                if (!in_string and (c == '\'' or c == '"')) {
                    in_string = true;
                    quote_char = c;
                } else if (in_string and c == quote_char) {
                    in_string = false;
                }
            }
            if (!in_string) {
                is_group_sep = true;
            }

            if (is_group_sep) {
                const group_part = std.mem.trim(u8, args_str[0..colon_pos], " \t\r\n");
                // Remove quotes if present
                if (group_part.len >= 2 and (group_part[0] == '\'' or group_part[0] == '"')) {
                    group = try arena.dupe(u8, group_part[1 .. group_part.len - 1]);
                } else {
                    group = try arena.dupe(u8, group_part);
                }
                values_str = std.mem.trim(u8, args_str[colon_pos + 1 ..], " \t\r\n");
            }
        }

        // Parse comma-separated values
        var values = std.ArrayList(Expression).empty;
        var iter = std.mem.splitScalar(u8, values_str, ',');
        while (iter.next()) |val_str| {
            const trimmed_val = std.mem.trim(u8, val_str, " \t\r\n");
            if (trimmed_val.len == 0) continue;

            // Parse as expression
            const val_tokens = try Lexer.tokenize(trimmed_val, arena);
            defer arena.free(val_tokens);

            var parser = Parser.init(arena, val_tokens);
            const expr = try parser.parseExpression();
            try values.append(arena, expr);
        }

        return Node{
            .cycle = Cycle{
                .group = group,
                .values = try values.toOwnedSlice(arena),
            },
        };
    }

    /// Parse a comment block: {% comment %}...{% endcomment %}
    fn parseCommentBlock(self: *Template, _: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        index.* += 1; // Consume "comment" tag

        // Skip all content until endcomment
        while (index.* < tokens.len) {
            const token = tokens[index.*];

            if (token.type == .tag_start) {
                const tag_name = try self.getTagName(self.parse_arena.allocator(), token.content);
                if (std.mem.eql(u8, tag_name, "endcomment")) {
                    index.* += 1; // Consume endcomment
                    break;
                }
            }
            index.* += 1;
        }

        return Node{ .comment = Comment{} };
    }

    /// Parse a condition from a string
    fn parseCondition(_: *Template, arena: Allocator, content: []const u8) ParseError!Condition {
        const trimmed = std.mem.trim(u8, content, " \t\r\n");

        // Tokenize and parse the condition
        const tokens = try Lexer.tokenize(trimmed, arena);
        defer {
            for (tokens) |t| {
                switch (t.type) {
                    .identifier, .number, .string, .comparison => arena.free(t.value),
                    else => {},
                }
            }
            arena.free(tokens);
        }

        var parser = Parser.init(arena, tokens);
        return try parser.parseCondition();
    }

    /// Render the template with a context
    pub fn render(self: *const Template, allocator: Allocator, vars: anytype) ![]const u8 {
        // Create render arena for temporary allocations
        var render_arena = std.heap.ArenaAllocator.init(allocator);
        defer render_arena.deinit();
        const arena = render_arena.allocator();

        // Create context and populate with variables
        var ctx = try Context.init(arena);
        defer ctx.deinit();

        // Convert vars to context
        try self.populateContext(&ctx, arena, vars);

        return try self.renderWithContext(allocator, &ctx);
    }

    pub fn renderWithContext(self: *const Template, allocator: Allocator, ctx: *Context) ![]const u8 {
        // Use the context's allocator for temporary allocations
        const arena = ctx.allocator;

        // Render nodes
        var output = std.ArrayList(u8).empty;

        for (self.nodes) |node| {
            switch (node) {
                .text => |text| {
                    try output.appendSlice(arena, text);
                },
                .variable => |variable| {
                    // Evaluate expression
                    var value = try ctx.evaluate(variable.expression);

                    // Apply filters
                    for (variable.filters) |filter| {
                        value = try self.applyFilter(arena, ctx, value, filter);
                    }

                    // Convert to string and append
                    const str = try value.toString(arena);
                    try output.appendSlice(arena, str);
                },
                .assign => |assign_node| {
                    // Execute assign (sets variable in context, no output)
                    try assign_node.execute(arena, ctx, self, Template.applyFilter);
                },
                .if_block => |if_block| {
                    // Execute if block to determine which branch to render
                    const selected_nodes = try if_block.execute(ctx);

                    // If a branch matched, render its nodes
                    if (selected_nodes) |nodes| {
                        for (nodes) |branch_node| {
                            switch (branch_node) {
                                .text => |text| {
                                    try output.appendSlice(arena, text);
                                },
                                .variable => |variable| {
                                    var value = try ctx.evaluate(variable.expression);
                                    for (variable.filters) |filter| {
                                        value = try self.applyFilter(arena, ctx, value, filter);
                                    }
                                    const str = try value.toString(arena);
                                    try output.appendSlice(arena, str);
                                },
                                .assign => |assign_node| {
                                    try assign_node.execute(arena, ctx, self, Template.applyFilter);
                                },
                                .if_block => |nested_if| {
                                    // Handle nested if blocks recursively
                                    const nested_selected = try nested_if.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        // For simplicity, we'll need a helper to render nodes recursively
                                        // For now, just handle one level of nesting
                                        _ = nested_nodes;
                                    }
                                },
                                .unless_block => |nested_unless| {
                                    // Handle nested unless blocks recursively
                                    const nested_selected = try nested_unless.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        _ = nested_nodes;
                                    }
                                },
                                .case_block => |nested_case| {
                                    const nested_selected = try nested_case.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        _ = nested_nodes;
                                    }
                                },
                                .for_loop, .capture, .raw, .comment, .increment, .decrement, .cycle => {},
                                .break_node => {},
                                .continue_node => {},
                            }
                        }
                    }
                },
                .unless_block => |unless_block| {
                    // Execute unless block to determine which branch to render
                    const selected_nodes = try unless_block.execute(ctx);

                    // If a branch matched, render its nodes
                    if (selected_nodes) |nodes| {
                        for (nodes) |branch_node| {
                            switch (branch_node) {
                                .text => |text| {
                                    try output.appendSlice(arena, text);
                                },
                                .variable => |variable| {
                                    var value = try ctx.evaluate(variable.expression);
                                    for (variable.filters) |filter| {
                                        value = try self.applyFilter(arena, ctx, value, filter);
                                    }
                                    const str = try value.toString(arena);
                                    try output.appendSlice(arena, str);
                                },
                                .assign => |assign_node| {
                                    try assign_node.execute(arena, ctx, self, Template.applyFilter);
                                },
                                .if_block => |nested_if| {
                                    const nested_selected = try nested_if.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        _ = nested_nodes;
                                    }
                                },
                                .unless_block => |nested_unless| {
                                    const nested_selected = try nested_unless.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        _ = nested_nodes;
                                    }
                                },
                                .case_block => |nested_case| {
                                    const nested_selected = try nested_case.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        _ = nested_nodes;
                                    }
                                },
                                .for_loop, .capture, .raw, .comment, .increment, .decrement, .cycle => {},
                                .break_node => {},
                                .continue_node => {},
                            }
                        }
                    }
                },
                .case_block => |case_block| {
                    // Execute case block to determine which branch to render
                    const selected_nodes = try case_block.execute(ctx);

                    // If a branch matched, render its nodes
                    if (selected_nodes) |nodes| {
                        for (nodes) |branch_node| {
                            switch (branch_node) {
                                .text => |text| {
                                    try output.appendSlice(arena, text);
                                },
                                .variable => |variable| {
                                    var value = try ctx.evaluate(variable.expression);
                                    for (variable.filters) |filter| {
                                        value = try self.applyFilter(arena, ctx, value, filter);
                                    }
                                    const str = try value.toString(arena);
                                    try output.appendSlice(arena, str);
                                },
                                .assign => |assign_node| {
                                    try assign_node.execute(arena, ctx, self, Template.applyFilter);
                                },
                                .if_block => |nested_if| {
                                    const nested_selected = try nested_if.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        _ = nested_nodes;
                                    }
                                },
                                .unless_block => |nested_unless| {
                                    const nested_selected = try nested_unless.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        _ = nested_nodes;
                                    }
                                },
                                .case_block => |nested_case| {
                                    const nested_selected = try nested_case.execute(ctx);
                                    if (nested_selected) |nested_nodes| {
                                        _ = nested_nodes;
                                    }
                                },
                                .for_loop, .capture, .raw, .comment, .increment, .decrement, .cycle => {},
                                .break_node => {},
                                .continue_node => {},
                            }
                        }
                    }
                },
                .for_loop => |for_loop| {
                    // Execute for loop to get iteration parameters
                    const exec_result = try for_loop.execute(ctx, arena);

                    switch (exec_result) {
                        .empty => |maybe_else| {
                            // Array is empty - render else nodes if present
                            if (maybe_else) |else_nodes| {
                                for (else_nodes) |else_node| {
                                    // Recursively render else nodes (simplified - no break/continue here)
                                    switch (else_node) {
                                        .text => |text| try output.appendSlice(arena, text),
                                        .variable => |variable| {
                                            var value = try ctx.evaluate(variable.expression);
                                            for (variable.filters) |filter| {
                                                value = try self.applyFilter(arena, ctx, value, filter);
                                            }
                                            const str = try value.toString(arena);
                                            try output.appendSlice(arena, str);
                                        },
                                        else => {},
                                    }
                                }
                            }
                        },
                        .iterate => |iter_info| {
                            defer arena.free(iter_info.items);

                            // Calculate iteration range
                            const length = iter_info.end_index - iter_info.start_index;

                            // Iterate over items
                            var i: usize = 0;
                            while (i < length) : (i += 1) {
                                // Calculate actual array index
                                const actual_idx = if (iter_info.reversed)
                                    iter_info.end_index - 1 - i
                                else
                                    iter_info.start_index + i;

                                const item = iter_info.items[actual_idx];

                                // Push new scope for loop iteration
                                try ctx.push();
                                defer ctx.pop();

                                // Set loop variable
                                try ctx.set(for_loop.getVariableName(), try item.clone(arena));

                                // Set forloop special variable
                                const forloop_var = ForloopVar{
                                    .index = i + 1,
                                    .index0 = i,
                                    .first = i == 0,
                                    .last = i == length - 1,
                                    .length = length,
                                    .rindex = length - i,
                                    .rindex0 = length - i - 1,
                                };
                                try ctx.set("forloop", try forloop_var.toValue(arena));

                                // Render loop body
                                var should_break = false;
                                var should_continue = false;
                                for (for_loop.getBodyNodes()) |body_node| {
                                    switch (body_node) {
                                        .break_node => {
                                            should_break = true;
                                            break;
                                        },
                                        .continue_node => {
                                            should_continue = true;
                                            break;
                                        },
                                        .text => |text| try output.appendSlice(arena, text),
                                        .variable => |variable| {
                                            var value = try ctx.evaluate(variable.expression);
                                            for (variable.filters) |filter| {
                                                value = try self.applyFilter(arena, ctx, value, filter);
                                            }
                                            const str = try value.toString(arena);
                                            try output.appendSlice(arena, str);
                                        },
                                        .assign => |assign_node| {
                                            try assign_node.execute(arena, ctx, self, Template.applyFilter);
                                        },
                                        .if_block => |nested_if| {
                                            const selected = try nested_if.execute(ctx);
                                            if (selected) |nodes| {
                                                for (nodes) |n| {
                                                    switch (n) {
                                                        .break_node => {
                                                            should_break = true;
                                                            break;
                                                        },
                                                        .continue_node => {
                                                            should_continue = true;
                                                            break;
                                                        },
                                                        .text => |text| try output.appendSlice(arena, text),
                                                        .variable => |v| {
                                                            var value = try ctx.evaluate(v.expression);
                                                            for (v.filters) |filter| {
                                                                value = try self.applyFilter(arena, ctx, value, filter);
                                                            }
                                                            const str = try value.toString(arena);
                                                            try output.appendSlice(arena, str);
                                                        },
                                                        else => {},
                                                    }
                                                }
                                            }
                                            if (should_break or should_continue) break;
                                        },
                                        .for_loop => |nested_for| {
                                            // Handle nested for loops
                                            const nested_exec = try nested_for.execute(ctx, arena);
                                            switch (nested_exec) {
                                                .empty => {},
                                                .iterate => |nested_iter| {
                                                    defer arena.free(nested_iter.items);
                                                    const nested_length = nested_iter.end_index - nested_iter.start_index;
                                                    var nested_idx: usize = 0;
                                                    while (nested_idx < nested_length) : (nested_idx += 1) {
                                                        const nested_actual_idx = if (nested_iter.reversed) nested_iter.end_index - 1 - nested_idx else nested_iter.start_index + nested_idx;
                                                        const nested_item = nested_iter.items[nested_actual_idx];

                                                        try ctx.push();
                                                        defer ctx.pop();

                                                        try ctx.set(nested_for.getVariableName(), try nested_item.clone(arena));

                                                        const nested_forloop_var = ForloopVar{
                                                            .index = nested_idx + 1,
                                                            .index0 = nested_idx,
                                                            .first = nested_idx == 0,
                                                            .last = nested_idx == nested_length - 1,
                                                            .length = nested_length,
                                                            .rindex = nested_length - nested_idx,
                                                            .rindex0 = nested_length - nested_idx - 1,
                                                        };
                                                        try ctx.set("forloop", try nested_forloop_var.toValue(arena));

                                                        for (nested_for.getBodyNodes()) |inner_node| {
                                                            switch (inner_node) {
                                                                .text => |text| try output.appendSlice(arena, text),
                                                                .variable => |v| {
                                                                    var value = try ctx.evaluate(v.expression);
                                                                    for (v.filters) |filter| {
                                                                        value = try self.applyFilter(arena, ctx, value, filter);
                                                                    }
                                                                    const str = try value.toString(arena);
                                                                    try output.appendSlice(arena, str);
                                                                },
                                                                .for_loop => |third_level_for| {
                                                                    // Handle third level nesting
                                                                    const third_exec = try third_level_for.execute(ctx, arena);
                                                                    switch (third_exec) {
                                                                        .empty => {},
                                                                        .iterate => |third_iter| {
                                                                            defer arena.free(third_iter.items);
                                                                            const third_length = third_iter.end_index - third_iter.start_index;
                                                                            var third_idx: usize = 0;
                                                                            while (third_idx < third_length) : (third_idx += 1) {
                                                                                const third_actual_idx = if (third_iter.reversed) third_iter.end_index - 1 - third_idx else third_iter.start_index + third_idx;
                                                                                const third_item = third_iter.items[third_actual_idx];

                                                                                try ctx.push();
                                                                                defer ctx.pop();

                                                                                try ctx.set(third_level_for.getVariableName(), try third_item.clone(arena));

                                                                                for (third_level_for.getBodyNodes()) |third_node| {
                                                                                    switch (third_node) {
                                                                                        .text => |text| try output.appendSlice(arena, text),
                                                                                        .variable => |v| {
                                                                                            var value = try ctx.evaluate(v.expression);
                                                                                            for (v.filters) |filter| {
                                                                                                value = try self.applyFilter(arena, ctx, value, filter);
                                                                                            }
                                                                                            const str = try value.toString(arena);
                                                                                            try output.appendSlice(arena, str);
                                                                                        },
                                                                                        else => {},
                                                                                    }
                                                                                }
                                                                            }
                                                                        },
                                                                    }
                                                                },
                                                                else => {},
                                                            }
                                                        }
                                                    }
                                                },
                                            }
                                        },
                                        else => {}, // Other nested blocks
                                    }
                                }

                                if (should_break) break;
                            }
                        },
                    }
                },
                .break_node => {
                    // Ignored at top level (only makes sense in loops)
                },
                .continue_node => {
                    // Ignored at top level (only makes sense in loops)
                },
                .capture => |capture| {
                    // Render body nodes into a temporary buffer
                    var capture_output = std.ArrayList(u8).empty;
                    for (capture.getBodyNodes()) |body_node| {
                        switch (body_node) {
                            .text => |text| try capture_output.appendSlice(arena, text),
                            .variable => |variable| {
                                var value = try ctx.evaluate(variable.expression);
                                for (variable.filters) |filter| {
                                    value = try self.applyFilter(arena, ctx, value, filter);
                                }
                                const str = try value.toString(arena);
                                try capture_output.appendSlice(arena, str);
                            },
                            else => {},
                        }
                    }
                    // Set the captured content as a variable
                    try ctx.set(capture.getVariableName(), Value{ .string = try capture_output.toOwnedSlice(arena) });
                },
                .raw => |raw| {
                    // Output raw content without processing
                    try output.appendSlice(arena, raw.getContent());
                },
                .comment => {
                    // Comments produce no output
                },
                .increment => |inc| {
                    // Get current value or start at 0
                    const var_name = inc.getVariableName();
                    const current = if (ctx.get(var_name)) |v|
                        @as(i64, @intFromFloat(try v.toNumber()))
                    else
                        @as(i64, 0);
                    // Output current value
                    const str = try std.fmt.allocPrint(arena, "{d}", .{current});
                    try output.appendSlice(arena, str);
                    // Increment for next use
                    try ctx.set(var_name, Value{ .number = @as(f64, @floatFromInt(current + 1)) });
                },
                .decrement => |dec| {
                    // Get current value or start at 0
                    const var_name = dec.getVariableName();
                    const current = if (ctx.get(var_name)) |v|
                        @as(i64, @intFromFloat(try v.toNumber()))
                    else
                        @as(i64, 0);
                    // Decrement first
                    const new_val = current - 1;
                    try ctx.set(var_name, Value{ .number = @as(f64, @floatFromInt(new_val)) });
                    // Output new value
                    const str = try std.fmt.allocPrint(arena, "{d}", .{new_val});
                    try output.appendSlice(arena, str);
                },
                .cycle => |cyc| {
                    // Build cycle key (group name or default)
                    const cycle_key = if (cyc.getGroup()) |g|
                        try std.fmt.allocPrint(arena, "__cycle_{s}", .{g})
                    else
                        try arena.dupe(u8, "__cycle_default");
                    defer arena.free(cycle_key);

                    // Get current index
                    const values = cyc.getValues();
                    if (values.len == 0) continue;

                    const idx = if (ctx.get(cycle_key)) |v|
                        @as(usize, @intFromFloat(try v.toNumber()))
                    else
                        @as(usize, 0);

                    // Output current value
                    const value = try ctx.evaluate(values[idx % values.len]);
                    const str = try value.toString(arena);
                    try output.appendSlice(arena, str);

                    // Increment for next use
                    try ctx.set(cycle_key, Value{ .number = @as(f64, @floatFromInt((idx + 1) % values.len)) });
                },
            }
        }

        // Copy output to caller's allocator
        const result = try allocator.dupe(u8, output.items);
        return result;
    }

    /// Populate context from anytype vars
    fn populateContext(self: *const Template, ctx: *Context, allocator: Allocator, vars: anytype) !void {
        const T = @TypeOf(vars);
        const type_info = @typeInfo(T);

        switch (type_info) {
            .@"struct" => |struct_info| {
                inline for (struct_info.field_names) |field_name| {
                    const value = @field(vars, field_name);
                    const liquid_value = try self.toLiquidValue(allocator, value);
                    try ctx.set(field_name, liquid_value);
                }
            },
            else => @compileError("vars must be a struct"),
        }
    }

    /// Convert Zig value to Liquid Value
    fn toLiquidValue(_: *const Template, allocator: Allocator, value: anytype) Allocator.Error!Value {
        const T = @TypeOf(value);
        const type_info = @typeInfo(T);

        switch (type_info) {
            .int, .comptime_int => {
                return Value{ .number = @as(f64, @floatFromInt(value)) };
            },
            .float, .comptime_float => {
                return Value{ .number = @as(f64, @floatCast(value)) };
            },
            .bool => {
                return Value{ .bool = value };
            },
            .null => {
                return Value{ .nil = {} };
            },
            .pointer => |ptr_info| {
                switch (ptr_info.size) {
                    .slice => {
                        if (ptr_info.child == u8) {
                            // String slice: []const u8
                            const str = try allocator.dupe(u8, value);
                            return Value{ .string = str };
                        }
                    },
                    .one => {
                        // Could be a string literal (*const [N:0]u8) or pointer to array
                        const child_info = @typeInfo(ptr_info.child);
                        if (child_info == .array and child_info.array.child == u8) {
                            // String literal: convert to slice and dupe
                            const str = try allocator.dupe(u8, value);
                            return Value{ .string = str };
                        }
                    },
                    else => {},
                }
                @compileError("Unsupported pointer type: " ++ @typeName(T));
            },
            else => @compileError("Unsupported value type: " ++ @typeName(T)),
        }
    }

    /// Apply a filter to a value
    fn applyFilter(self: *const Template, allocator: Allocator, ctx: *const Context, value: Value, filter: Filter) !Value {
        // Import filter implementations
        const string_filters = @import("filters/string.zig");
        const array_filters = @import("filters/array.zig");
        const general_filters = @import("filters/general.zig");
        const math_filters = @import("filters/math.zig");

        const filter_type = FilterType.fromName(filter.name);

        switch (filter_type) {
            // String filters
            .upcase => return try string_filters.upcase(allocator, value),
            .downcase => return try string_filters.downcase(allocator, value),
            .capitalize => return try string_filters.capitalize(allocator, value),
            .size => return try string_filters.size(allocator, value),
            .strip => return try string_filters.strip(allocator, value),
            .lstrip => return try string_filters.lstrip(allocator, value),
            .rstrip => return try string_filters.rstrip(allocator, value),

            .replace => {
                if (filter.args.len >= 2) {
                    const from_val = try ctx.evaluate(filter.args[0]);
                    const to_val = try ctx.evaluate(filter.args[1]);
                    const from = try from_val.toString(allocator);
                    defer allocator.free(from);
                    const to = try to_val.toString(allocator);
                    defer allocator.free(to);
                    return try string_filters.replace(allocator, value, from, to);
                }
                return try value.clone(allocator);
            },

            .split => {
                if (filter.args.len >= 1) {
                    const delim_val = try ctx.evaluate(filter.args[0]);
                    const delim = try delim_val.toString(allocator);
                    defer allocator.free(delim);
                    return try string_filters.split(allocator, value, delim);
                }
                return try value.clone(allocator);
            },

            .append => {
                if (filter.args.len >= 1) {
                    const suffix_val = try ctx.evaluate(filter.args[0]);
                    const suffix = try suffix_val.toString(allocator);
                    defer allocator.free(suffix);
                    return try string_filters.append(allocator, value, suffix);
                }
                return try value.clone(allocator);
            },

            .prepend => {
                if (filter.args.len >= 1) {
                    const prefix_val = try ctx.evaluate(filter.args[0]);
                    const prefix = try prefix_val.toString(allocator);
                    defer allocator.free(prefix);
                    return try string_filters.prepend(allocator, value, prefix);
                }
                return try value.clone(allocator);
            },

            .remove => {
                if (filter.args.len >= 1) {
                    const needle_val = try ctx.evaluate(filter.args[0]);
                    const needle = try needle_val.toString(allocator);
                    defer allocator.free(needle);
                    return try string_filters.remove(allocator, value, needle);
                }
                return try value.clone(allocator);
            },

            .remove_first => {
                if (filter.args.len >= 1) {
                    const needle_val = try ctx.evaluate(filter.args[0]);
                    const needle = try needle_val.toString(allocator);
                    defer allocator.free(needle);
                    return try string_filters.remove_first(allocator, value, needle);
                }
                return try value.clone(allocator);
            },

            .truncate => {
                if (filter.args.len >= 1) {
                    const length_val = try ctx.evaluate(filter.args[0]);
                    const length = @as(usize, @intFromFloat(try length_val.toNumber()));
                    const ellipsis = if (filter.args.len >= 2) blk: {
                        const e_val = try ctx.evaluate(filter.args[1]);
                        break :blk try e_val.toString(allocator);
                    } else try allocator.dupe(u8, "...");
                    defer allocator.free(ellipsis);
                    return try string_filters.truncate(allocator, value, length, ellipsis);
                }
                return try value.clone(allocator);
            },

            .truncatewords => {
                if (filter.args.len >= 1) {
                    const count_val = try ctx.evaluate(filter.args[0]);
                    const count = @as(usize, @intFromFloat(try count_val.toNumber()));
                    const ellipsis = if (filter.args.len >= 2) blk: {
                        const e_val = try ctx.evaluate(filter.args[1]);
                        break :blk try e_val.toString(allocator);
                    } else try allocator.dupe(u8, "...");
                    defer allocator.free(ellipsis);
                    return try string_filters.truncatewords(allocator, value, count, ellipsis);
                }
                return try value.clone(allocator);
            },

            .strip_html => return try string_filters.strip_html(allocator, value),
            .strip_newlines => return try string_filters.strip_newlines(allocator, value),
            .newline_to_br => return try string_filters.newline_to_br(allocator, value),
            .escape => return try string_filters.escape(allocator, value),
            .url_encode => return try string_filters.url_encode(allocator, value),
            .url_decode => return try string_filters.url_decode(allocator, value),

            // Array filters
            .join => {
                if (filter.args.len >= 1) {
                    const sep_val = try ctx.evaluate(filter.args[0]);
                    const sep = try sep_val.toString(allocator);
                    defer allocator.free(sep);
                    return try array_filters.join(allocator, value, sep);
                }
                return try array_filters.join(allocator, value, ", ");
            },

            .reverse => return try array_filters.reverse(allocator, value),

            .sort => {
                if (filter.args.len >= 1) {
                    const prop_val = try ctx.evaluate(filter.args[0]);
                    const prop = try prop_val.toString(allocator);
                    defer allocator.free(prop);
                    return try array_filters.sort(allocator, value, prop);
                }
                return try array_filters.sort(allocator, value, null);
            },

            .group_by => {
                if (filter.args.len >= 1) {
                    const prop_val = try ctx.evaluate(filter.args[0]);
                    const prop = try prop_val.toString(allocator);
                    defer allocator.free(prop);
                    return try array_filters.group_by(allocator, value, prop);
                }
                return try value.clone(allocator);
            },

            .first => return try array_filters.first(allocator, value),
            .last => return try array_filters.last(allocator, value),

            .map => {
                if (filter.args.len >= 1) {
                    const prop_val = try ctx.evaluate(filter.args[0]);
                    const prop = try prop_val.toString(allocator);
                    defer allocator.free(prop);
                    return try array_filters.map(allocator, value, prop);
                }
                return try value.clone(allocator);
            },

            .where => {
                if (filter.args.len >= 1) {
                    const prop_val = try ctx.evaluate(filter.args[0]);
                    const prop = try prop_val.toString(allocator);
                    defer allocator.free(prop);
                    const match_val = if (filter.args.len >= 2) try ctx.evaluate(filter.args[1]) else null;
                    return try array_filters.where(allocator, value, prop, match_val);
                }
                return try value.clone(allocator);
            },

            .concat => {
                if (filter.args.len >= 1) {
                    const other = try ctx.evaluate(filter.args[0]);
                    return try array_filters.concat(allocator, value, other);
                }
                return try value.clone(allocator);
            },

            .compact => return try array_filters.compact(allocator, value),
            .uniq => return try array_filters.uniq(allocator, value),

            .slice => {
                if (filter.args.len >= 1) {
                    const start_val = try ctx.evaluate(filter.args[0]);
                    const start = @as(i64, @intFromFloat(try start_val.toNumber()));
                    const length = if (filter.args.len >= 2) blk: {
                        const len_val = try ctx.evaluate(filter.args[1]);
                        break :blk @as(usize, @intFromFloat(try len_val.toNumber()));
                    } else null;
                    return try array_filters.slice(allocator, value, start, length);
                }
                return try value.clone(allocator);
            },

            // General filters
            .default => {
                if (filter.args.len >= 1) {
                    const default_val = try ctx.evaluate(filter.args[0]);
                    const default_str = try default_val.toString(allocator);
                    defer allocator.free(default_str);
                    return try general_filters.default(allocator, value, default_str);
                }
                return try value.clone(allocator);
            },

            .date => {
                if (filter.args.len >= 1) {
                    const format_val = try ctx.evaluate(filter.args[0]);
                    const format = try format_val.toString(allocator);
                    defer allocator.free(format);
                    return try general_filters.date(allocator, value, format);
                }
                return try value.clone(allocator);
            },

            .date_to_string => return try general_filters.date_to_string(allocator, value),
            .date_to_long_string => return try general_filters.date_to_long_string(allocator, value),

            // Math filters
            .plus => {
                if (filter.args.len >= 1) {
                    const operand = try (try ctx.evaluate(filter.args[0])).toNumber();
                    return try math_filters.plus(allocator, value, operand);
                }
                return try value.clone(allocator);
            },

            .minus => {
                if (filter.args.len >= 1) {
                    const operand = try (try ctx.evaluate(filter.args[0])).toNumber();
                    return try math_filters.minus(allocator, value, operand);
                }
                return try value.clone(allocator);
            },

            .times => {
                if (filter.args.len >= 1) {
                    const operand = try (try ctx.evaluate(filter.args[0])).toNumber();
                    return try math_filters.times(allocator, value, operand);
                }
                return try value.clone(allocator);
            },

            .divided_by => {
                if (filter.args.len >= 1) {
                    const operand = try (try ctx.evaluate(filter.args[0])).toNumber();
                    return try math_filters.divided_by(allocator, value, operand);
                }
                return try value.clone(allocator);
            },

            .modulo => {
                if (filter.args.len >= 1) {
                    const operand = try (try ctx.evaluate(filter.args[0])).toNumber();
                    return try math_filters.modulo(allocator, value, operand);
                }
                return try value.clone(allocator);
            },

            .abs => return try math_filters.abs(allocator, value),
            .ceil => return try math_filters.ceil(allocator, value),
            .floor => return try math_filters.floor(allocator, value),

            .round => {
                if (filter.args.len >= 1) {
                    const decimals_val = try ctx.evaluate(filter.args[0]);
                    const decimals = @as(usize, @intFromFloat(try decimals_val.toNumber()));
                    return try math_filters.round(allocator, value, decimals);
                }
                return try math_filters.round(allocator, value, null);
            },

            .at_least => {
                if (filter.args.len >= 1) {
                    const minimum = try (try ctx.evaluate(filter.args[0])).toNumber();
                    return try math_filters.at_least(allocator, value, minimum);
                }
                return try value.clone(allocator);
            },

            .at_most => {
                if (filter.args.len >= 1) {
                    const maximum = try (try ctx.evaluate(filter.args[0])).toNumber();
                    return try math_filters.at_most(allocator, value, maximum);
                }
                return try value.clone(allocator);
            },

            // Unknown filter - check custom filters
            .unknown => {
                if (self.custom_filters.get(filter.name)) |custom_fn| {
                    return try custom_fn(allocator, ctx, value, filter.args);
                }
                // No custom filter found - return value unchanged
                return try value.clone(allocator);
            },
        }
    }
};

// Tests
const testing = std.testing;

test "Template - parse simple text" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("Hello, World!");

    try testing.expectEqual(@as(usize, 1), tmpl.nodes.len);
    try testing.expect(tmpl.nodes[0] == .text);
    try testing.expectEqualStrings("Hello, World!", tmpl.nodes[0].text);
}

test "Template - parse variable" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("Hello {{ name }}!");

    try testing.expectEqual(@as(usize, 3), tmpl.nodes.len);
    try testing.expect(tmpl.nodes[0] == .text);
    try testing.expectEqualStrings("Hello ", tmpl.nodes[0].text);
    try testing.expect(tmpl.nodes[1] == .variable);
    try testing.expect(tmpl.nodes[2] == .text);
    try testing.expectEqualStrings("!", tmpl.nodes[2].text);
}

test "Template - render simple variable" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("Hello {{ name }}!");

    const output = try tmpl.render(testing.allocator, .{ .name = "Alice" });
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("Hello Alice!", output);
}

test "Template - render with number" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("Age: {{ age }}");

    const output = try tmpl.render(testing.allocator, .{ .age = 25 });
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("Age: 25", output);
}

test "Template - render with upcase filter" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("Hello {{ name | upcase }}!");

    const output = try tmpl.render(testing.allocator, .{ .name = "alice" });
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("Hello ALICE!", output);
}

test "Template - render with downcase filter" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("Hello {{ name | downcase }}!");

    const output = try tmpl.render(testing.allocator, .{ .name = "ALICE" });
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("Hello alice!", output);
}

test "Template - render with capitalize filter" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("Hello {{ name | capitalize }}!");

    const output = try tmpl.render(testing.allocator, .{ .name = "alice BOB" });
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("Hello Alice bob!", output);
}

test "Template - render with multiple filters" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("{{ name | downcase | capitalize }}");

    const output = try tmpl.render(testing.allocator, .{ .name = "ALICE" });
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("Alice", output);
}

test "Template - assign tag" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("{% assign greeting = \"Hello\" %}{{ greeting }} World!");

    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("Hello World!", output);
}

test "Template - assign with filter" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("{% assign shout = \"hello\" | upcase %}{{ shout }}");

    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("HELLO", output);
}

test "Template - date filter with year" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("{% assign d = \"2024-12-15\" %}{{ d | date: \"%Y\" }}");

    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("2024", output);
}

test "Template - date filter with full date" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("{% assign d = \"2024-12-15\" %}{{ d | date: \"%-d %B\" }}");

    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("15 December", output);
}

test "Template - nested for loops" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    const template =
        \\{% for i in (1..2) %}
        \\Outer: {{ i }}
        \\{% for j in (1..2) %}
        \\Inner: {{ j }}
        \\{% endfor %}
        \\{% endfor %}
    ;

    try tmpl.parse(template);

    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);

    try testing.expect(std.mem.indexOf(u8, output, "Outer: 1") != null);
    try testing.expect(std.mem.indexOf(u8, output, "Outer: 2") != null);
    try testing.expect(std.mem.indexOf(u8, output, "Inner: 1") != null);
    try testing.expect(std.mem.indexOf(u8, output, "Inner: 2") != null);
}

test "Template - date_to_string filter" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("{% assign d = \"2024-12-15\" %}{{ d | date_to_string }}");

    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("15 Dec 2024", output);
}

test "Template - date_to_long_string filter" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    try tmpl.parse("{% assign d = \"2024-12-15\" %}{{ d | date_to_long_string }}");

    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);

    try testing.expectEqualStrings("15 December 2024", output);
}

test "Template - sort filter with property" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    var render_arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer render_arena.deinit();
    const arena = render_arena.allocator();

    var ctx = try Context.init(arena);
    defer ctx.deinit();

    // Create array of objects with dates
    var items = try arena.alloc(Value, 3);

    var item1 = std.StringHashMap(Value).init(arena);
    try item1.put("name", Value{ .string = "First" });
    try item1.put("date", Value{ .string = "2024-03-01" });
    items[0] = Value{ .object = item1 };

    var item2 = std.StringHashMap(Value).init(arena);
    try item2.put("name", Value{ .string = "Second" });
    try item2.put("date", Value{ .string = "2024-01-15" });
    items[1] = Value{ .object = item2 };

    var item3 = std.StringHashMap(Value).init(arena);
    try item3.put("name", Value{ .string = "Third" });
    try item3.put("date", Value{ .string = "2024-02-20" });
    items[2] = Value{ .object = item3 };

    try ctx.set("items", Value{ .array = items });

    const template =
        \\{% assign sorted = items | sort: 'date' %}{% for item in sorted %}{{ item.name }},{% endfor %}
    ;

    try tmpl.parse(template);

    const output = try tmpl.renderWithContext(testing.allocator, &ctx);
    defer testing.allocator.free(output);

    // Should be sorted by date: 2024-01-15, 2024-02-20, 2024-03-01
    try testing.expectEqualStrings("Second,Third,First,", output);
}

fn expectRender(expected: []const u8, source: []const u8) !void {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    try tmpl.parse(source);
    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);
    try testing.expectEqualStrings(expected, output);
}

test "Template - and/or conditions" {
    try expectRender("", "{% if true and false %}Y{% endif %}");
    try expectRender("Y", "{% if true and true %}Y{% endif %}");
    try expectRender("Y", "{% if false or false or true %}Y{% endif %}");
    try expectRender("", "{% if 1 == 1 and 2 == 3 %}Y{% endif %}");
    try expectRender("Y", "{% if 1 == 2 or 2 == 2 %}Y{% endif %}");
    // Right-associative, as in Ruby Liquid: `a and b or c` is `a and (b or c)`.
    try expectRender("", "{% if false and false or true %}Y{% endif %}");
    try expectRender("Y", "{% if true or false and false %}Y{% endif %}");
    try expectRender("N", "{% unless true and true %}U{% else %}N{% endunless %}");
    try expectRender("B", "{% if false %}A{% elsif false or true %}B{% endif %}");
}

test "Template - forloop.first and forloop.last" {
    try expectRender(
        "[123]",
        "{% for i in (1..3) %}{% if forloop.first %}[{% endif %}{{ i }}{% if forloop.last %}]{% endif %}{% endfor %}",
    );
    try expectRender("truefalsefalse", "{% for i in (1..3) %}{{ forloop.first }}{% endfor %}");
}

test "Template - replace with empty search does not hang" {
    try expectRender("xhxix", "{{ 'hi' | replace: '', 'x' }}");
    try expectRender("hi", "{{ 'hi' | remove: '' }}");
}
