//! The datum reader (read). It parses into a temporary tree outside the GC
//! heap, then reserves the words the datum needs and builds it, so that a
//! collection never sees half-built data.
const std = @import("std");
const rt = @import("rt.zig");
const data = @import("data.zig");
const num = @import("num.zig");
const chars = @import("chars.zig");
const ports = @import("ports.zig");
const Word = rt.Word;
const Thread = rt.Thread;

const pa = std.heap.c_allocator;

// The nodes of a datum being read (and their strings, lists, token
// buffers): an arena per thread, reset when the datum is built. Allocated
// with pa they were never freed: every read of a large file (the grouper's
// catalogs) kept its whole intermediate tree, gigabytes in a server.
threadlocal var node_arena: std.heap.ArenaAllocator = .{ .child_allocator = std.heap.c_allocator, .state = .{} };

inline fn na() std.mem.Allocator {
    return node_arena.allocator();
}

fn resetNodes() void {
    _ = node_arena.reset(.{ .retain_with_limit = 1 << 20 });
}

const Node = union(enum) {
    eof,
    word: Word, // fixnums, characters, booleans, (), symbols
    flo: f64,
    exact: num.Lit, // made by the numeric tower
    string: []const u21,
    list: struct { items: []Node, tail: ?*Node },
    vector: []Node,
    bytes: []const u8,
    label_def: struct { n: u64, node: *Node },
    label_ref: u64,
};

/// A label reference while the datum is built: patched afterwards
inline fn placeholder(n: u64) Word {
    return (n << 16) | 0b111011;
}
inline fn isPlaceholder(w: Word) bool {
    return w & 0xFFFF == 0b111011;
}

pub const Error = error{ReadError};

pub const Reader = struct {
    port: *ports.Port,
    msg: []const u8 = "",
    fold_case: bool = false,
    /// nesting of lists, vectors and quote forms: limited, as the recursion
    /// uses the machine stack (the JVM implementation catches its stack
    /// overflow instead)
    depth: usize = 0,
    max_depth: usize = default_max_depth,
    /// read-data: datum labels are rejected
    no_labels: bool = false,
    prefix: []const u8 = "",
    /// a #! directive skipAtmosphere read that is not a comment
    pending: ?[]u8 = null,

    pub const default_max_depth = 10000;

    fn enter(r: *Reader) Error!void {
        r.depth += 1;
        if (r.depth > r.max_depth) return r.fail(if (r.no_labels) "nesting too deep" else "nesting too deep");
    }

    fn fail(r: *Reader, msg: []const u8) Error {
        r.msg = msg;
        return error.ReadError;
    }

    fn peek(r: *Reader) ?u21 {
        return r.port.peekChar();
    }
    fn next(r: *Reader) ?u21 {
        return r.port.readChar();
    }

    fn skipAtmosphere(r: *Reader) Error!void {
        while (r.peek()) |c| {
            if (chars.isWhitespace(c)) {
                _ = r.next();
            } else if (c == ';') {
                // to the end of the line: \n, \r\n or \r
                while (r.next()) |d| if (d == '\n' or d == '\r') break;
            } else if (c == '#') {
                // #| ... |# and #; need a second character of look-ahead
                const save = r.port.mark();
                _ = r.next();
                const d = r.peek();
                if (d == '|') {
                    _ = r.next();
                    try r.skipBlockComment();
                } else if (d == ';') {
                    _ = r.next();
                    if (try r.datum() == .eof) return r.fail("end of file after #;");
                } else if (d == '!') {
                    // #!fold-case and #!no-fold-case are comments (also
                    // before a close parenthesis), as a script's #! line;
                    // another directive is left for datum in r.pending (the
                    // port may have dropped the bytes read)
                    if (!r.skipDirective()) return;
                } else {
                    r.port.reset(save);
                    return;
                }
            } else return;
        }
    }

    fn skipBlockComment(r: *Reader) Error!void {
        var depth: usize = 1;
        while (depth > 0) {
            const c = r.next() orelse return r.fail("unterminated block comment");
            if (c == '|' and r.peek() == '#') {
                _ = r.next();
                depth -= 1;
            } else if (c == '#' and r.peek() == '|') {
                _ = r.next();
                depth += 1;
            }
        }
    }

    /// The R7RS delimiters (and [ ]): ' ` and , are not, they stay part of
    /// a symbol (as the JVM implementation: ln' is |ln'|)
    fn isDelimiter(c: u21) bool {
        return chars.isWhitespace(c) or switch (c) {
            '(', ')', '[', ']', '"', ';', '|' => true,
            else => false,
        };
    }

    /// The characters up to a delimiter, as UTF-8
    fn token(r: *Reader, first: ?u21) []u8 {
        var buf: std.ArrayList(u8) = .empty;
        if (first) |c| appendCp(&buf, c);
        while (r.peek()) |c| {
            if (isDelimiter(c)) break;
            appendCp(&buf, r.next().?);
        }
        return buf.items;
    }

    fn appendCp(buf: *std.ArrayList(u8), cp: u21) void {
        var tmp: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &tmp) catch 0;
        buf.appendSlice(na(), tmp[0..n]) catch rt.oom();
    }

    /// After #: a #! line or #!fold-case / #!no-fold-case (true), else
    /// another directive, left in r.pending. Not inlined, as datum and
    /// list recurse through skipAtmosphere: a larger frame lowers the
    /// nesting the machine stack holds below max_depth.
    noinline fn skipDirective(r: *Reader) bool {
        _ = r.next();
        if (r.peek() == '/' or r.peek() == ' ') {
            while (r.next()) |e| if (e == '\n') break;
            return true;
        }
        const tok = r.token('!');
        if (std.ascii.eqlIgnoreCase(tok, "!fold-case")) {
            r.fold_case = true;
        } else if (std.ascii.eqlIgnoreCase(tok, "!no-fold-case")) {
            r.fold_case = false;
        } else {
            r.pending = tok;
            return false;
        }
        return true;
    }

    /// A #! directive other than #!fold-case and #!no-fold-case (not
    /// inlined, as skipDirective)
    noinline fn directive(r: *Reader, tok: []const u8) Error!Node {
        if (tok.len == 1) return r.fail("bad #! syntax");
        // a fold-case directive followed by a non-delimiter (as the JVM
        // implementation)
        if (std.ascii.startsWithIgnoreCase(tok, "!fold-case") or std.ascii.startsWithIgnoreCase(tok, "!no-fold-case"))
            return r.fail(std.fmt.allocPrint(pa, "tokenizer: unknown directive: #{s}", .{tok}) catch rt.oom());
        if (std.mem.eql(u8, tok, "!eof")) return .{ .word = rt.EOF };
        if (std.mem.eql(u8, tok, "!default")) return .{ .word = rt.DEFAULT };
        if (std.mem.eql(u8, tok, "!unspecific")) return .{ .word = rt.UNSPEC };
        // other directives are skipped
        return r.datum();
    }

    pub fn datum(r: *Reader) Error!Node {
        try r.skipAtmosphere();
        if (r.pending) |tok| {
            r.pending = null;
            return r.directive(tok);
        }
        const c = r.next() orelse return .eof;
        switch (c) {
            '(', '[' => return r.list(if (c == '(') ')' else ']'),
            ')', ']' => return r.fail("unexpected close parenthesis"),
            '\'' => return r.quoted("quote"),
            '`' => return r.quoted("quasiquote"),
            ',' => {
                if (r.peek() == '@') {
                    _ = r.next();
                    return r.quoted("unquote-splicing");
                }
                return r.quoted("unquote");
            },
            '"' => return r.string(),
            '|' => {
                var buf: std.ArrayList(u8) = .empty;
                while (true) {
                    const d = r.next() orelse return r.fail("unterminated |symbol|");
                    if (d == '|') break;
                    if (d == '\\') {
                        // the escapes R7RS allows in |...| (and \", as the JVM)
                        const e = r.peek() orelse return r.fail("unterminated |symbol|");
                        switch (e) {
                            'a', 'b', 't', 'n', 'r', 'x', '|', '\\', '"' => {},
                            else => {
                                var m: std.ArrayList(u8) = .empty;
                                m.appendSlice(na(), "tokenizer: invalid escape in delimited identifier: \\") catch rt.oom();
                                appendCp(&m, e);
                                return r.fail(m.items);
                            },
                        }
                        appendCp(&buf, try r.escape());
                    } else appendCp(&buf, d);
                }
                return .{ .word = data.intern(buf.items) };
            },
            '#' => return r.hash(),
            else => return r.atom(r.token(c)),
        }
    }

    fn quoted(r: *Reader, name: []const u8) Error!Node {
        try r.enter();
        defer r.depth -= 1;
        const d = try r.datum();
        if (d == .eof) return r.fail("end of file after quote");
        const items = na().alloc(Node, 2) catch rt.oom();
        items[0] = .{ .word = data.intern(name) };
        items[1] = d;
        return .{ .list = .{ .items = items, .tail = null } };
    }

    fn list(r: *Reader, close: u21) Error!Node {
        try r.enter();
        defer r.depth -= 1;
        var items: std.ArrayList(Node) = .empty;
        while (true) {
            try r.skipAtmosphere();
            // a directive (r.pending) is a datum
            if (r.pending == null) {
                const c = r.peek() orelse return r.fail("end of file in list");
                if (c == close) {
                    _ = r.next();
                    return .{ .list = .{ .items = items.items, .tail = null } };
                }
                if (c == ')' or c == ']') return r.fail("mismatched close parenthesis");
                if (c == '.') {
                    const save = r.port.mark();
                    _ = r.next();
                    if (r.peek() == null or isDelimiter(r.peek().?)) {
                        if (items.items.len == 0) return r.fail("dot at the start of a list");
                        const tail = na().create(Node) catch rt.oom();
                        tail.* = try r.datum();
                        try r.skipAtmosphere();
                        if (r.pending != null or r.next() != close) return r.fail("expected one datum after dot");
                        return .{ .list = .{ .items = items.items, .tail = tail } };
                    }
                    r.port.reset(save);
                }
            }
            const d = try r.datum();
            if (d == .eof) return r.fail("end of file in list");
            items.append(na(), d) catch rt.oom();
        }
    }

    fn escape(r: *Reader) Error!u21 {
        const c = r.next() orelse return r.fail("end of file in escape");
        return switch (c) {
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            'a' => 7,
            'b' => 8,
            '0' => 0,
            'x', 'X' => blk: {
                var v: u32 = 0;
                var digits: usize = 0;
                while (true) {
                    const d = r.next() orelse return r.fail("end of file in \\x escape");
                    if (d == ';') break;
                    const dv = if (d < 128) num.digitOf(@intCast(d), 16) else null;
                    v = v *| 16 +| (dv orelse return r.fail("tokenizer: malformed hex escape"));
                    digits += 1;
                }
                if (digits == 0) return r.fail("tokenizer: empty hex escape \\x;");
                if (v > 0x10FFFF) return r.fail("tokenizer: malformed hex escape");
                break :blk @intCast(v);
            },
            else => c,
        };
    }

    fn string(r: *Reader) Error!Node {
        var cps: std.ArrayList(u21) = .empty;
        while (true) {
            const c = r.next() orelse return r.fail("end of file in string");
            if (c == '"') break;
            if (c == '\\') {
                const d = r.peek() orelse return r.fail("end of file in string");
                if (d == '\n' or d == '\r' or d == ' ' or d == '\t') {
                    // line continuation: \ <spaces> newline <spaces>
                    while (r.peek()) |e| {
                        if (e == ' ' or e == '\t') _ = r.next() else break;
                    }
                    if (r.peek() == '\r') _ = r.next();
                    if (r.peek() == '\n') _ = r.next() else if (d == ' ' or d == '\t') {
                        return r.fail("tokenizer: invalid string escape: expected newline in line continuation");
                    }
                    while (r.peek()) |e| {
                        if (e == ' ' or e == '\t') _ = r.next() else break;
                    }
                    continue;
                }
                // the escapes the JVM tokenizer takes in strings
                switch (d) {
                    'n', 't', 'r', 'a', 'b', '0', 'x', '"', '\\', '|' => {},
                    else => {
                        var m: std.ArrayList(u8) = .empty;
                        m.appendSlice(na(), "tokenizer: invalid string escape: \\") catch rt.oom();
                        appendCp(&m, d);
                        return r.fail(m.items);
                    },
                }
                cps.append(na(), try r.escape()) catch rt.oom();
            } else cps.append(na(), c) catch rt.oom();
        }
        return .{ .string = cps.items };
    }

    /// #<<MARKER here-strings (as the JVM implementation): the lines after
    /// the marker line up to a line that is exactly the marker, each with
    /// its newline; carriage returns are dropped
    fn hereString(r: *Reader) Error!Node {
        if (r.next() != '<') return r.fail("tokenizer: expected #<< for heredoc");
        var marker: std.ArrayList(u8) = .empty;
        while (true) {
            const c = r.next() orelse return r.fail("tokenizer: end of file in heredoc");
            if (c == '\r') continue;
            if (c == '\n') break;
            appendCp(&marker, c);
        }
        var out: std.ArrayList(u21) = .empty;
        var line: std.ArrayList(u21) = .empty;
        var line8: std.ArrayList(u8) = .empty;
        while (true) {
            const c = r.next() orelse return r.fail("tokenizer: end of file in heredoc");
            if (c == '\r') continue;
            if (c == '\n') {
                if (std.mem.eql(u8, line8.items, marker.items)) return .{ .string = out.items };
                out.appendSlice(na(), line.items) catch rt.oom();
                out.append(na(), '\n') catch rt.oom();
                line.clearRetainingCapacity();
                line8.clearRetainingCapacity();
            } else {
                line.append(na(), c) catch rt.oom();
                appendCp(&line8, c);
            }
        }
    }

    fn hash(r: *Reader) Error!Node {
        const c = r.peek() orelse return r.fail("end of file after #");
        switch (c) {
            '<' => {
                _ = r.next();
                return r.hereString();
            },
            '(' => {
                _ = r.next();
                const l = try r.list(')');
                return .{ .vector = l.list.items };
            },
            '0'...'9' => {
                if (r.no_labels) return r.fail("datum labels are not allowed");
                var n: u64 = 0;
                while (r.peek()) |d| {
                    if (d < '0' or d > '9') break;
                    n = n * 10 + (r.next().? - '0');
                }
                const d = r.next() orelse return r.fail("end of file in datum label");
                if (d == '#') return .{ .label_ref = n };
                if (d != '=') return r.fail("bad datum label");
                const node = na().create(Node) catch rt.oom();
                node.* = try r.datum();
                return .{ .label_def = .{ .n = n, .node = node } };
            },
            '\\' => {
                _ = r.next();
                const first = r.next() orelse return r.fail("end of file in character");
                const rest = r.token(null);
                if (rest.len == 0) return .{ .word = rt.char(first) };
                var buf: std.ArrayList(u8) = .empty;
                appendCp(&buf, first);
                buf.appendSlice(na(), rest) catch rt.oom();
                return .{ .word = rt.char(charName(buf.items) orelse return r.fail("unknown character name")) };
            },
            '\'' => {
                _ = r.next();
                return r.quoted("syntax");
            },
            '`' => {
                _ = r.next();
                return r.quoted("quasisyntax");
            },
            ',' => {
                _ = r.next();
                if (r.peek() == '@') {
                    _ = r.next();
                    return r.quoted("unsyntax-splicing");
                }
                return r.quoted("unsyntax");
            },
            '!' => {
                // skipAtmosphere reads every #! (a directive: r.pending)
                unreachable;
            },
            else => {
                const tok = r.token('#');
                // case is not significant here (R7RS 7.1.1): #T, #TRUE, #U8(
                if (std.ascii.eqlIgnoreCase(tok, "#t") or std.ascii.eqlIgnoreCase(tok, "#true")) return .{ .word = rt.TRUE };
                if (std.ascii.eqlIgnoreCase(tok, "#f") or std.ascii.eqlIgnoreCase(tok, "#false")) return .{ .word = rt.FALSE };
                if (std.ascii.eqlIgnoreCase(tok, "#u8") and r.peek() == '(') {
                    _ = r.next();
                    const l = try r.list(')');
                    const bytes = na().alloc(u8, l.list.items.len) catch rt.oom();
                    for (l.list.items, 0..) |item, i| {
                        if (item != .word or !rt.isFix(item.word) or rt.unfix(item.word) < 0 or rt.unfix(item.word) > 255)
                            return r.fail("bad bytevector element");
                        bytes[i] = @intCast(rt.unfix(item.word));
                    }
                    return .{ .bytes = bytes };
                }
                return r.atom(tok);
            },
        }
    }

    fn symbol(r: *Reader, tok: []u8) Node {
        if (r.fold_case) for (tok) |*b| {
            b.* = std.ascii.toLower(b.*);
        };
        return .{ .word = data.intern(tok) };
    }

    fn atom(r: *Reader, tok: []u8) Error!Node {
        if (tok.len > 1 and tok[0] == '#') if (prefixedError(tok)) |m| return r.fail(m);
        // a token that starts like a number: as the JVM implementation's
        // tokenizer (Tokenizer.readToken): a number, one symbol when a
        // number ends before the token does ("1.2.3" is |1.2.3|), or an
        // error ("2026-01-01", "1e", "1/0")
        switch (jvmNumberScan(tok)) {
            .whole => {},
            // a token that starts like a number and is not one: one symbol
            // (as the JVM implementation: 1.5x is |1.5x|)
            .prefix => return r.symbol(tok),
            .err => |m| return r.fail(m),
            .symbol => return r.symbol(tok),
        }
        if (num.parseNumber(tok, 10)) |lit| return switch (lit) {
            .fix => |n| .{ .word = rt.fix(n) },
            .flo => |f| .{ .flo = f },
            .exact, .complex => .{ .exact = lit },
        };
        // a dot outside the tail of a list (here also one that a datum
        // comment would skip)
        if (std.mem.eql(u8, tok, ".")) return r.fail("unexpected dot");
        if (tok.len > 1 and tok[0] == '#') return r.fail(std.fmt.allocPrint(pa, "tokenizer: Unknown # sequence: {s}", .{tok[0..@min(tok.len, 2)]}) catch rt.oom());
        if (tok.len > 0 and tok[0] == '#') return r.fail("bad # syntax");
        if (r.fold_case) for (tok) |*b| {
            b.* = std.ascii.toLower(b.*);
        };
        return .{ .word = data.intern(tok) };
    }
};

const Scan = union(enum) { whole, prefix: usize, symbol, err: []const u8 };

fn isExponentMarker(c: u8) bool {
    return switch (c) {
        'e', 'E', 's', 'S', 'f', 'F', 'd', 'D', 'l', 'L' => true,
        else => false,
    };
}

/// The JVM tokenizer's reading of a token that starts with a digit, a sign
/// or a dot: the whole token (a number or a symbol, as the token's
/// classification gives), a number of only its first k bytes, or an error
const invalid_complex = "tokenizer: invalid complex number";

fn jvmNumberScan(tok: []const u8) Scan {
    if (tok.len == 0) return .whole;
    const c0 = tok[0];
    const signed = c0 == '+' or c0 == '-';
    var state: u8 = switch (c0) {
        '0'...'9', '+', '-' => 1,
        '.' => 12,
        else => return .whole,
    };
    var i: usize = 1;
    while (i < tok.len) : (i += 1) {
        const c = tok[i];
        switch (state) {
            1 => switch (c) {
                '0'...'9' => {},
                // a sign followed by / or an exponent marker: a symbol
                // (+/ -d00 +e1)
                '/' => if (i == 1 and signed) return .whole else {
                    state = 13;
                },
                '.' => state = 11,
                '+', '-' => return if (i == 1 and signed) .whole else complexOrError(tok),
                '@' => return if (i == 1 and signed) .whole else complexOrError(tok),
                'i', 'I' => return .whole, // +i, -5i (or a symbol)
                else => {
                    if (!isExponentMarker(c)) return .whole; // a symbol
                    if (i == 1 and signed) return .whole; // +e1
                    state = 14;
                },
            },
            13 => switch (c) {
                '0'...'9' => {},
                '+', '-', '@' => return complexOrError(tok),
                // -9/i: an imaginary part without a denominator (9/i is a
                // symbol, as on the JVM)
                'i', 'I' => return if (signed and tok[i - 1] == '/') .{ .err = "tokenizer: invalid number" } else .whole,
                else => return .{ .prefix = i },
            },
            11 => switch (c) {
                '0'...'9' => {},
                else => {
                    // +. -. followed by anything: an identifier (+.e1 too)
                    if (i == 2 and signed) return .whole;
                    if (isExponentMarker(c)) {
                        state = 14;
                        continue;
                    }
                    return switch (c) {
                        '+', '-', '@' => complexOrError(tok),
                        'i', 'I' => .whole,
                        else => .{ .prefix = i },
                    };
                },
            },
            14 => switch (c) {
                '+', '-', '0'...'9' => state = 15,
                else => return .{ .err = "tokenizer: malformed exponent" },
            },
            15 => switch (c) {
                '0'...'9' => {},
                // 1e+x: a sign without exponent digits
                else => if (tok[i - 1] == '+' or tok[i - 1] == '-') return .{ .err = "tokenizer: malformed exponent" } else switch (c) {
                    '+', '-', '@' => return complexOrError(tok),
                    else => return .{ .prefix = i },
                },
            },
            12 => switch (c) {
                '0'...'9' => state = 11,
                else => return .whole, // ".." "..." and other symbols
            },
            else => return .whole,
        }
    }
    // an exponent without digits ("1e", "1e-")
    if (state == 14 or (state == 15 and (tok[tok.len - 1] == '+' or tok[tok.len - 1] == '-')))
        return .{ .err = "tokenizer: malformed exponent" };
    // an exponent after a dot without digits ("+.e1")
    if (state == 15 and !mantissaHasDigit(tok)) return .{ .err = "tokenizer: invalid number" };
    // n/ and n/0
    if (state == 13) {
        const d = tok[std.mem.indexOfScalar(u8, tok, '/').? + 1 ..];
        if (d.len == 0) return .{ .err = "tokenizer: expected denominator after /" };
        if (std.mem.allEqual(u8, d, '0')) return .{ .err = "tokenizer: division by zero in rational literal" };
    }
    return .whole;
}

fn mantissaHasDigit(tok: []const u8) bool {
    for (tok) |c| switch (c) {
        '0'...'9' => return true,
        '+', '-', '.' => {},
        else => return false,
    };
    return false;
}

/// The JVM tokenizer's errors for a token with a # prefix that is not a
/// number: no digits ("#e", "#inan.0"), a division by zero ("#e1/0"),
/// a malformed exponent ("#e1e+"), else an invalid number ("#i.");
/// null for a number, or a token that is not a number prefix
fn prefixedError(tok: []const u8) ?[]const u8 {
    var body = tok;
    var radix: u8 = 10;
    var exact = false;
    // the kind of the first prefix: 'r' radix, 'x' exactness
    var first_kind: u8 = 0;
    while (body.len >= 2 and body[0] == '#') {
        const c = body[1];
        const kind: u8 = switch (std.ascii.toLower(c)) {
            'x', 'b', 'o', 'd' => 'r',
            'e', 'i' => 'x',
            else => 0,
        };
        // a second prefix must be of the other kind (the JVM's messages)
        if (first_kind == 'r' and kind != 'x')
            return std.fmt.allocPrint(pa, "tokenizer: expected #e or #i exactness prefix, got #{c}", .{c}) catch rt.oom();
        if (first_kind == 'x' and kind != 'r')
            return std.fmt.allocPrint(pa, "tokenizer: unknown radix prefix: {c}", .{c}) catch rt.oom();
        if (first_kind != 0 and body.len > 2 and body[2] == '#') return "tokenizer: expected digits in number";
        switch (std.ascii.toLower(c)) {
            'x' => radix = 16,
            'b' => radix = 2,
            'o' => radix = 8,
            'd' => radix = 10,
            'e' => exact = true,
            'i' => {},
            else => return null,
        }
        if (first_kind == 0) first_kind = kind;
        body = body[2..];
    }
    if (body.len == tok.len) return null;
    if (body.len > 0 and body[0] == '#') return null;
    // no exact infinities or NaNs (#e+inf.0)
    if (exact and (containsIgnoreCase(body, "inf.0") or containsIgnoreCase(body, "nan.0")))
        return "tokenizer: #e applied to non-finite number";
    // a rational with a zero denominator
    if (std.mem.indexOfScalar(u8, body, '/')) |slash| {
        const n = body[0..slash];
        const d = body[slash + 1 ..];
        const nd = if (n.len > 0 and (n[0] == '+' or n[0] == '-')) n[1..] else n;
        if (nd.len > 0 and allDigits(nd, radix) and d.len > 0 and std.mem.allEqual(u8, d, '0'))
            return "tokenizer: division by zero in rational literal";
    }
    if (num.parseNumber(tok, 10) != null) return null;
    if (radix == 10) switch (jvmNumberScan(body)) {
        .err => |m| return m,
        else => {},
    };
    const first = if (body.len > 0 and (body[0] == '+' or body[0] == '-')) body[1..] else body;
    if (first.len > 0 and (first[0] == '.' or (first[0] < 128 and num.digitOf(first[0], radix) != null)))
        return "tokenizer: invalid number";
    return "tokenizer: expected digits in number";
}

fn allDigits(s: []const u8, radix: u8) bool {
    for (s) |c| if (num.digitOf(c, radix) == null) return false;
    return true;
}

/// A complex or polar number: the whole token when it is one, else the
/// JVM's error
fn complexOrError(tok: []const u8) Scan {
    return if (num.parseNumber(tok, 10) != null) .whole else .{ .err = invalid_complex };
}

fn charName(name: []const u8) ?u21 {
    const names = [_]struct { []const u8, u21 }{
        .{ "space", ' ' },     .{ "newline", '\n' }, .{ "tab", '\t' },     .{ "nul", 0 },
        .{ "null", 0 },        .{ "alarm", 7 },      .{ "backspace", 8 },  .{ "delete", 127 },
        .{ "escape", 27 },     .{ "return", '\r' },  .{ "linefeed", '\n' }, .{ "altmode", 27 },
        .{ "rubout", 127 },    .{ "page", 12 },
    };
    for (names) |n| if (std.mem.eql(u8, n[0], name)) return n[1];
    if (name.len > 1 and (name[0] == 'x' or name[0] == 'X')) {
        const v = std.fmt.parseInt(u21, name[1..], 16) catch return null;
        return v;
    }
    return null;
}

// --- building ----------------------------------------------------------------

fn words(n: Node) usize {
    return switch (n) {
        .eof, .word => 0,
        .flo => 2,
        .exact => 0, // large objects
        .string => |s| data.stringWords(s.len, true),
        .list => |l| blk: {
            var w: usize = 3 * l.items.len;
            for (l.items) |i| w += words(i);
            if (l.tail) |tl| w += words(tl.*);
            break :blk w;
        },
        .vector => |v| blk: {
            var w: usize = 1 + v.len;
            for (v) |i| w += words(i);
            break :blk w;
        },
        .bytes => |b| data.bvWords(b.len),
        .label_def => |l| words(l.node.*),
        .label_ref => 0,
    };
}

threadlocal var label_values: std.AutoHashMapUnmanaged(u64, Word) = .empty;
/// a datum label reference was built / one had no definition
threadlocal var label_refs = false;
threadlocal var label_undefined = false;

/// Replace the placeholders in w (a tree before patching) by the labels
fn patch(w: Word) Word {
    if (isPlaceholder(w)) return label_values.get(w >> 16) orelse blk: {
        label_undefined = true;
        break :blk rt.UNSPEC;
    };
    if (rt.isPair(w)) {
        var p = w;
        while (true) {
            rt.ptr(p)[1] = patch(rt.car(p));
            const d = rt.cdr(p);
            if (rt.isPair(d)) {
                p = d;
                continue;
            }
            rt.ptr(p)[2] = patch(d);
            break;
        }
    } else if (data.isVector(w)) {
        for (data.vectorItems(w)) |*x| x.* = patch(x.*);
    }
    return w;
}

fn build(t: *Thread, n: Node) Word {
    return switch (n) {
        .eof => rt.EOF,
        .word => |w| w,
        .flo => |f| t.makeFlo(f),
        .exact => |lit| num.exactFromLit(t, lit) orelse rt.FALSE,
        .string => |cps| blk: {
            var wide = false;
            for (cps) |c| if (c > 255) {
                wide = true;
            };
            const s = data.makeString(t, cps.len, wide);
            for (cps, 0..) |c, i| data.stringSetFits(s, i, c);
            break :blk s;
        },
        .list => |l| blk: {
            var result = if (l.tail) |tl| build(t, tl.*) else rt.NIL;
            var i = l.items.len;
            while (i > 0) {
                i -= 1;
                const item = build(t, l.items[i]);
                result = t.cons(item, result);
            }
            break :blk result;
        },
        .vector => |v| blk: {
            const vec = data.makeVector(t, v.len, rt.FALSE);
            // elements are built after the vector: vec is not moved (reserved)
            for (v, 0..) |item, i| data.vectorItems(vec)[i] = build(t, item);
            break :blk vec;
        },
        .bytes => |b| blk: {
            const bv = data.makeBytevector(t, b.len);
            @memcpy(data.bvBytes(bv), b);
            break :blk bv;
        },
        .label_def => |l| blk: {
            const w = build(t, l.node.*);
            label_values.put(pa, l.n, w) catch rt.oom();
            break :blk w;
        },
        .label_ref => |label| blk: {
            label_refs = true;
            break :blk placeholder(label);
        },
    };
}

/// Read a datum from port p. On a syntax error, sets the thread's pending
/// error and returns null.
pub fn read(t: *Thread, p: *ports.Port) ?Word {
    return readWith(t, .{ .port = p });
}

/// read-data: no datum labels, at most max_depth levels of nesting
pub fn readData(t: *Thread, p: *ports.Port, max_depth: usize) ?Word {
    return readWith(t, .{ .port = p, .max_depth = max_depth, .no_labels = true, .prefix = "read-data: " });
}

fn readWith(t: *Thread, r0: Reader) ?Word {
    var r = r0;
    const node = r.datum() catch {
        const m = if (r.prefix.len > 0) std.fmt.allocPrint(pa, "{s}{s}", .{ r.prefix, r.msg }) catch rt.oom() else r.msg;
        _ = rt.failKind(t, rt.ErrorKind.read, m, &.{});
        resetNodes();
        return null;
    };
    defer resetNodes();
    t.reserve(words(node));
    label_values.clearRetainingCapacity();
    label_refs = false;
    label_undefined = false;
    const w = build(t, node);
    if (!label_refs) return w;
    const p = patch(w);
    if (label_undefined) {
        _ = rt.failKind(t, rt.ErrorKind.read, if (r.prefix.len > 0) "read-data: undefined datum label" else "read: undefined datum label", &.{});
        return null;
    }
    return p;
}

fn containsIgnoreCase(hay: []const u8, needle: []const u8) bool {
    if (needle.len > hay.len) return false;
    var i: usize = 0;
    while (i + needle.len <= hay.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(hay[i .. i + needle.len], needle)) return true;
    }
    return false;
}
