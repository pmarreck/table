const std = @import("std");
const ir = @import("styled_ir.zig");
const Allocator = std.mem.Allocator;
extern fn table_width_prefix([*]const u8, usize, u32) i64;

fn prefix(text: []const u8, width: usize) ?usize {
    if (width > std.math.maxInt(u32)) return null;
    const index = table_width_prefix(text.ptr, text.len, @intCast(width));
    return if (index < 1) null else @intCast(index);
}

pub fn paint(a: Allocator, table: ir.StyledTable, rendered: []const u8) !?[]const u8 {
    if (table.text.rows.len == 0 or !std.mem.endsWith(u8, rendered, "\n")) return null;
    var lines = std.mem.splitScalar(u8, rendered[0 .. rendered.len - 1], '\n');
    const top = lines.next() orelse return null;
    const widths = (try topWidths(a, top, table.text.rows[0].len)) orelse return null;
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, top);
    try out.append(a, '\n');
    var group: ir.Metadata = .empty;
    var group_index: usize = 0;
    for (table.text.rows, 0..) |_, index| {
        if (table.text.header and index == 1) group = .empty;
        if (group_index < table.groups.len and table.groups[group_index].start == index) {
            group = table.groups[group_index].metadata;
            group_index += 1;
        }
        const record = if (index < table.records.len) table.records[index] else ir.Record{};
        if (!try paintRow(a, &out, lines.next() orelse return null, widths, table.metadata, group, record)) return null;
        try out.append(a, '\n');
        if (table.text.header and index == 0) {
            try out.appendSlice(a, lines.next() orelse return null);
            try out.append(a, '\n');
        }
    }
    try out.appendSlice(a, lines.next() orelse return null);
    try out.append(a, '\n');
    if (lines.next() != null) return null;
    return out.items;
}

fn topWidths(a: Allocator, top: []const u8, columns: usize) !?[]const usize {
    var widths: std.ArrayList(usize) = .empty;
    var remaining = top[prefix(top, 1) orelse return null ..];
    const horizontal = remaining[0 .. prefix(remaining, 1) orelse return null];
    var width: usize = 0;
    while (remaining.len > 0) {
        const length = prefix(remaining, 1) orelse return null;
        if (std.mem.eql(u8, horizontal, remaining[0..length])) {
            width += 1;
        } else {
            if (width < 3) return null;
            try widths.append(a, width);
            width = 0;
        }
        remaining = remaining[length..];
    }
    if (width != 0 or widths.items.len != columns) return null;
    return widths.items;
}

fn paintRow(a: Allocator, out: *std.ArrayList(u8), line: []const u8, widths: []const usize, defaults: ir.Metadata, group: ir.Metadata, row: ir.Record) !bool {
    const separator = line[0 .. prefix(line, 1) orelse return false];
    try out.appendSlice(a, separator);
    var remaining = line[separator.len..];
    for (widths, 0..) |width, index| {
        const length = prefix(remaining, width) orelse return false;
        if (!std.mem.startsWith(u8, remaining[length..], separator)) return false;
        const cell = row.cells.get(index) orelse ir.Metadata{};
        const fg = cell.get("c") orelse row.metadata.get("c") orelse group.get("c") orelse defaults.get("c");
        const bg = cell.get("bgc") orelse row.metadata.get("bgc") orelse group.get("bgc") orelse defaults.get("bgc");
        if (fg) |hex| try sgr(a, out, 38, hex);
        if (bg) |hex| try sgr(a, out, 48, hex);
        try out.appendSlice(a, remaining[0..length]);
        if (fg != null or bg != null) try out.appendSlice(a, "\x1b[0m");
        try out.appendSlice(a, separator);
        remaining = remaining[length + separator.len ..];
    }
    return remaining.len == 0;
}

fn sgr(a: Allocator, out: *std.ArrayList(u8), mode: u8, hex: []const u8) !void {
    const r = std.fmt.parseInt(u8, hex[0..2], 16) catch unreachable;
    const g = std.fmt.parseInt(u8, hex[2..4], 16) catch unreachable;
    const b = std.fmt.parseInt(u8, hex[4..6], 16) catch unreachable;
    var sequence: [32]u8 = undefined;
    const bytes = std.fmt.bufPrint(&sequence, "\x1b[{d};2;{d};{d};{d}m", .{ mode, r, g, b }) catch unreachable;
    try out.appendSlice(a, bytes);
}
