//! A file the extension imports: splitting text at spaces
const std = @import("std");

pub fn split(text: []const u8, out: [][]const u8) usize {
    var n: usize = 0;
    var it = std.mem.tokenizeScalar(u8, text, ' ');
    while (it.next()) |w| {
        if (n == out.len) break;
        out[n] = w;
        n += 1;
    }
    return n;
}
