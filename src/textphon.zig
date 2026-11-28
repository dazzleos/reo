//! espeak_TextToPhonemes(): one line of text -> one phoneme string per clause
//! (eSpeak ASCII mnemonics, phoneme_mode 0), each followed by a newline.
const std = @import("std");
const st = @import("translate_state.zig");
const dict = @import("dict.zig");
const translate = @import("translate.zig");
const readclause = @import("readclause.zig");

/// Append the phonemes of `text` (clause by clause, '\n' after each) to `out`.
/// translate.Init() must have been called.
pub fn phonemize(gpa: std.mem.Allocator, text: [:0]const u8, out: *std.ArrayList(u8)) !void {
    translate.InitText();
    readclause.SetText(text);
    var buf: [4096]u8 = undefined;
    while (true) {
        translate.TranslateClauseWithTerminator(&st.translator, null, null);
        const n = dict.GetTranslatedPhonemeString(st.phoneme_list[0..st.n_phoneme_list], &buf);
        try out.appendSlice(gpa, buf[0..n]);
        try out.append(gpa, '\n');
        if (readclause.Eof()) break;
    }
}
