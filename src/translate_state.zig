// Ported from eSpeak NG (translate.h: Translator and global state).
//
// Copyright (C) 2005 to 2014 by Jonathan Duddington
// email: jonsd@users.sourceforge.net
// Copyright (C) 2015-2017, 2020 Reece H. Dunn
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program; if not, see: <http://www.gnu.org/licenses/>.

//! Translator state and front-end globals shared by the translate*, dict,
//! numbers, readclause and intonation modules.  This port supports a single
//! language (English, "en-us"), so there is one translator and no
//! translator2/translator3.
//!
//! Pointers into the compiled dictionary (`en_dict`, embedded in the binary)
//! are represented as `u32` byte offsets into `Translator.data` (0 means
//! "null": offset 0 is never a valid rule/list pointer as the file starts
//! with a header).

const defs = @import("translate_defs.zig");

pub const Translator = struct {
    langopts: defs.LanguageOptions = .{},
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
    punct_to_tone: [defs.INTONATION_TYPES][defs.PUNCT_INTONATIONS]u8 = undefined,

    /// the whole compiled dictionary file (en_dict)
    data: []const u8 = &[_]u8{},
    /// the translation rules (language_1) within `data`
    data_dictrules: ?[*]const u8 = null,
    /// the dictionary lookup list (language_2) within `data`
    data_dictlist: ?[*]const u8 = null,
    dict_hashtab: [defs.N_HASH_DICT]?[*]const u8 = @splat(null),
    letterGroups: [defs.N_LETTER_GROUPS]?[*]const u8 = @splat(null),

    // groups1 and groups2 point into `data`, set up by InitGroups()
    // the two-letter rules for each letter must be consecutive in the language_rules source
    groups1: [256]?[*]const u8 = @splat(null),
    groups3: [128]?[*]const u8 = @splat(null),
    groups2: [defs.N_RULE_GROUP2]?[*]const u8 = @splat(null),
    groups2_name: [defs.N_RULE_GROUP2]u32 = @splat(0),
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
    prev_dict_flags: [2]i32 = .{ 0, 0 },
    clause_terminator: i32 = 0,
    /// the clause text being translated, up to translator->clause_end.
    /// In C this buffer is a local of TranslateClause, so text in any buffer
    /// of a deeper call (a $textmode replacement) compares as before its end.
    clause_buf: []const u8 = &.{},
    clause_end: usize = 0,

    /// C's `word_end < translator->clause_end`
    pub fn beforeClauseEnd(tr: *const Translator, p: [*]const u8) bool {
        const off = @intFromPtr(p) -% @intFromPtr(tr.clause_buf.ptr);
        return off >= tr.clause_buf.len or off < tr.clause_end;
    }
};

/// The main (and only) translator.
pub var translator: Translator = .{};
pub var dictionary_name: [40]u8 = @splat(0);
/// a word translated into phoneme codes (word_phonemes in translate.c)
pub var word_phonemes: [defs.N_WORD_PHONEMES]u8 = @splat(0);

// options (see translate.c)
pub var option_tone_flags: i32 = 0;
pub var option_phonemes: i32 = 0;
pub var option_capitals: i32 = 0;
pub var option_punctuation: i32 = 0;
pub var option_endpause: i32 = 0;
pub var option_sayas: i32 = 0;
pub var option_wordgap: i32 = 0;
pub var option_linelength: i32 = 0;
pub var dictionary_skipwords: i32 = 0;
pub var pre_pause: i32 = 0;

// first stage of text->phonemes (ph_list2 in translate.c): uses the synthflags,
// phcode, stresslevel, sourceix, wordstress and tone_ph fields of PhonemeList
pub var n_ph_list2: usize = 0;
pub var ph_list2: [defs.N_PHONEME_LIST]defs.PhonemeList = @splat(.{});

// the phonemes of the current clause (phoneme_list in synthesize.c)
pub var n_phoneme_list: usize = 0;
pub var phoneme_list: [defs.N_PHONEME_LIST + 1]defs.PhonemeList = @splat(.{});
