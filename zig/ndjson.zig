//! The standard parser preserves insertion order and unparsed numeric tokens.
const std = @import("std");
const core = @import("core.zig");
pub const Mode = enum { auto, keys, arrays };
const Value = std.json.Value;

pub fn number(s: []const u8) bool {
    var i: usize = if (s.len > 0 and s[0] == '-') 1 else 0;
    if (i < s.len and s[i] == '0') { i += 1; }
    else {
        if (i == s.len or s[i] < '1' or s[i] > '9') return false;
        while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {}
    }
    if (i < s.len and s[i] == '.') {
        i += 1; const start = i;
        while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {}
        if (i == start) return false;
    }
    if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
        i += 1;
        if (i < s.len and (s[i] == '+' or s[i] == '-')) i += 1;
        const start = i;
        while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {}
        if (i == start) return false;
    }
    return i == s.len;
}
fn depthValid(line: []const u8) bool {
    var depth: usize = 0; var quoted = false; var escaped = false;
    for (line) |b| {
        if (escaped) { escaped = false; continue; }
        if (quoted and b == '\\') { escaped = true; continue; }
        if (b == '"') { quoted = !quoted; continue; }
        if (quoted) continue;
        if (b == '[' or b == '{') { depth += 1; if (depth > 128) return false; }
        if (b == ']' or b == '}') { if (depth == 0) return false; depth -= 1; }
    }
    return depth == 0 and !quoted;
}
fn cell(c: *core.Context, value: Value) ![]const u8 {
    return switch (value) {
        .null => "",
        .string, .number_string => |text| text,
        // parse_numbers=false makes integer/float branches unreachable, but
        // the serializer remains exhaustive if the standard representation grows.
        .bool, .array, .object, .integer, .float => std.json.Stringify.valueAlloc(c.a, value, .{}),
    };
}
pub fn parse(c: *core.Context, input: []const u8, array_header: bool) !core.Table {
    var rows: std.ArrayList(core.Row) = .empty;
    var keys: ?[]const []const u8 = null; var shape: ?bool = null;
    var position: usize = 0;
    while (position < input.len) {
        const end = if (std.mem.indexOfScalarPos(u8, input, position, '\n')) |i| i else input.len;
        const line = std.mem.trimEnd(u8, input[position..end], "\r");
        position = if (end < input.len) end + 1 else end;
        if (!depthValid(line)) return c.bad("invalid NDJSON");
        const value = std.json.parseFromSliceLeaky(Value, c.a, line, .{ .parse_numbers = false }) catch |err| {
            if (err == error.OutOfMemory) return err;
            return c.bad(if (err == error.DuplicateField) "duplicate NDJSON object key" else "invalid NDJSON");
        };
        var row: std.ArrayList([]const u8) = .empty;
        switch (value) {
            .object => |object| {
                if (shape == false) return c.bad("NDJSON rows must all be objects or all be arrays");
                shape = true;
                if (keys == null) { keys = try c.a.dupe([]const u8, object.keys()); try rows.append(c.a, keys.?); }
                if (object.count() != keys.?.len) return c.bad("NDJSON object keys differ between rows");
                for (keys.?) |key| {
                    const item = object.get(key) orelse return c.bad("NDJSON object keys differ between rows");
                    try row.append(c.a, try cell(c, item));
                }
            },
            .array => |array| {
                if (shape == true) return c.bad("NDJSON rows must all be objects or all be arrays");
                shape = false;
                for (array.items) |item| try row.append(c.a, try cell(c, item));
            },
            else => return c.bad("invalid NDJSON"),
        }
        try rows.append(c.a, row.items);
    }
    return .{ .rows = rows.items, .header = shape == true or (shape == false and array_header and rows.items.len > 0) };
}
fn appendQuoted(c: *core.Context, out: *std.ArrayList(u8), text: []const u8) !void {
    try out.appendSlice(c.a, try std.json.Stringify.valueAlloc(c.a, text, .{}));
}
pub fn write(c: *core.Context, t: core.Table, mode: Mode, empty_null: bool) ![]const u8 {
    const keys = mode == .keys or (mode == .auto and t.header);
    if (keys and !t.header) return c.bad("--keys requires header data for NDJSON output");
    if (keys) {
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (t.rows[0]) |key| {
            const entry = try seen.getOrPut(c.a, key);
            if (entry.found_existing) return c.bad("NDJSON object output requires unique headers");
        }
    }
    var out: std.ArrayList(u8) = .empty;
    for (t.rows, 0..) |row, i| {
        const header = t.header and i == 0;
        if (keys and header) continue;
        try out.append(c.a, if (keys) '{' else '[');
        for (row, 0..) |text, j| {
            if (j > 0) try out.append(c.a, ',');
            if (keys) { try appendQuoted(c, &out, t.rows[0][j]); try out.append(c.a, ':'); }
            if (header) try appendQuoted(c, &out, text)
            else if (empty_null and text.len == 0) try out.appendSlice(c.a, "null")
            else if (number(text)) try out.appendSlice(c.a, text)
            else try appendQuoted(c, &out, text);
        }
        try out.appendSlice(c.a, if (keys) "}\n" else "]\n");
    }
    return out.items;
}
