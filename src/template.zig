const std = @import("std");
const Allocator = std.mem.Allocator;
const Tokenizer = @import("tokenizer.zig").Tokenizer;
const Token = @import("token.zig").Token;
const TokenType = @import("token.zig").TokenType;
const Lexer = @import("lexer.zig").Lexer;
const LexerToken = @import("lexer.zig").LexerToken;
const parser_mod = @import("parser.zig");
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
const for_tag = @import("tags/for.zig");
const common = @import("filters/common.zig");
const ForloopVar = @import("tags/for.zig").ForloopVar;
const Break = @import("tags/break.zig").Break;
const Continue = @import("tags/continue.zig").Continue;
const CaptureTag = @import("tags/capture.zig").Capture;
const Raw = @import("tags/raw.zig").Raw;
const Comment = @import("tags/raw.zig").Comment;
const Increment = @import("tags/increment.zig").Increment;
const Decrement = @import("tags/increment.zig").Decrement;
const Cycle = @import("tags/cycle.zig").Cycle;
const TableRow = @import("tags/tablerow.zig").TableRow;
const TablerowloopVar = @import("tags/tablerow.zig").TablerowloopVar;
const tablerowAttributeInteger = @import("tags/tablerow.zig").attributeInteger;
const Partial = @import("tags/partial.zig").Partial;
pub const FileSystem = @import("file_system.zig").FileSystem;
const LexerError = @import("lexer.zig").LexerError;
const ParserError = @import("parser.zig").ParserError;

pub const TemplateError = error{
    ParseError,
    /// A syntax error described by `Template.parse_error` (see `strict`).
    SyntaxError,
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
    tablerow: TableRow(Node),
    /// A sequence of nodes, e.g. the tags of a `{% liquid %}` tag.
    block: []Node,
    /// `{% ifchanged %}...{% endifchanged %}`
    ifchanged: []Node,
    /// `{% include %}` or `{% render %}`
    partial: Partial,
    /// A tag registered with `Template.registerTag`.
    custom: CustomTagNode,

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
            .tablerow => |t| t.deinit(allocator),
            .partial => |p| p.deinit(allocator),
            .custom => |c| if (c.body) |body| {
                for (body) |n| n.deinit(allocator);
                allocator.free(body);
            },
            .block, .ifchanged => |nodes| {
                for (nodes) |n| n.deinit(allocator);
                allocator.free(nodes);
            },
        }
    }
};

/// Variable output node: {{ expression | filter1 | filter2 }}
pub const Variable = struct {
    expression: Expression,
    filters: []Filter,
    /// Source line, for error messages.
    line: u32 = 0,
    /// Source column (1-based; 0 when not known).
    column: u32 = 0,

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
/// Built-in filters
const FilterType = enum {
    // String filters
    upcase,
    downcase,
    capitalize,
    size,
    strip,
    lstrip,
    rstrip,
    squish,
    replace,
    replace_first,
    replace_last,
    remove,
    remove_first,
    remove_last,
    split,
    append,
    prepend,
    slice,
    truncate,
    truncatewords,
    strip_html,
    strip_newlines,
    newline_to_br,
    escape,
    escape_once,
    url_encode,
    url_decode,
    base64_encode,
    base64_decode,
    base64_url_safe_encode,
    base64_url_safe_decode,

    // Array filters
    join,
    first,
    last,
    reverse,
    concat,
    sort,
    sort_natural,
    uniq,
    compact,
    map,
    sum,
    where,
    reject,
    has,
    find,
    find_index,
    group_by,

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

    /// Not a built-in filter (may be a custom filter)
    unknown,

    /// Parse a filter name into a FilterType
    fn fromName(name: []const u8) FilterType {
        const map = comptime blk: {
            const fields = @typeInfo(FilterType).@"enum".field_names;
            var entries: [fields.len + 1]struct { []const u8, FilterType } = undefined;
            for (fields, 0..) |field_name, i| entries[i] = .{ field_name, @field(FilterType, field_name) };
            // `h` is an alias of `escape`.
            entries[fields.len] = .{ "h", .escape };
            break :blk std.StaticStringMap(FilterType).initComptime(entries);
        };
        const filter_type = map.get(name) orelse return .unknown;
        return if (filter_type == .unknown) .unknown else filter_type;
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

/// A tag provided by the host program, registered with `Template.registerTag`.
pub const CustomTag = struct {
    /// Passed back to `render` unchanged, e.g. a pointer to host state.
    data: ?*anyopaque = null,
    /// A block tag (`{% name %}...{% endname %}`) instead of a single tag.
    block: bool = false,
    /// Produce the tag's output. `markup` is the tag's text after its name,
    /// trimmed. For a block tag, `body` is the block's content rendered in
    /// the current context; for a single tag it is null. Allocate the result
    /// with `allocator` (the render arena) or return static data.
    render: *const fn (
        data: ?*anyopaque,
        allocator: Allocator,
        ctx: *Context,
        markup: []const u8,
        body: ?[]const u8,
    ) anyerror![]const u8,
};

/// A custom tag in a parsed template.
pub const CustomTagNode = struct {
    tag: *const CustomTag,
    markup: []const u8,
    /// The block's nodes, for block tags.
    body: ?[]Node = null,
    /// Source position, for error messages (0 when not known).
    line: u32 = 0,
    column: u32 = 0,
};

/// The Liquid-style message for an error returned by `render`/`renderWithContext`,
/// e.g. "divided by 0" (Liquid prefixes it with "Liquid error: ").
pub fn errorMessage(err: anyerror) []const u8 {
    return switch (err) {
        error.TemplateNotFound => "Could not find asset",
        error.IncludesNotAllowed => "This liquid context does not allow includes.",
        error.IncludeNotAllowed => "include usage is not allowed in this context",
        error.IllegalTemplateName => "Argument error in tag 'include' - Illegal template name",
        error.NestingTooDeep => "Nesting too deep",
        error.ComparisonFailed => "comparison failed",
        error.WrongArgumentCount => "wrong number of arguments",
        error.ZeroDivision => "divided by 0",
        error.FloatDomain => "float domain error",
        error.InvalidInteger => "invalid integer",
        error.InvalidBase64 => "invalid base64 provided to base64_decode",
        error.InvalidUrlSafeBase64 => "invalid base64 provided to base64_url_safe_decode",
        error.InvalidByteSequence => "invalid byte sequence in UTF-8",
        error.IncompatibleSort => "cannot sort values of incompatible types",
        error.ConcatRequiresArray => "concat filter requires an array argument",
        error.OutOfMemory => "out of memory",
        else => @errorName(err),
    };
}

/// Main template struct
pub const Template = struct {
    allocator: Allocator,
    nodes: []Node,
    parse_arena: std.heap.ArenaAllocator,
    custom_filters: std.StringHashMapUnmanaged(CustomFilterFn),
    /// Tags registered with `registerTag`, by name. Owned by the template.
    custom_tags: std.StringHashMapUnmanaged(*CustomTag) = .empty,
    /// Where `{% include %}` and `{% render %}` load partials from. Without
    /// one, those tags fail with error.IncludesNotAllowed.
    file_system: ?FileSystem = null,
    /// Write render errors into the output ("Liquid error (line 1): divided
    /// by 0") and keep rendering, as Ruby Liquid's `render` does, instead of
    /// failing the render.
    inline_errors: bool = false,
    /// Parse like Ruby Liquid's strict2 mode: unknown tags, unclosed blocks,
    /// leftover tokens (`{{ a b }}`) and bare `['name']` lookups are syntax
    /// errors instead of being ignored or tolerated.
    strict: bool = false,
    /// After `parse` fails with error.SyntaxError: Ruby Liquid's message, such
    /// as "Liquid syntax error (line 3): Expected id but found end_of_string
    /// in \"{{ foo | }}\"". Owned by the template.
    parse_error: ?[]const u8 = null,
    /// After a syntax error: the message alone, without the "Liquid syntax
    /// error (line N): " prefix, and where in the source the error is.
    parse_error_message: ?[]const u8 = null,
    parse_error_position: Position = .{},
    /// The line of the token being parsed, for error messages.
    parse_line: usize = 1,
    /// The position of the token being parsed, for error messages.
    parse_position: Position = .{},
    /// The source being parsed.
    parse_source: []const u8 = "",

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

    /// Register a custom tag. A registered name takes precedence over a
    /// built-in tag of the same name.
    pub fn registerTag(self: *Template, name: []const u8, tag: CustomTag) !void {
        const copy = try self.allocator.create(CustomTag);
        errdefer self.allocator.destroy(copy);
        copy.* = tag;
        const gop = try self.custom_tags.getOrPut(self.allocator, name);
        if (gop.found_existing) self.allocator.destroy(gop.value_ptr.*);
        gop.value_ptr.* = copy;
    }

    /// Use the custom filters and tags of `other` too (e.g. for partials).
    /// Registrations already made on this template win.
    pub fn inheritExtensions(self: *Template, other: *const Template) !void {
        var fit = other.custom_filters.iterator();
        while (fit.next()) |e| {
            if (!self.custom_filters.contains(e.key_ptr.*)) try self.custom_filters.put(self.allocator, e.key_ptr.*, e.value_ptr.*);
        }
        var tit = other.custom_tags.iterator();
        while (tit.next()) |e| {
            if (!self.custom_tags.contains(e.key_ptr.*)) try self.registerTag(e.key_ptr.*, e.value_ptr.*.*);
        }
    }

    pub fn deinit(self: *Template) void {
        var tit = self.custom_tags.valueIterator();
        while (tit.next()) |t| self.allocator.destroy(t.*);
        self.custom_tags.deinit(self.allocator);
        self.custom_filters.deinit(self.allocator);
        self.parse_arena.deinit();
    }

    /// Parse a template string. Syntax errors return error.SyntaxError with
    /// the message in `parse_error`.
    pub fn parse(self: *Template, source: []const u8) !void {
        const arena = self.parse_arena.allocator();
        self.parse_error = null;
        self.parse_error_message = null;
        self.parse_error_position = .{};
        self.parse_line = 1;
        self.parse_position = .{};
        self.parse_source = source;

        const saved_state = parser_mod.state;
        defer parser_mod.state = saved_state;
        parser_mod.state = .{ .strict = self.strict };

        // Tokenize the source
        var error_offset: usize = 0;
        var tokenizer = Tokenizer.initReportingError(arena, source, &error_offset) catch |err| {
            self.parse_position = positionOf(source, error_offset);
            self.parse_line = self.parse_position.line;
            switch (err) {
                error.UnterminatedVariable => return self.syntaxError(null, "Variable '{{{{' was not properly terminated with regexp: /\\}}\\}}/", .{}),
                error.UnterminatedTag => return self.syntaxError(null, "Tag '{{%' was not properly terminated with regexp: /\\%\\}}/", .{}),
                else => return err,
            }
        };
        defer tokenizer.deinit();

        const tokens = tokenizer.getTokens();

        // Parse tokens into nodes using index-based parsing
        var index: usize = 0;
        const nodes = try self.parseNodesUntil(arena, tokens, &index, null);

        self.nodes = nodes;
    }

    /// Record a syntax error message ("Liquid syntax error (line N): ...",
    /// followed by `in "<markup>"` when given) and return error.SyntaxError.
    fn syntaxError(self: *Template, markup: ?[]const u8, comptime fmt: []const u8, args: anytype) ParseError {
        const arena = self.parse_arena.allocator();
        const msg = try std.fmt.allocPrint(arena, fmt, args);
        self.parse_error_message = if (markup) |m| try std.fmt.allocPrint(arena, "{s} in \"{s}\"", .{ msg, m }) else msg;
        self.parse_error_position = if (self.parse_position.line == self.parse_line) self.parse_position else .{ .line = @intCast(self.parse_line) };
        self.parse_error = if (markup) |m|
            try std.fmt.allocPrint(arena, "Liquid syntax error (line {d}): {s} in \"{s}\"", .{ self.parse_line, msg, m })
        else
            try std.fmt.allocPrint(arena, "Liquid syntax error (line {d}): {s}", .{ self.parse_line, msg });
        return TemplateError.SyntaxError;
    }

    /// Turn an error from parsing a tag or variable into a syntax error
    /// with Ruby Liquid's message.
    fn wrapParseError(self: *Template, err: ParseError, token: Token) ParseError {
        switch (err) {
            error.SyntaxError, error.OutOfMemory => return err,
            else => {},
        }
        const arena = self.parse_arena.allocator();
        const trimmed = std.mem.trim(u8, token.content, " \t\r\n");
        const tag_name = if (token.type == .variable_start) "" else try self.getTagName(arena, trimmed);
        // The expression part, and how Ruby Liquid shows it in the message.
        const expression = std.mem.trim(u8, trimmed[tag_name.len..], " \t\r\n");
        const markup = if (token.type == .variable_start)
            try std.fmt.allocPrint(arena, "{{{{{s}}}}}", .{token.content})
        else
            expression;
        switch (err) {
            error.UnexpectedCharacter, error.UnterminatedString => {
                const c = Lexer.errorChar(expression, arena) orelse '?';
                return self.syntaxError(markup, "Unexpected character {c}", .{c});
            },
            else => {},
        }
        if (parser_mod.state.message) |msg| {
            parser_mod.state.message = null;
            return self.syntaxError(markup, "{s}", .{msg});
        }
        if (std.mem.eql(u8, tag_name, "assign")) {
            return self.syntaxError(markup, "Syntax Error in 'assign' - Valid syntax: assign [var] = [source]", .{});
        }
        if (tag_name.len > 0) return self.syntaxError(markup, "Syntax Error in '{s}'", .{tag_name});
        return self.syntaxError(markup, "{s}", .{errorMessage(err)});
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

        while (index.* < tokens.len) {
            const token = tokens[index.*];

            switch (token.type) {
                .text => {
                    var text = token.content;

                    // `-}}` / `-%}` on the token just before trims leading whitespace.
                    if (index.* > 0) {
                        const prev = tokens[index.* - 1];
                        if ((prev.type == .variable_start or prev.type == .tag_start) and prev.trim_right) {
                            text = std.mem.trimStart(u8, text, " \t\r\n");
                        }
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
                    self.parse_line = token.line;
                    self.parse_position = self.tokenPosition(token);
                    parser_mod.state.message = null;
                    var variable = self.parseVariable(arena, token.content) catch |err| return self.wrapParseError(err, token);
                    variable.line = @intCast(token.line);
                    variable.column = self.parse_position.column;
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
                    self.parse_line = token.line;
                    const position = self.tokenPosition(token);
                    self.parse_position = position;
                    parser_mod.state.message = null;
                    const parsed_tag = self.parseTag(arena, tokens, index) catch |err| return self.wrapParseError(err, token);
                    if (parsed_tag) |parsed| {
                        var node = parsed;
                        setPosition(&node, .{ .line = @intCast(token.line), .column = if (position.line == token.line) position.column else 0 });
                        try nodes.append(arena, node);
                    }
                },
                .tag_end => {
                    index.* += 1;
                },
                .eof => break,
            }
        }
        // A block's end tag is missing.
        if (self.strict) {
            if (stop_tags) |stops| {
                for (stops) |stop| {
                    if (std.mem.startsWith(u8, stop, "end")) {
                        return self.syntaxError(null, "'{s}' tag was never closed", .{stop[3..]});
                    }
                }
            }
        }

        return try nodes.toOwnedSlice(arena);
    }

    /// Parse a variable token: expression | filter1 | filter2
    fn parseVariable(_: *Template, arena: Allocator, content: []const u8) !Variable {
        // Trim whitespace
        const trimmed = std.mem.trim(u8, content, " \t\r\n");
        // `{{}}` renders nothing.
        if (trimmed.len == 0) return Variable{ .expression = .{ .literal = .nil }, .filters = &.{} };

        // Tokenize the expression
        const tokens = try Lexer.tokenize(trimmed, arena);

        // Parse expression and filters
        var parser = Parser.init(arena, tokens);
        const expression = try parser.parseExpression();
        const filters = try parser.parseFilters();
        try parser.expectEnd();

        return Variable{
            .expression = expression,
            .filters = filters,
        };
    }

    /// Get the tag name from tag content
    fn getTagName(_: *Template, arena: Allocator, content: []const u8) ![]const u8 {
        _ = arena;
        const trimmed = std.mem.trim(u8, content, " \t\r\n");
        // Like Ruby Liquid, the name is the leading word characters, so
        // `{%cycle "a"%}` is a `cycle` tag.
        var end: usize = 0;
        while (end < trimmed.len and (std.ascii.isAlphanumeric(trimmed[end]) or trimmed[end] == '_')) end += 1;
        if (end > 0) return trimmed[0..end];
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

        // Tags registered by the host program.
        if (self.custom_tags.get(tag_name)) |tag| {
            index.* += 1;
            const markup = try arena.dupe(u8, std.mem.trim(u8, trimmed[tag_name.len..], " \t\r\n"));
            if (!tag.block) return Node{ .custom = .{ .tag = tag, .markup = markup } };
            const end_name = try std.fmt.allocPrint(arena, "end{s}", .{tag_name});
            const stop_tags = [_][]const u8{end_name};
            const body = try self.parseNodesUntil(arena, tokens, index, &stop_tags);
            if (index.* < tokens.len and tokens[index.*].type == .tag_start) {
                index.* += 1;
            } else if (self.strict) {
                return self.syntaxError(null, "'{s}' tag was never closed", .{tag_name});
            }
            return Node{ .custom = .{ .tag = tag, .markup = markup, .body = body } };
        }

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
            return try self.parseCommentBlock(tokens, index, "endcomment");
        } else if (std.mem.eql(u8, tag_name, "doc")) {
            return try self.parseCommentBlock(tokens, index, "enddoc");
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
        } else if (std.mem.eql(u8, tag_name, "echo")) {
            // `{% echo expr | filters %}` is the same as `{{ expr | filters }}`.
            index.* += 1;
            const markup = std.mem.trim(u8, trimmed[4..], " \t\r\n");
            if (markup.len == 0) return null;
            return Node{ .variable = try self.parseVariable(arena, markup) };
        } else if (std.mem.eql(u8, tag_name, "liquid")) {
            index.* += 1;
            return try self.parseLiquidTag(arena, token);
        } else if (std.mem.eql(u8, tag_name, "tablerow")) {
            return try self.parseTablerow(arena, tokens, index);
        } else if (std.mem.eql(u8, tag_name, "include") or std.mem.eql(u8, tag_name, "render")) {
            index.* += 1;
            const kind: Partial.Kind = if (tag_name[0] == 'i') .include else .render;
            return Node{ .partial = try parsePartialTag(arena, kind, trimmed[tag_name.len..]) };
        } else if (std.mem.eql(u8, tag_name, "ifchanged")) {
            index.* += 1;
            const stop_tags = [_][]const u8{"endifchanged"};
            const body = try self.parseNodesUntil(arena, tokens, index, &stop_tags);
            if (index.* < tokens.len and tokens[index.*].type == .tag_start) index.* += 1;
            return Node{ .ifchanged = body };
        }

        // `{% # comment %}` (also `{%#comment%}`).
        if (trimmed.len > 0 and trimmed[0] == '#') {
            index.* += 1;
            return null;
        }

        // Unknown tag: skipped, or an error in strict mode.
        if (self.strict) {
            const outer = [_][]const u8{ "else", "elsif", "when" };
            for (outer) |o| {
                if (std.mem.eql(u8, tag_name, o)) return self.syntaxError(null, "Unexpected outer '{s}' tag", .{tag_name});
            }
            return self.syntaxError(null, "Unknown tag '{s}'", .{tag_name});
        }
        index.* += 1;
        return null;
    }

    /// Parse the body of a `{% liquid %}` tag: one tag per line, without
    /// delimiters. Lines starting with `#` are comments.
    fn parseLiquidTag(self: *Template, arena: Allocator, liquid_token: Token) ParseError!?Node {
        // The markup after the tag name; each line is one tag.
        const content = liquid_token.content;
        const markup_start = (std.mem.indexOf(u8, content, "liquid") orelse 0) + "liquid".len;
        var line_number = liquid_token.line + std.mem.count(u8, content[0..markup_start], "\n");

        var line_tokens = std.ArrayList(Token).empty;
        var lines = std.mem.splitScalar(u8, content[markup_start..], '\n');
        while (lines.next()) |raw_line| : (line_number += 1) {
            const line = std.mem.trim(u8, raw_line, " \t\r");
            if (line.len == 0 or line[0] == '#') continue;
            // The line's offset in the source, for error positions.
            const base = @intFromPtr(self.parse_source.ptr);
            const at = @intFromPtr(line.ptr);
            const offset = if (at >= base and at <= base + self.parse_source.len) at - base else liquid_token.pos;
            try line_tokens.append(arena, Token.init(.tag_start, line, offset, line_number));
        }
        var line_index: usize = 0;
        return Node{ .block = try self.parseNodesUntil(arena, line_tokens.items, &line_index, null) };
    }

    /// Parse `{% tablerow item in collection cols:2 limit:3 offset:1 %}...{% endtablerow %}`.
    fn parseTablerow(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        const markup = std.mem.trim(u8, tokens[index.*].content, " \t\r\n")["tablerow".len..];
        index.* += 1;

        const lexed = try Lexer.tokenize(std.mem.trim(u8, markup, " \t\r\n"), arena);
        var parser = Parser.init(arena, lexed);

        if (!parser.look(.identifier)) return TemplateError.ParseError;
        const variable_name = try arena.dupe(u8, lexed[parser.pos].value);
        parser.pos += 1;
        if (!parser.look(.identifier) or !std.mem.eql(u8, lexed[parser.pos].value, "in")) return TemplateError.ParseError;
        parser.pos += 1;

        var node = TableRow(Node){
            .variable_name = variable_name,
            .collection = try parser.parseExpression(),
            .body_nodes = &.{},
        };

        // `key: value` attributes, optionally separated by commas.
        while (parser.pos < lexed.len and lexed[parser.pos].type != .end_of_string) {
            if (parser.look(.comma)) {
                parser.pos += 1;
                continue;
            }
            if (!parser.look(.identifier) or !parser.lookAhead(.colon, 1)) {
                parser.pos += 1; // Ignore anything else, as Ruby's lax parser does.
                continue;
            }
            const key = lexed[parser.pos].value;
            parser.pos += 2;
            const value = try parser.parseExpression();
            if (std.mem.eql(u8, key, "cols")) {
                node.cols = value;
            } else if (std.mem.eql(u8, key, "limit")) {
                node.limit = value;
            } else if (std.mem.eql(u8, key, "offset")) {
                node.offset = value;
            }
        }

        const stop_tags = [_][]const u8{"endtablerow"};
        node.body_nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);
        if (index.* < tokens.len and tokens[index.*].type == .tag_start) index.* += 1; // endtablerow

        return Node{ .tablerow = node };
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

        var if_block = IfTag(Node){
            .condition = condition,
            .then_nodes = then_nodes,
            .elsif_branches = try elsif_list.toOwnedSlice(arena),
            .else_nodes = else_nodes,
        };
        if (isBlankNode(.{ .if_block = if_block })) {
            if_block.then_nodes = removeText(if_block.then_nodes);
            for (if_block.elsif_branches) |*branch| branch.nodes = removeText(branch.nodes);
            if (if_block.else_nodes) |nodes| if_block.else_nodes = removeText(nodes);
        }
        return Node{ .if_block = if_block };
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

        var unless_block = UnlessTag(Node){
            .condition = condition,
            .unless_nodes = unless_nodes,
            .else_nodes = else_nodes,
        };
        if (isBlankNode(.{ .unless_block = unless_block })) {
            unless_block.unless_nodes = removeText(unless_block.unless_nodes);
            if (unless_block.else_nodes) |nodes| unless_block.else_nodes = removeText(nodes);
        }
        return Node{ .unless_block = unless_block };
    }

    /// Parse `{% case x %}{% when a, b or c %}...{% else %}...{% endcase %}`.
    fn parseCaseBlock(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        const case_content = std.mem.trim(u8, tokens[index.*].content, " \t\r\n");
        index.* += 1; // Consume "case" tag
        const case_expr = try parseExpressionString(arena, case_content["case".len..]);

        // Anything between `case` and the first `when` is ignored.
        const stop_tags = [_][]const u8{ "when", "else", "endcase" };
        _ = try self.parseNodesUntil(arena, tokens, index, &stop_tags);

        var branches = std.ArrayList(CaseTag(Node).Branch).empty;
        while (index.* < tokens.len and tokens[index.*].type == .tag_start) {
            const content = std.mem.trim(u8, tokens[index.*].content, " \t\r\n");
            const tag_name = try self.getTagName(arena, content);
            index.* += 1;
            if (std.mem.eql(u8, tag_name, "endcase")) break;

            if (std.mem.eql(u8, tag_name, "when")) {
                const values = try parseWhenValues(arena, content["when".len..]);
                const nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);
                try branches.append(arena, .{ .when = .{ .values = values, .nodes = nodes } });
            } else {
                try branches.append(arena, .{ .@"else" = try self.parseNodesUntil(arena, tokens, index, &stop_tags) });
            }
        }

        const case_block = CaseTag(Node){
            .expression = case_expr,
            .branches = try branches.toOwnedSlice(arena),
        };
        if (isBlankNode(.{ .case_block = case_block })) {
            for (case_block.branches) |*branch| switch (branch.*) {
                .when => |*w| w.nodes = removeText(w.nodes),
                .@"else" => |*nodes| nodes.* = removeText(nodes.*),
            };
        }
        return Node{ .case_block = case_block };
    }

    /// A position in a template's source. Both are 1-based; 0 when not known.
    pub const Position = struct { line: u32 = 0, column: u32 = 0 };

    /// Record the source position on the nodes that can report render errors.
    fn setPosition(node: *Node, pos: Position) void {
        switch (node.*) {
            inline .variable, .assign, .if_block, .unless_block, .case_block, .for_loop, .tablerow, .partial, .cycle, .custom => |*n| {
                n.line = pos.line;
                n.column = pos.column;
            },
            else => {},
        }
    }

    /// The source position of a node (zeros when not recorded).
    fn nodePosition(node: Node) Position {
        return switch (node) {
            inline .variable, .assign, .if_block, .unless_block, .case_block, .for_loop, .tablerow, .partial, .cycle, .custom => |n| .{ .line = n.line, .column = n.column },
            else => .{},
        };
    }

    /// The position of byte `offset` in `source`: its line, and its column
    /// counted in code points.
    pub fn positionOf(source: []const u8, offset: usize) Position {
        const end = @min(offset, source.len);
        const line_start = if (std.mem.lastIndexOfScalar(u8, source[0..end], '\n')) |i| i + 1 else 0;
        const prefix = source[line_start..end];
        const column = std.unicode.utf8CountCodepoints(prefix) catch prefix.len;
        return .{ .line = @intCast(std.mem.count(u8, source[0..end], "\n") + 1), .column = @intCast(column + 1) };
    }

    /// Where `token` starts in the source being parsed.
    fn tokenPosition(self: *const Template, token: Token) Position {
        if (token.pos <= self.parse_source.len) return positionOf(self.parse_source, token.pos);
        return .{ .line = @intCast(token.line) };
    }

    /// Parse the markup of an `include` or `render` tag.
    fn parsePartialTag(arena: Allocator, kind: Partial.Kind, markup: []const u8) ParseError!Partial {
        const lexed = try Lexer.tokenize(std.mem.trim(u8, markup, " \t\r\n"), arena);
        var parser = Parser.init(arena, lexed);
        var partial = Partial{ .kind = kind, .name = try parser.parseExpression() };
        // `render` takes only a quoted template name.
        if (kind == .render and !(partial.name == .literal and partial.name.literal == .string)) {
            parser_mod.state.message = try std.fmt.allocPrint(arena, "Expected string but found {s}", .{parser_mod.tokenTypeName(lexed[0].type)});
            return TemplateError.ParseError;
        }

        if (parser.look(.identifier)) {
            const word = lexed[parser.pos].value;
            if (std.mem.eql(u8, word, "with") or std.mem.eql(u8, word, "for")) {
                parser.pos += 1;
                partial.is_for = word[0] == 'f';
                partial.variable = try parser.parseExpression();
            }
        }
        if (parser.look(.identifier) and std.mem.eql(u8, lexed[parser.pos].value, "as") and parser.lookAhead(.identifier, 1)) {
            partial.alias = try arena.dupe(u8, lexed[parser.pos + 1].value);
            parser.pos += 2;
        }

        var attributes = std.ArrayList(Partial.Attribute).empty;
        while (parser.pos < lexed.len and lexed[parser.pos].type != .end_of_string) {
            if (parser.look(.identifier) and parser.lookAhead(.colon, 1)) {
                const name = try arena.dupe(u8, lexed[parser.pos].value);
                parser.pos += 2;
                try attributes.append(arena, .{ .name = name, .value = try parser.parseExpression() });
                continue;
            }
            parser.pos += 1; // Commas and anything else are skipped.
        }
        partial.attributes = try attributes.toOwnedSlice(arena);
        return partial;
    }

    /// Parse the values of a `when`, separated by `,` or `or`.
    fn parseWhenValues(arena: Allocator, markup: []const u8) ParseError![]Expression {
        const lexed = try Lexer.tokenize(std.mem.trim(u8, markup, " \t\r\n"), arena);
        var parser = Parser.init(arena, lexed);
        var values = std.ArrayList(Expression).empty;
        while (parser.pos < lexed.len and lexed[parser.pos].type != .end_of_string) {
            try values.append(arena, try parser.parseExpression());
            if (parser.look(.comma) or (parser.look(.identifier) and std.mem.eql(u8, lexed[parser.pos].value, "or"))) {
                parser.pos += 1;
            } else break;
        }
        return try values.toOwnedSlice(arena);
    }

    /// Parse a whole string as one expression.
    fn parseExpressionString(arena: Allocator, src: []const u8) ParseError!Expression {
        const lexed = try Lexer.tokenize(std.mem.trim(u8, src, " \t\r\n"), arena);
        var parser = Parser.init(arena, lexed);
        return try parser.parseExpression();
    }

    /// Ruby Liquid's `blank?` for a node: true if it renders nothing visible
    /// (whitespace, assign, capture, comments, or blocks of such nodes).
    fn isBlankNode(node: Node) bool {
        return switch (node) {
            .text => |text| std.mem.trim(u8, text, " \t\n\r\x0b\x0c").len == 0,
            .assign, .capture, .comment => true,
            .raw => |raw| raw.getContent().len == 0,
            .if_block => |b| blk: {
                if (!blankNodes(b.then_nodes)) break :blk false;
                for (b.elsif_branches) |branch| if (!blankNodes(branch.nodes)) break :blk false;
                break :blk if (b.else_nodes) |nodes| blankNodes(nodes) else true;
            },
            .unless_block => |b| blankNodes(b.unless_nodes) and
                (if (b.else_nodes) |nodes| blankNodes(nodes) else true),
            .case_block => |b| blk: {
                for (b.branches) |branch| switch (branch) {
                    .when => |w| if (!blankNodes(w.nodes)) break :blk false,
                    .@"else" => |nodes| if (!blankNodes(nodes)) break :blk false,
                };
                break :blk true;
            },
            .for_loop => |f| blankNodes(f.body_nodes) and
                (if (f.else_nodes) |nodes| blankNodes(nodes) else true),
            .tablerow => |t| blankNodes(t.body_nodes),
            .block, .ifchanged => |nodes| blankNodes(nodes),
            else => false,
        };
    }

    fn blankNodes(nodes: []const Node) bool {
        for (nodes) |node| if (!isBlankNode(node)) return false;
        return true;
    }

    /// Drop the text nodes of a blank block body, as Ruby Liquid does for
    /// `if`, `unless`, `case` and `for`.
    fn removeText(nodes: []Node) []Node {
        var n: usize = 0;
        for (nodes) |node| {
            if (node == .text) continue;
            nodes[n] = node;
            n += 1;
        }
        return nodes[0..n];
    }

    /// Parse `{% for item in collection reversed limit: n offset: m %}`, where
    /// the offset may be `continue`.
    fn parseForLoop(self: *Template, arena: Allocator, tokens: []const Token, index: *usize) ParseError!?Node {
        const for_content = std.mem.trim(u8, tokens[index.*].content, " \t\r\n");
        index.* += 1; // Consume "for" tag
        const markup = std.mem.trim(u8, for_content["for".len..], " \t\r\n");

        const in_pos = std.mem.indexOf(u8, markup, " in ") orelse return TemplateError.ParseError;
        const variable_name = std.mem.trim(u8, markup[0..in_pos], " \t\r\n");
        const rest = std.mem.trimStart(u8, markup[in_pos + 4 ..], " \t\r\n");

        // The collection runs to the first whitespace outside parentheses and quotes.
        var end: usize = 0;
        var depth: usize = 0;
        var quote: ?u8 = null;
        while (end < rest.len) : (end += 1) {
            const c = rest[end];
            if (quote) |q| {
                if (c == q) quote = null;
            } else if (c == '"' or c == '\'') {
                quote = c;
            } else if (c == '(') {
                depth += 1;
            } else if (c == ')') {
                depth -|= 1;
            } else if (depth == 0 and std.ascii.isWhitespace(c)) break;
        }
        const collection_src = rest[0..end];

        var for_loop = ForTag(Node){
            .variable_name = try arena.dupe(u8, variable_name),
            .collection = try parseExpressionString(arena, collection_src),
            .name = try std.fmt.allocPrint(arena, "{s}-{s}", .{ variable_name, collection_src }),
            .body_nodes = &.{},
            .else_nodes = null,
        };

        // Attributes: `reversed`, `limit: expr`, `offset: expr|continue`.
        const attr_tokens = try Lexer.tokenize(rest[end..], arena);
        var parser = Parser.init(arena, attr_tokens);
        while (parser.pos < attr_tokens.len and attr_tokens[parser.pos].type != .end_of_string) {
            if (parser.look(.identifier)) {
                const word = attr_tokens[parser.pos].value;
                if (std.mem.eql(u8, word, "reversed")) {
                    for_loop.reversed = true;
                    parser.pos += 1;
                    continue;
                }
                if (parser.lookAhead(.colon, 1)) {
                    parser.pos += 2;
                    if (std.mem.eql(u8, word, "limit")) {
                        for_loop.limit = try parser.parseExpression();
                    } else if (std.mem.eql(u8, word, "offset")) {
                        if (parser.look(.identifier) and std.mem.eql(u8, attr_tokens[parser.pos].value, "continue")) {
                            parser.pos += 1;
                            for_loop.offset = .@"continue";
                        } else {
                            for_loop.offset = .{ .expr = try parser.parseExpression() };
                        }
                    } else {
                        _ = try parser.parseExpression(); // Unknown attribute: ignored.
                    }
                    continue;
                }
            }
            parser.pos += 1;
        }

        const stop_tags = [_][]const u8{ "else", "endfor" };
        for_loop.body_nodes = try self.parseNodesUntil(arena, tokens, index, &stop_tags);
        if (index.* < tokens.len and tokens[index.*].type == .tag_start) {
            const next_tag = try self.getTagName(arena, tokens[index.*].content);
            index.* += 1; // Consume "else" or "endfor"
            if (std.mem.eql(u8, next_tag, "else")) {
                const end_tags = [_][]const u8{"endfor"};
                for_loop.else_nodes = try self.parseNodesUntil(arena, tokens, index, &end_tags);
                if (index.* < tokens.len and tokens[index.*].type == .tag_start) index.* += 1;
            }
        }

        if (isBlankNode(.{ .for_loop = for_loop })) {
            for_loop.body_nodes = removeText(for_loop.body_nodes);
            if (for_loop.else_nodes) |nodes| for_loop.else_nodes = removeText(nodes);
        }
        return Node{ .for_loop = for_loop };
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
            is_group_sep = !in_string;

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
        var parts = std.ArrayList([]const u8).empty;
        {
            // Split on commas outside string literals.
            var start: usize = 0;
            var quote: u8 = 0;
            for (values_str, 0..) |c, i| {
                if (quote != 0) {
                    if (c == quote) quote = 0;
                } else if (c == '\'' or c == '"') {
                    quote = c;
                } else if (c == ',') {
                    try parts.append(arena, values_str[start..i]);
                    start = i + 1;
                }
            }
            try parts.append(arena, values_str[start..]);
        }
        for (parts.items) |val_str| {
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

    /// Parse a comment block, `{% comment %}...{% endcomment %}` or
    /// `{% doc %}...{% enddoc %}` (the tokenizer has already skipped the body).
    fn parseCommentBlock(self: *Template, tokens: []const Token, index: *usize, end_tag: []const u8) ParseError!?Node {
        index.* += 1; // Consume the opening tag
        var depth: usize = 1;

        // Skip all content until endcomment
        while (index.* < tokens.len) {
            const token = tokens[index.*];

            if (token.type == .tag_start) {
                const tag_name = try self.getTagName(self.parse_arena.allocator(), token.content);
                // Nested blocks (only left in the body inside `{% liquid %}`).
                if (std.mem.eql(u8, tag_name, end_tag[3..])) depth += 1;
                if (std.mem.eql(u8, tag_name, end_tag)) {
                    depth -= 1;
                    if (depth == 0) {
                        index.* += 1; // Consume the end tag
                        break;
                    }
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
        const condition = try parser.parseCondition();
        try parser.expectEnd();
        return condition;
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

        var output = std.ArrayList(u8).empty;
        defer output.deinit(arena);

        if (self.inline_errors) ctx.inline_errors = true;

        // Partials loaded by include/render are parsed once per render.
        var cache = PartialCache{ .allocator = self.allocator, .file_system = self.file_system, .strict = self.strict, .parent = self };
        const owns_cache = ctx.partials == null;
        if (owns_cache) ctx.partials = &cache;
        defer if (owns_cache) {
            ctx.partials = null;
            cache.deinit();
        };

        // A `break`/`continue` outside any loop stops rendering, as in Ruby Liquid.
        _ = try self.renderNodes(arena, ctx, self.nodes, &output);

        // Copy output to caller's allocator
        return try allocator.dupe(u8, output.items);
    }

    /// Partials parsed during one render, by name.
    const PartialCache = struct {
        allocator: Allocator,
        file_system: ?FileSystem,
        /// Parse partials in strict mode.
        strict: bool = false,
        /// The template being rendered, whose custom tags and filters partials use.
        parent: ?*const Template = null,
        entries: std.StringHashMapUnmanaged(Entry) = .empty,
        /// How many partials are being rendered inside each other.
        depth: usize = 0,

        const Entry = struct { template: *Template, source: []const u8 };
        /// Ruby Liquid's limit on nested blocks and partials.
        const max_depth = 100;

        fn deinit(self: *PartialCache) void {
            var it = self.entries.iterator();
            while (it.next()) |entry| {
                self.allocator.free(entry.key_ptr.*);
                entry.value_ptr.template.deinit();
                self.allocator.destroy(entry.value_ptr.template);
                self.allocator.free(entry.value_ptr.source);
            }
            self.entries.deinit(self.allocator);
        }

        /// The parsed nodes of the named partial, loading it on first use.
        fn load(self: *PartialCache, ctx: *Context, name: []const u8) ![]const Node {
            if (self.entries.get(name)) |entry| return entry.template.nodes;

            const fs = self.file_system orelse return error.IncludesNotAllowed;
            const source = fs.read(self.allocator, name) catch |err| {
                if (err == error.TemplateNotFound) {
                    if (fs.not_found_message) |message| {
                        try ctx.setErrorDetail("{s}", .{message});
                    } else {
                        try ctx.setErrorDetail("Could not find asset {s}", .{name});
                    }
                }
                return err;
            };
            errdefer self.allocator.free(source);

            const template = try self.allocator.create(Template);
            errdefer self.allocator.destroy(template);
            template.* = Template.init(self.allocator);
            template.strict = self.strict;
            errdefer template.deinit();
            if (self.parent) |parent| try template.inheritExtensions(parent);
            template.parse(source) catch |err| {
                if (template.parse_error) |message| try ctx.setErrorDetail("{s}", .{message});
                const pos = template.parse_error_position;
                try ctx.setErrorPosition(name, pos.line, pos.column);
                return err;
            };

            const key = try self.allocator.dupe(u8, name);
            errdefer self.allocator.free(key);
            try self.entries.put(self.allocator, key, .{ .template = template, .source = source });
            return template.nodes;
        }
    };

    /// Render `{% include %}` or `{% render %}`.
    ///
    /// `include` renders the partial in this context, in a new scope: it sees
    /// all variables, shares counters, and its `break`/`continue` reach the
    /// caller's loop. `render` uses an isolated context that sees only what
    /// is passed to it.
    fn renderPartial(
        self: *const Template,
        arena: Allocator,
        ctx: *Context,
        partial: Partial,
        output: *std.ArrayList(u8),
    ) anyerror!Interrupt {
        const cache: *PartialCache = @ptrCast(@alignCast(ctx.partials.?));
        if (partial.kind == .include and ctx.include_disabled) return error.IncludeNotAllowed;

        const name_value = try ctx.evaluate(partial.name);
        if (name_value != .string) return error.IllegalTemplateName;
        const name = name_value.string;

        if (cache.depth >= PartialCache.max_depth) return error.NestingTooDeep;
        const nodes = try cache.load(ctx, name);
        cache.depth += 1;
        defer cache.depth -= 1;

        // The partial's value is bound to its base name, or the alias.
        const var_name = partial.alias orelse name[if (std.mem.lastIndexOfScalar(u8, name, '/')) |i| i + 1 else 0..];

        switch (partial.kind) {
            .include => {
                // Without `with`/`for`, a variable named like the partial is bound.
                const variable: Value = if (partial.variable) |e|
                    try ctx.evaluate(e)
                else if (ctx.get(name)) |v| try v.clone(arena) else .nil;

                // Errors inside the partial name it.
                const outer_name = ctx.template_name;
                ctx.template_name = name;
                defer ctx.template_name = outer_name;

                try ctx.push();
                defer ctx.pop();
                for (partial.attributes) |attr| try ctx.set(attr.name, try ctx.evaluate(attr.value));

                // An array (with either `with` or `for`) renders once per item.
                if (variable == .array) {
                    for (variable.array) |item| {
                        try ctx.set(var_name, try item.clone(arena));
                        const interrupt = try self.renderNodes(arena, ctx, nodes, output);
                        if (interrupt != .none) return interrupt;
                    }
                    return .none;
                }
                try ctx.set(var_name, variable);
                return try self.renderNodes(arena, ctx, nodes, output);
            },
            .render => {
                const variable: Value = if (partial.variable) |e| try ctx.evaluate(e) else .nil;
                if (partial.is_for and (variable == .array or variable == .object)) {
                    // `render for` provides a `forloop`, without a parentloop.
                    const items = try for_tag.collectionItems(arena, variable);
                    for (items, 0..) |item, i| {
                        const forloop_var = ForloopVar{
                            .index = i + 1,
                            .index0 = i,
                            .first = i == 0,
                            .last = i == items.len - 1,
                            .length = items.len,
                            .rindex = items.len - i,
                            .rindex0 = items.len - i - 1,
                        };
                        var forloop = try forloop_var.toValue(arena);
                        try forloop.object.put("name", .{ .string = name });
                        try self.renderIsolated(arena, ctx, partial, nodes, var_name, item, forloop, output);
                    }
                } else {
                    try self.renderIsolated(arena, ctx, partial, nodes, var_name, variable, null, output);
                }
                return .none;
            },
        }
    }

    /// Render a partial for `{% render %}` in an isolated context. Attributes
    /// are evaluated in the caller's context; `break`/`continue` stay inside.
    fn renderIsolated(
        self: *const Template,
        arena: Allocator,
        ctx: *Context,
        partial: Partial,
        nodes: []const Node,
        var_name: []const u8,
        variable: Value,
        forloop: ?Value,
        output: *std.ArrayList(u8),
    ) anyerror!void {
        var inner = try ctx.isolated();
        defer inner.deinit();
        inner.template_name = partial.name.literal.string;
        errdefer {
            if (inner.takeErrorDetail()) |detail| {
                if (ctx.error_detail.*) |old| ctx.allocator.free(old);
                ctx.error_detail.* = detail;
            }
            ctx.takeErrorPosition(&inner);
        }

        if (forloop) |f| try inner.set("forloop", f);
        for (partial.attributes) |attr| try inner.set(attr.name, try ctx.evaluate(attr.value));
        if (variable != .nil) try inner.set(var_name, try variable.clone(arena));
        _ = try self.renderNodes(arena, &inner, nodes, output);
    }

    /// Set by `{% break %}`/`{% continue %}`; unwinds rendering to the nearest loop.
    const Interrupt = enum { none, break_loop, continue_loop };

    /// Render `nodes` into `output`, recursing into blocks. Returns the pending
    /// interrupt, if a `break` or `continue` was hit.
    ///
    /// With `ctx.inline_errors`, a node that fails is replaced by its error
    /// message (unless the node is blank, like `assign`) and rendering goes on.
    fn renderNodes(
        self: *const Template,
        arena: Allocator,
        ctx: *Context,
        nodes: []const Node,
        output: *std.ArrayList(u8),
    ) anyerror!Interrupt {
        for (nodes) |node| {
            const interrupt = self.renderNode(arena, ctx, node, output) catch |err| blk: {
                if (err == error.OutOfMemory) return err;
                if (!ctx.inline_errors) {
                    const pos = nodePosition(node);
                    try ctx.setErrorPosition(ctx.template_name, pos.line, pos.column);
                    return err;
                }
                const detail = ctx.takeErrorDetail();
                defer if (detail) |d| ctx.allocator.free(d);
                // Blank tags (assign, capture, blocks of them) swallow their errors.
                if (node == .variable or !isBlankNode(node)) {
                    try writeInlineError(arena, output, ctx.template_name, nodePosition(node).line, detail orelse errorMessage(err));
                }
                break :blk .none;
            };
            if (interrupt != .none) return interrupt;
        }
        return .none;
    }

    /// Write "Liquid error (<template> line <n>): <message>", as Ruby Liquid does.
    fn writeInlineError(arena: Allocator, output: *std.ArrayList(u8), template_name: ?[]const u8, line: u32, message: []const u8) !void {
        try output.appendSlice(arena, "Liquid error");
        if (line != 0) {
            try output.appendSlice(arena, " (");
            if (template_name) |name| try output.print(arena, "{s} ", .{name});
            try output.print(arena, "line {d})", .{line});
        }
        try output.print(arena, ": {s}", .{message});
    }

    /// Render one node; see `renderNodes`.
    fn renderNode(
        self: *const Template,
        arena: Allocator,
        ctx: *Context,
        node: Node,
        output: *std.ArrayList(u8),
    ) anyerror!Interrupt {
        switch (node) {
            .text => |text| try output.appendSlice(arena, text),
            .variable => |variable| {
                // A range on its own renders like Ruby's Range#to_s ("1..5").
                if (variable.expression == .range and variable.filters.len == 0) {
                    const bounds = try ctx.rangeBounds(variable.expression.range);
                    try output.print(arena, "{d}..{d}", .{ bounds[0], bounds[1] });
                    return .none;
                }
                var value = try ctx.evaluate(variable.expression);
                for (variable.filters) |filter| {
                    value = try self.applyFilter(arena, ctx, value, filter);
                }
                try output.appendSlice(arena, try value.toOutput(arena));
            },
            .assign => |assign_node| {
                try assign_node.execute(arena, ctx, self, Template.applyFilter);
            },
            .if_block => |if_block| {
                if (try if_block.execute(ctx)) |selected| {
                    const interrupt = try self.renderNodes(arena, ctx, selected, output);
                    if (interrupt != .none) return interrupt;
                }
            },
            .unless_block => |unless_block| {
                if (try unless_block.execute(ctx)) |selected| {
                    const interrupt = try self.renderNodes(arena, ctx, selected, output);
                    if (interrupt != .none) return interrupt;
                }
            },
            .case_block => |case_block| {
                // Each `when` value that matches renders the body (so `when 'a', 'a'`
                // renders it twice, as in Ruby Liquid); `else` renders only if
                // nothing matched before it.
                const case_value = try ctx.conditionValue(try ctx.evaluate(case_block.expression));
                var matched = false;
                for (case_block.branches) |branch| {
                    switch (branch) {
                        .when => |w| for (w.values) |value_expr| {
                            const when_value = try ctx.conditionValue(try ctx.evaluate(value_expr));
                            if (Context.liquidEquals(case_block.expression, case_value, value_expr, when_value)) {
                                matched = true;
                                const interrupt = try self.renderNodes(arena, ctx, w.nodes, output);
                                if (interrupt != .none) return interrupt;
                            }
                        },
                        .@"else" => |else_nodes| if (!matched) {
                            const interrupt = try self.renderNodes(arena, ctx, else_nodes, output);
                            if (interrupt != .none) return interrupt;
                        },
                    }
                }
            },
            .for_loop => |for_loop| {
                const interrupt = try self.renderFor(arena, ctx, for_loop, output);
                if (interrupt != .none) return interrupt;
            },
            .tablerow => |tablerow| try self.renderTablerow(arena, ctx, tablerow, output),
            .partial => |partial| {
                const interrupt = try self.renderPartial(arena, ctx, partial, output);
                if (interrupt != .none) return interrupt;
            },
            .block => |block_nodes| {
                const interrupt = try self.renderNodes(arena, ctx, block_nodes, output);
                if (interrupt != .none) return interrupt;
            },
            .ifchanged => |body| {
                // Output the body only if it differs from the last ifchanged output.
                var rendered = std.ArrayList(u8).empty;
                const interrupt = try self.renderNodes(arena, ctx, body, &rendered);
                const changed = if (ctx.ifchanged) |last| !std.mem.eql(u8, last, rendered.items) else true;
                if (changed) {
                    try output.appendSlice(arena, rendered.items);
                    const copy = try ctx.allocator.dupe(u8, rendered.items);
                    if (ctx.ifchanged) |last| ctx.allocator.free(last);
                    ctx.ifchanged = copy;
                }
                if (interrupt != .none) return interrupt;
            },
            .break_node => return .break_loop,
            .continue_node => return .continue_loop,
            .capture => |capture| {
                var captured = std.ArrayList(u8).empty;
                const interrupt = try self.renderNodes(arena, ctx, capture.getBodyNodes(), &captured);
                try ctx.setGlobal(capture.getVariableName(), Value{ .string = try captured.toOwnedSlice(arena) });
                if (interrupt != .none) return interrupt;
            },
            .raw => |raw| try output.appendSlice(arena, raw.getContent()),
            .comment => {},
            .custom => |custom| {
                var body: ?[]const u8 = null;
                if (custom.body) |nodes| {
                    var rendered = std.ArrayList(u8).empty;
                    const interrupt = try self.renderNodes(arena, ctx, nodes, &rendered);
                    if (interrupt != .none) return interrupt;
                    body = rendered.items;
                }
                const out = try custom.tag.render(custom.tag.data, arena, ctx, custom.markup, body);
                try output.appendSlice(arena, out);
            },
            .increment => |inc| {
                // Counters are separate from assigned variables; they start at 0.
                const var_name = inc.getVariableName();
                const current = ctx.counters.get(var_name) orelse 0;
                try output.print(arena, "{d}", .{current});
                try ctx.putInt(&ctx.counters, var_name, current + 1);
            },
            .decrement => |dec| {
                const var_name = dec.getVariableName();
                const new_val = (ctx.counters.get(var_name) orelse 0) - 1;
                try ctx.putInt(&ctx.counters, var_name, new_val);
                try output.print(arena, "{d}", .{new_val});
            },
            .cycle => |cyc| {
                const values = cyc.getValues();
                if (values.len == 0) return .none;
                const key = try cycleKey(arena, cyc);
                const len: i64 = @intCast(values.len);
                const idx = @mod(ctx.registers.get(key) orelse 0, len);
                const value = try ctx.evaluate(values[@intCast(idx)]);
                try output.appendSlice(arena, try value.toOutput(arena));
                try ctx.putInt(&ctx.registers, key, @mod(idx + 1, len));
            },
        }
        return .none;
    }

    /// Render a `for` loop. A `break` or `continue` inside the body is consumed
    /// here; one inside the `else` branch belongs to an enclosing loop.
    fn renderFor(
        self: *const Template,
        arena: Allocator,
        ctx: *Context,
        for_loop: ForTag(Node),
        output: *std.ArrayList(u8),
    ) anyerror!Interrupt {
        const collection = try ctx.evaluate(for_loop.collection);
        const register = try std.fmt.allocPrint(arena, "for:{s}", .{for_loop.name});

        const from: i64 = switch (for_loop.offset) {
            .none => 0,
            .@"continue" => ctx.registers.get(register) orelse 0,
            .expr => |e| blk: {
                const v = try ctx.evaluate(e);
                break :blk if (v == .nil) 0 else try common.toInteger(v);
            },
        };
        const to: ?i64 = if (for_loop.limit) |e| blk: {
            const v = try ctx.evaluate(e);
            break :blk if (v == .nil) null else (try common.toInteger(v)) +| from;
        } else null;

        const all_items = try for_tag.collectionItems(arena, collection);
        var items = for_tag.sliceItems(collection, all_items, from, to);
        if (for_loop.reversed) {
            const reversed = try arena.dupe(Value, items);
            std.mem.reverse(Value, reversed);
            items = reversed;
        }
        try ctx.putInt(&ctx.registers, register, from +| @as(i64, @intCast(items.len)));

        if (items.len == 0) {
            if (for_loop.else_nodes) |else_nodes| return try self.renderNodes(arena, ctx, else_nodes, output);
            return .none;
        }

        // The enclosing loop's `forloop`, exposed as `forloop.parentloop`.
        const parentloop: ?Value = if (ctx.getLocal("forloop")) |p| try p.clone(arena) else null;

        const length = items.len;
        for (items, 0..) |item, i| {
            try ctx.push();
            defer ctx.pop();

            try ctx.set(for_loop.variable_name, try item.clone(arena));

            const forloop_var = ForloopVar{
                .index = i + 1,
                .index0 = i,
                .first = i == 0,
                .last = i == length - 1,
                .length = length,
                .rindex = length - i,
                .rindex0 = length - i - 1,
            };
            var forloop = try forloop_var.toValue(arena);
            try forloop.object.put("name", .{ .string = for_loop.name });
            if (parentloop) |p| try forloop.object.put("parentloop", try p.clone(arena));
            try ctx.set("forloop", forloop);

            switch (try self.renderNodes(arena, ctx, for_loop.body_nodes, output)) {
                .none, .continue_loop => {},
                .break_loop => break,
            }
        }
        return .none;
    }

    /// Render a `tablerow` loop as HTML table rows and cells, as Ruby Liquid does.
    fn renderTablerow(
        self: *const Template,
        arena: Allocator,
        ctx: *Context,
        tablerow: TableRow(Node),
        output: *std.ArrayList(u8),
    ) anyerror!void {
        const collection = try ctx.evaluate(tablerow.collection);

        if (collection == .nil or (collection == .bool and !collection.bool)) return;

        const from: i64 = if (tablerow.offset) |e| try tablerowAttributeInteger(try ctx.evaluate(e)) else 0;
        const to: ?i64 = if (tablerow.limit) |e| from +| try tablerowAttributeInteger(try ctx.evaluate(e)) else null;
        const items = for_tag.sliceItems(collection, try for_tag.collectionItems(arena, collection), from, to);

        const cols: i64 = if (tablerow.cols) |e| try tablerowAttributeInteger(try ctx.evaluate(e)) else @intCast(items.len);

        try output.appendSlice(arena, "<tr class=\"row1\">\n");
        try ctx.push();
        defer ctx.pop();

        var loop = TablerowloopVar{ .length = items.len, .cols = cols };
        for (items) |item| {
            try ctx.set(tablerow.variable_name, try item.clone(arena));
            try ctx.set("tablerowloop", try loop.toValue(arena));

            try output.print(arena, "<td class=\"col{d}\">", .{loop.col});
            const interrupt = try self.renderNodes(arena, ctx, tablerow.body_nodes, output);
            try output.appendSlice(arena, "</td>");
            if (interrupt == .break_loop) break;

            if (loop.colLast() and !loop.isLast()) {
                try output.print(arena, "</tr>\n<tr class=\"row{d}\">", .{loop.row + 1});
            }
            loop.increment();
        }
        try output.appendSlice(arena, "</tr>\n");
    }

    /// The register holding a cycle's position. Named cycles share their
    /// group; unnamed cycles of the same literal values share a position, but
    /// one with a variable among its values has its own (as in Ruby Liquid).
    fn cycleKey(arena: Allocator, cyc: Cycle) ![]const u8 {
        if (cyc.getGroup()) |g| return std.fmt.allocPrint(arena, "cycle:{s}", .{g});
        const values = cyc.getValues();
        const literals = try arena.alloc(Value, values.len);
        for (values, literals) |expr, *lit| {
            if (expr != .literal) return std.fmt.allocPrint(arena, "cycle@{x}", .{@intFromPtr(values.ptr)});
            lit.* = expr.literal;
        }
        return std.fmt.allocPrint(arena, "cycle={s}", .{try (Value{ .array = literals }).toString(arena)});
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
        // Liquid values (cloned) and drops pass through.
        if (T == Value) return value.clone(allocator);
        if (T == Value.Drop) return .{ .drop = value };

        switch (type_info) {
            .int, .comptime_int => {
                return Value{ .integer = @intCast(value) };
            },
            .float, .comptime_float => {
                return Value{ .float = @floatCast(value) };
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

    /// How many arguments a built-in filter takes, counting the input (as
    /// Ruby Liquid reports them); null for filters without a Ruby counterpart.
    fn filterArity(filter_type: FilterType) ?struct { min: u8, max: u8 } {
        return switch (filter_type) {
            .abs, .base64_decode, .base64_encode, .base64_url_safe_decode, .base64_url_safe_encode, .capitalize, .ceil, .downcase, .escape, .escape_once, .first, .floor, .last, .lstrip, .newline_to_br, .reverse, .rstrip, .size, .squish, .strip, .strip_html, .strip_newlines, .upcase, .url_decode, .url_encode => .{ .min = 1, .max = 1 },
            .append, .at_least, .at_most, .concat, .date, .divided_by, .map, .minus, .modulo, .plus, .prepend, .remove, .remove_first, .remove_last, .split, .times => .{ .min = 2, .max = 2 },
            .compact, .join, .round, .sort, .sort_natural, .sum, .uniq => .{ .min = 1, .max = 2 },
            .find, .find_index, .has, .reject, .replace, .replace_first, .slice, .where => .{ .min = 2, .max = 3 },
            .replace_last => .{ .min = 3, .max = 3 },
            .default, .truncate, .truncatewords => .{ .min = 1, .max = 3 },
            else => null,
        };
    }

    /// A collection drop as an array of its items (for `size`, `first`, `last`).
    fn collectionValue(allocator: Allocator, value: Value) !Value {
        if (value == .drop) {
            if (try value.drop.items(allocator)) |list| return .{ .array = list };
        }
        return value;
    }

    /// Apply a filter to a value
    fn applyFilter(self: *const Template, allocator: Allocator, ctx: *const Context, value: Value, filter: Filter) !Value {
        // Ruby's ArgumentError for a wrong number of arguments; keyword
        // arguments count as one more (a hash).
        if (filterArity(FilterType.fromName(filter.name))) |arity| {
            const given = 1 + filter.args.len + @intFromBool(filter.named_args.len > 0);
            if (given < arity.min or given > arity.max) {
                if (arity.min == arity.max) {
                    try ctx.setErrorDetail("wrong number of arguments (given {d}, expected {d})", .{ given, arity.min });
                } else {
                    try ctx.setErrorDetail("wrong number of arguments (given {d}, expected {d}..{d})", .{ given, arity.min, arity.max });
                }
                return error.WrongArgumentCount;
            }
        }

        const string_filters = @import("filters/string.zig");
        const array_filters = @import("filters/array.zig");
        const general_filters = @import("filters/general.zig");
        const math_filters = @import("filters/math.zig");
        const date_filter = @import("filters/date.zig");

        const a = allocator;
        // Positional arguments: `arg(i)` is nil when missing, `opt(i)` is null.
        const Args = struct {
            ctx: *const Context,
            filter: Filter,

            fn arg(args: @This(), i: usize) !Value {
                return if (i < args.filter.args.len) args.ctx.evaluate(args.filter.args[i]) else Value{ .nil = {} };
            }

            fn opt(args: @This(), i: usize) !?Value {
                return if (i < args.filter.args.len) try args.ctx.evaluate(args.filter.args[i]) else null;
            }
        };
        const args: Args = .{ .ctx = ctx, .filter = filter };

        return switch (FilterType.fromName(filter.name)) {
            // String filters
            .upcase => string_filters.upcase(a, value),
            .downcase => string_filters.downcase(a, value),
            .capitalize => string_filters.capitalize(a, value),
            // `Integer#size` is its width in bytes, which Liquid exposes.
            .size => if (value == .integer) Value{ .integer = 8 } else string_filters.size(try collectionValue(a, value)),
            .strip => string_filters.strip(a, value),
            .lstrip => string_filters.lstrip(a, value),
            .rstrip => string_filters.rstrip(a, value),
            .squish => string_filters.squish(a, value),
            .replace => string_filters.replace(a, value, try args.arg(0), try args.arg(1)),
            .replace_first => string_filters.replace_first(a, value, try args.arg(0), try args.arg(1)),
            .replace_last => string_filters.replace_last(a, value, try args.arg(0), try args.arg(1)),
            .remove => string_filters.remove(a, value, try args.arg(0)),
            .remove_first => string_filters.remove_first(a, value, try args.arg(0)),
            .remove_last => string_filters.remove_last(a, value, try args.arg(0)),
            .split => string_filters.split(a, value, try args.arg(0)),
            .append => string_filters.append(a, value, try args.arg(0)),
            .prepend => string_filters.prepend(a, value, try args.arg(0)),
            .slice => string_filters.slice(a, value, try args.arg(0), try args.opt(1)),
            .truncate => string_filters.truncate(a, value, try args.opt(0), try args.opt(1)),
            .truncatewords => string_filters.truncatewords(a, value, try args.opt(0), try args.opt(1)),
            .strip_html => string_filters.strip_html(a, value),
            .strip_newlines => string_filters.strip_newlines(a, value),
            .newline_to_br => string_filters.newline_to_br(a, value),
            .escape => string_filters.escape(a, value),
            .escape_once => string_filters.escape_once(a, value),
            .url_encode => string_filters.url_encode(a, value),
            .url_decode => string_filters.url_decode(a, value),
            .base64_encode => string_filters.base64_encode(a, value),
            .base64_decode => string_filters.base64_decode(a, value),
            .base64_url_safe_encode => string_filters.base64_url_safe_encode(a, value),
            .base64_url_safe_decode => string_filters.base64_url_safe_decode(a, value),

            // Array filters
            .join => array_filters.join(a, value, try args.opt(0)),
            .first => array_filters.first(a, try collectionValue(a, value)),
            .last => array_filters.last(try collectionValue(a, value)),
            .reverse => array_filters.reverse(a, value),
            .concat => array_filters.concat(a, value, try args.arg(0)),
            .sort => array_filters.sort(a, value, try args.opt(0)),
            .sort_natural => array_filters.sort_natural(a, value, try args.opt(0)),
            .uniq => array_filters.uniq(a, value, try args.opt(0)),
            .compact => array_filters.compact(a, value, try args.opt(0)),
            .map => array_filters.map(a, value, try args.arg(0)),
            .sum => array_filters.sum(a, value, try args.opt(0)),
            .where => array_filters.where(a, value, try args.arg(0), try args.opt(1)),
            .reject => array_filters.reject(a, value, try args.arg(0), try args.opt(1)),
            .has => array_filters.has(a, value, try args.arg(0), try args.opt(1)),
            .find => array_filters.find(a, value, try args.arg(0), try args.opt(1)),
            .find_index => array_filters.find_index(a, value, try args.arg(0), try args.opt(1)),
            .group_by => array_filters.group_by(a, value, try args.arg(0)),

            // General filters
            .default => blk: {
                const allow_false = if (filter.namedArg("allow_false")) |e| (try ctx.evaluate(e)).isTruthy() else false;
                const fallback = (try args.opt(0)) orelse Value{ .string = "" };
                break :blk general_filters.default(value, fallback, allow_false);
            },
            .date => date_filter.date(a, value, try args.arg(0), ctx.now),
            .date_to_string => general_filters.date_to_string(a, value, ctx.now),
            .date_to_long_string => general_filters.date_to_long_string(a, value, ctx.now),

            // Math filters
            .plus => math_filters.plus(value, try args.arg(0)),
            .minus => math_filters.minus(value, try args.arg(0)),
            .times => math_filters.times(value, try args.arg(0)),
            .divided_by => math_filters.divided_by(value, try args.arg(0)),
            .modulo => math_filters.modulo(value, try args.arg(0)),
            .abs => math_filters.abs(value),
            .ceil => math_filters.ceil(value),
            .floor => math_filters.floor(value),
            .round => math_filters.round(value, try args.opt(0)),
            .at_least => math_filters.at_least(value, try args.arg(0)),
            .at_most => math_filters.at_most(value, try args.arg(0)),

            // Not built in: a custom filter, or the value unchanged.
            .unknown => if (self.custom_filters.get(filter.name)) |custom_fn|
                custom_fn(allocator, ctx, value, filter.args)
            else
                value,
        };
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

    var item1 = Value.Object.init(arena);
    try item1.put("name", Value{ .string = "First" });
    try item1.put("date", Value{ .string = "2024-03-01" });
    items[0] = Value{ .object = item1 };

    var item2 = Value.Object.init(arena);
    try item2.put("name", Value{ .string = "Second" });
    try item2.put("date", Value{ .string = "2024-01-15" });
    items[1] = Value{ .object = item2 };

    var item3 = Value.Object.init(arena);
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

test "Template - nested blocks render at any depth" {
    try expectRender("[nested!]", "[{% if true %}{% if true %}nested{% unless false %}!{% endunless %}{% endif %}{% endif %}]");
    try expectRender("1two3", "{% for i in (1..3) %}{% case i %}{% when 2 %}two{% else %}{{ i }}{% endcase %}{% endfor %}");
    try expectRender(
        "abc",
        "{% for i in (1..1) %}{% for j in (1..1) %}{% for k in (1..1) %}{% for l in (1..1) %}{% if true %}abc{% endif %}{% endfor %}{% endfor %}{% endfor %}{% endfor %}",
    );
    try expectRender("empty", "{% for i in (1..0) %}x{% else %}{% if true %}empty{% endif %}{% endfor %}");
}

test "Template - break and continue inside nested blocks" {
    try expectRender("1a1b|2c2a|", "{% for i in (1..2) %}{% for j in (1..3) %}{{ i }}{% cycle 'a','b','c' %}{% if j == 2 %}{% break %}{% endif %}{% endfor %}|{% endfor %}");
    try expectRender("13", "{% for i in (1..3) %}{% if i == 2 %}{% continue %}{% endif %}{{ i }}{% endfor %}");
    try expectRender("1", "{% for i in (1..3) %}{% unless i == 1 %}{% if true %}{% break %}{% endif %}{% endunless %}{{ i }}{% endfor %}");
    // Outside a loop, `break` stops rendering the rest of the template.
    try expectRender("a", "a{% break %}b");
}

test "Template - assign and capture inside a loop outlive it" {
    try expectRender("3c3", "{% for i in (1..3) %}{% assign last = i %}{% capture c %}c{{ i }}{% endcapture %}{% endfor %}{{ last }}{{ c }}");
    try expectRender("012", "{% for i in (1..3) %}{% increment n %}{% endfor %}");
}

test "Template - forloop.parentloop" {
    try expectRender("11 12 21 22 ", "{% for i in (1..2) %}{% for j in (1..2) %}{{ forloop.parentloop.index }}{{ forloop.index }} {% endfor %}{% endfor %}");
}

test "Template - negative and string array indexes" {
    try expectRender(
        "3||1||",
        "{% assign a = '1,2,3' | split: ',' %}{{ a[-1] }}|{{ a[-10] }}|{{ a[0] }}|{{ a['size'] }}|{{ a['x'] }}",
    );
}

test "Template - echo tag" {
    try expectRender("HI|1-2", "{% echo 'hi' | upcase %}|{% assign a = '1,2' | split: ',' %}{% echo a | join: '-' %}");
}

test "Template - liquid tag" {
    try expectRender(
        "HI!12|HI",
        \\{% liquid assign x = "hi" | upcase
        \\  # a comment
        \\  if x == "HI"
        \\    echo x | append: "!"
        \\  endif
        \\  for i in (1..3)
        \\    echo i
        \\    if i == 2
        \\      break
        \\    endif
        \\  endfor
        \\%}|{{ x }}
        ,
    );
    try expectRender("captured", "{% liquid\n capture c\n echo 'captured'\n endcapture\n echo c\n%}");
    try expectRender("13", "{% for i in (1..3) %}{% liquid if i == 2\ncontinue\nendif\necho i %}{% endfor %}");
}

test "Template - tablerow tag" {
    try expectRender(
        "<tr class=\"row1\">\n<td class=\"col1\">1</td><td class=\"col2\">2</td></tr>\n<tr class=\"row2\"><td class=\"col1\">3</td></tr>\n",
        "{% tablerow i in (1..3) cols:2 %}{{ i }}{% endtablerow %}",
    );
    try expectRender(
        "<tr class=\"row1\">\n<td class=\"col1\">2</td><td class=\"col2\">3</td></tr>\n",
        "{% tablerow i in (1..5) limit:2 offset:1 %}{{ i }}{% endtablerow %}",
    );
    try expectRender(
        "<tr class=\"row1\">\n<td class=\"col1\">1truefalse</td><td class=\"col2\">2falsetrue</td></tr>\n",
        "{% tablerow i in (1..2) %}{{ tablerowloop.index }}{{ tablerowloop.first }}{{ tablerowloop.col_last }}{% endtablerow %}",
    );
    try expectRender(
        "<tr class=\"row1\">\n<td class=\"col1\">1</td><td class=\"col2\"></td></tr>\n",
        "{% tablerow i in (1..3) %}{% if i == 2 %}{% break %}{% endif %}{{ i }}{% endtablerow %}",
    );
    try expectRender("", "{% tablerow i in nothing %}x{% endtablerow %}");
    try expectRender("", "{% tablerow i in false %}x{% endtablerow %}");
    try expectRender(
        "<tr class=\"row1\">\n<td class=\"col1\">abc</td></tr>\n",
        "{% tablerow a in 'abc' limit: 0 offset: 5 %}{{ a }}{% endtablerow %}",
    );
}

test "Template - increment and decrement counters are separate from assigns" {
    try expectRender("0110", "{% assign var = 10 %}{% increment var %}{% increment var %}{{ var }}");
    try expectRender("00-1-1", "{% increment x %}{% decrement x %}{% decrement x %}{{ x }}");
    try expectRender("012|3", "{% for i in (1..3) %}{% increment c %}{% endfor %}|{{ c }}");
}

test "Template - cycle positions" {
    // Unnamed cycles share a position only when their values are all literals.
    try expectRender("aa", "{% assign x = 'a' %}{% cycle x, 'b' %}{% cycle x, 'b' %}");
    try expectRender("aba", "{% cycle 'a', 'b' %}{% cycle \"a\", \"b\" %}{% cycle 'a', 'b', 'c' %}");
    try expectRender("xyxyxy", "{% for i in (1..3) %}{% cycle 'g': 'x', 'y' %}{% cycle 'g': 'x', 'y' %}{% endfor %}");
}

test "Template - ifchanged" {
    try expectRender("123", "{% for i in (1..6) %}{% ifchanged %}{{ i | plus: 1 | divided_by: 2 }}{% endifchanged %}{% endfor %}");
}

test "Template - case with several values per when" {
    try expectRender("AB", "{% case 2 %}{% when 1, 2 %}A{% when 2 or 3 %}B{% else %}C{% endcase %}");
    try expectRender("E1B", "{% case 2 %}{% when 5 %}A{% else %}E1{% when 2 %}B{% else %}E2{% endcase %}");
    try expectRender("yes", "{% assign e = '' %}{% case e %}{% when 2 or empty %}yes{% else %}no{% endcase %}");
}

test "Template - empty and blank comparisons" {
    try expectRender("blank", "{% assign s = '  ' %}{% if s == blank %}blank{% endif %}{% if s == empty %}empty{% endif %}");
    try expectRender("nb", "{% if nothing == blank %}nb{% endif %}{% if nothing == empty %}ne{% endif %}");
    try expectRender("fb", "{% if 0 == blank %}zb{% endif %}{% if false == blank %}fb{% endif %}");
}

test "Template - whitespace in blank block bodies is dropped" {
    try expectRender("[result]", "{% case 1 %}{% when 1, 2 %} {% assign r = 'result' %} {% endcase %}[{{ r }}]");
    try expectRender("[][]", "[{% if true %} {% assign z = 1 %} {% endif %}][{% for i in (1..3) %} {% assign y = i %} {% endfor %}]");
    try expectRender("[ x ]", "[{% if true %} x {% endif %}]");
}

test "Template - for limit, offset and continue" {
    try expectRender(
        "12|34|5|none",
        "{% assign n = 2 %}{% for i in (1..5) limit: n %}{{ i }}{% endfor %}|{% for i in (1..5) offset: continue limit: n %}{{ i }}{% endfor %}|{% for i in (1..5) offset: continue %}{{ i }}{% endfor %}|{% for i in (1..5) offset: continue %}{{ i }}{% else %}none{% endfor %}",
    );
    try expectRender("32|12", "{% for i in (1..5) reversed limit: 2 offset: 1 %}{{ i }}{% endfor %}|{% for i in (1..5) limit: '2' %}{{ i }}{% endfor %}");
    try expectRender("abc|none", "{% for c in 'abc' %}{{ c }}{% endfor %}|{% for c in 5 %}x{% else %}none{% endfor %}");
}

fn expectRenderWithPartials(expected: []const u8, source: []const u8) !void {
    const MapFileSystem = @import("file_system.zig").MapFileSystem;
    var partials = MapFileSystem.init(testing.allocator);
    defer partials.deinit();
    try partials.put("product", "[{{ product }}|{{ title }}]");
    try partials.put("card", "<{{ card }}{{ forloop.index }}>");
    try partials.put("brk", "{% break %}X");
    try partials.put("incr", "{% increment n %}");
    try partials.put("sets", "{% assign leaked = 'yes' %}");
    try partials.put("outer", "{% include 'product' %}");
    try partials.put("self", "{% include 'self' %}");
    try partials.put("snippets/item.liquid", "({{ item }})");
    try partials.put("viewer", "{{ s.x }}/{{ self.x }}");

    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.file_system = partials.fileSystem();
    try tmpl.parse(source);
    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);
    try testing.expectEqualStrings(expected, output);
}

test "self" {
    try expectRender("v|v|Liquid::SelfDrop|0|", "{% assign k = 'v' %}{{ self['k'] }}|{{ self.k }}|{{ self }}|{{ self | size }}|{{ self | first }}");
    // A live view: later assigns and loop variables are visible.
    try expectRender("42", "{% assign s = self %}{% assign x = 42 %}{{ s.x }}");
    try expectRender("12", "{% assign names = 'i,j' | split: ',' %}{% assign i = 1 %}{% assign j = 2 %}{% for n in names %}{{ self[n] }}{% endfor %}");
    // `self.size` is the variable `size`; map looks up variables.
    try expectRender("17|X", "{% assign size = 17 %}{{ self.size }}|{% assign x = 'X' %}{{ self | map: 'x' | join: ',' }}");
    // An assigned `self` takes precedence.
    try expectRender("mine", "{% assign self = 'mine' %}{{ self }}");
    try expectRender("eq", "{% assign s = self %}{% if s == self %}eq{% endif %}");
}

test "whitespace control reaches into block bodies" {
    try expectRender("one", "{%- case 1 -%}\n  {%- when 2, 1 -%}\n    one\n  {%- else -%}\n    two\n{%- endcase -%}");
    try expectRender("<p> yes </p>", "<p> {%- if true %} yes {% endif -%} </p>");
    try expectRender("ab c", "{{ 'a' -}}{{ 'b' }} c");
    try expectRender("foobar||", "foo {{-}} bar|{{}}|");
}

test "raw, comment and doc bodies" {
    try expectRender(" Foobar {{ invalid 1", "{% raw %} Foobar {{ invalid {% endraw %}{{ 1 }}");
    try expectRender(" test {% raw %} {% endraw %}", "{% raw %} test {% raw %} {% {% endraw %}endraw %}");
    try expectRender("{Hello}", "{% raw %}{{% endraw %}Hello{% raw %}}{% endraw %}");
    try expectRender("> inner  <", "> {%- raw -%} inner {%- endraw %} <");
    try expectRender("", "{% comment %} 1 {% comment %} 2 {% endcomment %} 3 {% endcomment %}");
    try expectRender("x", "{% comment %}{% raw %}{% endcomment %}{% endraw %}{% endcomment %}x");
    try expectRender("Hello!", "      {%- comment -%}123{%- endcomment -%}     Hello!");
    try expectRender("Hello!", "{%- doc -%}{{ x | }}{%- enddoc -%}  Hello!");
}

test "ranges, contains, case and cycle quirks" {
    try expectRender("1..5|-2..2|3..4|1,2,3", "{{ (1..5) }}|{{ (-2..2) }}|{{ ( 3 .. 4 ) }}|{{ (1..3) | join: ',' }}");
    try expectRender("2..6|12", "{% assign e = '6b' %}{{ (2..e) }}|{% for i in (1..2.7) %}{{ i }}{% endfor %}");
    try expectRenderError(error.InvalidInteger, "{% assign f = 2.5 %}{{ (1..f) }}");
    try expectRender("no|no|yes|yes", "{% assign a = '1,2' | split: ',' %}{% if a contains 2 %}yes{% else %}no{% endif %}|{% if a contains nil %}yes{% else %}no{% endif %}|{% if a contains '2' %}yes{% else %}no{% endif %}|{% if 'abc' contains 'b' %}yes{% else %}no{% endif %}");
    try expectRender("MM", "{% case 'a' %}{% when 'a', 'a' %}M{% endcase %}");
    try expectRender("", "{% if blank == empty %}NOPE{% endif %}{% if blank == blank %}NOPE{% endif %}");
    try expectRender("8|8", "{% assign i = 42 %}{{ i.size }}|{{ i | size }}");
    try expectRender("a b|x,yz", "{%cycle 'a', 'b' %} {%cycle 'a', 'b'%}|{% cycle 'g': 'x,y', 'z' %}{% cycle 'g': 'x,y', 'z' %}");
}

test "render sees the input data" {
    const MapFileSystem = @import("file_system.zig").MapFileSystem;
    var partials = MapFileSystem.init(testing.allocator);
    defer partials.deinit();
    try partials.put("shop", "[{{ shop }}|{{ local }}|{{ arg }}]");

    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.file_system = partials.fileSystem();
    try tmpl.parse("{% assign local = 'x' %}{% render 'shop', arg: 1 %}{% render 'shop', shop: 'mine' %}");
    const output = try tmpl.render(testing.allocator, .{ .shop = "My Shop" });
    defer testing.allocator.free(output);
    try testing.expectEqualStrings("[My Shop||1][mine||]", output);
}

const TestProduct = struct {
    title: []const u8,
    cents: i64,
    lookups: *usize,

    pub fn liquidGet(self: *const TestProduct, allocator: Allocator, key: []const u8) !?Value {
        self.lookups.* += 1;
        if (std.mem.eql(u8, key, "title")) return Value{ .string = self.title };
        if (std.mem.eql(u8, key, "price")) {
            return Value{ .string = try std.fmt.allocPrint(allocator, "${d}.{d:0>2}", .{ @as(u64, @intCast(@divTrunc(self.cents, 100))), @as(u64, @intCast(@mod(self.cents, 100))) }) };
        }
        if (std.mem.eql(u8, key, "broken")) return error.ProductUnavailable;
        return null;
    }

    pub fn liquidWrite(self: *const TestProduct, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.print("Product({s})", .{self.title});
    }
};

const TestRange = struct {
    n: i64,

    pub fn liquidGet(_: *const TestRange, _: Allocator, key: []const u8) !?Value {
        if (std.mem.eql(u8, key, "kind")) return Value{ .string = "range" };
        return null;
    }

    pub fn liquidItems(self: *const TestRange, allocator: Allocator) ![]const Value {
        const list = try allocator.alloc(Value, @intCast(self.n));
        for (list, 0..) |*v, i| v.* = .{ .integer = @intCast(i + 1) };
        return list;
    }
};

const TestFlag = struct {
    on: bool,

    pub fn liquidGet(_: *const TestFlag, _: Allocator, _: []const u8) !?Value {
        return null;
    }

    pub fn liquidValue(self: *const TestFlag, _: Allocator) !Value {
        return .{ .bool = self.on };
    }
};

fn expectRenderDrops(expected: []const u8, source: []const u8) !void {
    var lookups: usize = 0;
    const product: TestProduct = .{ .title = "Shoes", .cents = 1999, .lookups = &lookups };
    const range: TestRange = .{ .n = 3 };
    const off: TestFlag = .{ .on = false };

    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.inline_errors = true;
    try tmpl.parse(source);
    const output = try tmpl.render(testing.allocator, .{
        .product = Value.Drop.of(&product),
        .range = Value.Drop.of(&range),
        .off = Value.Drop.of(&off),
    });
    defer testing.allocator.free(output);
    try testing.expectEqualStrings(expected, output);
}

test "drops" {
    // Properties are computed when looked up.
    try expectRenderDrops("Shoes $19.99|Shoes||Product(Shoes)", "{{ product.title }} {{ product.price }}|{{ product['title'] }}|{{ product.nope }}|{{ product }}");
    try expectRenderDrops("SHOES|Product(Shoes)!|Shoes", "{{ product.title | upcase }}|{{ product | append: '!' }}|{{ product | map: 'title' | join }}");
    // Drops can be assigned, compared and passed to partials' arguments.
    try expectRenderDrops("Shoes|yes|no", "{% assign p = product %}{{ p.title }}|{% if p == product %}yes{% endif %}|{% if product == range %}yes{% else %}no{% endif %}");
    // Collection drops: for loops, size/first/last, array filters, indexes, contains.
    try expectRenderDrops("123|3|1|3|3,2,1|6|2|range|yes", "{% for i in range %}{{ i }}{% endfor %}|{{ range.size }}|{{ range.first }}|{{ range | last }}|{{ range | reverse | join: ',' }}|{{ range | sum }}|{{ range[1] }}|{{ range.kind }}|{% if range contains 2 %}yes{% endif %}");
    // The condition value (Ruby's to_liquid_value).
    try expectRenderDrops("off|false|", "{% if off %}on{% else %}off{% endif %}|{% case off %}{% when false %}false{% endcase %}|{{ off }}");
    // Errors from callbacks fail the render (here written inline).
    try expectRenderDrops("Liquid error (line 1): ProductUnavailable", "{{ product.broken }}");
}

test "drop lookups are lazy" {
    var lookups: usize = 0;
    const product: TestProduct = .{ .title = "Shoes", .cents = 1999, .lookups = &lookups };
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    try tmpl.parse("{% if false %}{{ product.title }}{% endif %}{{ product.price }}");
    const output = try tmpl.render(testing.allocator, .{ .product = Value.Drop.of(&product) });
    defer testing.allocator.free(output);
    try testing.expectEqualStrings("$19.99", output);
    try testing.expectEqual(@as(usize, 1), lookups);
}

test "self passed to render keeps its context" {
    try expectRenderWithPartials("outer/inner", "{% assign x = 'outer' %}{% assign s = self %}{% render 'viewer', s: s, x: 'inner' %}");
}

fn expectRenderError(expected: anyerror, source: []const u8) !void {
    const MapFileSystem = @import("file_system.zig").MapFileSystem;
    var partials = MapFileSystem.init(testing.allocator);
    defer partials.deinit();
    try partials.put("self", "{% include 'self' %}");
    try partials.put("outer", "{% include 'self' %}");

    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.file_system = partials.fileSystem();
    try tmpl.parse(source);
    try testing.expectError(expected, tmpl.render(testing.allocator, .{}));
}

test "Template - include" {
    try expectRenderWithPartials("[|]|[P|t]", "{% include 'product' %}|{% include 'product' with 'P', title: 't' %}");
    // An array renders the partial once per item, with `for` or `with`.
    try expectRenderWithPartials("[a|][b|]|[a|][b|]", "{% assign l = 'a,b' | split: ',' %}{% include 'product' for l %}|{% include 'PRODUCT' with l as product %}");
    // A variable named like the partial is bound; outer variables are visible.
    try expectRenderWithPartials("[auto|outer]", "{% assign product = 'auto' %}{% assign title = 'outer' %}{% include 'product' %}");
    try expectRenderWithPartials("(x)", "{% include 'snippets/item' with 'x' %}");
    try expectRenderWithPartials("[dyn|]", "{% assign t = 'product' %}{% include t with 'dyn' %}");
    try expectRenderWithPartials("[p|]", "{% assign product = 'p' %}{% include 'outer' %}");
}

test "Template - include shares break, counters and assigns" {
    try expectRenderWithPartials("1", "{% for i in (1..3) %}{{ i }}{% include 'brk' %}{{ i }}{% endfor %}");
    try expectRenderWithPartials("012", "{% increment n %}{% increment n %}{% include 'incr' %}");
    try expectRenderWithPartials("[yes]", "{% include 'sets' %}[{{ leaked }}]");
}

test "Template - render is isolated" {
    try expectRenderWithPartials("[|][w|]", "{% assign product = 'auto' %}{% render 'product' %}{% render 'product' with 'w' %}");
    try expectRenderWithPartials("[|t]", "{% assign title = 't' %}{% render 'product', title: title %}");
    try expectRenderWithPartials("112233", "{% for i in (1..3) %}{{ i }}{% render 'brk' %}{{ i }}{% endfor %}");
    try expectRenderWithPartials("010", "{% increment n %}{% increment n %}{% render 'incr' %}");
    try expectRenderWithPartials("[]", "{% render 'sets' %}[{{ leaked }}]");
}

test "Template - render for provides forloop" {
    try expectRenderWithPartials("<a1><b2>|<ab>", "{% assign l = 'a,b' | split: ',' %}{% render 'card' for l %}|{% render 'card' with l %}");
}

test "Template - include and render errors" {
    try expectRenderError(error.TemplateNotFound, "{% include 'missing' %}");
    try expectRenderError(error.IncludeNotAllowed, "{% render 'outer' %}");
    try expectRenderError(error.NestingTooDeep, "{% include 'self' %}");
    try expectRenderError(error.IllegalTemplateName, "{% include nothing %}");

    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    try testing.expectError(TemplateError.SyntaxError, tmpl.parse("{% render name %}"));
    try testing.expectEqualStrings("Liquid syntax error (line 1): Expected string but found id in \"name\"", tmpl.parse_error.?);
    try tmpl.parse("{% include 'x' %}");
    try testing.expectError(error.IncludesNotAllowed, tmpl.render(testing.allocator, .{}));
}

fn expectSyntaxError(strict: bool, expected: []const u8, source: []const u8) !void {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.strict = strict;
    try testing.expectError(error.SyntaxError, tmpl.parse(source));
    try testing.expectEqualStrings(expected, tmpl.parse_error.?);
}

test "syntax errors" {
    // In any mode.
    try expectSyntaxError(false, "Liquid syntax error (line 1): Unexpected character ; in \"{{ foo; exit }}\"", "{{ foo; exit }}");
    try expectSyntaxError(false, "Liquid syntax error (line 2): Unexpected character ' in \"{{ 'oops }}\"", "l1\n{{ 'oops }}");
    try expectSyntaxError(false, "Liquid syntax error (line 3): Expected id but found end_of_string in \"{{ foo | }}\"", "a\nb\n{{ foo | }}");
    try expectSyntaxError(false, "Liquid syntax error (line 1): Expected dotdot but found pipe in \"foo = ('X' | downcase)\"", "{% assign foo = ('X' | downcase) %}");
    try expectSyntaxError(false, "Liquid syntax error (line 1): [:dash, \"-\"] is not a valid expression in \"{{ - 'x' - }}\"", "{{ - 'x' - }}");
    try expectSyntaxError(false, "Liquid syntax error (line 1): Variable '{{' was not properly terminated with regexp: /\\}\\}/", "{{ x");
    try expectSyntaxError(false, "Liquid syntax error (line 1): Syntax Error in 'assign' - Valid syntax: assign [var] = [source] in \"x\"", "{% assign x %}");
}

test "strict mode" {
    try expectSyntaxError(true, "Liquid syntax error (line 1): Unknown tag 'nope'", "{% nope %}");
    try expectSyntaxError(true, "Liquid syntax error (line 1): Unexpected outer 'else' tag", "{% else %}");
    try expectSyntaxError(true, "Liquid syntax error (line 1): 'if' tag was never closed", "{% if true %}x");
    try expectSyntaxError(true, "Liquid syntax error (line 1): Expected end_of_string but found open_round in \"{{ foo.send('exit') }}\"", "{{ foo.send('exit') }}");
    try expectSyntaxError(true, "Liquid syntax error (line 1): Expected end_of_string but found id in \"a b\"", "{% if a b %}{% endif %}");
    try expectSyntaxError(true, "Liquid syntax error (line 1): Bare bracket access is not allowed. Use self['...'] instead in \"item in ['c']\"", "{% for item in ['c'] %}{% endfor %}");

    // Lax mode tolerates all of these; a bare `['x']` looks up the variable `x`.
    try expectRender("|ab|shoes", "{% nope %}{% else %}{{ foo.send('exit') }}|{% if true %}a{% endif %}{{ 'b' 'c' }}|{% assign p = 'shoes' %}{{ ['p'] }}");
}

fn expectRenderInline(expected: []const u8, source: []const u8) !void {
    const MapFileSystem = @import("file_system.zig").MapFileSystem;
    var partials = MapFileSystem.init(testing.allocator);
    defer partials.deinit();
    try partials.put("bad", "a{{ 1 | divided_by: 0 }}b");
    try partials.put("inc", "{% include 'x' %}");
    try partials.put("multi", "l1\n{{ 1 | divided_by: 0 }}");

    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.file_system = partials.fileSystem();
    tmpl.inline_errors = true;
    try tmpl.parse(source);
    const output = try tmpl.render(testing.allocator, .{});
    defer testing.allocator.free(output);
    try testing.expectEqualStrings(expected, output);
}

test "Template - inline errors" {
    try expectRenderInline(
        "a Liquid error (line 1): divided by 0 b\nLiquid error (line 2): invalid integer",
        "a {{ 1 | divided_by: 0 }} b\n{{ 'x' | truncate: 'q' }}",
    );
    try expectRenderInline("Liquid error (line 1): divided by 0Liquid error (line 1): divided by 0", "{% for i in (1..2) %}{{ i | divided_by: 0 }}{% endfor %}");
    try expectRenderInline("[xLiquid error (line 1): divided by 0y]", "{% capture c %}x{{ 1 | divided_by: 0 }}y{% endcapture %}[{{ c }}]");
    // Inside {% liquid %}, lines count from the tag.
    try expectRenderInline("Liquid error (line 3): divided by 0", "{% liquid\n assign x = 1\n echo 1 | divided_by: 0\n%}");
}

test "Template - inline errors in partials name the partial" {
    try expectRenderInline("aLiquid error (bad line 1): divided by 0b|aLiquid error (bad line 1): divided by 0b", "{% render 'bad' %}|{% include 'bad' %}");
    try expectRenderInline("l1\nLiquid error (multi line 2): divided by 0", "{% render 'multi' %}");
    try expectRenderInline("Liquid error (inc line 1): include usage is not allowed in this context", "{% render 'inc' %}");
    try expectRenderInline("Liquid error (line 1): Could not find asset missing", "{% include 'missing' %}");
}

test "Template - blank tags swallow inline errors" {
    try expectRenderInline("beforeafter[]", "before{% assign v = 'x' | truncate: nil %}after[{{ v }}]");
    try expectRenderInline("|Liquid error (line 1): invalid integer", "{% for i in (1..3) offset: 'bad' %}{% endfor %}|{% for i in (1..3) offset: 'bad' %}x{% endfor %}");
}

test "Template - comparison errors" {
    try expectRenderInline(
        "|Liquid error (line 1): comparison of Integer with String failed|Liquid error (line 1): comparison of String with 1 failed|",
        "{% if 5 > 'x' %}{% endif %}|{% if 5 > 'x' %}x{% endif %}|{% if 'a' < 1 %}x{% endif %}|{% if 1 < nil %}x{% endif %}",
    );
    try expectRender("abf", "{% if 'a' < 'b' %}ab{% endif %}{% if nil < 1 %}n{% endif %}{% if true > 1 %}t{% endif %}{% if 2 > 1.5 %}f{% endif %}");
}

test "Template - wrong number of filter arguments" {
    try expectRenderInline(
        "Liquid error (line 1): wrong number of arguments (given 1, expected 2)|Liquid error (line 1): wrong number of arguments (given 4, expected 2..3)|a",
        "{{ 'a-b-c' | split }}|{{ 'abc' | slice: 1, 2, 3 }}|{{ 'a' | nonexistent }}",
    );
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    try tmpl.parse("{{ 'a' | upcase: 1 }}");
    try testing.expectError(error.WrongArgumentCount, tmpl.render(testing.allocator, .{}));
}

fn testShoutTag(data: ?*anyopaque, allocator: Allocator, ctx: *Context, markup: []const u8, body: ?[]const u8) anyerror![]const u8 {
    _ = data;
    const who = if (ctx.get("name")) |v| try v.toString(allocator) else "";
    if (body) |b| return std.fmt.allocPrint(allocator, "[{s}|{s}|{s}]", .{ markup, who, b });
    return std.fmt.allocPrint(allocator, "<{s}|{s}>", .{ markup, who });
}

test "Template - custom tags" {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    try tmpl.registerTag("shout", .{ .render = testShoutTag });
    try tmpl.registerTag("wrap", .{ .render = testShoutTag, .block = true });
    try tmpl.parse("a{% shout  hi there %}b{% wrap java %}x{{ name }}{% wrap in %}y{% endwrap %}{% endwrap %}c");
    const output = try tmpl.render(testing.allocator, .{ .name = "bob" });
    defer testing.allocator.free(output);
    try testing.expectEqualStrings("a<hi there|bob>b[java|bob|xbob[in|bob|y]]c", output);
}

test "Template - custom tags in partials" {
    var fs = @import("file_system.zig").MapFileSystem.init(testing.allocator);
    defer fs.deinit();
    try fs.put("p", "{% shout p %}");
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.file_system = fs.fileSystem();
    try tmpl.registerTag("shout", .{ .render = testShoutTag });
    try tmpl.parse("{% include 'p' %}");
    const output = try tmpl.render(testing.allocator, .{ .name = "z" });
    defer testing.allocator.free(output);
    try testing.expectEqualStrings("<p|z>", output);
}

fn expectParseErrorAt(source: []const u8, line: u32, column: u32, message: []const u8) !void {
    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.strict = true;
    try testing.expectError(TemplateError.SyntaxError, tmpl.parse(source));
    try testing.expectEqual(Template.Position{ .line = line, .column = column }, tmpl.parse_error_position);
    try testing.expectEqualStrings(message, tmpl.parse_error_message.?);
}

test "Template - syntax error positions" {
    try expectParseErrorAt("ab\n  {% frob %}", 2, 3, "Unknown tag 'frob'");
    try expectParseErrorAt("x {{ a | }}", 1, 3, "Expected id but found end_of_string in \"{{ a | }}\"");
    try expectParseErrorAt("é {{ x", 1, 3, "Variable '{{' was not properly terminated with regexp: /\\}\\}/");
    try expectParseErrorAt("{% liquid\n  assign x = 1\n  frob\n%}", 3, 3, "Unknown tag 'frob'");
}

/// Render `source` and expect it to fail at `line`:`column` (in `partial`,
/// when given).
fn expectRenderErrorAt(source: []const u8, partial: ?[]const u8, line: u32, column: u32) !void {
    const MapFileSystem = @import("file_system.zig").MapFileSystem;
    var partials = MapFileSystem.init(testing.allocator);
    defer partials.deinit();
    try partials.put("bad", "a\n {{ 1 | divided_by: 0 }}b");
    try partials.put("broken", "a {% frob %}");

    var tmpl = Template.init(testing.allocator);
    defer tmpl.deinit();
    tmpl.file_system = partials.fileSystem();
    tmpl.strict = true;
    try tmpl.parse(source);
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var ctx = try Context.init(arena.allocator());
    if (tmpl.renderWithContext(arena.allocator(), &ctx)) |_| return error.TestExpectedError else |_| {}
    try testing.expectEqual(line, ctx.error_line);
    try testing.expectEqual(column, ctx.error_column);
    if (partial) |p| try testing.expectEqualStrings(p, ctx.error_template.?) else try testing.expect(ctx.error_template == null);
}

test "Template - render error positions" {
    try expectRenderErrorAt("one\ntwo {{ 1 | divided_by: 0 }}", null, 2, 5);
    // The innermost node wins.
    try expectRenderErrorAt("{% for i in (1..2) %}\n  {% if true %}{{ i | divided_by: 0 }}{% endif %}{% endfor %}", null, 2, 16);
    try expectRenderErrorAt("x {% render 'bad' %}", "bad", 2, 2);
    try expectRenderErrorAt("x\n{% include 'bad' %}", "bad", 2, 2);
    try expectRenderErrorAt("{% include 'broken' %}", "broken", 1, 3);
}
