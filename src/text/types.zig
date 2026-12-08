//! Constants and record types shared by the front end and the synthesizer.

const std = @import("std");

pub const ctrl_embedded = 0x01;
pub const replaced_e = 'E';

pub const max_word_phonemes = 200;
pub const max_word_bytes = 160;
pub const max_phoneme_bytes = 160;
pub const max_clause_words = 300;
pub const max_tr_source = 800;

pub const max_rule_group2 = 120;
pub const max_hash_dict = 1024;
pub const max_letter_groups = 95;

// dictionary flags, word 1
/// Flags of accented letter data (numbers.zig): the accent is said first.
/// The first word of a dictionary entry's flags: how to say the word.
pub const DictAttributes = packed struct(u32) {
    /// bits 0-2: the stressed syllable, if not 0; 8: a word with no primary stress
    stress: u4 = 0,
    _unused4: u3 = 0,
    skipwords: bool = false,
    prepause: bool = false,
    stress_end: bool = false,
    stress_end2: bool = false,
    unstress_end: bool = false,
    spellword: bool = false,
    abbrev: bool = false,
    doubling: bool = false,
    /// $alt1 .. $alt7
    alt1: bool = false,
    alt2: bool = false,
    alt3: bool = false,
    alt4: bool = false,
    alt5: bool = false,
    alt6: bool = false,
    alt7: bool = false,
    _unused22: bool = false,
    combine: bool = false,
    allow_dot: bool = false,
    needs_dot: bool = false,
    was_unpronouncable: bool = false,
    max3: bool = false,
    pause1: bool = false,
    textmode: bool = false,
    found_attributes: bool = false,
    found: bool = false,

    pub const none: DictAttributes = .{};

    pub fn bits(f: DictAttributes) u32 {
        return @bitCast(f);
    }

    pub fn any(f: DictAttributes, mask: DictAttributes) bool {
        return f.bits() & mask.bits() != 0;
    }

    pub fn with(f: DictAttributes, other: DictAttributes) DictAttributes {
        return @bitCast(f.bits() | other.bits());
    }

    /// $accent_before, on the names of accents (it shares $spellword's bit).
    pub fn accentBefore(f: DictAttributes) bool {
        return f.spellword;
    }

    /// $alt<n> (bit 14 + n, as eSpeak NG numbers them)
    pub fn hasAlt(f: DictAttributes, n: u4) bool {
        return (f.bits() >> (14 + @as(u5, n))) & 1 != 0;
    }
};

/// The second word of a dictionary entry's flags: when the entry applies.
pub const DictConditions = packed struct(u32) {
    verbf: bool = false,
    verbsf: bool = false,
    nounf: bool = false,
    pastf: bool = false,
    verb: bool = false,
    noun: bool = false,
    past: bool = false,
    _unused7: bool = false,
    verb_ext: bool = false,
    capital: bool = false,
    allcaps: bool = false,
    accent: bool = false,
    hyphenated: bool = false,
    sentence: bool = false,
    only: bool = false,
    only_s: bool = false,
    stem: bool = false,
    atend: bool = false,
    atstart: bool = false,
    native: bool = false,
    _unused20: u10 = 0,
    lookup_symbol: bool = false,
    _unused31: bool = false,

    pub fn bits(f: DictConditions) u32 {
        return @bitCast(f);
    }

    pub fn any(f: DictConditions, mask: DictConditions) bool {
        return f.bits() & mask.bits() != 0;
    }
};

/// A dictionary entry's flags.
pub const DictFlags = struct {
    attrs: DictAttributes = .{},
    conds: DictConditions = .{},
};

comptime {
    std.debug.assert(@as(u32, @bitCast(DictAttributes{ .skipwords = true })) == 0x80);
    std.debug.assert(@as(u32, @bitCast(DictAttributes{ .alt1 = true })) == 0x8000);
    std.debug.assert(@as(u32, @bitCast(DictAttributes{ .alt7 = true })) == 0x200000);
    std.debug.assert(@as(u32, @bitCast(DictAttributes{ .combine = true })) == 0x800000);
    std.debug.assert(@as(u32, @bitCast(DictAttributes{ .found = true })) == 0x80000000);
    std.debug.assert(@as(u32, @bitCast(DictConditions{ .verb_ext = true })) == 0x100);
    std.debug.assert(@as(u32, @bitCast(DictConditions{ .hyphenated = true })) == 1 << (0x2c - 32));
    std.debug.assert(@as(u32, @bitCast(DictConditions{ .native = true })) == 0x80000);
    std.debug.assert(@as(u32, @bitCast(DictConditions{ .lookup_symbol = true })) == 0x40000000);
}

/// What is known about a word of the source text, and how to translate it.
pub const WordFlags = packed struct(u32) {
    all_upper: bool = false,
    first_upper: bool = false,
    has_plural: bool = false,
    phonemes: bool = false,
    last_word: bool = false,
    _unused5: bool = false,
    embedded: bool = false,
    hyphen: bool = false,
    nospace: bool = false,
    first_word: bool = false,
    focus: bool = false,
    emphasized: bool = false,
    dont_switch_translator: bool = false,
    suffix_removed: bool = false,
    hyphen_after: bool = false,
    ordinal: bool = false,
    has_dot: bool = false,
    comma_after: bool = false,
    multiple_spaces: bool = false,
    individual_digits: bool = false,
    delete_word: bool = false,
    char_replaced: bool = false,
    translator2: bool = false,
    prefix_removed: bool = false,
    _unused24: u3 = 0,
    // for translateRules()
    suffix_vowel: bool = false,
    no_trace: bool = false,
    no_prefix: bool = false,
    _unused30: bool = false,
    unpron_test: bool = false,

    pub const none: WordFlags = .{};

    pub fn bits(f: WordFlags) u32 {
        return @bitCast(f);
    }

    /// Whether any of the flags in `mask` are set.
    pub fn any(f: WordFlags, mask: WordFlags) bool {
        return f.bits() & mask.bits() != 0;
    }

    /// The flags of `mask` that are set.
    pub fn only(f: WordFlags, mask: WordFlags) WordFlags {
        return @bitCast(f.bits() & mask.bits());
    }

    pub fn with(f: WordFlags, other: WordFlags) WordFlags {
        return @bitCast(f.bits() | other.bits());
    }

    pub fn without(f: WordFlags, other: WordFlags) WordFlags {
        return @bitCast(f.bits() & ~other.bits());
    }

    /// An emphasized word: either kind of emphasis.
    pub fn isEmphasized(f: WordFlags) bool {
        return f.focus or f.emphasized;
    }
};

comptime {
    std.debug.assert(@as(u32, @bitCast(WordFlags{ .unpron_test = true })) == 0x80000000);
    std.debug.assert(@as(u32, @bitCast(WordFlags{ .prefix_removed = true })) == 0x800000);
    std.debug.assert(@as(u32, @bitCast(WordFlags{ .suffix_vowel = true })) == 0x08000000);
}

/// A suffix (or prefix) matched by the spelling rules: how many letters it
/// has and what removing it means (the letters of the rules' S/P options).
pub const Suffix = packed struct(u32) {
    /// the number of letters (bits 0-5; bit 6 is kept as eSpeak NG keeps it)
    length: u7 = 0,
    _unused7: u1 = 0,
    /// an 'e' was removed: try adding it back
    e: bool = false,
    /// 'y' became 'i'
    i: bool = false,
    /// a prefix, not a suffix
    prefix: bool = false,
    /// the word is a verb
    verb: bool = false,
    /// the last letter was doubled
    doubled: bool = false,
    f: bool = false,
    q: bool = false,
    /// $unpron
    unpron: bool = false,
    t: bool = false,
    b: bool = false,
    a: bool = false,
    m: bool = false,
    _unused20: u12 = 0,

    pub fn bits(s: Suffix) u32 {
        return @bitCast(s);
    }

    pub fn isNone(s: Suffix) bool {
        return s.bits() == 0;
    }
};

/// How a word is looked up in the dictionary: after removing a suffix (and
/// that suffix's properties, bits 8-15 of its Suffix), or allowing $textmode.
pub const LookupFlags = packed struct(u32) {
    _unused0: bool = false,
    allow_textmode: bool = false,
    suffix_removed: bool = false,
    /// the suffix removed was "s" or "es"
    suffix_s: bool = false,
    /// an 'e' was added back after removing the suffix
    e_added: bool = false,
    _unused5: u3 = 0,
    e: bool = false,
    i: bool = false,
    prefix: bool = false,
    verb: bool = false,
    doubled: bool = false,
    f: bool = false,
    q: bool = false,
    unpron: bool = false,
    _unused16: u16 = 0,

    /// The lookup after removing `suffix` (eSpeak NG's (end_type & 0xfff0) | FLAG_SUFX).
    pub fn afterSuffix(suffix: Suffix) LookupFlags {
        return @bitCast((suffix.bits() & 0xfff0) | 0x04);
    }
};

comptime {
    std.debug.assert(@as(u32, @bitCast(Suffix{ .e = true })) == 0x100);
    std.debug.assert(@as(u32, @bitCast(Suffix{ .unpron = true })) == 0x8000);
    std.debug.assert(@as(u32, @bitCast(Suffix{ .m = true })) == 0x80000);
    std.debug.assert(@as(u32, @bitCast(LookupFlags{ .allow_textmode = true })) == 0x02);
    std.debug.assert(@as(u32, @bitCast(LookupFlags{ .suffix_removed = true })) == 0x04);
    std.debug.assert(@as(u32, @bitCast(LookupFlags{ .e_added = true })) == 0x10);
    std.debug.assert(@as(u32, @bitCast(LookupFlags{ .prefix = true })) == 0x400);
}

// codes in dictionary rules
pub const rule_pre = 1;
pub const rule_post = 2;
pub const rule_phonemes = 3;
pub const rule_ph_common = 4;
pub const rule_condition = 5;
pub const rule_group_start = 6;
pub const rule_group_end = 7;
pub const rule_pre_atstart = 8;
pub const rule_linenum = 9;

pub const rule_stressed = 10;
pub const rule_double = 11;
pub const rule_inc_score = 12;
pub const rule_del_fwd = 13;
pub const rule_ending = 14;
pub const rule_digit = 15;
pub const rule_nonalpha = 16;
pub const rule_lettergp = 17;
pub const rule_lettergp2 = 18;
pub const rule_capital = 19;
pub const rule_replacements = 20;
pub const rule_syllable = 21;
pub const rule_skipchars = 23;
pub const rule_no_suffix = 24;
pub const rule_notvowel = 25;
pub const rule_ifverb = 26;
pub const rule_dollar = 28;
pub const rule_novowels = 29;
pub const rule_spelling = 31;
pub const rule_last_rule = 31;
pub const rule_space = 32;
pub const rule_dec_score = 60;

pub const dollar_unpr = 0x01;
pub const dollar_noprefix = 0x02;
pub const dollar_list = 0x03;

pub const lettergp_a = 0;
pub const lettergp_b = 1;
pub const lettergp_c = 2;
pub const lettergp_h = 3;
pub const lettergp_f = 4;
pub const lettergp_g = 5;
pub const lettergp_y = 6;
pub const lettergp_vowel2 = 7;

/// A phoneme string: phoneme codes, one byte each (never 0).
pub const Phonemes = struct {
    buf: [max_word_phonemes]u8 = undefined,
    len: usize = 0,
    /// The size of eSpeak NG's buffer for these phonemes, including its
    /// terminating 0: what does not fit is dropped.
    capacity: usize = max_word_phonemes,

    pub fn init(s: []const u8) Phonemes {
        var p: Phonemes = .{};
        p.append(s);
        return p;
    }

    pub fn items(p: *const Phonemes) []const u8 {
        return p.buf[0..p.len];
    }

    pub fn isEmpty(p: *const Phonemes) bool {
        return p.len == 0;
    }

    pub fn first(p: *const Phonemes) u8 {
        return p.get(0);
    }

    /// Phoneme `i`, or 0 past the end (for looking ahead).
    pub fn get(p: *const Phonemes, i: usize) u8 {
        return if (i < p.len) p.buf[i] else 0;
    }

    pub fn clear(p: *Phonemes) void {
        p.len = 0;
    }

    pub fn set(p: *Phonemes, s: []const u8) void {
        p.len = 0;
        p.append(s);
    }

    /// Append `s`, dropping what does not fit (eSpeak NG's buffers keep the
    /// last byte for their terminating 0).
    pub fn append(p: *Phonemes, s: []const u8) void {
        const n = @min(s.len, p.capacity - 1 -| p.len);
        @memcpy(p.buf[p.len..][0..n], s[0..n]);
        p.len += n;
    }

    pub fn appendByte(p: *Phonemes, b: u8) void {
        p.append(&.{b});
    }

    /// Set to `parts` one after another.
    pub fn join(p: *Phonemes, parts: []const []const u8) void {
        p.len = 0;
        for (parts) |s| p.append(s);
    }
};

/// The intonation of a clause, by how it ends.
pub const Intonation = enum(u3) { full_stop, comma, question, exclamation, none, _ };

/// How a clause ends (readClause()): its pause, intonation and kind.
pub const Terminator = packed struct(u32) {
    /// the pause after the clause, in 10 ms (320 ms with pause_long)
    pause: u12 = 0,
    intonation: Intonation = .full_stop,
    optional_space_after: bool = false,
    end_of_text: bool = false,
    voice_change: bool = false,
    /// the end of a clause, or of a sentence
    clause: bool = false,
    sentence: bool = false,
    punctuation_in_word: bool = false,
    speak_punctuation_name: bool = false,
    dot_after_last_word: bool = false,
    pause_long: bool = false,
    _unused24: u8 = 0,

    pub const none: Terminator = .{ .intonation = .none };
    pub const paragraph: Terminator = .{ .pause = 70, .sentence = true };
    pub const eof: Terminator = .{ .pause = 40, .sentence = true, .end_of_text = true };
    pub const voice: Terminator = .{ .intonation = .none, .voice_change = true };
    pub const period: Terminator = .{ .pause = 40, .sentence = true };
    pub const comma: Terminator = .{ .pause = 20, .intonation = .comma, .clause = true };
    pub const short_comma: Terminator = .{ .pause = 4, .intonation = .comma, .clause = true };
    pub const short_fall: Terminator = .{ .pause = 4, .clause = true };
    pub const question: Terminator = .{ .pause = 40, .intonation = .question, .sentence = true };
    pub const exclamation: Terminator = .{ .pause = 45, .intonation = .exclamation, .sentence = true };
    pub const colon: Terminator = .{ .pause = 30, .clause = true };
    pub const semicolon: Terminator = .{ .pause = 30, .intonation = .comma, .clause = true };

    pub fn bits(t: Terminator) u32 {
        return @bitCast(t);
    }

    pub fn with(t: Terminator, other: Terminator) Terminator {
        return @bitCast(t.bits() | other.bits());
    }
};

comptime {
    std.debug.assert(Terminator.period.bits() == 40 | 0x00080000);
    std.debug.assert(Terminator.exclamation.bits() == 45 | 0x3000 | 0x00080000);
    std.debug.assert(@as(u32, @bitCast(Terminator{ .optional_space_after = true })) == 0x8000);
    std.debug.assert(@as(u32, @bitCast(Terminator{ .pause_long = true })) == 0x00800000);
}

pub const sayas_chars = 0x12;
pub const sayas_glyphs = 0x13;
pub const sayas_single_chars = 0x14;
pub const sayas_key = 0x24;
pub const sayas_digits = 0x40;
pub const sayas_digits1 = 0xc1;

pub const char_emphasis = 0x0530;
pub const char_comma_break = 0x0557;

// used to mark words with the source[] buffer
pub const Word = struct {
    flags: WordFlags = .{},
    start: u16 = 0,
    pre_pause: u8 = 0,
    sourceix: u16 = 0,
    length: u8 = 0,
};

pub const al_dont_name = 0x01;
pub const al_not_letters = 0x02;
pub const al_words = 0x04;
pub const al_not_code = 0x08;
pub const al_no_symbol = 0x10;
pub const al_ideographs = 0x20;

pub const max_lopts = 18;
pub const lopt_diereses = 0;
pub const lopt_it_lengthen = 1;
pub const lopt_prefixes = 2;
pub const lopt_regressive_voicing = 3;
pub const lopt_unpronouncable = 4;
pub const lopt_sonorant_min = 5;
pub const lopt_word_merge = 6;
pub const lopt_maxamp_eoc = 7;
pub const lopt_reduce = 8;
pub const lopt_combine_words = 9;
pub const lopt_caps_in_word = 10;
pub const lopt_alt = 11;
pub const lopt_bracket_pause = 12;
pub const lopt_announce_punct = 13;
pub const lopt_long_vowel_threshold = 14;
pub const lopt_suffix = 15;
pub const lopt_apostrophe = 16;
pub const lopt_bracket_pause_announced = 17;

/// Where a language puts the stress of a word without one in its dictionary.
pub const StressRule = enum(u8) {
    first = 0, // 1L
    second_from_left = 1, // 2L
    penultimate = 2, // 2R
    last = 3, // 1R
    antepenultimate = 4, // 3R
    by_syllable_count = 5, // Russian
    last_heaviest = 6, // 1RH, Hindi
    last_unless_unstressed = 7, // 1RU, Turkish
    second_unless_light = 8, // 2LLH
    all = 9,
    greenlandic = 12,
    first_unless_short = 13, // 1SL, Malayalam
    basque = 15,
};

pub const s_no_dim = 0x02;
pub const s_final_dim = 0x04;
pub const s_final_dim_only = 0x06;
pub const s_final_no_2 = 0x10;
pub const s_no_auto_2 = 0x20;
pub const s_2_to_heavy = 0x40;
pub const s_first_primary = 0x80;
pub const s_final_vowel_unstressed = 0x100;
pub const s_final_spanish = 0x200;
pub const s_2_syl_2 = 0x1000;
pub const s_initial_2 = 0x2000;
pub const s_mid_dim = 0x10000;
pub const s_priority_stress = 0x20000;
pub const s_eo_clause1 = 0x40000;
pub const s_final_long = 0x80000;
pub const s_hypen_unstress = 0x100000;
pub const s_no_eoc_lengthen = 0x200000;

pub const num_default = 0x00000001;
pub const num_thous_space = 0x00000004;
pub const num_decimal_comma = 0x00000008;
pub const num_swap_tens = 0x00000010;
pub const num_and_units = 0x00000020;
pub const num_hundred_and = 0x00000040;
pub const num_single_and = 0x00000080;
pub const num_single_stress = 0x00000100;
pub const num_single_vowel = 0x00000200;
pub const num_omit_1_hundred = 0x00000400;
pub const num_1900 = 0x00000800;
pub const num_allow_space = 0x00001000;
pub const num_dfraction_bits = 0x0000e000;
/// decimal fractions: leading zeros, then the rest as a number (up to 2 digits)
/// Italian's: the fraction as a number, "hundredths" if it has leading zeros
pub const num_dfraction_1 = 0x00002000;
pub const num_dfraction_2 = 0x00004000;
/// Romanian's: the fraction as a number, if it has up to 4 digits and no
/// leading zero
pub const num_dfraction_3 = 0x00006000;
/// as num_dfraction_2, up to 5 digits
pub const num_dfraction_4 = 0x00008000;
/// Hungarian's and Russian's: the fraction as a number, then "tenths" etc.
pub const num_dfraction_5 = 0x0000a000;
/// Kazakh's: "tenths" etc. before the fraction
pub const num_dfraction_6 = 0x0000c000;
pub const num_ordinal_dot = 0x00010000;
pub const num_nopause = 0x00020000;
pub const num_and_hundred = 0x00040000;
pub const num_thousand_and = 0x00080000;
pub const num_vigesimal = 0x00100000;
pub const num_omit_1_thousand = 0x00200000;
pub const num_zero_hundred = 0x00400000;
pub const num_hundred_and_digit = 0x00800000;
pub const num_roman = 0x01000000;
pub const num_roman_capitals = 0x02000000;
pub const num_roman_after = 0x04000000;
pub const num_roman_ordinal = 0x08000000;
pub const num_single_stress_l = 0x10000000;

pub const num2_thousands_var_bits = 0x000001c0;
pub const num2_swap_thousands = 0x00000200;
pub const num2_ordinal_no_and = 0x00000800;
pub const num2_multiple_ordinal = 0x00001000;
pub const num2_no_teen_ordinals = 0x00002000;
pub const num2_myriads = 0x00004000;
pub const num2_english_numerals = 0x00008000;
pub const num2_percent_before = 0x00010000;
pub const num2_omit_1_hundred_only = 0x00020000;
pub const num2_ordinal_and_thousands = 0x00040000;
pub const num2_ordinal_drop_vowel = 0x00080000;
pub const num2_zero_tens = 0x00100000;
pub const num2_fraction_feminine = 0x00200000;

pub const num2_thousandplex_var_thousands = 0x00000002;
pub const num2_thousandplex_var_milliards = 0x00000008;
pub const num2_thousandplex_var_all = 0x0000001e;

pub const num2_thousands_var1 = 0x00000040;
pub const num2_thousands_var2 = 0x00000080;
pub const num2_thousands_var3 = 0x000000c0;
pub const num2_thousands_var4 = 0x00000100;
pub const num2_thousands_var5 = 0x00000140;

pub const break_thousands: u32 = 0x49249248;
pub const break_myriads: u32 = 0x11111110;
pub const break_lakh: u32 = 0xaaaaaaa8;
pub const break_lakh_bn: u32 = 0x24924aa8; // 100,000,000,000,000,000,000,00,00,00,00,000
pub const break_lakh_dv: u32 = 0x000014a8; // 100,00,000,00,00,000
pub const break_lakh_hi: u32 = 0x00014aa8; // 100,00,000,00,00,00,00,000
pub const break_lakh_ur: u32 = 0x000052a8; // 100,00,000,00,00,00,000
pub const break_individual: u32 = 0x00000018;

pub const intonation_types = 8;
pub const punct_intonations = 6;

pub const LanguageOptions = struct {
    word_gap: i32 = 0,
    vowel_pause: i32 = 0,
    stress_rule: StressRule = .penultimate,
    stress_flags: i32 = 0,
    unstressed_wd1: i32 = 1,
    unstressed_wd2: i32 = 3,
    param: [max_lopts]i32 = @splat(0),
    numbers: i32 = num_default,
    numbers2: i32 = 0,
    break_numbers: u32 = break_thousands,
    max_roman: i32 = 49,
    min_roman: i32 = 2,
    thousands_sep: u21 = ',',
    decimal_sep: u21 = '.',
    max_digits: i32 = 14,
    ordinal_indicator: []const u8 = "",
    /// said after a Roman numeral's number (Italian's ordinal sign)
    roman_suffix: []const u8 = "",
    accents: i32 = 0,
    tone_language: i32 = 0,
    intonation_group: i32 = 0,
    tunes: [6]u8 = .{ 0, 1, 2, 3, 0, 0 },
    long_stop: i32 = 100,
    max_initial_consonants: i32 = 3,
    spelling_stress: bool = false,
    tone_numbers: i32 = 0,
    ideographs: i32 = 0,
    textmode: bool = false,
    dotless_i: i32 = 0,
    listx: i32 = 0,
    /// the replace_chars table inside the dictionary data (null = none)
    replace_chars: ?[]const u8 = null,
    our_alphabet: i32 = 0,
    alt_alphabet: i32 = 0,
    alt_alphabet_lang: i32 = ('e' << 8) + 'n',
    max_lengthmod: i32 = 500,
    lengthen_tonic: i32 = 20,
    suffix_add_e: i32 = 0,
    lowercase_sentence: bool = false,
};

pub const PhonemeType = @import("../phonemes/table.zig").PhonemeType;

pub const PhonemeFlags = @import("../phonemes/table.zig").PhonemeFlags;

// fixed phoneme code numbers
pub const phon_default_tone = 17;
pub const phon_control = 1;
pub const phon_stress_u = 2;
pub const phon_stress_d = 3;
pub const phon_stress_2 = 4;
pub const phon_stress_3 = 5;
pub const phon_stress_p = 6;
pub const phon_stress_p2 = 7;
pub const phon_stress_prev = 8;
pub const phon_pause = 9;
pub const phon_pause_short = 10;
pub const phon_pause_nolink = 11;
pub const phon_lengthen = 12;
pub const phon_schwa = 13;
pub const phon_schwa_short = 14;
pub const phon_end_word = 15;
pub const phon_defaulttone = 17;
pub const phon_capital = 18;
pub const phon_glottalstop = 19;
pub const phon_syllabic = 20;
pub const phon_switch = 21;
pub const phon_x1 = 22;
pub const phon_pause_vshort = 23;
pub const phon_pause_long = 24;
pub const phon_t_reduced = 25;
pub const phon_stress_tonic = 26;
pub const phon_pause_clause = 27;
pub const phon_voweltypes = 28;

pub const max_phoneme_tabs = 150;
pub const max_phoneme_tab = 256;
pub const max_phoneme_tab_name = 32;

pub const PhonemeDef = @import("../phonemes/table.zig").PhonemeDef;

pub const stress_is_diminished = 0;
pub const stress_is_unstressed = 1;
pub const stress_is_not_stressed = 2;
pub const stress_is_secondary = 3;
pub const stress_is_primary = 4;
pub const stress_is_priority = 5;

/// How a phoneme of a clause is to be synthesised.
pub const SynthFlags = packed struct(u16) {
    /// the next phoneme continues this one's formant sequence
    seqcontinue: bool = false,
    /// embedded commands come before this phoneme
    embedded: bool = false,
    /// a syllabic consonant
    syllable: bool = false,
    lengthen: bool = false,
    /// the word's pronunciation came from the dictionary
    dictionary: bool = false,
    switched_lang: bool = false,
    promote_stress: bool = false,
    _unused7: u6 = 0,
    /// a pause follows
    next_pause: bool = false,
    _unused14: u2 = 0,

    pub fn bits(f: SynthFlags) u16 {
        return @bitCast(f);
    }
};

comptime {
    std.debug.assert(@as(u16, @bitCast(SynthFlags{ .promote_stress = true })) == 0x40);
    std.debug.assert(@as(u16, @bitCast(SynthFlags{ .next_pause = true })) == 0x2000);
}

pub const phlist_start_of_word = 1;
pub const phlist_end_of_clause = 2;
pub const phlist_start_of_sentence = 4;
pub const phlist_start_of_clause = 8;

pub const max_phoneme_list = 1000;

/// One entry of the clause's phoneme list.
/// `ph` is the phoneme code's table entry; `tone_ph_data` is resolved by the
/// front end while the word's phoneme table is active.
pub const Phoneme = struct {
    synthflags: SynthFlags = .{},
    phcode: u8 = 0,
    stresslevel: u8 = 0,
    sourceix: u16 = 0,
    wordstress: u8 = 0,
    tone_ph: u8 = 0,
    ph: ?*const PhonemeDef = null,
    tone_ph_data: ?*const PhonemeDef = null,
    length: u32 = 0,
    env: u8 = 0,
    type: PhonemeType = .pause,
    prepause: u8 = 0,
    amp: u8 = 0,
    newword: u8 = 0,
    pitch1: u8 = 0,
    pitch2: u8 = 0,
    std_length: u8 = 0,
    phontab_addr: u32 = 0,
    sound_param: i32 = 0,
};

pub const intonation_tune_size = 100;

pub fn langCode(c1: u8, c2: u8) i32 {
    return (@as(i32, c1) << 8) + c2;
}
