//! Reo, a speech synthesiser derived from eSpeak NG, which says what eSpeak
//! NG says: English (America, Great Britain and New Zealand), Māori,
//! Hindi, Nepali, Marathi, Punjabi, Gujarati, Odia, Bengali, Telugu,
//! Tamil, Kannada, Malayalam, Urdu, Russian, Ukrainian, Turkish, Vietnamese, Indonesian, Italian, Persian,
//! Swahili, Polish, Malay, Dutch, Romanian, Spanish, French, German,
//! Portuguese (Brazil and Portugal), Arabic, Japanese, Mandarin Chinese and
//! Korean. English also says other languages' words in them (see
//! text/foreign.zig): Spanish words, and in New Zealand English, Māori
//! words.
//!
//! Output is 16 bit mono samples at `sample_rate`.  A `Speaker` holds the
//! whole engine for one language; speakers are independent of each other.
//!
//!     const speaker = try reo.Speaker.create(gpa, .{});  // English
//!     defer speaker.destroy(gpa);
//!
//! Other languages need their compiled eSpeak NG dictionary (es_dict, ...),
//! which must stay valid while the speaker is used:
//!
//!     const spanish = try reo.Speaker.create(gpa, .{ .language = .es, .dictionaries = &.{.{ .language = .es, .data = es_dict }} });
//!
//! All at once:
//!
//!     const samples = try speaker.say(gpa, "Hello world.");
//!     defer gpa.free(samples);
//!
//! Streamed, a sound card buffer at a time:
//!
//!     var speech = speaker.speech("Hello world.");
//!     var buf: [1024]i16 = undefined;
//!     while (true) {
//!         const n = speech.read(&buf);
//!         if (n == 0) break;
//!         play(buf[0..n]);
//!     }
//!
//! Step by step, text -> phonemes -> waveform:
//!
//!     var phonemizer = speaker.phonemizer("Hello world.");
//!     while (phonemizer.next()) |clause| {
//!         var text_buf: [512]u8 = undefined;
//!         std.debug.print("{s}\n", .{clause.phonemeString(&text_buf)}); // h@l'oU w'3:ld
//!         var waveform = speaker.waveform(clause);
//!         while (true) {
//!             const n = waveform.read(&buf);
//!             if (n == 0) break;
//!             play(buf[0..n]);
//!         }
//!     }
//!
//! A speaker speaks one text at a time, a clause after the one before.  Like
//! eSpeak NG, it carries a little state from one text to the next.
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
    pub const languages = @import("text/languages.zig");
    pub const foreign = @import("text/foreign.zig");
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

pub const Language = internal.languages.Language;

pub const Error = error{ NoDictionary, BadDictionary, InitFailed } || std.mem.Allocator.Error;

/// English's dictionary (en_dict), built in.
pub const english_dictionary = internal.languages.english_dictionary;

/// A language's compiled eSpeak NG dictionary (es_dict, ...).
pub const Dictionary = translator.Dictionary;

pub const Options = struct {
    language: Language = .en_us,
    /// The compiled eSpeak NG dictionaries it may use: its language's (other
    /// than English, whose is built in), and those of the languages it
    /// says words in (Māori words in New Zealand English, Spanish words in
    /// any English).  They must stay valid while the speaker is used.
    dictionaries: []const Dictionary = &.{},
    /// Say exactly what eSpeak NG says: English does not say other
    /// languages' words in them (see text/foreign.zig), as eSpeak NG's
    /// does not.
    like_espeak: bool = false,
};

const Translator = translator.Translator;

/// The text to speech engine: a translator (text -> phonemes) and a
/// synthesiser (phonemes -> samples).
pub const Speaker = struct {
    translator: Translator,
    /// the text state the speaker's translators share
    shared: translator.Shared,
    /// the translators for words of another language (English), set up
    /// when first needed
    alternates: [2]Translator,
    synth: Synth,
    /// the phoneme table in use, shared by the translator and the synthesiser
    phonemes: internal.phoneme_table.Selection,

    pub fn create(gpa: std.mem.Allocator, options: Options) Error!*Speaker {
        const self = try gpa.create(Speaker);
        errdefer gpa.destroy(self);
        self.* = .{ .translator = .{}, .shared = .{ .language = options.language, .dictionaries = options.dictionaries, .like_espeak = options.like_espeak }, .alternates = .{ .{}, .{} }, .synth = .{}, .phonemes = .{} };
        const dict = self.shared.dictionaryOf(options.language) orelse return error.NoDictionary;
        self.translator.shared = &self.shared;
        self.shared.main = &self.translator;
        for (&self.alternates, &self.shared.alternates) |*t, *a| {
            t.shared = &self.shared;
            a.translator = t;
        }
        self.activate();
        const tr = &self.translator;
        const synth = &self.synth;
        internal.languages.setUp(tr, options.language, dict) catch |err| return switch (err) {
            error.BadDictionary => error.BadDictionary,
            else => error.InitFailed,
        };
        synth.voice = internal.voice.of(options.language);
        synth.lang_param = tr.langopts.param;
        commands.init(synth, options.language.phonemeTable()) catch return error.InitFailed;
        lengths.initSpeed(synth, tr);
        return self;
    }

    /// Make this speaker's phoneme table the one in use on this thread (the
    /// API calls do this; only needed when using `internal` directly).
    pub fn activate(self: *Speaker) void {
        internal.phoneme_table.activate(&self.phonemes);
    }

    pub fn destroy(self: *Speaker, gpa: std.mem.Allocator) void {
        gpa.destroy(self);
    }

    /// Speak `text` (UTF-8): all of its samples.  The caller owns the result.
    pub fn say(self: *Speaker, gpa: std.mem.Allocator, text: []const u8) std.mem.Allocator.Error![]i16 {
        var s = self.speech(text);
        var samples: std.ArrayList(i16) = .empty;
        errdefer samples.deinit(gpa);
        var buf: [4096]i16 = undefined;
        while (true) {
            const n = s.read(&buf);
            if (n == 0) break;
            try samples.appendSlice(gpa, buf[0..n]);
        }
        return samples.toOwnedSlice(gpa);
    }

    /// Text -> waveform, streamed.  `text` must stay valid while it is read.
    pub fn speech(self: *Speaker, text: []const u8) Speech {
        var p = self.phonemizer(text);
        const clause = p.next().?; // there is always at least one clause
        return .{ .phonemizer = p, .waveform = self.waveform(clause) };
    }

    /// Text -> phonemes, a clause at a time.  `text` must stay valid while
    /// the phonemizer is used.
    pub fn phonemizer(self: *Speaker, text: []const u8) Phonemizer {
        self.activate();
        phonemize.begin(&self.translator, text);
        return .{ .speaker = self };
    }

    /// Phonemes -> waveform for one clause.
    pub fn waveform(self: *Speaker, clause: Clause) Waveform {
        self.activate();
        var w: Waveform = .{
            .speaker = self,
            .list = clause.padded,
            .n_phonemes = clause.phonemes.len,
        };
        _ = commands.generate(&self.synth, w.list, &w.n_phonemes, false);
        return w;
    }
};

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

/// Text -> phonemes, a clause at a time (see `Speaker.phonemizer`).
pub const Phonemizer = struct {
    speaker: *Speaker,
    done: bool = false,

    /// The next clause, or null at the end of the text.  The clause is only
    /// valid until the next call.
    pub fn next(self: *Phonemizer) ?Clause {
        if (self.done) return null;
        self.speaker.activate();
        const tr = &self.speaker.translator;
        const synth = &self.speaker.synth;
        const c = phonemize.nextClause(tr);
        const n = c.list.len;
        lengths.calcLengths(synth, tr, tr.shared.phoneme_list[0..], n);
        synth.embedded_list = @splat(0);
        if (phonemize.eof(tr)) self.done = true;
        return .{ .phonemes = tr.shared.phoneme_list[0..n], .padded = tr.shared.phoneme_list[0 .. n + 3] };
    }
};

/// The synthesiser produces samples in chunks of this size (eSpeak NG's
/// 60 ms buffer); it keeps the output identical to eSpeak NG's.
const chunk_len = 1324;

/// Phonemes -> waveform for one clause (see `Speaker.waveform`).
pub const Waveform = struct {
    speaker: *Speaker,
    list: []Phoneme,
    /// phonemes still to be queued for the synthesiser
    n_phonemes: usize,
    chunk: [chunk_len]i16 = undefined,
    chunk_n: usize = 0,
    chunk_pos: usize = 0,
    finished: bool = false,

    /// Fill `buf` with the next samples; returns how many were written,
    /// 0 when the clause is finished.
    pub fn read(self: *Waveform, buf: []i16) usize {
        self.speaker.activate();
        const synth = &self.speaker.synth;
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

/// Text -> waveform, streamed (see `Speaker.speech`).
pub const Speech = struct {
    phonemizer: Phonemizer,
    waveform: Waveform,

    /// Fill `buf` with the next samples; returns how many were written,
    /// 0 when the text is finished.
    pub fn read(self: *Speech, buf: []i16) usize {
        var n: usize = 0;
        while (n < buf.len) {
            const k = self.waveform.read(buf[n..]);
            n += k;
            if (k == 0) {
                const clause = self.phonemizer.next() orelse break;
                self.waveform = self.phonemizer.speaker.waveform(clause);
            }
        }
        return n;
    }
};

/// Write the phoneme list of every clause of `text`, after CalcLengths, in
/// the "ph" line format of the C reference's .phl dumps (for debugging).
pub fn dumpPhl(speaker: *Speaker, gpa: std.mem.Allocator, text: []const u8, out: *std.ArrayList(u8)) !void {
    var p = speaker.phonemizer(text);
    var k: usize = 0;
    while (p.next()) |clause| : (k += 1) {
        var buf: [256]u8 = undefined;
        try out.appendSlice(gpa, try std.fmt.bufPrint(&buf, "clause {d}\n", .{k}));
        for (clause.padded, 0..) |ph, ix| {
            try out.appendSlice(gpa, try std.fmt.bufPrint(&buf, "ph {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
                ix,        ph.synthflags.bits(), ph.phcode,                    ph.stresslevel, ph.sourceix, ph.wordstress, ph.tone_ph,
                ph.length, ph.env,               ph.type,                      ph.prepause,    ph.amp,      ph.newword,    ph.pitch1,
                ph.pitch2, ph.std_length,        if (ph.ph) |q| q.code else 0,
            }));
        }
    }
}

test {
    std.testing.refAllDecls(@This());
}
