const std = @import("std");
const core = @import("core.zig");
const ir = @import("styled_ir.zig");
const eq = core.eq;
const Color = [6]u8;
const Colors = struct { c: ?Color = null, bgc: ?Color = null };
const Event = struct { offset: usize, colors: Colors };
const bad_escape = "unsupported terminal escape";

const State = struct {
    colors: Colors = .{},
    reverse: bool = false,

    fn apply(s: *State, c: *core.Context, control: []const u8) error{Invalid}!void {
        var parameters = std.mem.splitScalar(u8, control, ';');
        while (parameters.next()) |parameter| {
            const colon = std.mem.indexOfScalar(u8, parameter, ':');
            const number = parameter[0 .. colon orelse parameter.len];
            const code = if (number.len == 0) 0 else std.fmt.parseInt(u16, number, 10) catch continue;
            if (code == 38 or code == 48 or code == 58) {
                const invalid = switch (code) {
                    38 => "invalid ANSI foreground color",
                    48 => "invalid ANSI background color",
                    else => "invalid ANSI underline color",
                };
                const rgb = value: {
                    if (colon) |mark| break :value extended(parameter[mark + 1 ..]) orelse return c.bad(invalid);
                    const mode = parameters.next() orelse return c.bad(invalid);
                    if (std.mem.indexOfScalar(u8, mode, ':') != null) break :value extended(mode) orelse return c.bad(invalid);
                    if (eq(mode, "5")) break :value palette(byte(parameters.next()) orelse return c.bad(invalid));
                    if (!eq(mode, "2")) return c.bad(invalid);
                    const red = byte(parameters.next()) orelse return c.bad(invalid);
                    const green = byte(parameters.next()) orelse return c.bad(invalid);
                    const blue = byte(parameters.next()) orelse return c.bad(invalid);
                    break :value ir.rgbHex(red, green, blue);
                };
                if (code == 38) s.colors.c = rgb else if (code == 48) s.colors.bgc = rgb;
            } else if (colon == null) switch (code) {
                0 => s.* = .{},
                7 => s.reverse = true,
                27 => s.reverse = false,
                30...37 => s.colors.c = palette(@intCast(code - 30)),
                39 => s.colors.c = null,
                40...47 => s.colors.bgc = palette(@intCast(code - 40)),
                49 => s.colors.bgc = null,
                90...97 => s.colors.c = palette(@intCast(code - 82)),
                100...107 => s.colors.bgc = palette(@intCast(code - 92)),
                else => {},
            };
        }
    }
};

fn byte(text: ?[]const u8) ?u8 {
    return std.fmt.parseInt(u8, text orelse return null, 10) catch null;
}

fn extended(input: []const u8) ?Color {
    var it = std.mem.splitScalar(u8, input, ':');
    const mode = it.next() orelse return null;
    var values: [4][]const u8 = undefined;
    var count: usize = 0;
    while (it.next()) |part| {
        if (count == values.len) return null;
        values[count] = part;
        count += 1;
    }
    if (eq(mode, "5") and count == 1) return palette(byte(values[0]) orelse return null);
    if (!eq(mode, "2")) return null;
    const start: usize = if (count == 4 and (values[0].len == 0 or eq(values[0], "0"))) 1 else 0;
    if (count != start + 3) return null;
    return ir.rgbHex(byte(values[start]) orelse return null, byte(values[start + 1]) orelse return null, byte(values[start + 2]) orelse return null);
}

fn palette(index: u8) Color {
    const base = [_]Color{ "000000".*, "800000".*, "008000".*, "808000".*, "000080".*, "800080".*, "008080".*, "c0c0c0".*,
        "808080".*, "ff0000".*, "00ff00".*, "ffff00".*, "0000ff".*, "ff00ff".*, "00ffff".*, "ffffff".* };
    if (index < 16) return base[index];
    if (index < 232) {
        const level = [_]u8{ 0, 95, 135, 175, 215, 255 };
        const n = index - 16;
        return ir.rgbHex(level[n / 36], level[n / 6 % 6], level[n % 6]);
    }
    const gray = 8 + 10 * (index - 232);
    return ir.rgbHex(gray, gray, gray);
}

pub const Scanned = struct {
    text: []const u8,
    events: []const Event,

    pub fn scan(c: *core.Context, input: []const u8, ansi: bool) !Scanned {
        if (std.mem.indexOfScalar(u8, input, 27) == null) return .{ .text = input, .events = &.{} };
        var out: std.ArrayList(u8) = .empty;
        var events: std.ArrayList(Event) = .empty;
        var state: State = .{};
        var previous: Colors = .{};
        var spans = std.mem.splitScalar(u8, input, 27);
        try out.appendSlice(c.a, spans.next() orelse "");
        while (spans.next()) |part| {
            if (!ansi or part.len == 0 or part[0] != '[') return c.bad(bad_escape);
            var end: usize = 1;
            while (end < part.len and end <= 128) : (end += 1) {
                const b = part[end];
                if (!std.ascii.isDigit(b) and b != ';' and b != ':') break;
            }
            if (end >= part.len or part[end] != 'm') return c.bad(bad_escape);
            try state.apply(c, part[1..end]);
            const colors = if (state.reverse) Colors{ .c = state.colors.bgc, .bgc = state.colors.c } else state.colors;
            if (!std.meta.eql(colors, previous)) {
                const event = Event{ .offset = out.items.len, .colors = colors };
                if (events.items.len > 0 and events.items[events.items.len - 1].offset == event.offset) {
                    events.items[events.items.len - 1] = event;
                } else try events.append(c.a, event);
                previous = colors;
            }
            try out.appendSlice(c.a, part[end + 1 ..]);
        }
        return .{ .text = out.items, .events = events.items };
    }

    pub fn metadata(s: Scanned, a: std.mem.Allocator, field: []const u8, mixed: *bool) !ir.Metadata {
        if (s.events.len == 0) return .empty;
        const trimmed = std.mem.trim(u8, field, " ");
        const visible = if (trimmed.len == 0) field else trimmed;
        const start = @intFromPtr(visible.ptr) - @intFromPtr(s.text.ptr);
        var low: usize = 0;
        var high: usize = s.events.len;
        while (low < high) {
            const center = low + (high - low) / 2;
            if (s.events[center].offset <= start) low = center + 1 else high = center;
        }
        const color = if (low == 0) Colors{} else s.events[low - 1].colors;
        for (s.events[low..]) |event| {
            if (event.offset >= start + visible.len) break;
            if (!std.meta.eql(color, event.colors)) {
                mixed.* = true;
                break;
            }
        }
        var result: ir.Metadata = .empty;
        if (color.c) |hex| try result.put(a, "c", try a.dupe(u8, &hex));
        if (color.bgc) |hex| try result.put(a, "bgc", try a.dupe(u8, &hex));
        return result;
    }
};
