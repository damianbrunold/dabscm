//! Unicode normalization (UAX #15): NFD, NFC, NFKD, NFKC, over the tables of
//! normalization.zig (tools/gen-normalization.scm). Full decomposition,
//! canonical ordering by combining class, canonical composition; Hangul
//! syllables are decomposed and composed by arithmetic.
const std = @import("std");
const n = @import("normalization.zig");

pub const Form = enum { nfd, nfc, nfkd, nfkc };

const s_base: u21 = 0xAC00;
const l_base: u21 = 0x1100;
const v_base: u21 = 0x1161;
const t_base: u21 = 0x11A7;
const l_count: u21 = 19;
const v_count: u21 = 21;
const t_count: u21 = 28;
const n_count: u21 = v_count * t_count;
const s_count: u21 = l_count * n_count;

fn search(comptime T: type, table: []const T, key: T) ?usize {
    var lo: usize = 0;
    var hi: usize = table.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        if (table[mid] == key) return mid;
        if (table[mid] < key) lo = mid + 1 else hi = mid;
    }
    return null;
}

pub fn combiningClass(cp: u21) u8 {
    return if (search(u21, &n.ccc_code, cp)) |i| n.ccc_value[i] else 0;
}

fn decompose(cp: u21, compat: bool, out: *std.ArrayList(u21), a: std.mem.Allocator) !void {
    if (cp >= s_base and cp < s_base + s_count) {
        const s = cp - s_base;
        try out.append(a, l_base + s / n_count);
        try out.append(a, v_base + (s % n_count) / t_count);
        const t = s % t_count;
        if (t != 0) try out.append(a, t_base + t);
        return;
    }
    if (search(u21, &n.decomp_code, cp)) |i| {
        if (compat or !n.decomp_compat[i]) {
            const start = n.decomp_start[i];
            for (n.decomp_data[start .. start + n.decomp_len[i]]) |d| try decompose(d, compat, out, a);
            return;
        }
    }
    try out.append(a, cp);
}

/// The canonical composition of a pair, or null
fn compose(first: u21, second: u21) ?u21 {
    // Hangul: L + V, LV + T
    if (first >= l_base and first < l_base + l_count and second >= v_base and second < v_base + v_count)
        return s_base + ((first - l_base) * v_count + (second - v_base)) * t_count;
    if (first >= s_base and first < s_base + s_count and (first - s_base) % t_count == 0 and
        second > t_base and second < t_base + t_count)
        return first + (second - t_base);
    // the pairs are sorted by first, then second
    var lo: usize = 0;
    var hi: usize = n.comp_first.len;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        const f = n.comp_first[mid];
        const s = n.comp_second[mid];
        if (f == first and s == second) return n.comp_result[mid];
        if (f < first or (f == first and s < second)) lo = mid + 1 else hi = mid;
    }
    return null;
}

/// The normalized form of cps, allocated with a
pub fn normalize(a: std.mem.Allocator, cps: []const u21, form: Form) ![]u21 {
    const compat = form == .nfkd or form == .nfkc;
    var out: std.ArrayList(u21) = .empty;
    errdefer out.deinit(a);
    for (cps) |cp| try decompose(cp, compat, &out, a);
    const buf = out.items;
    // canonical ordering: a stable sort of each run of non-starters by class
    var i: usize = 1;
    while (i < buf.len) : (i += 1) {
        const c = combiningClass(buf[i]);
        if (c == 0) continue;
        var j = i;
        while (j > 0) {
            const p = combiningClass(buf[j - 1]);
            if (p == 0 or p <= c) break;
            std.mem.swap(u21, &buf[j], &buf[j - 1]);
            j -= 1;
        }
    }
    if (form == .nfd or form == .nfkd or buf.len == 0) return out.toOwnedSlice(a);
    // canonical composition
    var starter: usize = 0;
    var last_class: u16 = combiningClass(buf[0]);
    if (last_class != 0) last_class = 256;
    var k: usize = 1;
    var d: usize = 1;
    while (d < buf.len) : (d += 1) {
        const ch = buf[d];
        const cls: u16 = combiningClass(ch);
        if (compose(buf[starter], ch)) |comp| {
            if (last_class < cls or last_class == 0) {
                buf[starter] = comp;
                continue;
            }
        }
        if (cls == 0) starter = k;
        last_class = cls;
        buf[k] = ch;
        k += 1;
    }
    out.shrinkRetainingCapacity(k);
    return out.toOwnedSlice(a);
}
