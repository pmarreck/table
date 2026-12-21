const std = @import("std");
const core = @import("core.zig");
const styled = @import("styled_ir.zig");
const html = @import("html.zig");
const ansi = @import("ansi_output.zig");
const eq = core.eq;
const Bytes = extern struct { data: ?[*]u8, len: usize };
const Process = extern struct { out: Bytes, err: Bytes, status: c_int };
extern fn table_read(*Bytes) c_int;
extern fn table_write(c_int, [*]const u8, usize) c_int;
extern fn table_free(?[*]u8) void;
extern fn table_about() [*:0]const u8;
extern fn table_renderer() [*:0]const u8;
extern fn table_columns() u64;
extern fn table_tty() c_int;
extern fn table_env_columns() u64;
extern fn table_process([*:0]const u8, [*:null]const ?[*:0]u8, [*]const u8, usize, c_int, *Process) c_int;
extern fn getenv([*:0]const u8) ?[*:0]const u8;
const help = "Usage: table [--from auto|csv|tsv|markdown|ir|ascii|ansi|ndjson|jsonl|html] --to csv|tsv|markdown|ir|ascii|ansi|ndjson|jsonl|html [--header|--no-header]\nInput format is detected when --from is omitted. Ambiguous input requires --from.\nAutodetection buffers stdin; explicit --from tsv retains fixed-width visual streaming.\nVisual output: --widths, --align, --overflow, --terminal-width, --color, --plain, --decimal-separator.\nNDJSON output: --ndjson or --jsonl, [--keys|--arrays], [--coerce-empty-to-null].\nNDJSON arrays use --header (default) or --no-header on input; --arrays includes available headers.\nASCII and ANSI input require --allow-lossy. Use --visual-glyphs for custom borders.\nHTML input reads one rectangular table and supports inline colors.\nIR input accepts T1 and T2. IR output uses T1 without metadata and T2 with metadata.\nHTML, IR and colored ANSI can preserve color. Color loss is reported on stderr.\n";
fn output(c: *core.Context, stream: c_int, s: []const u8) !void { if (table_write(stream, s.ptr, s.len) != 0) return c.bad("output write failed"); }
fn input(c: *core.Context) ![]const u8 {
    var bytes: Bytes = .{ .data = null, .len = 0 };
    if (table_read(&bytes) != 0) return c.bad("input read failed"); defer table_free(bytes.data);
    return c.a.dupe(u8, bytes.data.?[0..bytes.len]);
}
fn colorAllowed() bool { return getenv("NO_COLOR") == null and (if (getenv("TERM")) |term| !eq(std.mem.span(term), "dumb") else true); }
fn color() bool { return table_tty() != 0 and colorAllowed(); }
fn format(s: []const u8) bool { for ([_][]const u8{ "csv", "tsv", "markdown", "ir", "ascii", "ansi", "ndjson", "html" }) |f| { if (eq(s, f)) return true; } return false; }
fn normalized(s: []const u8) []const u8 { return if (eq(s, "jsonl")) "ndjson" else s; }
fn render(c: *core.Context, data: []const u8, inherit: bool, ascii: bool, header: bool, options: []const []const u8) ![]const u8 {
    const program = table_renderer(); var args: std.ArrayList(?[*:0]u8) = .empty;
    try args.append(c.a, try c.a.dupeSentinel(u8, std.mem.span(program), 0));
    if (!header) try args.append(c.a, try c.a.dupeSentinel(u8, "--no-header", 0));
    if (ascii) try args.append(c.a, try c.a.dupeSentinel(u8, "--ascii", 0));
    for (options) |value| try args.append(c.a, try c.a.dupeSentinel(u8, value, 0));
    try args.append(c.a, null);
    var result: Process = undefined;
    if (table_process(program, @ptrCast(args.items.ptr), data.ptr, data.len, if (inherit) 1 else 0, &result) != 0) return c.bad("cannot start renderer");
    defer { table_free(result.out.data); table_free(result.err.data); }
    if (result.status != 0) {
        if (inherit) return c.bad(try std.fmt.allocPrint(c.a, "renderer exited with exit status: {d}", .{result.status}));
        const err = if (result.err.data) |p| p[0..result.err.len] else "";
        return c.bad(try std.fmt.allocPrint(c.a, "renderer: {s}", .{std.mem.trim(u8, err, " \t\n\r")}));
    }
    return if (result.out.data) |p| c.a.dupe(u8, p[0..result.out.len]) else "";
}
fn run(c: *core.Context, args: []const []const u8) !void {
    var from: []const u8 = "auto"; var to: ?[]const u8 = null; var glyphs: ?[]const u8 = null;
    var header = true; var header_explicit = false; var allow = false; var explicit_color = false;
    var selected_color: []const u8 = "";
    var plain = false;
    var json_keys = false; var json_arrays = false; var empty_null = false; var json_warning = false;
    var opts: std.ArrayList([]const u8) = .empty; var i: usize = 0;
    while (i < args.len) {
        const raw = args[i]; i += 1; const sep = std.mem.indexOfScalar(u8, raw, '=');
        const key = if (sep) |j| raw[0..j] else raw;
        const valued = eq(key, "--from") or eq(key, "--to") or eq(key, "--visual-glyphs") or eq(key, "--widths") or eq(key, "--align") or eq(key, "--overflow") or eq(key, "--terminal-width") or eq(key, "--color") or eq(key, "--decimal-separator");
        if (valued) {
            var value: []const u8 = undefined;
            if (sep) |j| { value = raw[j + 1 ..]; }
            else { if (i == args.len) return c.bad(try std.fmt.allocPrint(c.a, "{s} requires a value", .{key})); value = args[i]; i += 1; }
            if (eq(key, "--from")) from = value
            else if (eq(key, "--to")) to = value
            else if (eq(key, "--visual-glyphs")) glyphs = value
            else { if (eq(key, "--color")) { explicit_color = true; selected_color = value; if (eq(value, "auto")) value = if (color()) "always" else "never"; } try opts.append(c.a, key); try opts.append(c.a, value); }
        } else if (sep == null and (eq(key, "--jsonl") or eq(key, "--ndjson") or eq(key, "--json"))) { to = "ndjson"; json_warning = json_warning or eq(key, "--json"); }
        else if (sep == null and eq(key, "--keys")) json_keys = true
        else if (sep == null and eq(key, "--arrays")) json_arrays = true
        else if (sep == null and eq(key, "--coerce-empty-to-null")) empty_null = true
        else if (sep == null and eq(key, "--allow-lossy")) allow = true
        else if (sep == null and eq(key, "--header")) { header = true; header_explicit = true; }
        else if (sep == null and eq(key, "--no-header")) { header = false; header_explicit = true; }
        else if (sep == null and eq(key, "--plain")) { try opts.append(c.a, key); plain = true; }
        else if (sep == null and eq(key, "--about")) { try output(c, 1, std.mem.span(table_about())); return output(c, 1, "\n"); }
        else if (sep == null and (eq(key, "--help") or eq(key, "-h"))) return output(c, 1, help)
        else return c.bad(try std.fmt.allocPrint(c.a, "unknown option: {s}", .{raw}));
    }
    if (json_warning) try output(c, 2, "table: --json emits NDJSON/JSONL, not a single JSON document; use --jsonl or --ndjson\n");
    const destination = normalized(to orelse return c.bad("--to is required"));
    if (!format(destination)) return c.bad("output formats: csv, tsv, markdown, ir, ascii, ansi, ndjson, jsonl, html");
    if (json_keys and json_arrays) return c.bad("--keys and --arrays cannot be used together");
    if (!eq(destination, "ndjson") and (json_keys or json_arrays or empty_null)) return c.bad("--keys, --arrays and --coerce-empty-to-null require NDJSON output");
    const json_mode: @import("ndjson.zig").Mode = if (json_keys) .keys else if (json_arrays) .arrays else .auto;
    from = normalized(from);
    const auto = eq(from, "auto"); var data: []const u8 = "";
    if (auto) { data = try input(c); from = try c.detect(data, glyphs); }
    if (!format(from)) return c.bad("input formats: auto, csv, tsv, markdown, ir, ascii, ansi, ndjson, jsonl, html");
    if (header_explicit and !eq(from, "csv") and !eq(from, "tsv") and !eq(from, "ndjson")) return c.bad("--header and --no-header apply only to CSV, TSV or NDJSON array input");
    const vis = eq(destination, "ascii") or eq(destination, "ansi"); const vin = eq(from, "ascii") or eq(from, "ansi");
    if (vin and !allow) return c.bad("visual input is lossy; pass --allow-lossy to accept padding removal and possible prior clipping");
    if (!vin and (allow or glyphs != null)) return c.bad("--allow-lossy and --visual-glyphs require visual input");
    if (!vis and opts.items.len > 0) return c.bad("display options require ASCII or ANSI output");
    if (vis and !explicit_color) { try opts.append(c.a, "--color"); try opts.append(c.a, if (color()) "always" else "never"); }
    var explicit_width = false; for (opts.items) |o| { if (eq(o, "--terminal-width")) explicit_width = true; }
    if (vis and !eq(from, "tsv") and !explicit_width) {
        const columns = table_env_columns();
        const width = if (columns > 0 and columns <= 10000) columns else table_columns();
        if (width > 0) { try opts.append(c.a, "--terminal-width"); try opts.append(c.a, try std.fmt.allocPrint(c.a, "{d}", .{width})); }
    }
    if (eq(from, "tsv") and vis and !auto) {
        try output(c, 2, "table: visual output may clip, pad, or sanitize cell contents\n");
        _ = try render(c, "", true, eq(destination, "ascii"), header, opts.items); return;
    }
    if (!auto) data = try input(c);
    const value = try c.parseStyled(from, data, header, glyphs);
    const table = value.text;
    const has_colors = value.hasColors();
    var preserved = eq(destination, "ir") or eq(destination, "html");
    const out = if (vis) blk: {
        try output(c, 2, "table: visual output may clip, pad, or sanitize cell contents\n");
        const paint = has_colors and eq(destination, "ansi") and !plain and (eq(selected_color, "always") or ((!explicit_color or eq(selected_color, "auto")) and colorAllowed()));
        if (paint) try opts.appendSlice(c.a, &.{ "--color", "never" });
        const rendered = try render(c, try c.writeDelimited(table, false, true), false, eq(destination, "ascii"), table.header, opts.items);
        if (paint) {
            if (try ansi.paint(c.a, value, rendered)) |colored| {
                preserved = true;
                break :blk colored;
            }
        }
        break :blk rendered;
    } else if (eq(destination, "ir")) try styled.encode(c, value)
        else if (eq(destination, "html")) try html.write(c, value)
        else if (eq(destination, "ndjson")) try @import("ndjson.zig").write(c, table, json_mode, empty_null)
        else try c.write(table, destination);
    if (has_colors and !preserved) try output(c, 2, "table: color data was discarded\n");
    if (value.mixed_colors) try output(c, 2, "table: mixed ANSI cell colors were approximated using the first visible color\n");
    try output(c, 1, out);
}
export fn table_main(argc: c_int, argv: [*]const [*:0]const u8) c_int {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator); defer arena.deinit();
    var c: core.Context = .{ .a = arena.allocator() };
    var args: std.ArrayList([]const u8) = .empty;
    var i: usize = 1; while (i < @as(usize, @intCast(argc))) : (i += 1) { args.append(c.a, std.mem.span(argv[i])) catch return 1; }
    run(&c, args.items) catch {
        _ = table_write(2, "table: ", 7); _ = table_write(2, c.message.ptr, c.message.len); _ = table_write(2, "\n", 1); return 1;
    };
    return 0;
}
