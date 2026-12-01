//! Text to speech for English (the eSpeak NG "en-us" voice).
//!
//! Output is 16 bit mono samples at `sample_rate`.
//!
//! All at once:
//!
//!     const samples = try speak.say(gpa, "Hello world.");
//!     defer gpa.free(samples);
//!
//! Streamed, a sound card buffer at a time:
//!
//!     var speech = try speak.Speech.init("Hello world.");
//!     var buf: [1024]i16 = undefined;
//!     while (true) {
//!         const n = speech.read(&buf);
//!         if (n == 0) break;
//!         play(buf[0..n]);
//!     }
//!
//! Step by step, text -> phonemes -> waveform:
//!
//!     var phonemizer = try speak.Phonemizer.init("Hello world.");
//!     while (phonemizer.next()) |clause| {
//!         var text_buf: [512]u8 = undefined;
//!         std.debug.print("{s}\n", .{clause.phonemeString(&text_buf)}); // h@l'oU w'3:ld
//!         var waveform = speak.Waveform.init(clause);
//!         while (true) {
//!             const n = waveform.read(&buf);
//!             if (n == 0) break;
//!             play(buf[0..n]);
//!         }
//!     }
//!
//! The engine has a single state: only one text can be in progress at a
//! time, and a clause must be synthesised before the next one is read.
const std = @import("std");

/// The engine's modules, for tools and tests.
pub const internal = struct {
    // text -> phonemes
    pub const reader = @import("text/reader.zig");
    pub const clause = @import("text/clause.zig");
    pub const word = @import("text/word.zig");
    pub const dictionary = @import("text/dictionary.zig");
    pub const numbers = @import("text/numbers.zig");
    pub const characters = @import("text/characters.zig");
    pub const translator = @import("text/translator.zig");
    pub const types = @import("text/types.zig");
    pub const phonemize = @import("text/phonemize.zig");
    // phonemes of a clause
    pub const phoneme_table = @import("phonemes/table.zig");
    pub const phoneme_list = @import("phonemes/list.zig");
    pub const program = @import("phonemes/program.zig");
    pub const intonation = @import("phonemes/intonation.zig");
    pub const lengths = @import("phonemes/lengths.zig");
    // phonemes -> samples
    pub const commands = @import("synth/commands.zig");
    pub const generator = @import("synth/generator.zig");
    pub const synth_types = @import("synth/types.zig");
    pub const voice = @import("synth/voice.zig");
    pub const phl = @import("synth/phl.zig");
};

const translator = internal.translator;
const phonemize = internal.phonemize;
const lengths = internal.lengths;
const commands = internal.commands;
const generator = internal.generator;
const Synth = internal.synth_types.Synth;
const phl = internal.phl;

/// Samples per second of the output.
pub const sample_rate = 22050;

/// One phoneme of a clause, with its length, pitch and stress.
pub const Phoneme = internal.types.Phoneme;

pub const Error = error{InitFailed};

var initialised = false;

fn ensureInit(synth: *Synth) Error!void {
    const tr = &translator.current;
    if (initialised) return;
    if (!internal.clause.init(tr)) return error.InitFailed;
    synth.voice = internal.voice.en_us;
    synth.lang_param = translator.current.langopts.param;
    commands.init(synth, internal.voice.en_us_phonemes) catch return error.InitFailed;
    lengths.initSpeed(synth, tr);
    initialised = true;
}

/// A clause of text (up to a punctuation mark) as phonemes, ready to synthesise.
pub const Clause = struct {
    /// The phonemes; entry 0 continues the previous clause.
    phonemes: []Phoneme,
    /// `phonemes` and the three entries after it, which the synthesiser reads.
    padded: []Phoneme,

    /// The phonemes as eSpeak mnemonics, e.g. "h@l'oU w'3:ld", in `buf`.
    pub fn phonemeString(self: Clause, buf: []u8) []const u8 {
        const n = internal.dictionary.getTranslatedPhonemeString(self.phonemes, buf);
        return buf[0..n];
    }
};

/// Text -> phonemes, a clause at a time.  `text` (UTF-8) must stay valid
/// while the phonemizer is used.
pub const Phonemizer = struct {
    done: bool = false,

    pub fn init(text: []const u8) Error!Phonemizer {
        const synth = &internal.synth_types.current;
        const tr = &translator.current;
        try ensureInit(synth);
        phonemize.begin(tr, text);
        return .{};
    }

    /// The next clause, or null at the end of the text.  The clause is only
    /// valid until the next call.
    pub fn next(self: *Phonemizer) ?Clause {
        const synth = &internal.synth_types.current;
        const tr = &translator.current;
        if (self.done) return null;
        const c = phonemize.nextClause(tr);
        const n = c.list.len;
        lengths.calcLengths(synth, &translator.current, tr.phoneme_list[0..], n);
        synth.embedded_list = @splat(0);
        if (phonemize.eof(tr)) self.done = true;
        return .{ .phonemes = tr.phoneme_list[0..n], .padded = tr.phoneme_list[0 .. n + 3] };
    }
};

/// The synthesiser produces samples in chunks of this size (eSpeak NG's
/// 60 ms buffer); it keeps the output identical to eSpeak NG's.
const chunk_len = 1324;

/// Phonemes -> waveform for one clause.
pub const Waveform = struct {
    list: []Phoneme,
    /// phonemes still to be queued for the synthesiser
    n_phonemes: usize,
    chunk: [chunk_len]i16 = undefined,
    chunk_n: usize = 0,
    chunk_pos: usize = 0,
    finished: bool = false,

    pub fn init(clause: Clause) Waveform {
        const synth = &internal.synth_types.current;
        var w: Waveform = .{
            .list = clause.padded,
            .n_phonemes = clause.phonemes.len,
        };
        _ = commands.generate(synth, w.list, &w.n_phonemes, false);
        return w;
    }

    /// Fill `buf` with the next samples; returns how many were written,
    /// 0 when the clause is finished.
    pub fn read(self: *Waveform, buf: []i16) usize {
        const synth = &internal.synth_types.current;
        var n: usize = 0;
        while (n < buf.len) {
            if (self.chunk_pos < self.chunk_n) {
                const k = @min(buf.len - n, self.chunk_n - self.chunk_pos);
                @memcpy(buf[n..][0..k], self.chunk[self.chunk_pos..][0..k]);
                n += k;
                self.chunk_pos += k;
                continue;
            }
            if (self.finished) break;
            self.chunk_n = generator.fill(synth, &self.chunk);
            self.chunk_pos = 0;
            if (commands.generate(synth, self.list, &self.n_phonemes, true) == 0 and generator.wcmdqUsed(synth) == 0)
                self.finished = true;
        }
        return n;
    }
};

/// Text -> waveform, streamed.  `text` (UTF-8) must stay valid while the
/// speech is read.
pub const Speech = struct {
    phonemizer: Phonemizer,
    waveform: Waveform,

    pub fn init(text: []const u8) Error!Speech {
        var phonemizer = try Phonemizer.init(text);
        const clause = phonemizer.next().?; // there is always at least one clause
        return .{ .phonemizer = phonemizer, .waveform = Waveform.init(clause) };
    }

    /// Fill `buf` with the next samples; returns how many were written,
    /// 0 when the text is finished.
    pub fn read(self: *Speech, buf: []i16) usize {
        var n: usize = 0;
        while (n < buf.len) {
            const k = self.waveform.read(buf[n..]);
            n += k;
            if (k == 0) {
                const clause = self.phonemizer.next() orelse break;
                self.waveform = Waveform.init(clause);
            }
        }
        return n;
    }
};

/// Speak `text` (UTF-8): all of its samples.  The caller owns the result.
pub fn say(gpa: std.mem.Allocator, text: []const u8) (Error || std.mem.Allocator.Error)![]i16 {
    var speech = try Speech.init(text);
    var samples: std.ArrayList(i16) = .empty;
    errdefer samples.deinit(gpa);
    var buf: [4096]i16 = undefined;
    while (true) {
        const n = speech.read(&buf);
        if (n == 0) break;
        try samples.appendSlice(gpa, buf[0..n]);
    }
    return samples.toOwnedSlice(gpa);
}

/// Write the phoneme list of every clause of `text`, after CalcLengths, in
/// the "ph" line format of the C reference's .phl dumps (for debugging).
pub fn dumpPhl(gpa: std.mem.Allocator, text: []const u8, out: *std.ArrayList(u8)) !void {
    var phonemizer = try Phonemizer.init(text);
    var k: usize = 0;
    while (phonemizer.next()) |clause| : (k += 1) {
        var buf: [256]u8 = undefined;
        try out.appendSlice(gpa, try std.fmt.bufPrint(&buf, "clause {d}\n", .{k}));
        for (clause.padded, 0..) |p, ix| {
            try out.appendSlice(gpa, try std.fmt.bufPrint(&buf, "ph {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
                ix,       p.synthflags, p.phcode,                    p.stresslevel, p.sourceix, p.wordstress, p.tone_ph,
                p.length, p.env,        p.type,                      p.prepause,    p.amp,      p.newword,    p.pitch1,
                p.pitch2, p.std_length, if (p.ph) |q| q.code else 0,
            }));
        }
    }
}

test {
    std.testing.refAllDecls(@This());
}
