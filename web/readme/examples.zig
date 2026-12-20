// The renderer and randomz come from the same lockfile as the bundled CLI.
// All buffers are owned by one worker. A new call invalidates the last result.
const std = @import("std");
const example = @import("zig/example.zig");
const random = @import("randomz");

var scratch: [512 * 1024]u8 = undefined;
var input: [80]u8 = undefined;
var output: []const u8 = "";

export fn seed_ptr() [*]u8 {
    return &input;
}

export fn table_ptr() [*]const u8 {
    return output.ptr;
}

export fn table_len() usize {
    return output.len;
}

// @big_o {"function":"examples::fill","id":"example_bytes","n":"requested bytes","work":"bytes filled","model":"O(n)"}
fn fill(ctx: ?*anyopaque, out: [*]u8, count: usize) callconv(.c) c_int {
    return random.randomz_drbg_fill(@ptrCast(@alignCast(ctx.?)), out, count);
}

// @big_o {"function":"examples::generate","id":"example_table","n":"seed bytes","m":"generated TSV bytes","work":"bytes parsed or written","model":"O(n+m)"}
export fn generate(len: usize, pairs: u32) i32 {
    output = "";
    if (len > input.len or pairs == 0) return -1;
    const seed = example.seed(input[0..len]) catch return -1;
    var arena = std.heap.FixedBufferAllocator.init(&scratch);
    const allocator = arena.allocator();
    const rows = example.generate(allocator, seed, ".") catch return -2;
    var text: std.ArrayList(u8) = .empty;
    for (rows) |row| {
        for (row, 0..) |cell, i| {
            if (i != 0) text.append(allocator, '\t') catch return -2;
            text.appendSlice(allocator, cell) catch return -2;
        }
        text.append(allocator, '\n') catch return -2;
    }
    // A separate stream selects an ordered pair without consuming any of
    // the CLI's draws. Preserve every bit of the user's seed for the table.
    var selection = seed;
    selection[0] ^= 0x80;
    var state: random.Drbg = undefined;
    if (random.randomz_drbg_init(&state, &selection) != 0) return -2;
    var index: i64 = undefined;
    if (random.randomz_range(fill, &state, 0, pairs - 1, &index) != 0) return -2;
    output = text.items;
    return @intCast(index);
}
