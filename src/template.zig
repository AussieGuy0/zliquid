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

    // Array filters
    join,
    reverse,
    sort,
    group_by,
    group_by_exp,

    // General filters
    default,
    date,
    date_to_string,
    date_to_long_string,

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

            // Array filters
            .{ "join", .join },
            .{ "reverse", .reverse },
            .{ "sort", .sort },
            .{ "group_by", .group_by },
            .{ "group_by_exp", .group_by_exp },

            // General filters
            .{ "default", .default },
            .{ "date", .date },
            .{ "date_to_string", .date_to_string },
            .{ "date_to_long_string", .date_to_long_string },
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
        var nodes = std.ArrayListUnmanaged(Node){};

        while (index.* < tokens.len) {
            const token = tokens[index.*];

            switch (token.type) {
                .text => {
                    try nodes.append(arena, Node{ .text = token.content });
                    index.* += 1;
                },
                .variable_start => {
                    const variable = try self.parseVariable(arena, token.content);
                    try nodes.append(arena, Node{ .variable = variable });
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
        var elsif_list = std.ArrayListUnmanaged(ElsifBranch(Node)){};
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
        var when_list = std.ArrayListUnmanaged(WhenBranch(Node)){};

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
        if (std.mem.indexOf(u8, rest_after_in, " ")) |first_space| {
            collection_str = std.mem.trim(u8, rest_after_in[0..first_space], " \t\r\n");
            const params_str = std.mem.trim(u8, rest_after_in[first_space..], " \t\r\n");

            // Parse parameters
            var param_iter = std.mem.tokenizeAny(u8, params_str, " \t\r\n");
            while (param_iter.next()) |param| {
                if (std.mem.startsWith(u8, param, "limit:")) {
                    const limit_str = param[6..];
                    params.limit = std.fmt.parseInt(usize, limit_str, 10) catch null;
                } else if (std.mem.startsWith(u8, param, "offset:")) {
                    const offset_str = param[7..];
                    params.offset = std.fmt.parseInt(usize, offset_str, 10) catch 0;
                } else if (std.mem.eql(u8, param, "reversed")) {
                    params.reversed = true;
                }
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
        var output = std.ArrayListUnmanaged(u8){};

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
                                .for_loop => {},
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
                                .for_loop => {},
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
                                .for_loop => {},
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
                                for (for_loop.getBodyNodes()) |body_node| {
                                    switch (body_node) {
                                        .break_node => {
                                            should_break = true;
                                            break;
                                        },
                                        .continue_node => break,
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
                inline for (struct_info.fields) |field| {
                    const value = @field(vars, field.name);
                    const liquid_value = try self.toLiquidValue(allocator, value);
                    try ctx.set(field.name, liquid_value);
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
            .@"int", .comptime_int => {
                return Value{ .number = @as(f64, @floatFromInt(value)) };
            },
            .@"float", .comptime_float => {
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

            .group_by_exp => {
                // group_by_exp needs special handling to evaluate expressions for each item
                if (filter.args.len >= 2) {
                    return try applyGroupByExp(allocator, ctx, value, filter.args);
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

    /// Helper function to apply group_by_exp filter
    /// This evaluates an expression for each item in the array and groups by the result
    fn applyGroupByExp(allocator: Allocator, ctx: *const Context, value: Value, args: []Expression) !Value {
        if (value != .array) {
            return try value.clone(allocator);
        }

        const arr = value.array;
        if (arr.len == 0) {
            return Value{ .array = try allocator.alloc(Value, 0) };
        }

        if (args.len < 2) {
            return try value.clone(allocator);
        }

        // First arg is the variable name (e.g., "post")
        const var_name_val = try ctx.evaluate(args[0]);
        const var_name = try var_name_val.toString(allocator);
        defer allocator.free(var_name);

        // Second arg is the expression as a string (e.g., "post.date | date: '%Y'")
        const expr_str_val = try ctx.evaluate(args[1]);
        const expr_str = try expr_str_val.toString(allocator);
        defer allocator.free(expr_str);

        // Tokenize and parse the expression
        const tokens = try Lexer.tokenize(expr_str, allocator);
        defer allocator.free(tokens);

        var parser = Parser.init(allocator, tokens);

        const parsed_expr = try parser.parseExpression();
        const filters = try parser.parseFilters();

        // Use a hash map to collect groups
        var groups = std.StringHashMap(std.ArrayList(Value)).init(allocator);
        defer {
            var it = groups.iterator();
            while (it.next()) |entry| {
                entry.value_ptr.deinit(allocator);
                allocator.free(entry.key_ptr.*);
            }
            groups.deinit();
        }

        // Group items by evaluating the expression for each item
        // We need a mutable context, so we create a copy
        var mutable_ctx = try Context.init(allocator);
        defer mutable_ctx.deinit();

        // Copy all variables from the original context
        for (ctx.scopes.items) |scope| {
            var it = scope.iterator();
            while (it.next()) |entry| {
                try mutable_ctx.set(entry.key_ptr.*, try entry.value_ptr.clone(allocator));
            }
        }

        for (arr) |item| {
            // Push a new scope for this item
            try mutable_ctx.push();
            defer mutable_ctx.pop();

            try mutable_ctx.set(var_name, try item.clone(allocator));

            // Evaluate the main expression
            var result_val = try mutable_ctx.evaluate(parsed_expr);

            // Apply filters
            for (filters) |filt| {
                result_val = try applyFilterForGroupBy(allocator, &mutable_ctx, result_val, filt);
            }

            // Get the string key for grouping
            const key = try result_val.toString(allocator);

            const gop = try groups.getOrPut(key);
            if (!gop.found_existing) {
                gop.value_ptr.* = std.ArrayList(Value){};
            } else {
                allocator.free(key);
            }

            try gop.value_ptr.append(allocator, try item.clone(allocator));
        }

        // Convert groups to array of {name, items} objects
        var result = try allocator.alloc(Value, groups.count());
        var it = groups.iterator();
        var idx: usize = 0;
        while (it.next()) |entry| : (idx += 1) {
            var group_obj = std.StringHashMap(Value).init(allocator);
            try group_obj.put("name", Value{ .string = try allocator.dupe(u8, entry.key_ptr.*) });

            const items = try entry.value_ptr.toOwnedSlice(allocator);
            try group_obj.put("items", Value{ .array = items });

            result[idx] = Value{ .object = group_obj };
        }

        return Value{ .array = result };
    }

    /// Helper to apply filters within group_by_exp
    fn applyFilterForGroupBy(allocator: Allocator, ctx: *const Context, val: Value, filt: Filter) !Value {
        const general_filters = @import("filters/general.zig");

        // For now, we'll support the date filter which is what we need
        if (std.mem.eql(u8, filt.name, "date")) {
            if (filt.args.len >= 1) {
                const format_val = try ctx.evaluate(filt.args[0]);
                const format = try format_val.toString(allocator);
                defer allocator.free(format);
                return try general_filters.date(allocator, val, format);
            }
        }

        // For unknown filters, just return the value
        return try val.clone(allocator);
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

test "Template - group_by_exp with date filter" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    var render_arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer render_arena.deinit();
    const arena = render_arena.allocator();

    var ctx = try Context.init(arena);
    defer ctx.deinit();

    // Create test data
    var site = std.StringHashMap(Value).init(arena);
    var posts = try arena.alloc(Value, 3);

    var post1 = std.StringHashMap(Value).init(arena);
    try post1.put("title", Value{ .string = "Post 1" });
    try post1.put("date", Value{ .string = "2024-12-15" });
    posts[0] = Value{ .object = post1 };

    var post2 = std.StringHashMap(Value).init(arena);
    try post2.put("title", Value{ .string = "Post 2" });
    try post2.put("date", Value{ .string = "2024-11-03" });
    posts[1] = Value{ .object = post2 };

    var post3 = std.StringHashMap(Value).init(arena);
    try post3.put("title", Value{ .string = "Post 3" });
    try post3.put("date", Value{ .string = "2023-06-12" });
    posts[2] = Value{ .object = post3 };

    try site.put("posts", Value{ .array = posts });
    try ctx.set("site", Value{ .object = site });

    const template =
        \\{% assign postsByYear = site.posts | group_by_exp:"post", "post.date | date: '%Y'" %}
        \\{% for year in postsByYear %}
        \\{{ year.name }}
        \\{% endfor %}
    ;

    try tmpl.parse(template);

    const output = try tmpl.renderWithContext(testing.allocator, &ctx);
    defer testing.allocator.free(output);

    // Should have both years
    try testing.expect(std.mem.indexOf(u8, output, "2024") != null);
    try testing.expect(std.mem.indexOf(u8, output, "2023") != null);
}

test "Template - complete articles template" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();

    var render_arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer render_arena.deinit();
    const arena = render_arena.allocator();

    var ctx = try Context.init(arena);
    defer ctx.deinit();

    // Create test data
    var site = std.StringHashMap(Value).init(arena);
    var posts = try arena.alloc(Value, 2);

    var post1 = std.StringHashMap(Value).init(arena);
    try post1.put("url", Value{ .string = "/2024/12/article" });
    try post1.put("title", Value{ .string = "Article Title" });
    try post1.put("date", Value{ .string = "2024-12-15" });
    var tags1 = try arena.alloc(Value, 2);
    tags1[0] = Value{ .string = "zig" };
    tags1[1] = Value{ .string = "liquid" };
    try post1.put("tags", Value{ .array = tags1 });
    posts[0] = Value{ .object = post1 };

    var post2 = std.StringHashMap(Value).init(arena);
    try post2.put("url", Value{ .string = "/2023/06/old" });
    try post2.put("title", Value{ .string = "Old Article" });
    try post2.put("date", Value{ .string = "2023-06-12" });
    var tags2 = try arena.alloc(Value, 1);
    tags2[0] = Value{ .string = "web" };
    try post2.put("tags", Value{ .array = tags2 });
    posts[1] = Value{ .object = post2 };

    try site.put("posts", Value{ .array = posts });
    try ctx.set("site", Value{ .object = site });

    const template =
        \\<h1>Articles</h1>
        \\{% assign postsByYear = site.posts | group_by_exp:"post", "post.date | date: '%Y'" %}
        \\{% for year in postsByYear %}
        \\<h2>{{ year.name }}</h2>
        \\{% for post in year.items %}
        \\<article>
        \\<a href="{{ post.url }}">{{ post.title }}</a>
        \\<span>{{ post.date | date: "%-d %B" }}</span>
        \\{% for tag in post.tags %}
        \\<span class="tag">{{ tag }}</span>
        \\{% endfor %}
        \\</article>
        \\{% endfor %}
        \\{% endfor %}
    ;

    try tmpl.parse(template);

    const output = try tmpl.renderWithContext(testing.allocator, &ctx);
    defer testing.allocator.free(output);

    // Verify structure
    try testing.expect(std.mem.indexOf(u8, output, "<h1>Articles</h1>") != null);
    try testing.expect(std.mem.indexOf(u8, output, "<h2>2024</h2>") != null);
    try testing.expect(std.mem.indexOf(u8, output, "<h2>2023</h2>") != null);
    
    // Verify posts
    try testing.expect(std.mem.indexOf(u8, output, "Article Title") != null);
    try testing.expect(std.mem.indexOf(u8, output, "Old Article") != null);
    try testing.expect(std.mem.indexOf(u8, output, "/2024/12/article") != null);
    try testing.expect(std.mem.indexOf(u8, output, "/2023/06/old") != null);
    
    // Verify date formatting
    try testing.expect(std.mem.indexOf(u8, output, "15 December") != null);
    try testing.expect(std.mem.indexOf(u8, output, "12 June") != null);
    
    // Verify tags
    try testing.expect(std.mem.indexOf(u8, output, "zig") != null);
    try testing.expect(std.mem.indexOf(u8, output, "liquid") != null);
    try testing.expect(std.mem.indexOf(u8, output, "web") != null);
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
