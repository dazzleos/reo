//! Front-end API: text -> clauses of phonemes (the input of the synthesizer).
//!
//! Typical use (see front_main.zig):
//!     if (!clause.init()) return error.InitFailed;
//!     textphon.begin(text);                    // text: []const u8, UTF-8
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
const types = @import("types.zig");
const translator = @import("translator.zig");
const Translator = translator.Translator;
const dictionary = @import("dictionary.zig");
const clause = @import("clause.zig");
const reader = @import("reader.zig");
const intonation = @import("../phonemes/intonation.zig");

/// Result of translating one clause.
pub const Clause = struct {
    /// clause intonation type: 0=. 1=, 2=? 3=! 4=none
    tone: i32,
    /// clause terminator bits (CLAUSE_*)
    terminator: i32,
    /// phoneme_list[0..n_phoneme_list] (same storage as state.phoneme_list)
    list: []types.Phoneme,
};

/// Start reading a new text.  The slice must stay valid until all clauses are read.
pub fn begin(tr: *Translator, text: []const u8) void {
    clause.initText(tr);
    reader.setText(tr, text);
}

/// True when all clauses of the text have been read.
pub fn eof(tr: *Translator) bool {
    return reader.eof(tr);
}

/// Translate the next clause and calculate its pitches (TranslateClause + CalcPitches).
pub fn nextClause() Clause {
    var tone: i32 = 0;
    var terminator: i32 = 0;
    clause.translateClauseWithTerminator(&translator.current, &tone, &terminator);
    const list = translator.phoneme_list[0..translator.n_phoneme_list];
    intonation.calcPitches(&translator.current, tone, list);
    return .{ .tone = tone, .terminator = terminator, .list = list };
}

/// Append the phonemes of `text` (clause by clause, '\n' after each) to `out`.
/// clause.init() must have been called.
pub fn phonemize(tr: *Translator, gpa: std.mem.Allocator, text: []const u8, out: *std.ArrayList(u8)) !void {
    begin(tr, text);
    var buf: [4096]u8 = undefined;
    while (true) {
        clause.translateClauseWithTerminator(&translator.current, null, null);
        const n = dictionary.getTranslatedPhonemeString(translator.phoneme_list[0..translator.n_phoneme_list], &buf);
        try out.appendSlice(gpa, buf[0..n]);
        try out.append(gpa, '\n');
        if (reader.eof(tr)) break;
    }
}

/// Dump the clauses of `text` in the format of test/phlist/NNN.phl (only the
/// "clause", "nph" and "ph" lines), after CalcPitches.
pub fn dumpPhl(tr: *Translator, gpa: std.mem.Allocator, text: []const u8, out: *std.ArrayList(u8)) !void {
    begin(tr, text);
    var k: usize = 0;
    while (true) : (k += 1) {
        const c = nextClause();
        const n = c.list.len;
        try appendFmt(gpa, out, "clause {d}\nnph {d}\n", .{ k, n });
        var ix: usize = 0;
        while (ix < n + 3 and ix <= types.max_phoneme_list) : (ix += 1) {
            const p = &translator.phoneme_list[ix];
            try appendFmt(gpa, out, "ph {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
                ix,       p.synthflags, p.phcode,                    p.stresslevel, p.sourceix, p.wordstress, p.tone_ph,
                p.length, p.env,        p.type,                      p.prepause,    p.amp,      p.newword,    p.pitch1,
                p.pitch2, p.std_length, if (p.ph) |q| q.code else 0,
            });
        }
        if (reader.eof(tr)) break;
    }
}

fn appendFmt(gpa: std.mem.Allocator, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
    var buf: [256]u8 = undefined;
    try out.appendSlice(gpa, try std.fmt.bufPrint(&buf, fmt, args));
}
