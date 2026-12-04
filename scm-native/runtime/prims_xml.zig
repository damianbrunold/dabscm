//! Primitives: the forward-only XML reader of (scm xml), with the event
//! stream of the JVM and .NET implementations (DTDs not processed,
//! external entities off): elements (an empty element gives a start and an
//! end), text (one event per run of character data: references and CDATA
//! sections merged), comments and processing instructions. The XML
//! declaration, a doctype and whitespace outside the root element give no
//! events; at the end of the document next returns false.
const std = @import("std");
const rt = @import("rt.zig");
const data = @import("data.zig");
const os = @import("os.zig");
const sys = @import("prims_sys.zig");
const ports = @import("ports.zig");
const P = @import("prims.zig");
const Word = rt.Word;
const Thread = rt.Thread;
const Err = P.Err;
const WN = P.WN;
const arg = P.arg;
const raise = P.raise;

const pa = std.heap.c_allocator;

const Event = enum { doc, element, end_element, text, comment, pi, doctype, end_doc };

const Attr = struct { name: []const u8, local: []const u8, value: []const u8 };

/// A byte that is a character XML 1.0 does not allow (the control
/// characters other than tab, newline and carriage return), as the JVM's
/// and .NET's parsers reject it
fn invalidChar(d: u8) bool {
    return d < 0x20 and d != '\t' and d != '\n' and d != '\r';
}

const Reader = struct {
    /// the text (UTF-8): all of it for a string or bytevector; for a file
    /// what was read from src and not yet dropped (at an event's start), as
    /// the JVM's StAX parser over a stream: a large file is not held whole
    in: std.ArrayList(u8),
    src: ?*ports.Source = null,
    /// the row and column of in.items[0] (after the dropped text)
    base_row: usize = 1,
    base_col: usize = 1,
    /// the current event's names (in may move or drop the text they are
    /// in); the open elements' names in stack are allocated each
    ev: std.heap.ArenaAllocator = .init(pa),
    pos: usize = 0,
    event: Event = .doc,
    name: []const u8 = "", // qualified
    local: []const u8 = "",
    text: std.ArrayList(u8) = .empty,
    attrs: std.ArrayList(Attr) = .empty,
    stack: std.ArrayList([]const u8) = .empty,
    /// an empty element's end is the next event
    pending_end: bool = false,
    root_done: bool = false,
    root_seen: bool = false,
    finished: bool = false,
    err: []const u8 = "",

    fn fail(r: *Reader, comptime fmt: []const u8, args: anytype) error{Xml} {
        // the position as the JVM's StAX parser reports it: [row,col], 1-based
        var row = r.base_row;
        var col = r.base_col;
        rowCol(r.in.items[0..@min(r.pos, r.in.items.len)], &row, &col);
        const m = std.fmt.allocPrint(pa, fmt, args) catch rt.oom();
        r.err = std.fmt.allocPrint(pa, "ParseError at [row,col]:[{d},{d}]\nMessage: {s}", .{ row, col, m }) catch rt.oom();
        return error.Xml;
    }

    /// More text from the file; false at its end (or for a string)
    fn more(r: *Reader) bool {
        const src = r.src orelse return false;
        return src.readMore(&r.in);
    }

    /// At an event's start: drop the text read, once 64 KB were read
    fn compact(r: *Reader) void {
        if (r.src == null or r.pos < 65536) return;
        rowCol(r.in.items[0..r.pos], &r.base_row, &r.base_col);
        const rest = r.in.items.len - r.pos;
        std.mem.copyForwards(u8, r.in.items[0..rest], r.in.items[r.pos..]);
        r.in.items.len = rest;
        r.pos = 0;
    }

    /// The index of needle in the text at or after from (reading more as
    /// needed), or null
    fn find(r: *Reader, from: usize, needle: []const u8) ?usize {
        var start = from;
        while (true) {
            if (start <= r.in.items.len) if (std.mem.indexOfPos(u8, r.in.items, start, needle)) |i| return i;
            if (r.in.items.len + 1 > needle.len) start = @max(from, r.in.items.len + 1 - needle.len);
            if (!r.more()) return null;
        }
    }

    fn peek(r: *Reader) ?u8 {
        while (r.pos >= r.in.items.len) if (!r.more()) return null;
        return r.in.items[r.pos];
    }
    fn startsWith(r: *Reader, p: []const u8) bool {
        while (r.pos + p.len > r.in.items.len) if (!r.more()) break;
        return std.mem.startsWith(u8, r.in.items[@min(r.pos, r.in.items.len)..], p);
    }
    fn skipSpace(r: *Reader) void {
        while (r.peek()) |c| {
            if (c != ' ' and c != '\t' and c != '\r' and c != '\n') break;
            r.pos += 1;
        }
    }

    fn isNameChar(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_' or c == ':' or c == '-' or c == '.' or c >= 0x80;
    }

    fn readName(r: *Reader) error{Xml}![]const u8 {
        const start = r.pos;
        while (r.peek()) |c| {
            if (!isNameChar(c)) break;
            r.pos += 1;
        }
        if (r.pos == start) return r.fail("The markup in the document preceding the root element must be well-formed.", .{});
        return r.ev.allocator().dupe(u8, r.in.items[start..r.pos]) catch rt.oom();
    }

    fn localOf(q: []const u8) []const u8 {
        return if (std.mem.indexOfScalar(u8, q, ':')) |i| q[i + 1 ..] else q;
    }

    /// &...; at pos (after the &): its replacement into out
    fn reference(r: *Reader, out: *std.ArrayList(u8)) error{Xml}!void {
        const start = r.pos;
        const end = r.find(r.pos, ";") orelse return r.fail("The entity name must immediately follow the '&' in the entity reference.", .{});
        const ref = r.in.items[start..end];
        r.pos = end + 1;
        if (ref.len > 1 and ref[0] == '#') {
            const cp = (if (ref[1] == 'x') std.fmt.parseInt(u21, ref[2..], 16) else std.fmt.parseInt(u21, ref[1..], 10)) catch
                return r.fail("A decimal representation must immediately follow the \"&#\" in a character reference.", .{});
            data.appendCp(out, cp);
            return;
        }
        const rep: []const u8 = if (std.mem.eql(u8, ref, "amp")) "&" else if (std.mem.eql(u8, ref, "lt")) "<" else if (std.mem.eql(u8, ref, "gt")) ">" else if (std.mem.eql(u8, ref, "quot")) "\"" else if (std.mem.eql(u8, ref, "apos")) "'" else {
            r.pos += 1; // the JVM's parser has read one character further
            return r.fail("The entity \"{s}\" was referenced, but not declared.", .{ref});
        };
        out.appendSlice(pa, rep) catch rt.oom();
    }

    fn clearAttrs(r: *Reader) void {
        for (r.attrs.items) |a| pa.free(a.value);
        r.attrs.clearRetainingCapacity();
    }

    fn attributes(r: *Reader) error{Xml}!void {
        r.clearAttrs();
        while (true) {
            r.skipSpace();
            const c = r.peek() orelse return r.fail("XML document structures must start and end within the same entity.", .{});
            if (c == '>' or c == '/') return;
            const n = try r.readName();
            r.skipSpace();
            if (r.peek() != '=') return r.fail("Attribute name \"{s}\" associated with an element type \"{s}\" must be followed by the ' = ' character.", .{ n, r.name });
            r.pos += 1;
            r.skipSpace();
            const q = r.peek() orelse return r.fail("XML document structures must start and end within the same entity.", .{});
            if (q != '"' and q != '\'') return r.fail("Open quote is expected for attribute \"{s}\" associated with an  element type  \"{s}\".", .{ n, r.name });
            r.pos += 1;
            var v: std.ArrayList(u8) = .empty;
            errdefer v.deinit(pa);
            while (true) {
                const d = r.peek() orelse return r.fail("XML document structures must start and end within the same entity.", .{});
                r.pos += 1;
                if (d == q) break;
                if (d == '&') {
                    try r.reference(&v);
                } else if (d == '<') {
                    return r.fail("The value of attribute \"{s}\" associated with an element type \"{s}\" must not contain the '<' character.", .{ n, r.name });
                } else if (invalidChar(d)) {
                    r.pos -= 1;
                    return r.fail("An invalid XML character (Unicode: 0x{x}) was found in the value of attribute \"{s}\" and element is \"{s}\".", .{ d, n, r.name });
                } else v.append(pa, if (d == '\t' or d == '\n' or d == '\r') ' ' else d) catch rt.oom();
            }
            r.attrs.append(pa, .{ .name = n, .local = localOf(n), .value = v.toOwnedSlice(pa) catch rt.oom() }) catch rt.oom();
        }
    }

    /// Advance to the next event; false after the end of the document
    fn next(r: *Reader) error{Xml}!bool {
        if (r.finished) return false;
        if (r.pending_end) {
            r.pending_end = false;
            r.event = .end_element;
            if (r.stack.pop()) |n| pa.free(n);
            if (r.stack.items.len == 0) r.root_done = true;
            return true;
        }
        r.compact();
        _ = r.ev.reset(.retain_capacity);
        while (true) {
            const outside = r.stack.items.len == 0;
            if (outside) r.skipSpace();
            const c = r.peek() orelse {
                if (!outside) return r.fail("XML document structures must start and end within the same entity.", .{});
                if (!r.root_seen) return r.fail("Premature end of file.", .{});
                r.finished = true;
                r.event = .end_doc;
                r.name = "";
                return false;
            };
            if (c == '<') {
                if (r.startsWith("<?")) {
                    r.pos += 2;
                    const target = try r.readName();
                    const end = r.find(r.pos, "?>") orelse return r.fail("XML document structures must start and end within the same entity.", .{});
                    r.pos = end + 2;
                    if (std.ascii.eqlIgnoreCase(target, "xml")) continue; // the declaration
                    r.event = .pi;
                    r.name = "";
                    return true;
                }
                if (r.startsWith("<!--")) {
                    const end = r.find(r.pos + 4, "-->") orelse return r.fail("XML document structures must start and end within the same entity.", .{});
                    r.text.clearRetainingCapacity();
                    r.text.appendSlice(pa, r.in.items[r.pos + 4 .. end]) catch rt.oom();
                    r.pos = end + 3;
                    r.event = .comment;
                    r.name = "";
                    return true;
                }
                if (r.startsWith("<![CDATA[")) {
                    if (outside) return r.fail("The markup in the document following the root element must be well-formed.", .{});
                    return r.charData();
                }
                if (r.startsWith("<!DOCTYPE")) {
                    // skipped, with its internal subset (DTDs are not processed)
                    var depth: usize = 0;
                    while (r.peek()) |d| {
                        r.pos += 1;
                        if (d == '[') depth += 1;
                        if (d == ']' and depth > 0) depth -= 1;
                        if (d == '>' and depth == 0) break;
                    }
                    continue;
                }
                if (r.startsWith("</")) {
                    r.pos += 2;
                    const name_start = r.pos;
                    const n = try r.readName();
                    r.skipSpace();
                    if (r.peek() != '>') return r.fail("The end-tag for element type \"{s}\" must end with a '>' delimiter.", .{n});
                    if (r.stack.items.len == 0) return r.fail("The markup in the document following the root element must be well-formed.", .{});
                    const open = r.stack.items[r.stack.items.len - 1];
                    if (!std.mem.eql(u8, open, n)) {
                        r.pos = name_start; // where the JVM's parser reports it
                        return r.fail("The element type \"{s}\" must be terminated by the matching end-tag \"</{s}>\".", .{ open, open });
                    }
                    r.pos += 1;
                    if (r.stack.pop()) |o| pa.free(o);
                    if (r.stack.items.len == 0) r.root_done = true;
                    r.event = .end_element;
                    r.name = n;
                    r.local = localOf(n);
                    return true;
                }
                // a start tag
                if (r.root_done) return r.fail("The markup in the document following the root element must be well-formed.", .{});
                r.pos += 1;
                const n = try r.readName();
                r.name = n;
                r.local = localOf(n);
                try r.attributes();
                if (r.startsWith("/>")) {
                    r.pos += 2;
                    r.pending_end = true;
                } else r.pos += 1;
                r.stack.append(pa, pa.dupe(u8, n) catch rt.oom()) catch rt.oom();
                r.root_seen = true;
                r.event = .element;
                return true;
            }
            if (outside) return r.fail("Content is not allowed in {s}.", .{if (r.root_done) "trailing section" else "prolog"});
            return r.charData();
        }
    }

    /// One text event: character data, references and CDATA sections up to
    /// the next other markup
    fn charData(r: *Reader) error{Xml}!bool {
        r.text.clearRetainingCapacity();
        while (r.peek()) |d| {
            if (d == '&') {
                r.pos += 1;
                try r.reference(&r.text);
            } else if (d == '<') {
                if (!r.startsWith("<![CDATA[")) break;
                const end = r.find(r.pos + 9, "]]>") orelse return r.fail("The CDATA section must end with \"]]>\".", .{});
                r.text.appendSlice(pa, r.in.items[r.pos + 9 .. end]) catch rt.oom();
                r.pos = end + 3;
            } else {
                if (invalidChar(d)) return r.fail("An invalid XML character (Unicode: 0x{x}) was found in the element content of the document.", .{d});
                r.text.append(pa, d) catch rt.oom();
                r.pos += 1;
            }
        }
        r.event = .text;
        r.name = "";
        return true;
    }

    /// getElementText: the text of the current (start) element, leaving the
    /// reader on its end
    fn elementText(r: *Reader) error{Xml}![]const u8 {
        if (r.event != .element) return r.fail("parser must be on START_ELEMENT to read next text", .{});
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(pa);
        while (true) {
            if (!try r.next()) return r.fail("unexpected end of document when reading element text content", .{});
            switch (r.event) {
                .text => out.appendSlice(pa, r.text.items) catch rt.oom(),
                .comment, .pi => {},
                .end_element => return out.items,
                .element => return r.fail("elementGetText() function expects text only elment but START_ELEMENT was encountered.", .{}),
                else => return r.fail("Unexpected event type {d}", .{@intFromEnum(r.event)}),
            }
        }
    }
};

/// row and col (as the JVM's StAX parser counts them) after the text b
fn rowCol(b: []const u8, row: *usize, col: *usize) void {
    for (b) |c| {
        if (c == '\n') {
            row.* += 1;
            col.* = 1;
        } else if (c & 0xC0 != 0x80) col.* += 1;
    }
}

/// The XML declaration's encoding among those decode knows: Latin-1
fn declaresLatin1(head0: []const u8) bool {
    const head = head0[0..@min(head0.len, 200)];
    if (!std.mem.startsWith(u8, head, "<?xml")) return false;
    const e = std.mem.indexOf(u8, head, "encoding=") orelse return false;
    const rest = head[e + 9 ..];
    if (rest.len <= 1) return false;
    const q = rest[0];
    const end = std.mem.indexOfScalarPos(u8, rest, 1, q) orelse return false;
    const enc = rest[1..end];
    return std.ascii.eqlIgnoreCase(enc, "ISO-8859-1") or std.ascii.eqlIgnoreCase(enc, "latin1") or std.ascii.eqlIgnoreCase(enc, "windows-1252") or std.ascii.eqlIgnoreCase(enc, "US-ASCII");
}

/// The text decoded to UTF-8 by the XML declaration's encoding (UTF-8,
/// ISO-8859-1 and UTF-16 with a byte order mark)
fn decode(bytes: []const u8) []const u8 {
    if (bytes.len >= 3 and std.mem.eql(u8, bytes[0..3], "\xEF\xBB\xBF")) return bytes[3..];
    if (bytes.len >= 2 and (std.mem.eql(u8, bytes[0..2], "\xFF\xFE") or std.mem.eql(u8, bytes[0..2], "\xFE\xFF"))) {
        const le = bytes[0] == 0xFF;
        var out: std.ArrayList(u8) = .empty;
        var i: usize = 2;
        while (i + 1 < bytes.len) : (i += 2) {
            var u: u21 = if (le) @as(u21, bytes[i]) | (@as(u21, bytes[i + 1]) << 8) else (@as(u21, bytes[i]) << 8) | bytes[i + 1];
            if (u >= 0xD800 and u <= 0xDBFF and i + 3 < bytes.len) {
                const lo: u21 = if (le) @as(u21, bytes[i + 2]) | (@as(u21, bytes[i + 3]) << 8) else (@as(u21, bytes[i + 2]) << 8) | bytes[i + 3];
                u = 0x10000 + ((u - 0xD800) << 10) + (lo -% 0xDC00);
                i += 2;
            }
            data.appendCp(&out, u);
        }
        return out.items;
    }
    if (declaresLatin1(bytes)) {
        var out: std.ArrayList(u8) = .empty;
        for (bytes) |b| data.appendCp(&out, b);
        return out.items;
    }
    return bytes;
}

/// A reader of text (owned), or of the file src
fn openReader(t: *Thread, text: []u8, src: ?*ports.Source) Word {
    const r = pa.create(Reader) catch rt.oom();
    r.* = .{ .in = .fromOwnedSlice(text), .src = src };
    return sys.wrapNativeOf(t, .xml_reader, r);
}

/// The bytes (owned) decoded (decode)
fn openDecoded(t: *Thread, bytes: []u8) Word {
    const text = decode(bytes);
    if (text.ptr == bytes.ptr and text.len == bytes.len) return openReader(t, bytes, null);
    const copy = pa.dupe(u8, text) catch rt.oom();
    if (text.len > 0 and !(@intFromPtr(text.ptr) >= @intFromPtr(bytes.ptr) and @intFromPtr(text.ptr) <= @intFromPtr(bytes.ptr) + bytes.len)) pa.free(text);
    pa.free(bytes);
    return openReader(t, copy, null);
}

/// A reader the collector found unreachable
pub fn freeReader(o: *anyopaque) void {
    const r: *Reader = @ptrCast(@alignCast(o));
    r.clearAttrs();
    r.attrs.deinit(pa);
    r.text.deinit(pa);
    for (r.stack.items) |n| pa.free(n);
    r.stack.deinit(pa);
    r.in.deinit(pa);
    if (r.src) |src| src.deinit();
    r.ev.deinit();
    pa.destroy(r);
}

fn openXmlString(t: *Thread) Err!Word {
    const text = data.toUtf8Owned(try P.stringArg(t, 0));
    return openReader(t, text, null);
}
pub const @"%open-xml-string" = WN("open-xml-string", openXmlString, 1, 1);

fn openXmlBytevector(t: *Thread) Err!Word {
    const bv = arg(t, 0);
    if (!data.isBytevector(bv)) return P.argTypeError(t);
    return openDecoded(t, pa.dupe(u8, data.bvBytes(bv)) catch rt.oom());
}
pub const @"%open-xml-bytevector" = WN("open-xml-bytevector", openXmlBytevector, 1, 1);

fn openXmlFile(t: *Thread) Err!Word {
    const name = data.toUtf8(try P.stringArg(t, 0));
    if (!os.fileExists(name)) return raise(t, std.fmt.allocPrint(pa, "open-xml-file {s}: file not found", .{name}) catch rt.oom(), &.{});
    // read as it is parsed, decoded by its first bytes as decode does
    const src = ports.Source.open(name, null, false, false) orelse return raise(t, std.fmt.allocPrint(pa, "open-xml-file {s}: io error", .{name}) catch rt.oom(), &.{});
    const head = src.sniff();
    if (head.len >= 3 and std.mem.eql(u8, head[0..3], "\xEF\xBB\xBF")) {
        src.dec = .{ .enc = .utf8, .strip_bom = true };
    } else if (head.len >= 2 and (std.mem.eql(u8, head[0..2], "\xFF\xFE") or std.mem.eql(u8, head[0..2], "\xFE\xFF"))) {
        src.dec = .{ .enc = .utf16, .strip_bom = false };
    } else if (declaresLatin1(head)) {
        src.dec = .{ .enc = .latin1, .strip_bom = false };
    }
    return openReader(t, pa.alloc(u8, 0) catch rt.oom(), src);
}
pub const @"%open-xml-file" = WN("open-xml-file", openXmlFile, 1, 1);

fn readerArg(t: *Thread) Err!*Reader {
    const p = sys.nativeOf(arg(t, 0), .xml_reader) orelse return P.argTypeError(t);
    return @ptrCast(@alignCast(p));
}

/// the message as the JVM formats it: the Java exception message, written
/// as a symbol (|...|)
fn xmlError(t: *Thread, who: []const u8, r: *Reader) Err {
    return raise(t, std.fmt.allocPrint(pa, "{s}|{s}|", .{ who, r.err }) catch rt.oom(), &.{});
}

fn xmlRead(t: *Thread) Err!Word {
    const r = try readerArg(t);
    return rt.boolean(r.next() catch return xmlError(t, "xml-read failed ", r));
}
pub const @"%xml-read" = WN("xml-read", xmlRead, 1, 1);

fn xmlReadTo(t: *Thread) Err!Word {
    const r = try readerArg(t);
    const n = arg(t, 1);
    const name = if (data.isSymbol(n)) data.symbolName(n) else data.toUtf8(try P.stringArg(t, 1));
    while (r.next() catch return xmlError(t, "xml-read-to failed: ", r)) {
        if (r.event == .element and (std.mem.eql(u8, r.local, name) or std.mem.eql(u8, r.name, name))) return rt.TRUE;
    }
    return rt.FALSE;
}
pub const @"%xml-read-to" = WN("xml-read-to", xmlReadTo, 2, 2);

fn xmlNodeType(t: *Thread) Err!Word {
    const r = try readerArg(t);
    return switch (r.event) {
        .element => data.intern("element"),
        .end_element => data.intern("end-element"),
        .text => data.intern("text"),
        .comment => data.intern("comment"),
        .pi => data.intern("pi"),
        .doc, .doctype, .end_doc => rt.FALSE,
    };
}
pub const @"%xml-node-type" = WN("xml-node-type", xmlNodeType, 1, 1);

fn str(t: *Thread, s: []const u8) Word {
    t.reserve(data.stringWords(s.len, true));
    return data.heapStringUtf8(t, s);
}

fn xmlName(t: *Thread) Err!Word {
    const r = try readerArg(t);
    if (r.event == .element or r.event == .end_element) return str(t, r.name);
    return str(t, "");
}
pub const @"%xml-name" = WN("xml-name", xmlName, 1, 1);

fn xmlValue(t: *Thread) Err!Word {
    const r = try readerArg(t);
    if (r.event == .text) return str(t, r.text.items);
    const text = r.elementText() catch return xmlError(t, "xml-value failed: ", r);
    defer pa.free(text);
    return str(t, text);
}
pub const @"%xml-value" = WN("xml-value", xmlValue, 1, 1);

fn xmlAttribute(t: *Thread) Err!Word {
    const r = try readerArg(t);
    const n = arg(t, 1);
    const name = if (data.isSymbol(n)) data.symbolName(n) else data.toUtf8(try P.stringArg(t, 1));
    if (r.event != .element) return rt.FALSE;
    for (r.attrs.items) |a| if (std.mem.eql(u8, a.local, name) or std.mem.eql(u8, a.name, name)) return str(t, a.value);
    return rt.FALSE;
}
pub const @"%xml-attribute" = WN("xml-attribute", xmlAttribute, 2, 2);

fn isNamespaceDecl(name: []const u8) bool {
    return std.mem.eql(u8, name, "xmlns") or std.mem.startsWith(u8, name, "xmlns:");
}

/// (xml-attributes reader): ((name . value) ...), the namespace declarations
/// first, then the others, each in document order (as the JVM's StAX)
fn xmlAttributes(t: *Thread) Err!Word {
    const r = try readerArg(t);
    if (r.event != .element) return rt.NIL;
    var total: usize = 0;
    for (r.attrs.items) |a| total += data.stringWords(a.name.len, true) + data.stringWords(a.value.len, true) + 6;
    t.reserve(total);
    var l = rt.NIL;
    // built from the end: the others, then the declarations in front
    inline for (.{ false, true }) |decls| {
        var i = r.attrs.items.len;
        while (i > 0) {
            i -= 1;
            const a = r.attrs.items[i];
            if (isNamespaceDecl(a.name) == decls)
                l = t.cons(t.cons(data.heapStringUtf8(t, a.name), data.heapStringUtf8(t, a.value)), l);
        }
    }
    return l;
}
pub const @"%xml-attributes" = WN("xml-attributes", xmlAttributes, 1, 1);

fn closeXml(t: *Thread) Err!Word {
    _ = try readerArg(t);
    return rt.UNSPEC;
}
pub const @"%close-xml" = WN("close-xml", closeXml, 1, 1);
