//! eSpeak NG front end (English): text -> clauses -> words -> phonemes.
pub const defs = @import("translate_defs.zig");
pub const state = @import("translate_state.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
