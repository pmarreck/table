const std = @import("std");
const core = @import("core.zig");

pub const Tag = struct { name: []const u8, closing: bool, style: ?[]const u8 };
pub const Token = union(enum) { text: []const u8, tag: Tag };
const malformed = "malformed HTML tag or attribute";

pub const Tokens = struct {
    context: *core.Context,
    remaining: []const u8,

    pub fn next(t: *Tokens) error{Invalid}!?Token {
        var templates: usize = 0;
        while (t.remaining.len > 0) {
            var index: usize = 0;
            while (std.mem.indexOfScalarPos(u8, t.remaining, index, '<')) |mark| {
                if (startsMarkup(t.remaining[mark + 1 ..])) {
                    index = mark;
                    break;
                }
                index = mark + 1;
            } else {
                index = t.remaining.len;
            }
            if (index > 0) {
                const text = t.remaining[0..index];
                t.remaining = t.remaining[index..];
                if (templates == 0) return .{ .text = text };
                continue;
            }
            if (std.mem.startsWith(u8, t.remaining, "<!--")) {
                const end = std.mem.indexOfPos(u8, t.remaining, 4, "-->") orelse return t.context.bad("unterminated HTML comment");
                t.remaining = t.remaining[end + 3 ..];
            } else if (t.remaining[1] == '!' or t.remaining[1] == '?') {
                const end = std.mem.indexOfScalar(u8, t.remaining, '>') orelse return t.context.bad("unterminated HTML declaration");
                t.remaining = t.remaining[end + 1 ..];
            } else {
                const item = try t.tag();
                if (std.ascii.eqlIgnoreCase(item.name, "template")) {
                    if (item.closing) templates -|= 1 else templates += 1;
                } else if (!item.closing and raw(item.name)) {
                    const content = try t.skip(item.name);
                    if (templates == 0 and std.ascii.eqlIgnoreCase(item.name, "textarea")) {
                        return .{ .text = if (content.len > 0 and content[0] == '\n') content[1..] else content };
                    }
                } else if (templates == 0) return .{ .tag = item };
            }
        }
        return if (templates == 0) null else t.context.bad("unterminated ignored HTML element");
    }

    fn skip(t: *Tokens, name: []const u8) error{Invalid}![]const u8 {
        var index: usize = 0;
        while (std.mem.indexOfPos(u8, t.remaining, index, "</")) |mark| {
            const after = t.remaining[mark + 2 ..];
            if (after.len > name.len and std.ascii.eqlIgnoreCase(after[0..name.len], name) and endName(after[name.len])) {
                const content = t.remaining[0..mark];
                t.remaining = t.remaining[mark..];
                _ = try t.tag();
                return content;
            }
            index = mark + 2;
        }
        return t.context.bad("unterminated ignored HTML element");
    }

    fn tag(t: *Tokens) error{Invalid}!Tag {
        t.remaining = t.remaining[1..];
        const closing = t.take("/");
        const name = t.prefix(endName);
        var style: ?[]const u8 = null;
        while (t.remaining.len > 0) {
            t.space();
            if (t.take(">") or t.take("/>")) return .{ .name = name, .closing = closing, .style = style };
            const key = t.prefix(endAttribute);
            if (key.len == 0) return t.context.bad(malformed);
            t.space();
            var value: []const u8 = "";
            if (t.take("=")) {
                t.space();
                if (t.remaining.len == 0) return t.context.bad(malformed);
                const quotation = t.remaining[0];
                if (quotation == '"' or quotation == '\'') {
                    const end = std.mem.indexOfScalarPos(u8, t.remaining, 1, quotation) orelse return t.context.bad(malformed);
                    value = t.remaining[1..end];
                    t.remaining = t.remaining[end + 1 ..];
                } else {
                    value = t.prefix(endValue);
                }
            }
            if (style == null and std.ascii.eqlIgnoreCase(key, "style")) style = value;
        }
        return t.context.bad(malformed);
    }

    fn prefix(t: *Tokens, stop: fn (u8) bool) []const u8 {
        var length: usize = 0;
        while (length < t.remaining.len and !stop(t.remaining[length])) : (length += 1) {}
        const result = t.remaining[0..length];
        t.remaining = t.remaining[length..];
        return result;
    }

    fn space(t: *Tokens) void {
        t.remaining = std.mem.trimStart(u8, t.remaining, " \t\n\r\x0c\x0b");
    }

    fn take(t: *Tokens, head: []const u8) bool {
        if (!std.mem.startsWith(u8, t.remaining, head)) return false;
        t.remaining = t.remaining[head.len..];
        return true;
    }
};

fn endName(byte: u8) bool { return std.ascii.isWhitespace(byte) or byte == '/' or byte == '>'; }
fn endAttribute(byte: u8) bool { return endName(byte) or byte == '='; }
fn endValue(byte: u8) bool { return std.ascii.isWhitespace(byte) or byte == '>'; }

fn startsMarkup(after: []const u8) bool {
    if (after.len == 0) return false;
    return after[0] == '!' or after[0] == '?' or std.ascii.isAlphabetic(after[0])
        or (after[0] == '/' and after.len > 1 and std.ascii.isAlphabetic(after[1]));
}

fn raw(name: []const u8) bool {
    for ([_][]const u8{ "script", "style", "title", "textarea", "iframe", "xmp", "noembed", "noframes" }) |tag| {
        if (std.ascii.eqlIgnoreCase(tag, name)) return true;
    }
    return false;
}
