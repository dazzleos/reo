//! eSpeak NG front end (English): text -> clauses -> words -> phonemes.
pub const defs = @import("translate_defs.zig");
pub const state = @import("translate_state.zig");
pub const util = @import("translate_util.zig");
pub const phonemes = @import("phonemes.zig");
pub const dict = @import("dict.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
