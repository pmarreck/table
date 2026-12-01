//! Version 2 opens every scope explicitly and reuses T1's literal escapes.
const std = @import("std");
const core = @import("core.zig");
const eq = core.eq;

const fs = 0x1c;
const gs = 0x1d;
const rs = 0x1e;
const us = 0x1f;
const esc = 0x1b;
const open = "\x1b[";
const close = "\x1b]";
pub const signature = "\x1cT2";

pub const Metadata = std.StringArrayHashMapUnmanaged([]const u8);
pub const Group = struct { start: usize, metadata: Metadata };
pub const Record = struct {
    metadata: Metadata = .empty,
    cells: std.AutoHashMapUnmanaged(usize, Metadata) = .empty,
};
pub const StyledTable = struct {
    text: core.Table = .{ .rows = &.{}, .header = false },
    metadata: Metadata = .empty,
    groups: []const Group = &.{},
    records: []const Record = &.{},
    mixed_colors: bool = false,

    pub fn hasMetadata(t: StyledTable) bool {
        if (t.metadata.count() != 0) return true;
        for (t.groups) |group| if (group.metadata.count() != 0) return true;
        for (t.records) |record| {
            if (record.metadata.count() != 0 or record.cells.count() != 0) return true;
        }
        return false;
    }

    pub fn hasColors(t: StyledTable) bool {
        if (isColor(t.metadata)) return true;
        for (t.groups) |group| if (isColor(group.metadata)) return true;
        for (t.records) |record| {
            if (isColor(record.metadata)) return true;
            var iterator = record.cells.valueIterator();
            while (iterator.next()) |style| if (isColor(style.*)) return true;
        }
        return false;
    }
};

fn isColor(meta: Metadata) bool { return meta.contains("c") or meta.contains("bgc"); }

pub fn hex(value: []const u8) ?[6]u8 {
    if (value.len != 3 and value.len != 6) return null;
    var normalized: [6]u8 = undefined;
    for (value, 0..) |digit, i| {
        if (!std.ascii.isHex(digit)) return null;
        if (value.len == 3) {
            normalized[i * 2] = std.ascii.toLower(digit);
            normalized[i * 2 + 1] = normalized[i * 2];
        } else {
            normalized[i] = std.ascii.toLower(digit);
        }
    }
    return normalized;
}

pub fn rgbHex(red: u8, green: u8, blue: u8) [6]u8 {
    const digits = "0123456789abcdef";
    return .{ digits[red >> 4], digits[red & 15], digits[green >> 4], digits[green & 15], digits[blue >> 4], digits[blue & 15] };
}

const Reader = struct {
    context: *core.Context,
    source: []const u8,

    fn take(r: *Reader, prefix: []const u8) bool {
        if (!std.mem.startsWith(u8, r.source, prefix)) return false;
        r.source = r.source[prefix.len..];
        return true;
    }

    fn bad(r: *Reader, scope: []const u8, message: []const u8) error{ OutOfMemory, Invalid } {
        const description = std.fmt.allocPrint(r.context.a, "{s}: {s}", .{ scope, message }) catch return error.OutOfMemory;
        return r.context.bad(description);
    }

    fn text(r: *Reader, scope: []const u8, in_metadata: bool) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        while (r.source.len != 0) {
            const byte = r.source[0];
            if (byte >= fs and byte <= us) break;
            if (byte == esc) {
                if (in_metadata and std.mem.startsWith(u8, r.source, close)) break;
                if (r.source.len < 2) return r.bad(scope, "incomplete escape");
                const decoded: u8 = switch (r.source[1]) {
                    'e' => esc,
                    'f' => fs,
                    'g' => gs,
                    'r' => rs,
                    'u' => us,
                    else => return r.bad(scope, "invalid escape"),
                };
                try out.append(r.context.a, decoded);
                r.source = r.source[2..];
            } else {
                try out.append(r.context.a, byte);
                r.source = r.source[1..];
            }
        }
        if (!std.unicode.utf8ValidateSlice(out.items)) return r.bad(scope, "invalid UTF-8 field");
        return out.items;
    }

    fn metadata(r: *Reader, scope: []const u8) !Metadata {
        var result: Metadata = .empty;
        if (!r.take(open) or r.take(close)) return result;
        while (true) {
            const key = try r.text(scope, true);
            if (!validKey(key) or !r.take(&.{us})) return r.bad(scope, "expected IR metadata key and value separator");
            var value = try r.text(scope, true);
            if (result.contains(key)) {
                return r.bad(scope, try std.fmt.allocPrint(r.context.a, "duplicate IR metadata key \"{s}\"", .{key}));
            }
            if (eq(key, "c") or eq(key, "bgc")) {
                const normalized = hex(value) orelse return r.bad(scope,
                    if (eq(key, "c")) "invalid foreground color; expected 3 or 6 hex digits" else "invalid background color; expected 3 or 6 hex digits");
                value = try r.context.a.dupe(u8, &normalized);
            }
            try result.put(r.context.a, key, value);
            if (r.take(close)) return result;
            if (r.source.len == 0) return r.bad(scope, "unterminated IR metadata block");
            if (!r.take(&.{rs})) return r.bad(scope, "expected IR metadata pair separator or closing escape");
        }
    }
};

fn validKey(key: []const u8) bool {
    if (key.len == 0 or !std.ascii.isLower(key[0])) return false;
    for (key[1..]) |byte| {
        if (!std.ascii.isLower(byte) and !std.ascii.isDigit(byte) and byte != '-' and byte != '.' and byte != '_') return false;
    }
    return true;
}

pub fn decode(context: *core.Context, input: []const u8) !StyledTable {
    var reader = Reader{ .context = context, .source = input };
    if (!reader.take(signature)) return context.bad("invalid intermediate signature");
    const a = context.a;
    var result = StyledTable{ .metadata = try reader.metadata("file") };
    var rows: std.ArrayList(core.Row) = .empty;
    var groups: std.ArrayList(Group) = .empty;
    var records: std.ArrayList(Record) = .empty;
    while (reader.take(&.{gs})) {
        const start = rows.items.len;
        const scope = try std.fmt.allocPrint(a, "group at row {d}", .{start + 1});
        try groups.append(a, .{ .start = start, .metadata = try reader.metadata(scope) });
        const header = start == 0 and reader.take("H");
        if (!header and !reader.take("B")) return reader.bad(scope, "expected H or B group marker");
        while (reader.take(&.{rs})) {
            const index = rows.items.len;
            if (header and index != start) return context.bad("IR header group must contain exactly one row");
            const row_scope = try std.fmt.allocPrint(a, "row {d}", .{index + 1});
            var record = Record{ .metadata = try reader.metadata(row_scope) };
            var cells: std.ArrayList([]const u8) = .empty;
            while (reader.take(&.{us})) {
                const column = cells.items.len;
                const cell_scope = try std.fmt.allocPrint(a, "row {d}, cell {d}", .{ index + 1, column + 1 });
                const style = try reader.metadata(cell_scope);
                if (style.count() != 0) try record.cells.put(a, column, style);
                try cells.append(a, try reader.text(cell_scope, false));
            }
            if (cells.items.len == 0) return reader.bad(row_scope, "expected at least one cell");
            if (rows.items.len != 0 and rows.items[0].len != cells.items.len) return context.bad("ragged rows");
            try rows.append(a, cells.items);
            try records.append(a, record);
            if (header) result.text.header = true;
        }
        if (rows.items.len == start) return reader.bad(scope, "expected at least one row");
    }
    if (!reader.take(&.{fs})) return context.bad("expected IR group or file terminator");
    if (reader.source.len != 0) return context.bad("trailing intermediate bytes");
    result.text.rows = rows.items;
    result.groups = groups.items;
    result.records = records.items;
    return result;
}

fn escape(a: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8) !void {
    for (text) |byte| {
        const code: u8 = switch (byte) {
            esc => 'e', fs => 'f', gs => 'g', rs => 'r', us => 'u',
            else => {
                try out.append(a, byte);
                continue;
            },
        };
        try out.appendSlice(a, &.{ esc, code });
    }
}

fn before(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

fn emit(a: std.mem.Allocator, out: *std.ArrayList(u8), metadata: Metadata) !void {
    if (metadata.count() == 0) return;
    const keys = try a.dupe([]const u8, metadata.keys());
    defer a.free(keys);
    std.mem.sort([]const u8, keys, {}, before);
    try out.appendSlice(a, open);
    for (keys, 0..) |key, index| {
        if (index > 0) try out.append(a, rs);
        try out.appendSlice(a, key);
        try out.append(a, us);
        try escape(a, out, metadata.get(key).?);
    }
    try out.appendSlice(a, close);
}

pub fn encode(context: *core.Context, table: StyledTable) ![]const u8 {
    if (!table.hasMetadata()) return context.write(table.text, "ir");
    const a = context.a;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, signature);
    try emit(a, &out, table.metadata);
    var next_group: usize = 0;
    for (table.text.rows, 0..) |row, index| {
        const group = if (next_group < table.groups.len and table.groups[next_group].start == index)
            table.groups[next_group]
        else
            null;
        if (index == 0 or (table.text.header and index == 1) or group != null) {
            try out.append(a, gs);
            if (group) |value| {
                try emit(a, &out, value.metadata);
                next_group += 1;
            }
            try out.append(a, if (table.text.header and index == 0) 'H' else 'B');
        }
        try out.append(a, rs);
        const record = if (index < table.records.len) table.records[index] else Record{};
        try emit(a, &out, record.metadata);
        for (row, 0..) |cell, column| {
            try out.append(a, us);
            if (record.cells.get(column)) |style| try emit(a, &out, style);
            try escape(a, &out, cell);
        }
    }
    try out.append(a, fs);
    return out.items;
}
