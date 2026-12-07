//! A native extension for ext-test.scm (scmc --native): primitives that
//! take and make fixnums, strings and lists, a file of the extension's own
//! (text/words.zig), and a blocking call while another thread collects.
const std = @import("std");
const scm = @import("root").ext;
const words = @import("text/words.zig");

fn twice(t: *scm.Thread) scm.Err!scm.Word {
    return scm.fix(2 * try scm.intArg(t, "ext-twice", 0));
}
pub const @"%%ext-twice" = scm.WN("ext-twice", twice, 1, 1);

fn greet(t: *scm.Thread) scm.Err!scm.Word {
    const name = scm.toUtf8(try scm.stringArg(t, 0));
    var buf: [256]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, "hello, {s}!", .{name}) catch return scm.raise(t, "ext-greet: name too long", &.{});
    t.reserve(scm.stringWords(s.len));
    return scm.string(t, s);
}
pub const @"%%ext-greet" = scm.WN("ext-greet", greet, 1, 1);

/// (%ext-words string): the words of string, a list of strings
fn splitWords(t: *scm.Thread) scm.Err!scm.Word {
    const text = scm.toUtf8(try scm.stringArg(t, 0));
    var parts: [64][]const u8 = undefined;
    const n = words.split(text, &parts);
    var need = scm.listWords(n);
    for (parts[0..n]) |p| need += scm.stringWords(p.len);
    t.reserve(need);
    var items: [64]scm.Word = undefined;
    for (parts[0..n], 0..) |p, i| items[i] = scm.string(t, p);
    return scm.list(t, items[0..n]);
}
pub const @"%%ext-words" = scm.WN("ext-words", splitWords, 1, 1);

/// (%ext-wait ms): waits as a blocking call; #t
fn wait(t: *scm.Thread) scm.Err!scm.Word {
    const ms: u64 = @intCast(@max(0, try scm.intArg(t, "ext-wait", 0)));
    scm.blockingBegin(t);
    defer scm.blockingEnd(t);
    scm.sleepMs(ms);
    return scm.TRUE;
}
pub const @"%%ext-wait" = scm.WN("ext-wait", wait, 1, 1);

/// (%ext-tag? x): #t for the symbol ext-tag (scm.intern)
fn isTag(t: *scm.Thread) scm.Err!scm.Word {
    return scm.boolean(scm.arg(t, 0) == scm.intern("ext-tag"));
}
pub const @"%%ext-tag?" = scm.WN("ext-tag?", isTag, 1, 1);
