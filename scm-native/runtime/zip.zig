//! Zip archives: reading (central directory, stored and deflated entries,
//! zip64 sizes and offsets) and writing. A deflated entry has its CRC and
//! sizes in a data descriptor after its data, as with Java's
//! ZipOutputStream, so an entry written through a port is compressed piece
//! by piece and an archive with a file goes to the file as it is written.
const std = @import("std");
const compress = @import("compress.zig");
const os = @import("os.zig");

const pa = std.heap.c_allocator;

pub const Error = error{ BadZip, OutOfMemory, BadData, NotFound, WriteFailed };

fn u16At(b: []const u8, i: usize) u16 {
    return std.mem.readInt(u16, b[i..][0..2], .little);
}
fn u32At(b: []const u8, i: usize) u32 {
    return std.mem.readInt(u32, b[i..][0..4], .little);
}
fn u64At(b: []const u8, i: usize) u64 {
    return std.mem.readInt(u64, b[i..][0..8], .little);
}

// --- reading --------------------------------------------------------------------------

pub const Entry = struct {
    name: []const u8,
    method: u16,
    csize: u64,
    usize: u64,
    offset: u64, // of the local header
};

/// A zip archive read from its file, as Java's ZipFile: the central
/// directory is read when it is opened, an entry when it is asked for, so
/// a large archive is not held whole
pub const Reader = struct {
    file: os.File,
    entries: []Entry,
    /// the entries' names
    names: []u8,

    pub fn find(r: *const Reader, name: []const u8) ?*const Entry {
        for (r.entries) |*e| if (std.mem.eql(u8, e.name, name)) return e;
        return null;
    }

    /// The offset of e's data
    fn dataStart(r: *const Reader, e: *const Entry) Error!u64 {
        var h: [30]u8 = undefined;
        if ((os.readAt(r.file, &h, e.offset) orelse 0) != 30 or u32At(&h, 0) != 0x04034b50) return error.BadZip;
        return e.offset + 30 + u16At(&h, 26) + u16At(&h, 28);
    }

    /// The uncompressed contents of e
    pub fn read(r: *const Reader, e: *const Entry) Error![]u8 {
        const start = try r.dataStart(e);
        const raw = pa.alloc(u8, @intCast(e.csize)) catch return error.OutOfMemory;
        if ((os.readAt(r.file, raw, start) orelse 0) != raw.len) {
            pa.free(raw);
            return error.BadZip;
        }
        switch (e.method) {
            0 => return raw,
            8 => {
                defer pa.free(raw);
                return compress.decompress(raw, .raw) catch |err| switch (err) {
                    error.OutOfMemory => error.OutOfMemory,
                    error.BadData => error.BadData,
                };
            },
            else => {
                pa.free(raw);
                return error.BadData;
            },
        }
    }

    /// Pass the uncompressed contents of e to sink piece by piece (64 KB
    /// of the file at a time); sink returns false to stop
    pub fn stream(r: *const Reader, e: *const Entry, ctx: anytype, comptime sink: fn (@TypeOf(ctx), []const u8) bool) Error!void {
        if (e.method != 0 and e.method != 8) return error.BadData;
        var pos = try r.dataStart(e);
        var left = e.csize;
        var z: ?compress.Inflater = if (e.method == 8) compress.Inflater.init(true) catch return error.OutOfMemory else null;
        defer if (z) |*d| d.deinit();
        var buf: [65536]u8 = undefined;
        while (left > 0) {
            const want: usize = @intCast(@min(left, buf.len));
            if ((os.readAt(r.file, buf[0..want], pos) orelse 0) != want) return error.BadZip;
            pos += want;
            left -= want;
            if (z) |*d| {
                const out = try d.inflate(buf[0..want]);
                defer if (out.len > 0) pa.free(out);
                if (out.len > 0 and !sink(ctx, out)) return;
                if (d.ended) return;
            } else if (!sink(ctx, buf[0..want])) return;
        }
    }

    pub fn close(r: *Reader) void {
        os.closeFile(r.file);
        pa.free(r.entries);
        pa.free(r.names);
    }
};

/// Open the zip archive f (closed on an error)
pub fn open(f: os.File) Error!Reader {
    errdefer os.closeFile(f);
    const size = os.fileLength(f) orelse return error.BadZip;
    if (size < 22) return error.BadZip;
    // the end of central directory record, at most 64 KiB of comment before
    // the end, and the zip64 locator before it
    const tail_len: usize = @intCast(@min(size, 22 + 65535 + 20));
    const tail = pa.alloc(u8, tail_len) catch return error.OutOfMemory;
    defer pa.free(tail);
    const tail_off = size - tail_len;
    if ((os.readAt(f, tail, tail_off) orelse 0) != tail_len) return error.BadZip;
    var i = tail_len - 22;
    const stop = if (tail_len > 22 + 65535) tail_len - 22 - 65535 else 0;
    while (true) : (i -= 1) {
        if (u32At(tail, i) == 0x06054b50) break;
        if (i == stop) return error.BadZip;
    }
    var count: u64 = u16At(tail, i + 10);
    var cd_size: u64 = u32At(tail, i + 12);
    var cd_off: u64 = u32At(tail, i + 16);
    // zip64: the locator before the record points at the zip64 record
    if (i >= 20 and u32At(tail, i - 20) == 0x07064b50) {
        const z = u64At(tail, i - 20 + 8);
        var rec: [56]u8 = undefined;
        if (z + 56 <= size and (os.readAt(f, &rec, z) orelse 0) == 56 and u32At(&rec, 0) == 0x06064b50) {
            count = u64At(&rec, 32);
            cd_size = u64At(&rec, 40);
            cd_off = u64At(&rec, 48);
        }
    }
    if (cd_off + cd_size > size) return error.BadZip;
    const bytes = pa.alloc(u8, @intCast(cd_size)) catch return error.OutOfMemory;
    defer pa.free(bytes);
    if ((os.readAt(f, bytes, cd_off) orelse 0) != bytes.len) return error.BadZip;
    var entries: std.ArrayList(Entry) = .empty;
    errdefer entries.deinit(pa);
    var names: std.ArrayList(u8) = .empty;
    errdefer names.deinit(pa);
    var name_at: std.ArrayList(usize) = .empty; // each entry's name in names
    defer name_at.deinit(pa);
    var p: usize = 0;
    var n: u64 = 0;
    while (n < count) : (n += 1) {
        if (p + 46 > bytes.len or u32At(bytes, p) != 0x02014b50) return error.BadZip;
        const name_len = u16At(bytes, p + 28);
        const extra_len = u16At(bytes, p + 30);
        const comment_len = u16At(bytes, p + 32);
        if (p + 46 + name_len + extra_len > bytes.len) return error.BadZip;
        var e = Entry{
            .name = "", // in names, below
            .method = u16At(bytes, p + 10),
            .csize = u32At(bytes, p + 20),
            .usize = u32At(bytes, p + 24),
            .offset = u32At(bytes, p + 42),
        };
        name_at.append(pa, names.items.len) catch return error.OutOfMemory;
        names.appendSlice(pa, bytes[p + 46 .. p + 46 + name_len]) catch return error.OutOfMemory;
        // zip64 extended information: the fields that are 0xFFFFFFFF, in order
        var x = p + 46 + name_len;
        const xend = x + extra_len;
        while (x + 4 <= xend) {
            const id = u16At(bytes, x);
            const len = u16At(bytes, x + 2);
            if (id == 1) {
                var q = x + 4;
                if (e.usize == 0xFFFFFFFF and q + 8 <= x + 4 + len) {
                    e.usize = u64At(bytes, q);
                    q += 8;
                }
                if (e.csize == 0xFFFFFFFF and q + 8 <= x + 4 + len) {
                    e.csize = u64At(bytes, q);
                    q += 8;
                }
                if (e.offset == 0xFFFFFFFF and q + 8 <= x + 4 + len) e.offset = u64At(bytes, q);
            }
            x += 4 + len;
        }
        entries.append(pa, e) catch return error.OutOfMemory;
        p += 46 + name_len + extra_len + comment_len;
    }
    const all = names.toOwnedSlice(pa) catch return error.OutOfMemory;
    for (entries.items, name_at.items, 0..) |*e, at, k| {
        const end = if (k + 1 < name_at.items.len) name_at.items[k + 1] else all.len;
        e.name = all[at..end];
    }
    return .{ .file = f, .entries = entries.toOwnedSlice(pa) catch return error.OutOfMemory, .names = all };
}

// --- writing --------------------------------------------------------------------------

const Central = struct {
    name: []const u8,
    method: u16,
    time: u16,
    date: u16,
    crc: u32,
    csize: u64,
    usize: u64,
    offset: u64,
    /// the modification time in an extra field, for times MS-DOS dates
    /// cannot hold (as Java's ZipOutputStream)
    ext: Ext,
    /// a Unix file mode: the entry is made by Unix, the mode in the high
    /// 16 bits of its external attributes (none: made by MS-DOS, as Java)
    mode: ?u16 = null,
};

pub const Writer = struct {
    /// the bytes not yet written to the file (all of them without a file)
    out: std.ArrayList(u8) = .empty,
    central: std.ArrayList(Central) = .empty,
    /// the archive's file, and how many bytes of it are written
    file: ?os.File = null,
    written: u64 = 0,
    /// the entry being written piece by piece (begin, feed, end)
    stream: ?Stream = null,

    const Stream = struct {
        name: []const u8, // owned
        ms: i64,
        offset: u64,
        deflater: compress.EntryDeflater,
        crc: u32 = 0,
        usize: u64 = 0,
        csize: u64 = 0,
    };

    /// The offset of the next byte of the archive
    fn pos(w: *const Writer) u64 {
        return w.written + w.out.items.len;
    }

    /// Write the buffered bytes to the file, if there is one
    fn spill(w: *Writer) Error!void {
        const f = w.file orelse return;
        if (w.out.items.len == 0) return;
        if (!os.writeFile(f, w.out.items)) return error.WriteFailed;
        w.written += w.out.items.len;
        w.out.clearRetainingCapacity();
    }

    fn put16(w: *Writer, v: u16) Error!void {
        var b: [2]u8 = undefined;
        std.mem.writeInt(u16, &b, v, .little);
        w.out.appendSlice(pa, &b) catch return error.OutOfMemory;
    }
    fn put32(w: *Writer, v: u32) Error!void {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, v, .little);
        w.out.appendSlice(pa, &b) catch return error.OutOfMemory;
    }

    /// The local file header; a deflated entry has its CRC and sizes in a
    /// data descriptor after the data (flag 8), as Java's ZipOutputStream
    fn localHeader(w: *Writer, name: []const u8, ms: i64, method: u16, crc: u32, csize: u64, size: u64) Error!void {
        const dt = dosTime(ms);
        const deflated = method == 8;
        try w.put32(0x04034b50);
        try w.put16(version(method));
        try w.put16(if (deflated) 0x0808 else 0x0800);
        try w.put16(method);
        try w.put16(dt[0]);
        try w.put16(dt[1]);
        try w.put32(if (deflated) 0 else crc);
        try w.put32(if (deflated) 0 else @intCast(csize));
        try w.put32(if (deflated) 0 else @intCast(size));
        try w.put16(@intCast(name.len));
        try w.put16(extFor(ms, dt).len());
        w.out.appendSlice(pa, name) catch return error.OutOfMemory;
        try w.extraTime(extFor(ms, dt));
    }

    fn dataDescriptor(w: *Writer, crc: u32, csize: u64, size: u64) Error!void {
        try w.put32(0x08074b50);
        try w.put32(crc);
        try w.put32(@intCast(csize));
        try w.put32(@intCast(size));
    }

    fn addCentral(w: *Writer, name: []const u8, ms: i64, method: u16, crc: u32, csize: u64, size: u64, offset: u64) Error!void {
        const dt = dosTime(ms);
        w.central.append(pa, .{
            .name = pa.dupe(u8, name) catch return error.OutOfMemory,
            .method = method,
            .time = dt[0],
            .date = dt[1],
            .crc = crc,
            .csize = csize,
            .usize = size,
            .offset = offset,
            .ext = extFor(ms, dt),
        }) catch return error.OutOfMemory;
    }

    /// Add an entry: ms is its modification time (local time, as the JVM's
    /// ZipEntry.setTime); method 0 stores, 8 deflates
    pub fn add(w: *Writer, name: []const u8, contents: []const u8, ms: i64, method: u16) Error!void {
        const crc = compress.crc32(contents);
        const packed_bytes = if (method == 8) compress.compressEntry(contents) catch return error.OutOfMemory else contents;
        defer if (method == 8 and packed_bytes.len > 0) pa.free(packed_bytes);
        const offset = w.pos();
        try w.localHeader(name, ms, method, crc, packed_bytes.len, contents.len);
        w.out.appendSlice(pa, packed_bytes) catch return error.OutOfMemory;
        if (method == 8) try w.dataDescriptor(crc, packed_bytes.len, contents.len);
        try w.addCentral(name, ms, method, crc, packed_bytes.len, contents.len, offset);
        try w.spill();
    }

    /// Add the file f as an entry, read 64 KB at a time (as the JVM's
    /// zip-add-file-entry): deflated piece by piece, or stored after a
    /// first pass for its CRC and size
    pub fn addFile(w: *Writer, name: []const u8, f: os.File, ms: i64, method: u16) Error!void {
        var buf: [65536]u8 = undefined;
        if (method == 8) {
            try w.begin(name, ms);
            var at: u64 = 0;
            while (true) {
                const n = os.readAt(f, &buf, at) orelse return error.BadData;
                if (n == 0) break;
                try w.feed(buf[0..n]);
                at += n;
                if (n < buf.len) break;
            }
            return w.end();
        }
        var crc: u32 = 0;
        var size: u64 = 0;
        while (true) {
            const n = os.readAt(f, &buf, size) orelse return error.BadData;
            if (n == 0) break;
            crc = compress.crc32Update(crc, buf[0..n]);
            size += n;
            if (n < buf.len) break;
        }
        const offset = w.pos();
        try w.localHeader(name, ms, 0, crc, size, size);
        var at: u64 = 0;
        while (at < size) {
            const want: usize = @intCast(@min(size - at, buf.len));
            if ((os.readAt(f, buf[0..want], at) orelse 0) != want) return error.BadData;
            w.out.appendSlice(pa, buf[0..want]) catch return error.OutOfMemory;
            try w.spill();
            at += want;
        }
        try w.addCentral(name, ms, 0, crc, size, size, offset);
        try w.spill();
    }

    /// Start a deflated entry whose contents come piece by piece (feed),
    /// until end
    pub fn begin(w: *Writer, name: []const u8, ms: i64) Error!void {
        const offset = w.pos();
        try w.localHeader(name, ms, 8, 0, 0, 0);
        const d = try compress.EntryDeflater.init();
        w.stream = .{
            .name = pa.dupe(u8, name) catch {
                var dd = d;
                dd.deinit();
                return error.OutOfMemory;
            },
            .ms = ms,
            .offset = offset,
            .deflater = d,
        };
        try w.spill();
    }

    /// The next piece of the entry begun
    pub fn feed(w: *Writer, bytes: []const u8) Error!void {
        if (bytes.len == 0) return;
        const st = if (w.stream) |*x| x else return;
        st.crc = compress.crc32Update(st.crc, bytes);
        st.usize += bytes.len;
        const z = try st.deflater.deflate(bytes, false);
        defer if (z.len > 0) pa.free(z);
        st.csize += z.len;
        w.out.appendSlice(pa, z) catch return error.OutOfMemory;
        try w.spill();
    }

    /// End the entry begun: the rest of its data, its data descriptor and
    /// its central directory record
    pub fn end(w: *Writer) Error!void {
        const st = if (w.stream) |*x| x else return;
        defer w.dropStream();
        const z = try st.deflater.deflate(&.{}, true);
        defer if (z.len > 0) pa.free(z);
        st.csize += z.len;
        w.out.appendSlice(pa, z) catch return error.OutOfMemory;
        try w.dataDescriptor(st.crc, st.csize, st.usize);
        try w.addCentral(st.name, st.ms, 8, st.crc, st.csize, st.usize, st.offset);
        try w.spill();
    }

    /// Free the entry begun (ended, or abandoned)
    pub fn dropStream(w: *Writer) void {
        if (w.stream) |*st| {
            st.deflater.deinit();
            pa.free(st.name);
        }
        w.stream = null;
    }

    /// Free the writer's memory (not the file)
    pub fn deinit(w: *Writer) void {
        w.dropStream();
        for (w.central.items) |c| pa.free(c.name);
        w.central.deinit(pa);
        w.out.deinit(pa);
    }

    /// the extra field of ext: an extended timestamp (0x5455) with the
    /// modification time only, or an NTFS times field (0x000a) without access
    /// and creation times
    fn extraTime(w: *Writer, ext: Ext) Error!void {
        switch (ext) {
            .none => {},
            .ut => |u| {
                try w.put16(0x5455);
                try w.put16(5);
                w.out.append(pa, 1) catch return error.OutOfMemory;
                try w.put32(u);
            },
            .ntfs => |wt| {
                try w.put16(0x000a);
                try w.put16(32);
                try w.put32(0);
                try w.put16(1);
                try w.put16(24);
                for ([_]u64{ wt, 1 << 63, 1 << 63 }) |v| {
                    var b8: [8]u8 = undefined;
                    std.mem.writeInt(u64, &b8, v, .little);
                    w.out.appendSlice(pa, &b8) catch return error.OutOfMemory;
                }
            },
        }
    }

    /// Give the entry written last a Unix file mode (zip-add-file-entry's mode)
    pub fn setLastMode(w: *Writer, mode: u16) void {
        if (w.central.items.len > 0) w.central.items[w.central.items.len - 1].mode = mode;
    }

    /// Write the central directory: the archive's bytes (with a file, they
    /// are in the file and the result is empty)
    pub fn finish(w: *Writer) Error![]const u8 {
        const cd_start = w.pos();
        for (w.central.items) |c| {
            try w.put32(0x02014b50);
            try w.put16(if (c.mode != null) 0x0300 | version(c.method) else version(c.method));
            try w.put16(version(c.method));
            try w.put16(if (c.method == 8) 0x0808 else 0x0800);
            try w.put16(c.method);
            try w.put16(c.time);
            try w.put16(c.date);
            try w.put32(c.crc);
            try w.put32(@intCast(c.csize));
            try w.put32(@intCast(c.usize));
            try w.put16(@intCast(c.name.len));
            try w.put16(c.ext.len());
            try w.put16(0);
            try w.put16(0);
            try w.put16(0);
            try w.put32(if (c.mode) |m| (@as(u32, 0x8000) | (m & 0xFFF)) << 16 else 0);
            try w.put32(@intCast(c.offset));
            w.out.appendSlice(pa, c.name) catch return error.OutOfMemory;
            try w.extraTime(c.ext);
        }
        const cd_len = w.pos() - cd_start;
        try w.put32(0x06054b50);
        try w.put16(0);
        try w.put16(0);
        try w.put16(@intCast(w.central.items.len));
        try w.put16(@intCast(w.central.items.len));
        try w.put32(@intCast(cd_len));
        try w.put32(@intCast(cd_start));
        try w.put16(0);
        try w.spill();
        return w.out.items;
    }
};

const Ext = union(enum) {
    none,
    ut: u32,
    ntfs: u64,

    fn len(e: Ext) u16 {
        return switch (e) {
            .none => 0,
            .ut => 9,
            .ntfs => 36,
        };
    }
};

/// As java.util.zip.ZipEntry.setTime and ZipOutputStream: times before 1980
/// or after 128 years from 1970 also get an extra field, an extended
/// timestamp if the seconds fit into 32 bits, else NTFS times
fn extFor(ms: i64, dt: [2]u16) Ext {
    const before_1980 = dt[1] == (1 << 5) | 1 and dt[0] == 0;
    if (!before_1980 and ms <= 128 * 365 * 24 * 60 * 60 * 1000) return .none;
    const secs = @divTrunc(ms, 1000);
    if (secs > 0x7fffffff) return .{ .ntfs = @bitCast((ms * 1000 - -11644473600000000) * 10) };
    return .{ .ut = @truncate(@as(u64, @bitCast(secs))) };
}

/// the version needed to extract (and made by), as Java's ZipOutputStream
fn version(method: u16) u16 {
    return if (method == 8) 20 else 10;
}

/// MS-DOS time and date of ms (local time); 1980-01-01 for earlier times
fn dosTime(ms: i64) [2]u16 {
    const secs = @divFloor(ms, 1000);
    const local = secs + os.localOffset(secs);
    const c = os.civilFromDays(@divFloor(local, 86400));
    if (c.year < 1980) return .{ 0, (1 << 5) | 1 };
    const in_day = @mod(local, 86400);
    const time: u16 = @intCast((@divFloor(in_day, 3600) << 11) | (@mod(@divFloor(in_day, 60), 60) << 5) | @divFloor(@mod(in_day, 60), 2));
    const date: u16 = @intCast(((c.year - 1980) << 9) | (@as(i64, c.month) << 5) | c.day);
    return .{ time, date };
}
