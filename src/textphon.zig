//! Front-end API: text -> clauses of phonemes (the input of the synthesizer).
//!
//! Typical use (see front_main.zig):
//!     if (!translate.Init()) return error.InitFailed;
//!     textphon.begin(text);                    // text: [:0]const u8, UTF-8
//!     while (!textphon.eof()) {
//!         const c = textphon.nextClause();     // SpeakNextClause() up to CalcLengths
//!         // c.list is phoneme_list[0..n_phoneme_list] (entry 0 is the "previous"
//!         // entry; real phonemes are 1..n-1; entries n.. up to n+2 are readable
//!         // through `state.phoneme_list`), with pitch/stress calculated.
//!         // The back end then runs CalcLengths() and Generate().
//!     }
//!
//! `phonemize()` implements espeak_TextToPhonemes() (phoneme_mode 0).
const std = @import("std");
const defs = @import("translate_defs.zig");
const st = @import("translate_state.zig");
const dict = @import("dict.zig");
const translate = @import("translate.zig");
const readclause = @import("readclause.zig");
const intonation = @import("intonation.zig");

/// Result of translating one clause.
pub const Clause = struct {
    /// clause intonation type: 0=. 1=, 2=? 3=! 4=none
    tone: i32,
    /// clause terminator bits (CLAUSE_*)
    terminator: i32,
    /// phoneme_list[0..n_phoneme_list] (same storage as state.phoneme_list)
    list: []defs.PhonemeList,
};

/// Start reading a new text.  The slice must stay valid until all clauses are read.
pub fn begin(text: [:0]const u8) void {
    translate.InitText();
    readclause.SetText(text);
}

/// True when all clauses of the text have been read.
pub fn eof() bool {
    return readclause.Eof();
}

/// Translate the next clause and calculate its pitches (TranslateClause + CalcPitches).
pub fn nextClause() Clause {
    var tone: i32 = 0;
    var terminator: i32 = 0;
    translate.TranslateClauseWithTerminator(&st.translator, &tone, &terminator);
    const list = st.phoneme_list[0..st.n_phoneme_list];
    intonation.CalcPitches(&st.translator, tone, list);
    return .{ .tone = tone, .terminator = terminator, .list = list };
}

/// Append the phonemes of `text` (clause by clause, '\n' after each) to `out`.
/// translate.Init() must have been called.
pub fn phonemize(gpa: std.mem.Allocator, text: [:0]const u8, out: *std.ArrayList(u8)) !void {
    begin(text);
    var buf: [4096]u8 = undefined;
    while (true) {
        translate.TranslateClauseWithTerminator(&st.translator, null, null);
        const n = dict.GetTranslatedPhonemeString(st.phoneme_list[0..st.n_phoneme_list], &buf);
        try out.appendSlice(gpa, buf[0..n]);
        try out.append(gpa, '\n');
        if (readclause.Eof()) break;
    }
}

/// Dump the clauses of `text` in the format of test/phlist/NNN.phl (only the
/// "clause", "nph" and "ph" lines), after CalcPitches.
pub fn dumpPhl(gpa: std.mem.Allocator, text: [:0]const u8, out: *std.ArrayList(u8)) !void {
    begin(text);
    var k: usize = 0;
    while (true) : (k += 1) {
        const c = nextClause();
        const n = c.list.len;
        try appendFmt(gpa, out, "clause {d}\nnph {d}\n", .{ k, n });
        var ix: usize = 0;
        while (ix < n + 3 and ix <= defs.N_PHONEME_LIST) : (ix += 1) {
            const p = &st.phoneme_list[ix];
            try appendFmt(gpa, out, "ph {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
                ix,       p.synthflags, p.phcode,                    p.stresslevel, p.sourceix, p.wordstress, p.tone_ph,
                p.length, p.env,        p.type,                      p.prepause,    p.amp,      p.newword,    p.pitch1,
                p.pitch2, p.std_length, if (p.ph) |q| q.code else 0,
            });
        }
        if (readclause.Eof()) break;
    }
}

fn appendFmt(gpa: std.mem.Allocator, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
    var buf: [256]u8 = undefined;
    try out.appendSlice(gpa, try std.fmt.bufPrint(&buf, fmt, args));
}
