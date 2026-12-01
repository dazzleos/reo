//! Translator state and front-end globals shared by the translate*, dict,
//! numbers, readclause and intonation modules.  This port supports a single
//! language (English, "en-us"), so there is one translator and no
//! translator2/translator3.
//!
//! Pointers into the compiled dictionary (`en_dict`, embedded in the binary)
//! are represented as `u32` byte offsets into `Translator.data` (0 means
//! "null": offset 0 is never a valid rule/list pointer as the file starts
//! with a header).

const types = @import("types.zig");

pub const Translator = struct {
    lengths: @import("../phonemes/lengths.zig").State = .{},
    phoneme_list: @import("../phonemes/list.zig").State = .{},
    intonation: @import("../phonemes/intonation.zig").State = .{},
    dictionary: @import("dictionary.zig").State = .{},
    word: @import("word.zig").State = .{},
    numbers: @import("numbers.zig").State = .{},
    clause: @import("clause.zig").State = .{},
    reader: @import("reader.zig").State = .{},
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
    letter_bits_offset: i32 = 0,

    /// index1=option, index2 by 0=. 1=, 2=?, 3=! 4=none
    punct_to_tone: [types.intonation_types][types.punct_intonations]u8 = undefined,

    /// the whole compiled dictionary file (en_dict)
    data: []const u8 = &[_]u8{},
    /// the translation rules (language_1) within `data`
    data_dictrules: ?[*]const u8 = null,
    /// the dictionary lookup list (language_2) within `data`
    data_dictlist: ?[*]const u8 = null,
    dict_hashtab: [types.max_hash_dict]?[*]const u8 = @splat(null),
    letterGroups: [types.max_letter_groups]?[*]const u8 = @splat(null),

    // groups1 and groups2 point into `data`, set up by initGroups()
    // the two-letter rules for each letter must be consecutive in the language_rules source
    groups1: [256]?[*]const u8 = @splat(null),
    groups3: [128]?[*]const u8 = @splat(null),
    groups2: [types.max_rule_group2]?[*]const u8 = @splat(null),
    groups2_name: [types.max_rule_group2]u32 = @splat(0),
    n_groups2: i32 = 0,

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
    clause_terminator: i32 = 0,
    /// the clause text being translated, up to translator->clause_end.
    /// In C this buffer is a local of TranslateClause, so text in any buffer
    /// of a deeper call (a $textmode replacement) compares as before its end.
    clause_buf: []const u8 = &.{},
    clause_end: usize = 0,

    /// C's `word_end < translator->clause_end`
    pub fn beforeClauseEnd(tr: *Translator, p: [*]const u8) bool {
        const off = @intFromPtr(p) -% @intFromPtr(tr.clause_buf.ptr);
        return off >= tr.clause_buf.len or off < tr.clause_end;
    }
};

/// The main (and only) translator.
/// The one translator (English).
pub var current: Translator = .{};
pub var dictionary_name: [40]u8 = @splat(0);
/// a word translated into phoneme codes (word_phonemes in translate.c)
pub var word_phonemes: [types.max_word_phonemes]u8 = @splat(0);

// options (see translate.c)
pub var option_tone_flags: i32 = 0;
pub var option_capitals: i32 = 0;
pub var option_punctuation: i32 = 0;
pub var option_endpause: i32 = 0;
pub var option_sayas: i32 = 0;
pub var option_wordgap: i32 = 0;
pub var option_linelength: i32 = 0;
pub var dictionary_skipwords: i32 = 0;
pub var pre_pause: i32 = 0;

// first stage of text->phonemes (ph_list2 in translate.c): uses the synthflags,
// phcode, stresslevel, sourceix, wordstress and tone_ph fields of Phoneme
pub var n_ph_list2: usize = 0;
pub var ph_list2: [types.max_phoneme_list]types.Phoneme = @splat(.{});

// the phonemes of the current clause (phoneme_list in synthesize.c)
pub var n_phoneme_list: usize = 0;
pub var phoneme_list: [types.max_phoneme_list + 4]types.Phoneme = @splat(.{});
