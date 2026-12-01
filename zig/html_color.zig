const std = @import("std");
const core = @import("core.zig");
const ir = @import("styled_ir.zig");
const trim = std.mem.trim;
const spaces = " \t\n\r\x0c";
const named = @embedFile("css-colors.tsv");

pub fn read(c: *core.Context, input: []const u8, scope: []const u8) !ir.Metadata {
    var output: ir.Metadata = .empty;
    var declaration: std.ArrayList(u8) = .empty;
    defer declaration.deinit(c.a);
    var priority = [2]bool{ false, false };
    var quote: ?u8 = null;
    var depth: usize = 0;
    var i: usize = 0;
    while (i < input.len) {
        const byte = input[i];
        if (byte == '\\') {
            const end = @min(i + 2, input.len);
            try declaration.appendSlice(c.a, input[i..end]);
            i = end;
        } else if (quote == null and std.mem.startsWith(u8, input[i..], "/*")) {
            i = if (std.mem.indexOfPos(u8, input, i + 2, "*/")) |end| end + 2 else input.len;
        } else {
            if (quote) |mark| {
                if (byte == mark) quote = null;
            } else switch (byte) {
                '"', '\'' => quote = byte,
                '(' => depth += 1,
                ')' => depth -|= 1,
                else => {},
            }
            if (byte == ';' and depth == 0 and quote == null) {
                try apply(c, declaration.items, scope, &priority, &output);
                declaration.clearRetainingCapacity();
            } else try declaration.append(c.a, byte);
            i += 1;
        }
    }
    try apply(c, declaration.items, scope, &priority, &output);
    return output;
}

fn apply(c: *core.Context, declaration: []const u8, scope: []const u8, priority: *[2]bool, metadata: *ir.Metadata) !void {
    const colon = std.mem.indexOfScalar(u8, declaration, ':') orelse declaration.len;
    const property = trim(u8, declaration[0..colon], spaces);
    const foreground = std.ascii.eqlIgnoreCase(property, "color");
    if (!foreground and !std.ascii.eqlIgnoreCase(property, "background-color")) return;
    const channel: usize = if (foreground) 0 else 1;
    const name = if (foreground) "color" else "background-color";
    var value = if (colon < declaration.len) trim(u8, declaration[colon + 1 ..], spaces) else "";
    var important = false;
    if (std.mem.lastIndexOfScalar(u8, value, '!')) |mark| {
        important = std.ascii.eqlIgnoreCase(trim(u8, value[mark + 1 ..], spaces), "important");
        if (important) value = trim(u8, value[0..mark], spaces);
    }
    const rgb = literal(value) orelse return c.bad(try std.fmt.allocPrint(c.a,
        "{s}: invalid or unsupported {s}; expected an opaque CSS color", .{ scope, name }));
    if (important or !priority[channel]) {
        try metadata.put(c.a, if (foreground) "c" else "bgc", try c.a.dupe(u8, &rgb));
        priority[channel] = important;
    }
}

fn literal(value: []const u8) ?[6]u8 {
    if (value.len == 0) return null;
    if (value[0] == '#') {
        const hex = value[1..];
        if (hex.len == 4 and std.ascii.toLower(hex[3]) == 'f') return ir.hex(hex[0..3]);
        if (hex.len == 8 and std.ascii.eqlIgnoreCase(hex[6..], "ff")) return ir.hex(hex[0..6]);
        return ir.hex(hex);
    }
    if (std.mem.indexOfScalar(u8, value, '(')) |mark| {
        if (value[value.len - 1] != ')' or (!std.ascii.eqlIgnoreCase(value[0..mark], "rgb")
            and !std.ascii.eqlIgnoreCase(value[0..mark], "rgba"))) return null;
        return rgbFunction(value[mark + 1 .. value.len - 1]);
    }
    var lines = std.mem.tokenizeScalar(u8, named, '\n');
    while (lines.next()) |line| {
        const end = std.mem.indexOfScalar(u8, line, '\t') orelse unreachable;
        if (std.ascii.eqlIgnoreCase(value, line[0..end])) return ir.hex(line[end + 1 ..]);
    }
    return null;
}

fn rgbFunction(input: []const u8) ?[6]u8 {
    var parts: [3][]const u8 = undefined;
    var alpha: ?[]const u8 = null;
    if (std.mem.indexOfScalar(u8, input, ',') != null) {
        var values = std.mem.splitScalar(u8, input, ',');
        for (&parts) |*part| part.* = trim(u8, values.next() orelse return null, spaces);
        alpha = if (values.next()) |opacity| trim(u8, opacity, spaces) else null;
        if (values.next() != null) return null;
    } else {
        const slash = std.mem.indexOfScalar(u8, input, '/');
        if (slash) |end| alpha = trim(u8, input[end + 1 ..], spaces);
        var values = std.mem.tokenizeAny(u8, input[0 .. slash orelse input.len], spaces);
        for (&parts) |*part| part.* = values.next() orelse return null;
        if (values.next() != null) return null;
    }
    if (alpha) |opacity| {
        if ((number(opacity, 1) orelse return null) < 1) return null;
    }
    var rgb: [3]u8 = undefined;
    for (parts, &rgb) |part, *channel| {
        const n = number(part, 255) orelse return null;
        channel.* = @intFromFloat(@round(std.math.clamp(n, 0, 255)));
    }
    return ir.rgbHex(rgb[0], rgb[1], rgb[2]);
}

fn number(value: []const u8, scale: f64) ?f64 {
    if (value.len == 0) return null;
    const percent = value[value.len - 1] == '%';
    const text = if (percent) value[0 .. value.len - 1] else value;
    for (text) |byte| {
        if (!std.ascii.isDigit(byte) and byte != '.' and byte != '+' and byte != '-' and byte != 'e' and byte != 'E') return null;
    }
    const result = std.fmt.parseFloat(f64, text) catch return null;
    if (!std.math.isFinite(result)) return null;
    return if (percent) result * scale / 100 else result;
}
