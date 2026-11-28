//! eSpeak NG front end (English): text -> clauses -> words -> phonemes.
pub const defs = @import("translate_defs.zig");
pub const state = @import("translate_state.zig");
pub const util = @import("translate_util.zig");
pub const phonemes = @import("phonemes.zig");
pub const dict = @import("dict.zig");
pub const numbers = @import("numbers.zig");
pub const readclause = @import("readclause.zig");
pub const intonation = @import("intonation.zig");
pub const interpret = @import("interpret.zig");
pub const phonemelist = @import("phonemelist.zig");
pub const translateword = @import("translateword.zig");
pub const translate = @import("translate.zig");
pub const textphon = @import("textphon.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
