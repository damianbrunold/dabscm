//! Ports. A port object is [hdr T_PORT] [*Port]; the Port lives outside the
//! GC heap. Textual ports read and write UTF-8.
const std = @import("std");
const rt = @import("rt.zig");
const os = @import("os.zig");
const Word = rt.Word;
const Thread = rt.Thread;

const pa = std.heap.c_allocator;

pub const Kind = enum { string_in, bytes_in, file_in, stdin, generator, net_in, string_out, bytes_out, file_out, stdout, stderr, net_out };

/// An endless binary input port's source: fills buf
pub const Generator = *const fn (state: *anyopaque, buf: []u8) void;

pub const Port = struct {
    kind: Kind,
    binary: bool,
    open: bool = true,
    /// input: the bytes read so far (all of them for string ports; a file,
    /// stdin or socket port drops what was read, keeping `lookbehind`
    /// bytes, see compact)
    in: std.ArrayList(u8) = .empty,
    pos: usize = 0,
    eof: bool = false,
    /// the bytes dropped before in.items[0], and the line (1-based) and
    /// column (characters) at in.items[0], for mark and port-position
    base: u64 = 0,
    base_line: i64 = 1,
    base_col: i64 = 0,
    /// a file input port: its file is read (inflated, decoded) as needed
    src: ?*Source = null,
    /// output
    out: std.ArrayList(u8) = .empty,
    file: ?os.File = null,
    /// output column, for fresh-line
    column: usize = 0,
    /// for port-position: the file name, "{string}" for string ports
    name: []const u8 = "{string}",
    /// the name is the port's own (freed with it). A leaked name pinned
    /// much more than itself: musl's allocator places small allocations
    /// inside the slots of larger ones, so every file port kept a slot of
    /// its file buffer's size.
    name_owned: bool = false,
    /// generator ports: the source, its state, and the bytes consumed
    /// before the buffer (in)
    gen: ?Generator = null,
    gen_state: ?*anyopaque = null,
    gen_base: u64 = 0,
    /// what the port is for (chacha20-port?, secure-random-port?)
    tag: u8 = 0,
    /// socket ports: the connection
    conn: ?*@import("net.zig").Conn = null,
    /// a pipe to a child process: writes may wait (a full pipe), so they
    /// let the collector run meanwhile; failed: a write failed (the reader
    /// has ended)
    pipe: bool = false,
    failed: bool = false,
    /// guards output (threads may write to one port)
    lock: std.Io.Mutex = .init,
    /// text file output: the encoding the buffered UTF-8 is written in, a
    /// DEFLATE stream (written when the port is closed, or at exit), and
    /// for appending the offset of the next write
    enc: Encoding = .utf8,
    deflate: bool = false,
    /// a 'deflate port's compressor: the text is compressed as it is
    /// flushed (64 KB at a time), as Java's DeflaterOutputStream
    zout: ?*@import("compress.zig").EntryDeflater = null,
    offset: ?u64 = null,
    /// the first write to the file that failed (a full disk): text is lost,
    /// so every later operation that writes, and close, reports it (see
    /// prims_io.zig, checkWritten). Not for pipes, which set failed
    write_error: ?anyerror = null,
    /// UTF-16 output: the byte order mark is written
    started: bool = false,
    /// the collection epoch in which a major collection last reached the
    /// port object (see sweep); pinned: a native structure uses the port
    /// (a zip entry being written), so it stays
    seen: u32 = 0,
    pinned: bool = false,
    /// a zip entry's port: its bytes go to the zip writer (sink) whenever
    /// 64 KB are buffered and at a flush, so the entry is compressed and
    /// written piece by piece instead of held whole
    sink: ?*const fn (ctx: *anyopaque, bytes: []const u8) void = null,
    sink_ctx: ?*anyopaque = null,
    /// made since the last collection: its port object is in a nursery,
    /// which every collection copies whole, so a minor one can free it too
    young: bool = true,

    /// The number of bytes read from a generator port
    pub fn consumed(p: *const Port) u64 {
        return p.gen_base + p.pos;
    }

    pub fn isInput(p: *const Port) bool {
        return switch (p.kind) {
            .string_in, .bytes_in, .file_in, .stdin, .generator, .net_in => true,
            else => false,
        };
    }

    // --- input -------------------------------------------------------------

    /// Make sure byte pos is available; false at end of input
    fn fill(p: *Port, n: usize) bool {
        if (p.kind == .generator) {
            if (p.pos > 0 and p.pos == p.in.items.len) {
                p.gen_base += p.pos;
                p.in.clearRetainingCapacity();
                p.pos = 0;
            }
            if (p.pos + n > p.in.items.len) {
                const more = @max(64, p.pos + n - p.in.items.len);
                const buf = p.in.addManyAsSlice(pa, more) catch rt.oom();
                p.gen.?(p.gen_state.?, buf);
            }
            return true;
        }
        while (p.pos + n > p.in.items.len) {
            if (p.eof) return false;
            switch (p.kind) {
                .net_in, .stdin, .file_in => {},
                else => return false, // string ports have everything
            }
            p.compact();
            const more = switch (p.kind) {
                .net_in => blk: {
                    var buf: [8192]u8 = undefined;
                    const got = p.conn.?.portRead(&buf);
                    p.in.appendSlice(pa, buf[0..got]) catch rt.oom();
                    break :blk got > 0;
                },
                .stdin => blk: {
                    var buf: [4096]u8 = undefined;
                    const got = os.readStdin(&buf);
                    p.in.appendSlice(pa, buf[0..got]) catch rt.oom();
                    break :blk got > 0;
                },
                else => if (p.src) |src| src.readMore(&p.in) else false,
            };
            if (!more) {
                p.eof = true;
                return false;
            }
        }
        return true;
    }

    /// The bytes kept before the read position when a port drops what was
    /// read: the reader goes back a character or two (mark, reset)
    const lookbehind = 64;

    /// Drop what was read (but `lookbehind` bytes), once 64 KB were read,
    /// so a large file, stdin or socket is not held whole (the JVM streams
    /// them); the line and column at the new start are kept
    fn compact(p: *Port) void {
        if (p.pos < 65536) return;
        var drop = p.pos - lookbehind;
        // at a character's first byte, so that columns count characters
        while (drop > 0 and p.in.items[drop] & 0xc0 == 0x80) drop -= 1;
        const lc = lineCol(p.in.items[0..drop], p.base_line, p.base_col);
        p.base_line = lc.line;
        p.base_col = lc.col;
        const rest = p.in.items.len - drop;
        std.mem.copyForwards(u8, p.in.items[0..rest], p.in.items[drop..]);
        p.in.items.len = rest;
        p.base += drop;
        p.pos -= drop;
    }

    /// The read position, to go back to with reset (a few bytes at most)
    pub fn mark(p: *const Port) u64 {
        return p.base + p.pos;
    }

    pub fn reset(p: *Port, m: u64) void {
        p.pos = @intCast(m - p.base);
    }

    /// The line (1-based) and column (characters, 0-based) of the read
    /// position (port-position)
    pub fn lineColumn(p: *const Port) struct { line: i64, col: i64 } {
        const lc = lineCol(p.in.items[0..@min(p.pos, p.in.items.len)], p.base_line, p.base_col);
        return .{ .line = lc.line, .col = lc.col };
    }

    pub fn peekByte(p: *Port) ?u8 {
        if (p.pos < p.in.items.len) return p.in.items[p.pos];
        if (!p.fill(1)) return null;
        return p.in.items[p.pos];
    }

    /// What there is to read, waiting for one read at most: the bytes
    /// (consumed; valid until the next read), empty at the end
    pub fn takeSome(p: *Port) []const u8 {
        if (p.pos >= p.in.items.len and !p.fill(1)) return &.{};
        const b = p.in.items[p.pos..];
        p.pos = p.in.items.len;
        return b;
    }

    pub fn readByte(p: *Port) ?u8 {
        const b = p.peekByte() orelse return null;
        p.pos += 1;
        return b;
    }

    /// The next character and its length in bytes
    fn decode(p: *Port) ?struct { cp: u21, len: usize } {
        if (p.pos < p.in.items.len and p.in.items[p.pos] < 0x80) return .{ .cp = p.in.items[p.pos], .len = 1 };
        if (!p.fill(1)) return null;
        const b0 = p.in.items[p.pos];
        const len = std.unicode.utf8ByteSequenceLength(b0) catch 1;
        _ = p.fill(len); // as much of the sequence as there is
        const d = @import("data.zig").utf8Next(p.in.items, p.pos);
        return .{ .cp = d.cp, .len = d.len };
    }

    pub fn peekChar(p: *Port) ?u21 {
        const d = p.decode() orelse return null;
        return d.cp;
    }

    pub fn readChar(p: *Port) ?u21 {
        const d = p.decode() orelse return null;
        p.pos += d.len;
        return d.cp;
    }

    // --- output ------------------------------------------------------------

    pub fn write(p: *Port, bytes: []const u8) void {
        if (bytes.len == 0) return;
        p.lock.lockUncancelable(os.io);
        defer p.lock.unlock(os.io);
        if (std.mem.lastIndexOfScalar(u8, bytes, '\n')) |i| p.column = bytes.len - i - 1 else p.column += bytes.len;
        switch (p.kind) {
            .stdout => os.write(bytes),
            .stderr => os.writeStderr(bytes),
            else => {
                p.out.appendSlice(pa, bytes) catch rt.oom();
                if (p.kind == .file_out and p.out.items.len >= 65536) p.flushLocked();
                if (p.kind == .net_out and p.out.items.len >= 8192) p.flushLocked();
                if (p.sink != null and p.out.items.len >= 65536) p.flushLocked();
            },
        }
    }

    pub fn flush(p: *Port) void {
        p.lock.lockUncancelable(os.io);
        defer p.lock.unlock(os.io);
        p.flushLocked();
    }

    fn flushLocked(p: *Port) void {
        switch (p.kind) {
            .stdout => os.flush(),
            .file_out => if (p.file != null) {
                p.writeEncoded(p.out.items);
                p.out.clearRetainingCapacity();
            },
            .net_out => if (p.conn) |c| {
                _ = c.writeAll(p.out.items);
                p.out.clearRetainingCapacity();
            },
            .string_out, .bytes_out => if (p.sink) |f| {
                f(p.sink_ctx.?, p.out.items);
                p.out.clearRetainingCapacity();
            },
            else => {},
        }
    }

    /// The buffered UTF-8 text in the port's encoding, to its file
    fn writeEncoded(p: *Port, utf8: []const u8) void {
        if (p.enc == .utf8) return p.writeOut(utf8);
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(pa);
        if (p.enc == .utf16 and !p.started) buf.appendSlice(pa, &.{ 0xfe, 0xff }) catch rt.oom();
        p.started = true;
        encode(&buf, utf8, p.enc);
        p.writeOut(buf.items);
    }

    /// bytes to the file, compressed for a 'deflate port
    fn writeOut(p: *Port, bytes: []const u8) void {
        const z = p.zout orelse return p.writeRaw(bytes);
        const c = z.deflate(bytes, false) catch rt.oom();
        defer if (c.len > 0) pa.free(c);
        p.writeRaw(c);
    }

    fn writeRaw(p: *Port, bytes: []const u8) void {
        const f = p.file orelse return;
        if (bytes.len == 0) return;
        if (p.pipe) {
            os.blockingBegin();
            defer os.blockingEnd();
            os.writeFile(f, bytes) catch {
                p.failed = true;
            };
            return;
        }
        if (p.offset) |o| {
            os.writeFileAt(f, bytes, o) catch |e| return p.writeFailed(e);
            p.offset = o + bytes.len;
        } else os.writeFile(f, bytes) catch |e| p.writeFailed(e);
    }

    fn writeFailed(p: *Port, e: anyerror) void {
        if (p.write_error == null) p.write_error = e;
    }

    /// A DEFLATE port: the rest of its text, and the end of the stream
    /// (as Java's DeflaterOutputStream with a raw Deflater), once
    fn finishDeflate(p: *Port) void {
        if (!p.deflate) return;
        p.deflate = false;
        const z = p.zout orelse return;
        p.flushLocked();
        p.zout = null;
        defer {
            z.deinit();
            pa.destroy(z);
        }
        if (p.file == null) return;
        const c = z.deflate(&.{}, true) catch rt.oom();
        defer if (c.len > 0) pa.free(c);
        p.writeRaw(c);
    }

    pub fn close(p: *Port) void {
        if (!p.open) return;
        if (p.deflate) {
            p.lock.lockUncancelable(os.io);
            p.finishDeflate();
            p.lock.unlock(os.io);
        }
        p.flush();
        if (p.file) |f| os.closeFile(f);
        p.file = null;
        if (p.src) |src| {
            src.deinit();
            p.src = null;
        }
        p.open = false;
        // the buffers: a file input port holds the whole (inflated) file;
        // the port object itself stays (it is not collected), so without
        // this every file read kept its contents. A string output port
        // keeps its text (get-output-string)
        if (p.isInput() and p.kind != .stdin) {
            p.in.clearAndFree(pa);
            p.pos = 0;
            p.eof = true;
        }
        if (p.kind == .file_out or p.kind == .net_out) p.out.clearAndFree(pa);
    }
};

// --- encodings of text files ---------------------------------------------

pub const Encoding = enum { utf8, latin1, utf16, utf16be, utf16le };

/// An encoding name as the JVM implementation's (Encoding.java), with
/// whether it asks for a UTF-8 byte order mark
pub fn parseEncoding(name: []const u8) ?struct { enc: Encoding, bom: bool } {
    var low: [16]u8 = undefined;
    if (name.len > low.len) return null;
    const n = std.ascii.lowerString(&low, name);
    const eq = struct {
        fn f(a: []const u8, names: []const []const u8) bool {
            for (names) |x| if (std.mem.eql(u8, a, x)) return true;
            return false;
        }
    }.f;
    if (eq(n, &.{ "utf8", "utf-8" })) return .{ .enc = .utf8, .bom = false };
    if (eq(n, &.{ "utf8bom", "utf-8-bom" })) return .{ .enc = .utf8, .bom = true };
    if (eq(n, &.{ "latin-1", "iso-8859-1", "iso88591" })) return .{ .enc = .latin1, .bom = false };
    if (eq(n, &.{ "utf-16", "utf16" })) return .{ .enc = .utf16, .bom = false };
    if (eq(n, &.{ "utf-16-be", "utf-16be", "utf16-be", "utf16be" })) return .{ .enc = .utf16be, .bom = false };
    if (eq(n, &.{ "utf-16-le", "utf-16le", "utf16-le", "utf16le" })) return .{ .enc = .utf16le, .bom = false };
    return null;
}

/// UTF-8 text in enc (not utf8): Latin-1 writes ? for a character above
/// U+00FF, as Java's encoder; UTF-16 big endian unless utf16le
fn encode(out: *std.ArrayList(u8), utf8: []const u8, enc: Encoding) void {
    const data = @import("data.zig");
    var i: usize = 0;
    while (i < utf8.len) {
        const d = data.utf8Next(utf8, i);
        i += d.len;
        const cp: u32 = d.cp;
        switch (enc) {
            .latin1 => out.append(pa, if (cp <= 0xff) @intCast(cp) else '?') catch rt.oom(),
            else => {
                const le = enc == .utf16le;
                if (cp >= 0x10000) {
                    const v = cp - 0x10000;
                    unit(out, @intCast(0xd800 + (v >> 10)), le);
                    unit(out, @intCast(0xdc00 + (v & 0x3ff)), le);
                } else unit(out, @intCast(cp), le);
            },
        }
    }
}

fn unit(out: *std.ArrayList(u8), u: u16, le: bool) void {
    const b = if (le) [2]u8{ @truncate(u), @truncate(u >> 8) } else [2]u8{ @truncate(u >> 8), @truncate(u) };
    out.appendSlice(pa, &b) catch rt.oom();
}

/// The bytes of a text file in enc as UTF-8 (owned by pa): Latin-1 bytes
/// as characters, UTF-16 with its byte order mark (else big endian) for
/// utf16, unpaired surrogates as U+FFFD; utf8 without a byte order mark
/// when strip_bom (as Java's reader of a file that is not deflated)
/// line and column after the UTF-8 text b, from line and col
fn lineCol(b: []const u8, line0: i64, col0: i64) struct { line: i64, col: i64 } {
    var line = line0;
    var col = col0;
    var i: usize = 0;
    while (i < b.len) {
        const c = b[i];
        if (c == '\n') {
            line += 1;
            col = 0;
            i += 1;
        } else {
            const len = std.unicode.utf8ByteSequenceLength(c) catch 1;
            col += 1;
            i += len;
        }
    }
    return .{ .line = line, .col = col };
}

/// The text of a file in an encoding, as UTF-8, piece by piece: the bytes
/// a piece ends in that belong to the next character are kept for it
pub const Decoder = struct {
    /// null: binary (the bytes as they are)
    enc: ?Encoding,
    /// a UTF-8 byte order mark at the start is dropped
    strip_bom: bool,
    le: bool = false,
    started: bool = false,
    carry: [4]u8 = undefined,
    carry_len: usize = 0,

    pub fn decode(d: *Decoder, bytes: []const u8, final: bool, out: *std.ArrayList(u8)) void {
        const enc = d.enc orelse return out.appendSlice(pa, bytes) catch rt.oom();
        var joined: std.ArrayList(u8) = .empty;
        defer joined.deinit(pa);
        var b = bytes;
        if (d.carry_len > 0) {
            joined.appendSlice(pa, d.carry[0..d.carry_len]) catch rt.oom();
            joined.appendSlice(pa, bytes) catch rt.oom();
            b = joined.items;
            d.carry_len = 0;
        }
        if (!d.started) {
            // the byte order mark needs the first bytes
            const need: usize = switch (enc) {
                .utf8 => if (d.strip_bom) 3 else 0,
                .utf16 => 2,
                else => 0,
            };
            if (b.len < need and !final) return d.keep(b);
            d.started = true;
            d.le = enc == .utf16le;
            if (enc == .utf8 and d.strip_bom and b.len >= 3 and b[0] == 0xef and b[1] == 0xbb and b[2] == 0xbf) b = b[3..];
            if (enc == .utf16 and b.len >= 2) {
                if (b[0] == 0xfe and b[1] == 0xff) {
                    b = b[2..];
                } else if (b[0] == 0xff and b[1] == 0xfe) {
                    b = b[2..];
                    d.le = true;
                }
            }
        }
        switch (enc) {
            .utf8 => out.appendSlice(pa, b) catch rt.oom(),
            .latin1 => {
                out.ensureUnusedCapacity(pa, b.len) catch rt.oom();
                for (b) |x| appendCp(out, x);
            },
            else => {
                const le = d.le;
                var i: usize = 0;
                while (i + 1 < b.len) : (i += 2) {
                    const u: u32 = if (le) @as(u32, b[i]) | (@as(u32, b[i + 1]) << 8) else (@as(u32, b[i]) << 8) | b[i + 1];
                    if (u >= 0xd800 and u < 0xdc00) {
                        if (i + 3 < b.len) {
                            const v: u32 = if (le) @as(u32, b[i + 2]) | (@as(u32, b[i + 3]) << 8) else (@as(u32, b[i + 2]) << 8) | b[i + 3];
                            if (v >= 0xdc00 and v < 0xe000) {
                                appendCp(out, 0x10000 + ((u - 0xd800) << 10) + (v - 0xdc00));
                                i += 2;
                                continue;
                            }
                        } else if (!final) {
                            // its low surrogate may come with the next piece
                            return d.keep(b[i..]);
                        }
                    }
                    appendCp(out, if (u >= 0xd800 and u < 0xe000) 0xfffd else u);
                }
                if (i < b.len) {
                    if (final) appendCp(out, 0xfffd) else d.keep(b[i..]); // an odd last byte
                }
            },
        }
    }

    fn keep(d: *Decoder, b: []const u8) void {
        @memcpy(d.carry[0..b.len], b);
        d.carry_len = b.len;
    }
};

/// A file input port's source: the file, read 64 KB at a time, inflated
/// ('deflate) and decoded into the port's buffer as it is read
pub const Source = struct {
    file: os.File,
    buf: []u8,
    inflater: ?@import("compress.zig").Inflater = null,
    dec: Decoder,
    done: bool = false,
    /// bytes of buf read by sniff, not yet decoded
    sniffed: usize = 0,
    /// a pipe: a read may wait, letting the collector run meanwhile
    blocking: bool = false,

    /// A source reading an open file, such as a pipe from a child process
    /// (enc null: binary)
    pub fn fromFile(f: os.File, enc: ?Encoding, blocking: bool) *Source {
        const s = pa.create(Source) catch rt.oom();
        s.* = .{
            .file = f,
            .buf = pa.alloc(u8, 65536) catch rt.oom(),
            .dec = .{ .enc = enc, .strip_bom = false },
            .blocking = blocking,
        };
        return s;
    }

    fn readFile(s: *Source) usize {
        if (!s.blocking) return os.readSome(s.file, s.buf);
        os.blockingBegin();
        defer os.blockingEnd();
        return os.readSome(s.file, s.buf);
    }

    pub fn open(path: []const u8, enc: ?Encoding, strip_bom: bool, deflate: bool) ?*Source {
        const f = os.openRead(path) orelse return null;
        const s = pa.create(Source) catch rt.oom();
        s.* = .{
            .file = f,
            .buf = pa.alloc(u8, 65536) catch rt.oom(),
            .dec = .{ .enc = enc, .strip_bom = strip_bom },
        };
        if (deflate) s.inflater = @import("compress.zig").Inflater.init(true) catch rt.oom();
        return s;
    }

    /// The file's first bytes (up to 64 KB), before they are decoded: to
    /// choose the decoder (dec) by them (the XML reader)
    pub fn sniff(s: *Source) []const u8 {
        if (s.sniffed == 0 and !s.done) s.sniffed = os.readSome(s.file, s.buf);
        return s.buf[0..s.sniffed];
    }

    /// Append the next decoded bytes to in; false at the end of the file
    /// (nothing appended). Compressed data that is not valid ends the text
    /// there (the JVM raises an error at that read).
    pub fn readMore(s: *Source, in: *std.ArrayList(u8)) bool {
        const before = in.items.len;
        while (!s.done and in.items.len == before) {
            const got = if (s.sniffed > 0) s.sniffed else s.readFile();
            s.sniffed = 0;
            if (got == 0) {
                s.done = true;
                s.dec.decode(&.{}, true, in);
                break;
            }
            if (s.inflater) |*z| {
                const raw = z.inflate(s.buf[0..got]) catch blk: {
                    s.done = true;
                    break :blk &.{};
                };
                defer if (raw.len > 0) pa.free(raw);
                s.dec.decode(raw, s.done, in);
            } else s.dec.decode(s.buf[0..got], false, in);
        }
        return in.items.len > before;
    }

    pub fn deinit(s: *Source) void {
        os.closeFile(s.file);
        if (s.inflater) |*z| z.deinit();
        pa.free(s.buf);
        pa.destroy(s);
    }
};

fn appendCp(out: *std.ArrayList(u8), cp: u32) void {
    var b: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(@intCast(cp), &b) catch 0;
    out.appendSlice(pa, b[0..n]) catch rt.oom();
}

/// File output ports, flushed at exit
var file_ports: std.ArrayList(*Port) = .empty;
var file_ports_lock: std.Io.Mutex = .init;

pub fn flushAll() void {
    file_ports_lock.lockUncancelable(os.io);
    defer file_ports_lock.unlock(os.io);
    // only at exit: DEFLATE ports are finished
    for (file_ports.items) |p| {
        if (p.deflate) {
            p.lock.lockUncancelable(os.io);
            p.finishDeflate();
            p.lock.unlock(os.io);
        }
        p.flush();
    }
    stdout_port.flush();
}

var stdin_port: Port = .{ .kind = .stdin, .binary = false };
var stdout_port: Port = .{ .kind = .stdout, .binary = false };
var stderr_port: Port = .{ .kind = .stderr, .binary = false };

/// Every port wrapped (ports.wrap) (for the statistics and the collector)
var all_ports: std.ArrayList(*Port) = .empty;
var all_ports_lock: std.Io.Mutex = .init;

/// The current collection epoch: a major collection marks every port
/// object it reaches with it (rt.zig, scanObject), then sweep frees the
/// others. Ports are native memory the copying collector does not see; a
/// program that makes string ports in a loop (a server) otherwise kept
/// every one with its buffer.
pub var epoch: u32 = 1;

pub fn markSeen(p: *Port) void {
    p.seen = epoch;
}

/// After a collection (every thread stopped): the ports no object refers
/// to any more are freed, after a minor collection only those made since
/// the last one; a file output port is flushed and closed first, as at
/// exit.
pub fn sweep(major: bool) void {
    all_ports_lock.lockUncancelable(os.io);
    defer all_ports_lock.unlock(os.io);
    var kept: usize = 0;
    for (all_ports.items) |p| {
        if (p.seen == epoch or p.pinned or !(major or p.young)) {
            p.young = false;
            all_ports.items[kept] = p;
            kept += 1;
            continue;
        }
        if (p.conn) |c| {
            // a socket port: no flush (a write could block with every
            // thread stopped; the JVM drops what an unreachable stream
            // holds too); its connection is released
            p.open = false;
            c.release();
            p.conn = null;
        } else {
            // a pipe to a process, likewise: no flush (its write is a
            // blocking call, which waits for the world this collection
            // holds: the program froze)
            if (p.pipe) p.out.clearRetainingCapacity();
            p.close();
        }
        if (p.kind == .file_out) {
            file_ports_lock.lockUncancelable(os.io);
            defer file_ports_lock.unlock(os.io);
            for (file_ports.items, 0..) |q, i| if (q == p) {
                _ = file_ports.swapRemove(i);
                break;
            };
        }
        p.in.deinit(pa);
        p.out.deinit(pa);
        if (p.name_owned) pa.free(p.name);
        pa.destroy(p);
    }
    all_ports.items.len = kept;
    epoch +%= 1;
    if (epoch == 0) epoch = 1;
}

/// The number of ports and the bytes their buffers hold (allocated)
pub fn stats() struct { count: usize, bytes: usize } {
    all_ports_lock.lockUncancelable(os.io);
    defer all_ports_lock.unlock(os.io);
    var b: usize = 0;
    for (all_ports.items) |p| b += p.in.capacity + p.out.capacity;
    return .{ .count = all_ports.items.len, .bytes = b };
}

pub fn newPort(kind: Kind, binary: bool) *Port {
    const p = pa.create(Port) catch rt.oom();
    p.* = .{ .kind = kind, .binary = binary };
    return p;
}

/// The port object for p (made by newPort); reserve 2 words first. The
/// port joins the ports the collector sweeps only here, with its object: a
/// port registered before the reservation was freed when the reservation
/// collected (found with SCM_NATIVE_GC_STRESS)
pub fn wrap(t: *Thread, p: *Port) Word {
    {
        all_ports_lock.lockUncancelable(os.io);
        defer all_ports_lock.unlock(os.io);
        all_ports.append(pa, p) catch rt.oom();
    }
    if (p.kind == .file_out) {
        file_ports_lock.lockUncancelable(os.io);
        defer file_ports_lock.unlock(os.io);
        file_ports.append(pa, p) catch rt.oom();
    }
    const q = t.allocRaw(2);
    q[0] = rt.hdr(rt.T_PORT, 1);
    q[1] = @intFromPtr(p);
    return rt.tagPtr(q);
}

/// A static port object (never collected): its port is pinned, as the
/// collector does not scan static objects (see sweep)
pub fn staticWrap(p: *Port) Word {
    p.pinned = true;
    const q = rt.staticAlloc(2, false);
    q[0] = rt.hdr(rt.T_PORT, 1);
    q[1] = @intFromPtr(p);
    return rt.tagPtr(q);
}

pub fn get(w: Word) ?*Port {
    if (!rt.isObj(w, rt.T_PORT)) return null;
    return @ptrFromInt(rt.ptr(w)[1]);
}

var stdin_obj: Word = 0;
var stdout_obj: Word = 0;
var stderr_obj: Word = 0;

pub fn stdinObject() Word {
    if (stdin_obj == 0) stdin_obj = staticWrap(&stdin_port);
    return stdin_obj;
}
pub fn stdoutObject() Word {
    if (stdout_obj == 0) stdout_obj = staticWrap(&stdout_port);
    return stdout_obj;
}
pub fn stderrObject() Word {
    if (stderr_obj == 0) stderr_obj = staticWrap(&stderr_port);
    return stderr_obj;
}

/// The current port: the value of the program's *output-port* (or input,
/// error) global, else the standard one.
pub fn current(t: *Thread, which: rt.Special) *Port {
    if (t.special(which)) |w| if (get(w)) |p| return p;
    return switch (which) {
        .input_port => &stdin_port,
        .error_port => &stderr_port,
        else => &stdout_port,
    };
}
