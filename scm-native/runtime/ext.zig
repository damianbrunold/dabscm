//! The interface of native extensions (scmc --native FILE.zig): what an
//! extension's primitives may use of the runtime, as
//! `const scm = @import("root").ext;`. The rest of the runtime is internal
//! and changes between versions; this file changes only compatibly.
//!
//! An extension file is a Zig module of its own (it may import files next to
//! it). Its primitives are the public declarations named `@"%%name"`, the
//! code of the Scheme primitive `%name`, which Scheme code reaches as
//! `(%primitive "%name")`:
//!
//!     const scm = @import("root").ext;
//!     fn twice(t: *scm.Thread) scm.Err!scm.Word {
//!         return scm.fix(2 * try scm.intArg(t, "twice", 0));
//!     }
//!     pub const @"%%twice" = scm.WN("twice", twice, 1, 1);
//!
//! Rules (as for the runtime's own primitives, runtime/prims.zig):
//! - Allocation: call t.reserve(words) before making objects, then read the
//!   arguments again (a collection moves objects). stringWords, listWords
//!   and the like give the words to reserve.
//! - Blocking: a call that may wait (for input, events, a timeout) goes
//!   between blockingBegin(t) and blockingEnd(t), and touches no Scheme
//!   object in between; otherwise a collection that another thread starts
//!   waits for it.
//! - Errors: return raise(t, message, irritants) or argTypeError(t).
//! - Temporary UTF-8 copies (toUtf8) are valid until the primitive returns.
const rt = @import("rt.zig");
const data = @import("data.zig");
const P = @import("prims.zig");
const os = @import("os.zig");

pub const Word = rt.Word;
pub const Thread = rt.Thread;
pub const Err = P.Err;

/// The code of a primitive called name, from f with min..max arguments
/// (max: `any` for a rest argument)
pub const WN = P.WN;
pub const any = P.any;

pub const FALSE = rt.FALSE;
pub const TRUE = rt.TRUE;
pub const NIL = rt.NIL;
pub const UNSPEC = rt.UNSPEC;
pub const EOF = rt.EOF;

pub inline fn boolean(b: bool) Word {
    return if (b) rt.TRUE else rt.FALSE;
}

// --- arguments ---------------------------------------------------------------

/// Argument i (0-based) of the running primitive
pub const arg = P.arg;

/// The number of arguments of the running primitive
pub inline fn argc(t: *Thread) usize {
    return t.argc;
}

/// Argument i as an exact integer (a type error otherwise)
pub const intArg = P.intArg;

/// Argument i as a string (a type error otherwise)
pub const stringArg = P.stringArg;

/// "wrong argument type" for the running primitive
pub const argTypeError = P.argTypeError;

/// An error with a message and irritants, for `return raise(...)`
pub const raise = P.raise;

// --- values -----------------------------------------------------------------

pub const fix = rt.fix;
pub const unfix = rt.unfix;
pub const isFix = rt.isFix;
pub const isPair = rt.isPair;
pub const car = rt.car;
pub const cdr = rt.cdr;

pub fn isString(w: Word) bool {
    return data.isString(w);
}

/// The UTF-8 bytes of string s, valid until the primitive returns
pub const toUtf8 = data.toUtf8;

/// The symbol called name
pub const intern = data.intern;

/// The name of symbol w
pub const symbolName = data.symbolName;

// --- allocation -------------------------------------------------------------

/// Words to reserve for a string of n bytes of UTF-8 (an upper bound)
pub fn stringWords(n: usize) usize {
    return data.stringWords(n, true);
}

/// Words to reserve for n pairs (a list of n elements)
pub fn listWords(n: usize) usize {
    return 3 * n;
}

/// A new string with the characters of utf8; reserve stringWords first
pub const string = data.heapStringUtf8;

/// A new pair; reserve listWords first
pub inline fn cons(t: *Thread, a: Word, d: Word) Word {
    return t.cons(a, d);
}

/// A list of the values in items; reserve listWords(items.len) first
pub fn list(t: *Thread, items: []const Word) Word {
    var l = rt.NIL;
    var i = items.len;
    while (i > 0) {
        i -= 1;
        l = t.cons(items[i], l);
    }
    return l;
}

// --- blocking calls ---------------------------------------------------------

pub const blockingBegin = rt.blockingBegin;
pub const blockingEnd = rt.blockingEnd;

/// Sleep for ms milliseconds (a blocking call of its own)
pub const sleepMs = os.sleepMs;
