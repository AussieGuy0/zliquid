const std = @import("std");
const Allocator = std.mem.Allocator;
const value_mod = @import("value.zig");
const Value = value_mod.Value;
const Expression = @import("ast.zig").Expression;
const VariablePath = @import("ast.zig").VariablePath;
const Lookup = @import("ast.zig").Lookup;
const Condition = @import("ast.zig").Condition;

/// Runtime context for template rendering
///
/// Variable lookup follows Ruby Liquid: block scopes (loop variables) first,
/// then assigned variables, then `increment`/`decrement` counters, then the
/// input data (the outermost scope, filled with `set` before rendering).
/// Errors evaluating an expression: out of memory, a range bound that isn't
/// an integer, or any error from a drop's callbacks.
pub const EvalError = anyerror;

pub const Context = struct {
    allocator: Allocator,
    scopes: std.ArrayList(std.StringHashMap(Value)),
    /// Variables set by `assign` and `capture`.
    assigns: std.StringHashMap(Value),
    /// `increment`/`decrement` counters, independent of assigned variables.
    counters: std.StringHashMap(i64),
    /// Render state that is not visible to templates (cycle positions,
    /// `offset: continue` positions).
    registers: std.StringHashMap(i64),
    /// The last output of an `ifchanged` block.
    ifchanged: ?[]const u8 = null,
    /// The current time (Unix seconds) for `'now'` / `'today'` in date filters.
    /// When null, those dates are left as they are.
    now: ?i64 = null,
    /// Partial templates loaded during this render (owned by the template
    /// renderer; shared with `render` sub-contexts).
    partials: ?*anyopaque = null,
    /// Set inside `{% render %}`, where `{% include %}` is not allowed.
    include_disabled: bool = false,
    /// Render errors are written into the output ("Liquid error (line 1): ...")
    /// and rendering continues, instead of the render failing.
    inline_errors: bool = false,
    /// The input data of the context this one was isolated from: `render`
    /// partials see it (after their own variables), like Ruby Liquid's
    /// environments.
    globals: ?*const std.StringHashMap(Value) = null,
    /// The partial being rendered, for error messages (null for the main template).
    template_name: ?[]const u8 = null,
    /// A message with details about the last error (e.g. which partial was
    /// missing), allocated with `allocator`. Behind a pointer so evaluation
    /// through a `*const Context` can set it.
    error_detail: *?[]const u8,
    /// Where the error that failed the render happened: the 1-based line and
    /// column (0 when not known), and the partial it was in (null for the
    /// main template; allocated with `allocator`).
    error_line: u32 = 0,
    error_column: u32 = 0,
    error_template: ?[]const u8 = null,

    pub fn init(allocator: Allocator) !Context {
        var scopes = std.ArrayList(std.StringHashMap(Value)).empty;
        // Start with one scope
        const initial_scope = std.StringHashMap(Value).init(allocator);
        try scopes.append(allocator, initial_scope);

        const error_detail = try allocator.create(?[]const u8);
        error_detail.* = null;

        return .{
            .allocator = allocator,
            .scopes = scopes,
            .error_detail = error_detail,
            .assigns = std.StringHashMap(Value).init(allocator),
            .counters = std.StringHashMap(i64).init(allocator),
            .registers = std.StringHashMap(i64).init(allocator),
        };
    }

    fn deinitScope(self: *Context, scope: *std.StringHashMap(Value)) void {
        var it = scope.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            var val = entry.value_ptr.*;
            val.deinit(self.allocator);
        }
        scope.deinit();
    }

    fn deinitKeys(self: *Context, map: *std.StringHashMap(i64)) void {
        var it = map.keyIterator();
        while (it.next()) |key| self.allocator.free(key.*);
        map.deinit();
    }

    pub fn deinit(self: *Context) void {
        for (self.scopes.items) |*scope| self.deinitScope(scope);
        self.scopes.deinit(self.allocator);
        self.deinitScope(&self.assigns);
        self.deinitKeys(&self.counters);
        self.deinitKeys(&self.registers);
        if (self.ifchanged) |last| self.allocator.free(last);
        if (self.error_detail.*) |detail| self.allocator.free(detail);
        self.allocator.destroy(self.error_detail);
        if (self.error_template) |t| self.allocator.free(t);
    }

    /// A context for `{% render %}`: no variables, counters or render state
    /// (cycle and `for` positions, `ifchanged`), and `include` disabled.
    pub fn isolated(self: *const Context) !Context {
        var inner = try Context.init(self.allocator);
        inner.now = self.now;
        inner.partials = self.partials;
        inner.include_disabled = true;
        inner.inline_errors = self.inline_errors;
        inner.globals = self.globals orelse &self.scopes.items[0];
        return inner;
    }

    /// Record a detailed message for the error about to be returned.
    pub fn setErrorDetail(self: *const Context, comptime fmt: []const u8, args: anytype) !void {
        const detail = try std.fmt.allocPrint(self.allocator, fmt, args);
        if (self.error_detail.*) |old| self.allocator.free(old);
        self.error_detail.* = detail;
    }

    /// Record where the error that is failing the render happened, unless a
    /// position was already recorded (the innermost one wins).
    pub fn setErrorPosition(self: *Context, template_name: ?[]const u8, line: u32, column: u32) !void {
        if (self.error_line != 0 or line == 0) return;
        self.error_template = if (template_name) |n| try self.allocator.dupe(u8, n) else null;
        self.error_line = line;
        self.error_column = column;
    }

    /// Move the error position recorded in `inner` (an isolated context) to
    /// this one.
    pub fn takeErrorPosition(self: *Context, inner: *Context) void {
        defer inner.error_template = null;
        if (self.error_line != 0 or inner.error_line == 0) {
            if (inner.error_template) |t| inner.allocator.free(t);
            return;
        }
        self.error_line = inner.error_line;
        self.error_column = inner.error_column;
        self.error_template = inner.error_template;
        inner.error_line = 0;
    }

    /// Take the detailed message for the last error, if one was recorded.
    /// The caller owns it (allocated with `allocator`).
    pub fn takeErrorDetail(self: *const Context) ?[]const u8 {
        const detail = self.error_detail.*;
        self.error_detail.* = null;
        return detail;
    }

    /// Push a new scope onto the stack
    pub fn push(self: *Context) !void {
        const new_scope = std.StringHashMap(Value).init(self.allocator);
        try self.scopes.append(self.allocator, new_scope);
    }

    /// Pop the top scope from the stack
    pub fn pop(self: *Context) void {
        if (self.scopes.items.len > 1) { // Keep at least one scope
            var scope = self.scopes.pop().?;
            self.deinitScope(&scope);
        }
    }

    /// Set a variable in the current (innermost) scope. Before rendering, this
    /// sets the input data.
    pub fn set(self: *Context, key: []const u8, value: Value) !void {
        try putValue(self.allocator, &self.scopes.items[self.scopes.items.len - 1], key, value);
    }

    /// Assign a variable (`assign`/`capture`): it outlives the blocks that
    /// pushed scopes, and shadows the input data.
    pub fn setGlobal(self: *Context, key: []const u8, value: Value) !void {
        try putValue(self.allocator, &self.assigns, key, value);
    }

    fn putValue(allocator: Allocator, map: *std.StringHashMap(Value), key: []const u8, value: Value) !void {
        // If key already exists, free old value
        if (map.fetchRemove(key)) |kv| {
            allocator.free(kv.key);
            var old_val = kv.value;
            old_val.deinit(allocator);
        }
        const key_copy = try allocator.dupe(u8, key);
        errdefer allocator.free(key_copy);
        try map.put(key_copy, value);
    }

    /// Set an integer in `counters` or `registers`.
    pub fn putInt(self: *Context, map: *std.StringHashMap(i64), key: []const u8, value: i64) !void {
        const entry = try map.getOrPut(key);
        if (!entry.found_existing) {
            entry.key_ptr.* = self.allocator.dupe(u8, key) catch |err| {
                map.removeByPtr(entry.key_ptr);
                return err;
            };
        }
        entry.value_ptr.* = value;
    }

    /// Get a variable from the block scopes only (not assigns or input data).
    pub fn getLocal(self: *const Context, key: []const u8) ?Value {
        var i = self.scopes.items.len;
        while (i > 1) {
            i -= 1;
            if (self.scopes.items[i].get(key)) |value| return value;
        }
        return null;
    }

    /// Get a variable (see the lookup order on `Context`). `self`, unless a
    /// variable of that name is set, is the context's `SelfDrop`.
    pub fn get(self: *const Context, key: []const u8) ?Value {
        const found = self.find(key);
        if (found == null and std.mem.eql(u8, key, "self")) return self.selfDrop();
        return found;
    }

    fn find(self: *const Context, key: []const u8) ?Value {
        var i = self.scopes.items.len;
        while (i > 1) {
            i -= 1;
            if (self.scopes.items[i].get(key)) |value| return value;
        }
        if (self.assigns.get(key)) |value| return value;
        if (self.counters.get(key)) |n| return Value{ .integer = n };
        if (self.scopes.items[0].get(key)) |value| return value;
        if (self.globals) |globals| return globals.get(key);
        return null;
    }

    /// A `self` value viewing this context (Ruby Liquid's SelfDrop):
    /// `self.x` / `self['x']` look `x` up when they run, so later assigns and
    /// loop variables are visible, and passed to `render` it still reads this
    /// context. It must not outlive the context.
    pub fn selfDrop(self: *const Context) Value {
        return .{ .drop = .{ .ptr = self, .vtable = &self_drop_vtable } };
    }

    const self_drop_vtable: Value.Drop.VTable = .{ .get = selfGet, .write = selfWrite };

    fn selfGet(ptr: *const anyopaque, allocator: Allocator, key: []const u8) anyerror!?Value {
        const self: *const Context = @ptrCast(@alignCast(ptr));
        const value = self.get(key) orelse return null;
        return try value.clone(allocator);
    }

    fn selfWrite(_: *const anyopaque, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.writeAll("Liquid::SelfDrop");
    }

    /// The value a condition tests or compares: a drop's `value` callback
    /// (Ruby's `to_liquid_value`), anything else as it is.
    pub fn conditionValue(self: *const Context, value: Value) !Value {
        return if (value == .drop) value.drop.conditionValue(self.allocator) else value;
    }

    /// Evaluate an expression to a value
    pub fn evaluate(self: *const Context, expr: Expression) EvalError!Value {
        switch (expr) {
            .literal => |v| {
                // Clone the literal value
                return try v.clone(self.allocator);
            },
            .variable => |var_path| {
                return try self.evaluateVariable(var_path);
            },
            .range => |r| {
                const bounds = try self.rangeBounds(r);
                const start_int = bounds[0];
                const end_int = bounds[1];
                const len = if (end_int >= start_int)
                    @as(usize, @intCast(end_int - start_int + 1))
                else
                    0;

                var values = try self.allocator.alloc(Value, len);
                var idx: usize = 0;
                var current = start_int;
                while (current <= end_int) : (current += 1) {
                    values[idx] = Value{ .integer = current };
                    idx += 1;
                }

                return Value{ .array = values };
            },
        }
    }

    /// The integer bounds of `(a..b)`, like Ruby's `RangeLookup`: strings use
    /// `to_i` ("6b" is 6), nil is 0, and a float literal is truncated, but
    /// other values (a float variable, a bool) are "invalid integer".
    pub fn rangeBounds(self: *const Context, r: @import("ast.zig").Range) EvalError![2]i64 {
        return .{ try self.rangeBound(r.start.*), try self.rangeBound(r.end.*) };
    }

    fn rangeBound(self: *const Context, expr: Expression) EvalError!i64 {
        const v = try self.evaluate(expr);
        return switch (v) {
            .integer => |n| n,
            .nil => 0,
            .string => switch (v.toNumeric()) {
                .integer => |n| n,
                .float => |f| floatToInt(f),
                else => 0,
            },
            .float => |f| if (expr == .literal) floatToInt(f) else error.InvalidInteger,
            else => error.InvalidInteger,
        };
    }

    fn floatToInt(f: f64) i64 {
        if (std.math.isNan(f)) return 0;
        return std.math.lossyCast(i64, f);
    }

    /// Evaluate a variable path with lookups
    fn evaluateVariable(self: *const Context, var_path: VariablePath) !Value {
        // Get the base variable
        var current = self.get(var_path.name) orelse {
            // Variable not found - return nil
            return Value{ .nil = {} };
        };

        // Apply lookups (each lookup returns a cloned value)
        for (var_path.lookups) |lookup| {
            current = try self.applyLookup(current, lookup);
        }

        // If no lookups were applied, we need to clone the value
        // to avoid returning a reference to context-owned data
        if (var_path.lookups.len == 0) {
            return try current.clone(self.allocator);
        }

        return current;
    }

    /// Apply a single lookup (property or index) to a value
    fn applyLookup(self: *const Context, value: Value, lookup: Lookup) EvalError!Value {
        switch (lookup) {
            .property => |prop_name| {
                // Property access: value.property
                switch (value) {
                    .object => |obj| {
                        // A real key takes precedence over the special properties below
                        // (e.g. `forloop.first`), as in Ruby Liquid.
                        if (obj.get(prop_name)) |prop_value| {
                            return try prop_value.clone(self.allocator);
                        }
                        // Special properties for hashes
                        if (std.mem.eql(u8, prop_name, "size")) {
                            return Value{ .integer = @intCast(obj.count()) };
                        }
                        if (std.mem.eql(u8, prop_name, "first")) {
                            // Ruby's Hash#first: the first [key, value] pair.
                            var it = obj.iterator();
                            if (it.next()) |entry| {
                                const pair = try self.allocator.alloc(Value, 2);
                                pair[0] = Value{ .string = try self.allocator.dupe(u8, entry.key_ptr.*) };
                                pair[1] = try entry.value_ptr.*.clone(self.allocator);
                                return Value{ .array = pair };
                            }
                            return Value{ .nil = {} };
                        }
                        if (std.mem.eql(u8, prop_name, "last")) {
                            return Value{ .string = try self.allocator.dupe(u8, "") };
                        }
                        return Value{ .nil = {} };
                    },
                    // Special properties for arrays
                    .array => |arr| {
                        if (std.mem.eql(u8, prop_name, "size") or std.mem.eql(u8, prop_name, "length")) {
                            return Value{ .integer = @intCast(arr.len) };
                        }
                        if (std.mem.eql(u8, prop_name, "first") and arr.len > 0) {
                            return try arr[0].clone(self.allocator);
                        }
                        if (std.mem.eql(u8, prop_name, "last") and arr.len > 0) {
                            return try arr[arr.len - 1].clone(self.allocator);
                        }
                        return Value{ .nil = {} };
                    },
                    // Special properties for strings
                    .string => |s| {
                        if (std.mem.eql(u8, prop_name, "size") or std.mem.eql(u8, prop_name, "length")) {
                            return Value{ .integer = @intCast(value_mod.utf8Length(s)) };
                        }
                        // Like ActiveSupport: the first/last character, or "".
                        if (std.mem.eql(u8, prop_name, "first")) {
                            const n = if (s.len > 0) value_mod.utf8CharLen(s, 0) else 0;
                            return Value{ .string = try self.allocator.dupe(u8, s[0..n]) };
                        }
                        if (std.mem.eql(u8, prop_name, "last")) {
                            var start = s.len;
                            while (start > 0) {
                                start -= 1;
                                if (s[start] & 0xC0 != 0x80) break;
                            }
                            return Value{ .string = try self.allocator.dupe(u8, s[start..]) };
                        }
                        return Value{ .nil = {} };
                    },
                    // A drop's property (`self.x` is the variable `x`, even `size`).
                    .drop => |drop| return (try drop.property(self.allocator, prop_name)) orelse .nil,
                    // Ruby's Integer#size: bytes in the machine representation.
                    .integer => return if (std.mem.eql(u8, prop_name, "size")) Value{ .integer = 8 } else .nil,
                    else => return Value{ .nil = {} },
                }
            },
            .index => |idx_expr| {
                // Index access: value[index]
                const idx_value = try self.evaluate(idx_expr.*);

                // `x["name"]` only finds a hash key (`x["size"]` is not `x.size`),
                // or a drop's property.
                if (idx_value == .string) {
                    switch (value) {
                        .object => |obj| return if (obj.get(idx_value.string)) |v| try v.clone(self.allocator) else .nil,
                        .drop => |drop| return (try drop.vtable.get(drop.ptr, self.allocator, idx_value.string)) orelse .nil,
                        else => return .nil,
                    }
                }

                switch (value) {
                    .array => |arr| {
                        // Only integer indexes; negative ones count from the end.
                        if (idx_value != .integer) return Value{ .nil = {} };
                        const len: i64 = @intCast(arr.len);
                        const idx = if (idx_value.integer < 0) idx_value.integer + len else idx_value.integer;
                        if (idx >= 0 and idx < len) {
                            return try arr[@intCast(idx)].clone(self.allocator);
                        }
                        return Value{ .nil = {} };
                    },
                    .object => |obj| {
                        // Try to use index as string key
                        const idx_str = try idx_value.toString(self.allocator);
                        defer self.allocator.free(idx_str);
                        if (obj.get(idx_str)) |val| {
                            return try val.clone(self.allocator);
                        }
                        return Value{ .nil = {} };
                    },
                    // A collection drop's item.
                    .drop => |drop| {
                        const list = (try drop.items(self.allocator)) orelse return .nil;
                        return self.applyLookup(.{ .array = list }, lookup);
                    },
                    else => return Value{ .nil = {} },
                }
            },
        }
    }

    /// Liquid's `contains`, like Ruby's `include?`: substring for strings,
    /// an equal item for arrays, a key for hashes; false for nil or other values.
    fn containsValue(self: *const Context, left: Value, right: Value) !bool {
        if (right == .nil or (right == .bool and !right.bool)) return false;
        switch (left) {
            .string => |s| {
                const needle = try right.toString(self.allocator);
                defer self.allocator.free(needle);
                return std.mem.indexOf(u8, s, needle) != null;
            },
            .array => |arr| {
                for (arr) |item| {
                    if (item.equals(right)) return true;
                }
                return false;
            },
            .object => |obj| return right == .string and obj.contains(right.string),
            .drop => |drop| {
                const list = (try drop.items(self.allocator)) orelse return false;
                return self.containsValue(.{ .array = list }, right);
            },
            else => return false,
        }
    }

    /// Liquid's `==`: comparing with the `empty` or `blank` keyword tests the
    /// other side for emptiness or blankness; otherwise values are compared.
    pub fn liquidEquals(left_expr: Expression, left: Value, right_expr: Expression, right: Value) bool {
        if (keywordLiteral(left_expr)) |kw| {
            // `blank == empty`: neither keyword is blank or empty itself.
            if (keywordLiteral(right_expr) != null) return false;
            return testKeyword(kw, right);
        }
        if (keywordLiteral(right_expr)) |kw| return testKeyword(kw, left);
        return left.equals(right);
    }

    const Keyword = enum { empty, blank };

    fn keywordLiteral(expr: Expression) ?Keyword {
        if (expr != .variable or expr.variable.lookups.len != 0) return null;
        return std.meta.stringToEnum(Keyword, expr.variable.name);
    }

    fn testKeyword(kw: Keyword, value: Value) bool {
        return switch (kw) {
            .empty => value.isEmpty(),
            .blank => value.isBlank(),
        };
    }

    const Ordering = enum { lt, gt, le, ge };

    fn orderingOperator(op: []const u8) ?Ordering {
        if (std.mem.eql(u8, op, "<")) return .lt;
        if (std.mem.eql(u8, op, ">")) return .gt;
        if (std.mem.eql(u8, op, "<=")) return .le;
        if (std.mem.eql(u8, op, ">=")) return .ge;
        return null;
    }

    /// `<`, `>`, `<=`, `>=` as in Ruby: numbers compare with numbers and
    /// strings with strings, and a number against a string is an error. Values
    /// without an order (nil, booleans, arrays, hashes) on either side compare
    /// false.
    fn compareValues(self: *const Context, left: Value, right: Value, op: Ordering) !bool {
        const ordered = struct {
            fn f(v: Value) bool {
                return v == .integer or v == .float or v == .string;
            }
        }.f;
        if (!ordered(left) or !ordered(right)) return false;
        const order: std.math.Order = switch (left) {
            .integer, .float => switch (right) {
                .integer, .float => blk: {
                    const l: f64 = if (left == .integer) @floatFromInt(left.integer) else left.float;
                    const r: f64 = if (right == .integer) @floatFromInt(right.integer) else right.float;
                    if (left == .integer and right == .integer) break :blk std.math.order(left.integer, right.integer);
                    if (std.math.isNan(l) or std.math.isNan(r)) return false;
                    break :blk std.math.order(l, r);
                },
                else => return self.comparisonError(left, right),
            },
            .string => |l| switch (right) {
                .string => |r| std.mem.order(u8, l, r),
                else => return self.comparisonError(left, right),
            },
            else => return false,
        };
        return switch (op) {
            .lt => order == .lt,
            .gt => order == .gt,
            .le => order != .gt,
            .ge => order != .lt,
        };
    }

    /// Ruby's "comparison of Integer with String failed" (a number on the
    /// right is shown by value: "comparison of String with 1 failed").
    fn comparisonError(self: *const Context, left: Value, right: Value) error{ ComparisonFailed, OutOfMemory } {
        const left_class = switch (left) {
            .integer => "Integer",
            .float => "Float",
            else => "String",
        };
        if (right == .string) {
            try self.setErrorDetail("comparison of {s} with String failed", .{left_class});
        } else {
            const shown = try right.toString(self.allocator);
            defer self.allocator.free(shown);
            try self.setErrorDetail("comparison of {s} with {s} failed", .{ left_class, shown });
        }
        return error.ComparisonFailed;
    }

    /// Evaluate a condition to a boolean
    pub fn evaluateCondition(self: *const Context, condition: Condition) !bool {
        // Evaluate left expression (a drop by its condition value)
        const left_value = try self.conditionValue(try self.evaluate(condition.left));

        const result = blk: {
            // If no operator, just check truthiness
            if (condition.operator == null) break :blk left_value.isTruthy();

            // Evaluate right expression
            const right_value = try self.conditionValue(try self.evaluate(condition.right.?));

            if (std.mem.eql(u8, condition.operator.?, "==")) {
                break :blk liquidEquals(condition.left, left_value, condition.right.?, right_value);
            } else if (std.mem.eql(u8, condition.operator.?, "!=") or std.mem.eql(u8, condition.operator.?, "<>")) {
                break :blk !liquidEquals(condition.left, left_value, condition.right.?, right_value);
            } else if (orderingOperator(condition.operator.?)) |op| {
                break :blk try self.compareValues(left_value, right_value, op);
            } else if (std.mem.eql(u8, condition.operator.?, "contains")) {
                break :blk try self.containsValue(left_value, right_value);
            } else {
                // Unknown operator
                break :blk false;
            }
        };

        // Handle and/or chains
        if (condition.next) |next_cond| {
            const next_result = try self.evaluateCondition(next_cond.*);
            if (condition.is_or) {
                return result or next_result;
            } else {
                return result and next_result;
            }
        }

        return result;
    }
};

// Tests
const testing = std.testing;

test "Context - set and get" {
    var ctx = try Context.init(testing.allocator);
    defer ctx.deinit();

    try ctx.set("name", Value{ .string = try testing.allocator.dupe(u8, "Alice") });

    const value = ctx.get("name");
    try testing.expect(value != null);
    try testing.expect(value.? == .string);
    try testing.expectEqualStrings("Alice", value.?.string);
}

test "Context - scope stack" {
    var ctx = try Context.init(testing.allocator);
    defer ctx.deinit();

    try ctx.set("x", Value{ .integer = 1 });

    try ctx.push();
    try ctx.set("y", Value{ .integer = 2 });

    // Both variables visible in inner scope
    try testing.expectEqual(@as(i64, 1), ctx.get("x").?.integer);
    try testing.expectEqual(@as(i64, 2), ctx.get("y").?.integer);

    ctx.pop();

    // Only x visible after popping inner scope
    try testing.expectEqual(@as(i64, 1), ctx.get("x").?.integer);
    try testing.expect(ctx.get("y") == null);
}

test "Context - evaluate literal" {
    var ctx = try Context.init(testing.allocator);
    defer ctx.deinit();

    const expr = Expression{ .literal = Value{ .integer = 42 } };
    var result = try ctx.evaluate(expr);
    defer result.deinit(testing.allocator);

    try testing.expectEqual(@as(i64, 42), result.integer);
}

test "Context - evaluate variable" {
    var ctx = try Context.init(testing.allocator);
    defer ctx.deinit();

    try ctx.set("age", Value{ .integer = 25 });

    const name_str = try testing.allocator.dupe(u8, "age");
    const var_path = VariablePath{
        .name = name_str,
        .lookups = &[_]Lookup{},
    };
    const expr = Expression{ .variable = var_path };
    var result = try ctx.evaluate(expr);
    defer {
        result.deinit(testing.allocator);
        testing.allocator.free(name_str);
    }

    try testing.expectEqual(@as(i64, 25), result.integer);
}

test "Context - evaluate range" {
    var ctx = try Context.init(testing.allocator);
    defer ctx.deinit();

    const start = try testing.allocator.create(Expression);
    start.* = Expression{ .literal = Value{ .integer = 1 } };
    const end = try testing.allocator.create(Expression);
    end.* = Expression{ .literal = Value{ .integer = 5 } };

    const expr = Expression{
        .range = .{
            .start = start,
            .end = end,
        },
    };

    var result = try ctx.evaluate(expr);
    defer {
        result.deinit(testing.allocator);
        testing.allocator.destroy(start);
        testing.allocator.destroy(end);
    }

    try testing.expect(result == .array);
    try testing.expectEqual(@as(usize, 5), result.array.len);
    try testing.expectEqual(@as(i64, 1), result.array[0].integer);
    try testing.expectEqual(@as(i64, 5), result.array[4].integer);
}
