//! The module scm_extensions of a program without native extensions. With
//! scmc --native, the driver passes a generated module of the same shape:
//! `pub const modules = .{ @import("scm_ext0"), ... };`, one module per
//! extension file (rtmain.zig exports their primitives).
pub const modules = .{};
