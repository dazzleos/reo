//! Translator state: the text to phonemes side of a speaker.  A speaker has
//! a translator for its language (see languages.zig) and, for the words and
//! letters its dictionary leaves to English, English translators; they share
//! the speaker's text state (`Shared`).

const std = @import("std");
const types = @import("types.zig");
const Language = @import("languages.zig").Language;
const Cursor = @import("cursor.zig").Cursor;

/// The text side of a speaker that all its translators share: the clause
/// being read and translated, the phoneme lists and the options.
pub const Shared = struct {
    /// the speaker's translator for its own language
    main: *Translator = undefined,
    /// the phoneme table of the speaker's language
    phoneme_tab_ix: usize = 0,
    /// the translators for words and letters of another language (eSpeak
    /// NG's translator2 and translator3), set up when first needed: English
    /// (built in), or a language whose dictionary the speaker was given
    alternates: [2]Alternate = .{ .{}, .{} },
    /// the speaker's language, and the dictionaries it was given
    language: Language = .en_us,
    dictionaries: []const Dictionary = &.{},
    /// say exactly what eSpeak NG says: no other languages' words found
    /// (see foreign.zig)
    like_espeak: bool = false,
    list_builder: @import("../phonemes/list.zig").State = .{},
    intonation: @import("../phonemes/intonation.zig").State = .{},
    dictionary: @import("dictionary.zig").State = .{},
    word: @import("word.zig").State = .{},
    numbers: @import("numbers.zig").State = .{},
    clause: @import("clause.zig").State = .{},
    reader: @import("reader.zig").State = .{},

    /// a word translated into phoneme codes
    word_phonemes: types.Phonemes = .{},

    // options
    option_tone_flags: i32 = 0,
    option_capitals: i32 = 0,
    option_punctuation: i32 = 0,
    option_endpause: i32 = 0,
    option_sayas: i32 = 0,
    option_wordgap: i32 = 0,
    option_linelength: i32 = 0,
    dictionary_skipwords: usize = 0,
    pre_pause: i32 = 0,

    // first stage of text->phonemes: uses the synthflags,
    // phcode, stresslevel, sourceix, wordstress and tone_ph fields of Phoneme
    n_ph_list2: usize = 0,
    ph_list2: [types.max_phoneme_list]types.Phoneme = @splat(.{}),

    // the phonemes of the current clause
    n_phoneme_list: usize = 0,
    phoneme_list: [types.max_phoneme_list + 4]types.Phoneme = @splat(.{}),

    /// `language`'s dictionary: English's is built in, the others' are the
    /// speaker's (another language's with the same dictionary, as Portugal's
    /// and Brazil's are, will do).
    pub fn dictionaryOf(s: *const Shared, language: Language) ?[]const u8 {
        if (language.isEnglish()) return @import("languages.zig").english_dictionary;
        for (s.dictionaries) |d| if (d.language == language) return d.data;
        for (s.dictionaries) |d| if (std.mem.eql(u8, d.language.dictionaryName(), language.dictionaryName())) return d.data;
        return null;
    }
};

pub const Alternate = struct {
    translator: ?*Translator = null,
    /// The language it is set up for, if it is.
    language: ?Language = null,
};

/// A language's compiled eSpeak NG dictionary (es_dict, ...).
pub const Dictionary = struct {
    language: Language,
    data: []const u8,
};

/// A translator for one language: its settings, dictionary and word state.
/// A speaker has one for its language, and may have another for the words
/// its dictionary marks as English.
pub const Translator = struct {
    /// the speaker's state, shared with its other translator
    shared: *Shared = undefined,
    lengths: @import("../phonemes/lengths.zig").State = .{},
    langopts: types.LanguageOptions = .{},
    translator_name: i32 = 0,
    transpose_max: i32 = 0,
    transpose_min: i32 = 0,
    /// transposition map for character codes (null for none)
    transpose_map: ?[]const u8 = null,
    dictionary_name: [40]u8 = @splat(0),

    phonemes_repeat: [20]u8 = @splat(0),
    phonemes_repeat_count: i32 = 0,
    phoneme_tab_ix: i32 = 0,

    stress_amps: [8]u8 = .{ 18, 18, 20, 20, 20, 22, 22, 20 },
    stress_lengths: [8]i16 = .{ 182, 140, 220, 220, 220, 240, 260, 280 },
    dict_condition: i32 = 0,
    dict_min_size: i32 = 0,
    /// single chars + apostrophe treated as words (code points, 0 terminated)
    char_plus_apostrophe: []const u21 = &[_]u21{},
    /// allow these punctuation characters within words (code points)
    punct_within_word: []const u21 = &[_]u21{'\''},
    /// pairs (character, replacement), terminated by (0, 0)
    chars_ignore: []const [2]u16 = &[_][2]u16{ .{ 0xad, 1 }, .{ 0x200c, 1 } },

    /// holds properties of characters: vowel, consonant, etc for pronunciation rules
    letter_bits: [256]u8 = @splat(0),
    /// letter groups 0 to 7 given as lists of letters instead (Vietnamese's
    /// vowels, with their tone marks)
    letter_lists: [8]?[]const u21 = @splat(null),
    /// pairs of letters given codes of their own when a word is packed
    /// (each the first letter's code plus the second's << 8, ascending)
    frequent_pairs: ?[]const u16 = null,
    letter_bits_offset: i32 = 0,

    /// index1=option, index2 by 0=. 1=, 2=?, 3=! 4=none
    punct_to_tone: [types.intonation_types][types.punct_intonations]u8 = undefined,

    /// the whole compiled dictionary file (en_dict, es_dict, ...)
    data: []const u8 = &[_]u8{},
    /// where each hash value's list of words starts in `data`
    dict_hashtab: [types.max_hash_dict]usize = @splat(0),
    /// where each letter group's strings start in `data`
    letter_groups: [types.max_letter_groups]?usize = @splat(null),

    // Where the rule groups start in `data`: groups1 for single letters,
    // groups3 for letters beyond the letter base and groups2 for pairs.  The
    // two-letter rules for each letter are consecutive.
    groups1: [256]?usize = @splat(null),
    groups3: [128]?usize = @splat(null),
    groups2: [types.max_rule_group2]usize = @splat(0),
    groups2_name: [types.max_rule_group2]u32 = @splat(0),
    n_groups2: usize = 0,

    groups2_count: [256]u8 = @splat(0),
    groups2_start: [256]u8 = @splat(0),

    expect_verb: i32 = 0,
    expect_past: i32 = 0,
    expect_verb_s: i32 = 0,
    expect_noun: i32 = 0,
    prev_last_stress: i32 = 0,

    word_vowel_count: i32 = 0,
    word_stressed_count: i32 = 0,

    clause_upper_count: i32 = 0,
    clause_lower_count: i32 = 0,

    prepause_timeout: i32 = 0,
    end_stressed_vowel: i32 = 0,
    prev_dict_flags: types.DictFlags = .{},
    clause_terminator: types.Terminator = .{},
    /// the clause text being translated, up to clause_end.  Text in any other
    /// buffer (such as a $textmode replacement) counts as before its end.
    clause_buf: []const u8 = &.{},
    clause_end: usize = 0,

    /// Is `p` before the end of the clause?  (True outside the clause
    /// buffer: eSpeak NG compares the addresses.)
    pub fn beforeClauseEnd(tr: *Translator, p: Cursor) bool {
        const off = (@intFromPtr(p.buf.ptr) + p.pos) -% @intFromPtr(tr.clause_buf.ptr);
        return off >= tr.clause_buf.len or off < tr.clause_end;
    }
};
