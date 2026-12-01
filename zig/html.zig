const std = @import("std");
const core = @import("core.zig");
const ir = @import("styled_ir.zig");
const token = @import("html_tokens.zig");
const color = @import("html_color.zig");
const Entities = @import("html_entities.zig").Entities;
const eq = core.eq;
const same = std.ascii.eqlIgnoreCase;

pub fn recognizes(c: *core.Context, input: []const u8) bool {
    const without_bom = if (std.mem.startsWith(u8, input, "\xef\xbb\xbf")) input[3..] else input;
    const first = std.mem.trimStart(u8, without_bom, " \t\n\x0b\x0c\r");
    if (first.len == 0 or first[0] != '<') return false;
    var tokens = token.Tokens{ .context = c, .remaining = first };
    while (tokens.next() catch return false) |item| {
        if (item == .tag and !item.tag.closing and same(item.tag.name, "table")) return true;
    }
    return false;
}

const Parser = struct {
    context: *core.Context,
    entities: Entities,
    started: bool = false,
    ended: bool = false,
    table: ir.StyledTable = .{},
    rows: std.ArrayList(core.Row) = .empty,
    groups: std.ArrayList(ir.Group) = .empty,
    records: std.ArrayList(ir.Record) = .empty,
    row: std.ArrayList([]const u8) = .empty,
    cell: std.ArrayList(u8) = .empty,
    record: ?ir.Record = null,
    cell_open: bool = false,
    all_headings: bool = false,
    group: ir.Metadata = .empty,
    group_heading: bool = false,
    previous_group: ir.Metadata = .empty,

    fn readColors(p: *Parser, tag: token.Tag, scope: []const u8) !ir.Metadata {
        const style = tag.style orelse return .empty;
        var decoded: std.ArrayList(u8) = .empty;
        defer decoded.deinit(p.context.a);
        try p.entities.decode(style, true, &decoded);
        return color.read(p.context, decoded.items, scope);
    }

    fn endCell(p: *Parser) !void {
        if (p.cell_open) {
            try p.row.append(p.context.a, try p.cell.toOwnedSlice(p.context.a));
            p.cell_open = false;
        }
    }

    fn endRow(p: *Parser) !void {
        const record = p.record orelse return;
        try p.endCell();
        if (p.row.items.len == 0) return p.context.bad("rows must contain at least one field");
        const index = p.rows.items.len;
        if (index > 0 and p.rows.items[0].len != p.row.items.len) return p.context.bad("ragged rows");
        if (index == 0 and (p.all_headings or p.group_heading)) p.table.text.header = true;
        if (!sameColors(p.group, p.previous_group) or (index == 1 and p.table.text.header and p.group.count() != 0)) {
            try p.groups.append(p.context.a, .{ .start = index, .metadata = p.group });
        }
        p.previous_group = p.group;
        try p.rows.append(p.context.a, try p.row.toOwnedSlice(p.context.a));
        try p.records.append(p.context.a, record);
        p.record = null;
    }

    fn acceptTag(p: *Parser, tag: token.Tag) !void {
        const name = tag.name;
        const a = p.context.a;
        if (same(name, "table") and !tag.closing) {
            if (p.started) return p.context.bad("expected exactly one HTML table; found another table");
            p.table.metadata = try p.readColors(tag, "table");
            p.started = true;
        } else if (p.started and !p.ended) {
            if (same(name, "table")) {
                try p.endRow();
                p.ended = true;
            } else if (same(name, "thead") or same(name, "tbody") or same(name, "tfoot")) {
                try p.endRow();
                p.group_heading = !tag.closing and same(name, "thead");
                p.group = .empty;
                if (!tag.closing and tag.style != null) {
                    const label = if (same(name, "thead")) "thead" else if (same(name, "tbody")) "tbody" else "tfoot";
                    p.group = try p.readColors(tag, try std.fmt.allocPrint(a, "{s} at row {d}", .{ label, p.rows.items.len + 1 }));
                }
            } else if (same(name, "tr")) {
                try p.endRow();
                if (!tag.closing) {
                    p.record = ir.Record{};
                    if (tag.style != null) {
                        p.record.?.metadata = try p.readColors(tag, try std.fmt.allocPrint(a, "row {d}", .{p.rows.items.len + 1}));
                    }
                    p.all_headings = true;
                }
            } else if (same(name, "td") or same(name, "th")) {
                try p.endCell();
                if (!tag.closing) {
                    if (p.record) |*record| {
                        const column = p.row.items.len;
                        if (tag.style != null) {
                            const scope = try std.fmt.allocPrint(a, "row {d}, cell {d}", .{ p.rows.items.len + 1, column + 1 });
                            const meta = try p.readColors(tag, scope);
                            if (meta.count() != 0) try record.cells.put(a, column, meta);
                        }
                        p.cell_open = true;
                        p.all_headings = p.all_headings and same(name, "th");
                    } else return p.context.bad("HTML cell outside a row");
                }
            } else if (same(name, "br") and !tag.closing and p.cell_open) {
                try p.cell.append(a, '\n');
            }
        }
    }
};

fn sameColors(left: ir.Metadata, right: ir.Metadata) bool {
    return eq(left.get("c") orelse "", right.get("c") orelse "")
        and eq(left.get("bgc") orelse "", right.get("bgc") orelse "");
}

fn normalize(a: std.mem.Allocator, input: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, input, '\r') == null) return input;
    var output: std.ArrayList(u8) = .empty;
    var index: usize = 0;
    while (index < input.len) : (index += 1) {
        if (input[index] == '\r') {
            try output.append(a, '\n');
            if (index + 1 < input.len and input[index + 1] == '\n') index += 1;
        } else try output.append(a, input[index]);
    }
    return output.items;
}

pub fn parse(c: *core.Context, input: []const u8) !ir.StyledTable {
    if (!std.unicode.utf8ValidateSlice(input)) return c.bad("input is not UTF-8");
    var parser = Parser{ .context = c, .entities = .{ .allocator = c.a } };
    var tokens = token.Tokens{ .context = c, .remaining = try normalize(c.a, input) };
    while (try tokens.next()) |item| {
        switch (item) {
            .tag => |tag| try parser.acceptTag(tag),
            .text => |text| if (parser.cell_open) try parser.entities.decode(text, false, &parser.cell),
        }
    }
    if (!parser.started) return c.bad("expected an HTML table");
    if (!parser.ended) return c.bad("missing closing HTML table tag");
    parser.table.text.rows = parser.rows.items;
    parser.table.groups = parser.groups.items;
    parser.table.records = parser.records.items;
    return parser.table;
}

fn openTag(a: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8, style: ir.Metadata) !void {
    try out.append(a, '<');
    try out.appendSlice(a, name);
    const fg = style.get("c");
    const bg = style.get("bgc");
    if (fg != null or bg != null) {
        try out.appendSlice(a, " style=\"");
        if (fg) |hex| try out.appendSlice(a, try std.fmt.allocPrint(a, "color:#{s};", .{hex}));
        if (bg) |hex| try out.appendSlice(a, try std.fmt.allocPrint(a, "background-color:#{s};", .{hex}));
        try out.append(a, '"');
    }
    try out.append(a, '>');
}

pub fn write(c: *core.Context, styled: ir.StyledTable) ![]const u8 {
    const a = c.a;
    var out: std.ArrayList(u8) = .empty;
    try openTag(a, &out, "table", styled.metadata);
    try out.append(a, '\n');
    var group_element: ?[]const u8 = null;
    var group_index: usize = 0;
    for (styled.text.rows, 0..) |row, index| {
        const heading = index == 0 and styled.text.header;
        const group = if (group_index < styled.groups.len and styled.groups[group_index].start == index) styled.groups[group_index] else null;
        if (index == 0 or (index == 1 and styled.text.header) or group != null) {
            if (group_element) |name| try out.appendSlice(a, try std.fmt.allocPrint(a, "  </{s}>\n", .{name}));
            const name = if (heading) "thead" else "tbody";
            try out.appendSlice(a, "  ");
            try openTag(a, &out, name, if (group) |value| value.metadata else .empty);
            try out.append(a, '\n');
            group_element = name;
            if (group != null) group_index += 1;
        }
        const record = if (index < styled.records.len) styled.records[index] else ir.Record{};
        try out.appendSlice(a, "    ");
        try openTag(a, &out, "tr", record.metadata);
        const name = if (heading) "th" else "td";
        for (row, 0..) |cell, column| {
            try openTag(a, &out, name, record.cells.get(column) orelse .empty);
            for (cell) |byte| switch (byte) {
                '&' => try out.appendSlice(a, "&amp;"),
                '<' => try out.appendSlice(a, "&lt;"),
                '>' => try out.appendSlice(a, "&gt;"),
                '\n' => try out.appendSlice(a, "<br>"),
                '\r' => try out.appendSlice(a, "&#13;"),
                0 => return c.bad("HTML cannot represent a NUL in a cell"),
                else => try out.append(a, byte),
            };
            try out.appendSlice(a, if (heading) "</th>" else "</td>");
        }
        try out.appendSlice(a, "</tr>\n");
    }
    if (group_element) |name| try out.appendSlice(a, try std.fmt.allocPrint(a, "  </{s}>\n", .{name}));
    try out.appendSlice(a, "</table>\n");
    return out.items;
}
