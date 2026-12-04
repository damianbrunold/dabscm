//! ECDSA for (scm crypto), as the JVM implementation's: P-256 with SHA-256
//! and P-384 with SHA-384, keys as DER (the public key as
//! SubjectPublicKeyInfo, the private key as PKCS#8 with the public key in
//! it), signatures as r || s (IEEE P1363, as JWS uses them). Over
//! std.crypto.sign.ecdsa; a signature's nonce is deterministic (RFC 6979)
//! with added randomness.
const std = @import("std");
const ecdsa = std.crypto.sign.ecdsa;
const Der = @import("rsa.zig").Der;

const pa = std.heap.c_allocator;

pub const Error = error{ BadKey, OutOfMemory };

/// The message of the last failure
pub threadlocal var last_error: []const u8 = "";

pub const Curve = enum { p256, p384 };

const ec_public_key_oid = [_]u8{ 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01 };
const p256_oid = [_]u8{ 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07 };
const p384_oid = [_]u8{ 0x2b, 0x81, 0x04, 0x00, 0x22 };

fn Scheme(comptime c: Curve) type {
    return switch (c) {
        .p256 => ecdsa.EcdsaP256Sha256,
        .p384 => ecdsa.EcdsaP384Sha384,
    };
}

fn curveOid(c: Curve) []const u8 {
    return switch (c) {
        .p256 => &p256_oid,
        .p384 => &p384_oid,
    };
}

fn randomBytes(buf: []u8) void {
    @import("os.zig").randomBytes(buf);
}

// --- DER ------------------------------------------------------------------------------

fn derLen(out: *std.ArrayList(u8), n: usize) !void {
    if (n < 0x80) {
        try out.append(pa, @intCast(n));
    } else if (n < 0x100) {
        try out.appendSlice(pa, &.{ 0x81, @intCast(n) });
    } else {
        try out.appendSlice(pa, &.{ 0x82, @intCast(n >> 8), @intCast(n & 0xff) });
    }
}

fn tlv(out: *std.ArrayList(u8), tag: u8, content: []const u8) !void {
    try out.append(pa, tag);
    try derLen(out, content.len);
    try out.appendSlice(pa, content);
}

/// SEQUENCE { OID ecPublicKey, OID curve }
fn algorithm(out: *std.ArrayList(u8), c: Curve) !void {
    var inner: std.ArrayList(u8) = .empty;
    defer inner.deinit(pa);
    try tlv(&inner, 0x06, &ec_public_key_oid);
    try tlv(&inner, 0x06, curveOid(c));
    try tlv(out, 0x30, inner.items);
}

fn spki(c: Curve, point: []const u8) ![]u8 {
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(pa);
    try algorithm(&body, c);
    var bits: std.ArrayList(u8) = .empty;
    defer bits.deinit(pa);
    try bits.append(pa, 0);
    try bits.appendSlice(pa, point);
    try tlv(&body, 0x03, bits.items);
    var out: std.ArrayList(u8) = .empty;
    try tlv(&out, 0x30, body.items);
    return out.toOwnedSlice(pa);
}

fn pkcs8(c: Curve, secret: []const u8, point: []const u8) ![]u8 {
    // ECPrivateKey: SEQUENCE { 1, OCTET STRING secret, [1] BIT STRING point }
    var ec: std.ArrayList(u8) = .empty;
    defer ec.deinit(pa);
    try tlv(&ec, 0x02, &.{1});
    try tlv(&ec, 0x04, secret);
    var bits: std.ArrayList(u8) = .empty;
    defer bits.deinit(pa);
    try bits.append(pa, 0);
    try bits.appendSlice(pa, point);
    var tagged: std.ArrayList(u8) = .empty;
    defer tagged.deinit(pa);
    try tlv(&tagged, 0x03, bits.items);
    try tlv(&ec, 0xa1, tagged.items);
    var ec_seq: std.ArrayList(u8) = .empty;
    defer ec_seq.deinit(pa);
    try tlv(&ec_seq, 0x30, ec.items);

    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(pa);
    try tlv(&body, 0x02, &.{0});
    try algorithm(&body, c);
    try tlv(&body, 0x04, ec_seq.items);
    var out: std.ArrayList(u8) = .empty;
    try tlv(&out, 0x30, body.items);
    return out.toOwnedSlice(pa);
}

/// The curve of an AlgorithmIdentifier's content
fn parseAlgorithm(content: []const u8) Error!Curve {
    var d = Der{ .b = content };
    const oid = d.next(0x06) catch return error.BadKey;
    if (!std.mem.eql(u8, oid, &ec_public_key_oid)) return error.BadKey;
    const curve = d.next(0x06) catch return error.BadKey;
    if (std.mem.eql(u8, curve, &p256_oid)) return .p256;
    if (std.mem.eql(u8, curve, &p384_oid)) return .p384;
    return error.BadKey;
}

const PublicKey = struct { curve: Curve, point: []const u8 };

fn parsePublic(der: []const u8) Error!PublicKey {
    var top = Der{ .b = der };
    var seq = Der{ .b = top.next(0x30) catch return error.BadKey };
    const curve = try parseAlgorithm(seq.next(0x30) catch return error.BadKey);
    const bits = seq.next(0x03) catch return error.BadKey;
    if (bits.len < 2 or bits[0] != 0) return error.BadKey;
    return .{ .curve = curve, .point = bits[1..] };
}

const PrivateKey = struct { curve: Curve, secret: []const u8 };

fn parsePrivate(der: []const u8) Error!PrivateKey {
    var top = Der{ .b = der };
    var seq = Der{ .b = top.next(0x30) catch return error.BadKey };
    _ = seq.next(0x02) catch return error.BadKey; // version
    const curve = try parseAlgorithm(seq.next(0x30) catch return error.BadKey);
    var octets = Der{ .b = seq.next(0x04) catch return error.BadKey };
    var ec = Der{ .b = octets.next(0x30) catch return error.BadKey };
    _ = ec.next(0x02) catch return error.BadKey; // version 1
    const secret = ec.next(0x04) catch return error.BadKey;
    return .{ .curve = curve, .secret = secret };
}

// --- operations ---------------------------------------------------------------------------

pub const KeyPair = struct { public: []u8, private: []u8 };

pub fn generate(c: Curve) Error!KeyPair {
    switch (c) {
        inline else => |cc| {
            const S = Scheme(cc);
            while (true) {
                var seed: [S.KeyPair.seed_length]u8 = undefined;
                randomBytes(&seed);
                const kp = S.KeyPair.generateDeterministic(seed) catch continue;
                const point = kp.public_key.toUncompressedSec1();
                const secret = kp.secret_key.toBytes();
                return .{
                    .public = try spki(cc, &point),
                    .private = try pkcs8(cc, &secret, &point),
                };
            }
        },
    }
}

pub fn sign(private_der: []const u8, msg: []const u8) Error![]u8 {
    const key = parsePrivate(private_der) catch {
        last_error = "invalid EC private key";
        return error.BadKey;
    };
    switch (key.curve) {
        inline else => |cc| {
            const S = Scheme(cc);
            last_error = "invalid EC private key";
            // a shorter secret (leading zeros dropped) is padded
            if (key.secret.len > S.SecretKey.encoded_length) return error.BadKey;
            var bytes: [S.SecretKey.encoded_length]u8 = @splat(0);
            @memcpy(bytes[bytes.len - key.secret.len ..], key.secret);
            const sk = S.SecretKey.fromBytes(bytes) catch return error.BadKey;
            const kp = S.KeyPair.fromSecretKey(sk) catch return error.BadKey;
            var noise: [S.noise_length]u8 = undefined;
            randomBytes(&noise);
            const sig = kp.sign(msg, noise) catch return error.BadKey;
            const raw = sig.toBytes();
            return pa.dupe(u8, &raw);
        },
    }
}

/// Whether sig (r || s) is a signature of msg; an error only for a bad key
pub fn verify(public_der: []const u8, msg: []const u8, sig: []const u8) Error!bool {
    const key = parsePublic(public_der) catch {
        last_error = "invalid EC public key";
        return error.BadKey;
    };
    switch (key.curve) {
        inline else => |cc| {
            const S = Scheme(cc);
            const pk = S.PublicKey.fromSec1(key.point) catch {
                last_error = "invalid EC public key";
                return error.BadKey;
            };
            if (sig.len != S.Signature.encoded_length) return false;
            const s = S.Signature.fromBytes(sig[0..S.Signature.encoded_length].*);
            s.verify(msg, pk) catch return false;
            return true;
        },
    }
}
