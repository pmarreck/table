const std = @import("std");
const Allocator = std.mem.Allocator;
const data = @embedFile("html-entities.tsv");
const c1 = [_]u21{
    0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021,
    0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
    0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
    0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178,
};

pub const Entities = struct {
    allocator: Allocator,
    names: std.StringHashMapUnmanaged([]const u8) = .empty,

    fn populate(e: *Entities) !void {
        var lines = std.mem.tokenizeScalar(u8, data, '\n');
        while (lines.next()) |line| {
            const tab = std.mem.indexOfScalar(u8, line, '\t') orelse unreachable;
            try e.names.put(e.allocator, line[0..tab], line[tab + 1 ..]);
        }
    }

    pub fn decode(e: *Entities, input: []const u8, attribute: bool, out: *std.ArrayList(u8)) !void {
        var remaining = input;
        while (std.mem.indexOfScalar(u8, remaining, '&')) |amp| {
            try appendPlain(e.allocator, out, remaining[0..amp]);
            remaining = remaining[amp + 1 ..];
            if (numeric(remaining)) |item| {
                try appendScalar(e.allocator, out, item.code);
                remaining = remaining[item.count..];
            } else if (try e.named(remaining, attribute, out)) |length| {
                remaining = remaining[length..];
            } else {
                try out.append(e.allocator, '&');
            }
        }
        try appendPlain(e.allocator, out, remaining);
    }

    fn named(e: *Entities, input: []const u8, attribute: bool, out: *std.ArrayList(u8)) !?usize {
        var length: usize = 0;
        while (length < @min(32, input.len) and std.ascii.isAlphanumeric(input[length])) : (length += 1) {}
        if (length == 0) return null;
        if (length < input.len and input[length] == ';') length += 1;
        if (e.names.count() == 0) try e.populate();
        while (length > 0) : (length -= 1) {
            if (e.names.get(input[0..length])) |values| {
                if (attribute and input[length - 1] != ';' and length < input.len
                    and (std.ascii.isAlphanumeric(input[length]) or input[length] == '=')) return null;
                var codes = std.mem.tokenizeScalar(u8, values, ',');
                while (codes.next()) |hex| try appendScalar(e.allocator, out, std.fmt.parseInt(u21, hex, 16) catch unreachable);
                return length;
            }
        }
        return null;
    }
};

fn appendPlain(a: Allocator, out: *std.ArrayList(u8), text: []const u8) !void {
    var parts = std.mem.splitScalar(u8, text, 0);
    if (parts.next()) |first| try out.appendSlice(a, first);
    while (parts.next()) |part| {
        try out.appendSlice(a, "�");
        try out.appendSlice(a, part);
    }
}

fn appendScalar(a: Allocator, out: *std.ArrayList(u8), scalar: u21) !void {
    var bytes: [4]u8 = undefined;
    const size = std.unicode.utf8Encode(scalar, &bytes) catch return out.appendSlice(a, "�");
    try out.appendSlice(a, bytes[0..size]);
}

fn numeric(input: []const u8) ?struct { code: u21, count: usize } {
    if (input.len == 0 or input[0] != '#') return null;
    const hexadecimal = input.len > 1 and (input[1] == 'x' or input[1] == 'X');
    const base: u32 = if (hexadecimal) 16 else 10;
    const start: usize = if (hexadecimal) 2 else 1;
    var value: u32 = 0;
    var index = start;
    while (index < input.len) : (index += 1) {
        const digit = std.fmt.charToDigit(input[index], @intCast(base)) catch break;
        value = value *| base +| digit;
    }
    if (index == start) return null;
    if (index < input.len and input[index] == ';') index += 1;
    const scalar: u21 = switch (value) {
        0, 0xd800...0xdfff => 0xfffd,
        128...159 => c1[value - 128],
        else => if (value > 0x10ffff) 0xfffd else @intCast(value),
    };
    return .{ .code = scalar, .count = index };
}
