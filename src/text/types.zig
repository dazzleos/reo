//! Constants and record types shared by the front end and the synthesizer.

const std = @import("std");

pub const CTRL_EMBEDDED = 0x01;
pub const REPLACED_E = 'E';

pub const N_WORD_PHONEMES = 200;
pub const N_WORD_BYTES = 160;
pub const N_PHONEME_BYTES = 160;
pub const N_CLAUSE_WORDS = 300;
pub const N_TR_SOURCE = 800;

pub const N_RULE_GROUP2 = 120;
pub const N_HASH_DICT = 1024;
pub const N_LETTER_GROUPS = 95;

// dictionary flags, word 1
/// Flags of accented letter data (numbers.zig): the accent is said first.
pub const FLAG_ACCENT_BEFORE = 0x1000;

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

// prefix/suffix flags
pub const SUFX_E = 0x0100;
pub const SUFX_I = 0x0200;
pub const SUFX_P = 0x0400;
pub const SUFX_V = 0x0800;
pub const SUFX_D = 0x1000;
pub const SUFX_F = 0x2000;
pub const SUFX_Q = 0x4000;
pub const SUFX_T = 0x10000;
pub const SUFX_B = 0x20000;
pub const SUFX_A = 0x40000;
pub const SUFX_M = 0x80000;

pub const SUFX_UNPRON = 0x8000;

pub const FLAG_ALLOW_TEXTMODE = 0x02;
pub const FLAG_SUFX = 0x04;
pub const FLAG_SUFX_S = 0x08;
pub const FLAG_SUFX_E_ADDED = 0x10;

// codes in dictionary rules
pub const RULE_PRE = 1;
pub const RULE_POST = 2;
pub const RULE_PHONEMES = 3;
pub const RULE_PH_COMMON = 4;
pub const RULE_CONDITION = 5;
pub const RULE_GROUP_START = 6;
pub const RULE_GROUP_END = 7;
pub const RULE_PRE_ATSTART = 8;
pub const RULE_LINENUM = 9;

pub const RULE_STRESSED = 10;
pub const RULE_DOUBLE = 11;
pub const RULE_INC_SCORE = 12;
pub const RULE_DEL_FWD = 13;
pub const RULE_ENDING = 14;
pub const RULE_DIGIT = 15;
pub const RULE_NONALPHA = 16;
pub const RULE_LETTERGP = 17;
pub const RULE_LETTERGP2 = 18;
pub const RULE_CAPITAL = 19;
pub const RULE_REPLACEMENTS = 20;
pub const RULE_SYLLABLE = 21;
pub const RULE_SKIPCHARS = 23;
pub const RULE_NO_SUFFIX = 24;
pub const RULE_NOTVOWEL = 25;
pub const RULE_IFVERB = 26;
pub const RULE_DOLLAR = 28;
pub const RULE_NOVOWELS = 29;
pub const RULE_SPELLING = 31;
pub const RULE_LAST_RULE = 31;
pub const RULE_SPACE = 32;
pub const RULE_DEC_SCORE = 60;

pub const DOLLAR_UNPR = 0x01;
pub const DOLLAR_NOPREFIX = 0x02;
pub const DOLLAR_LIST = 0x03;

pub const LETTERGP_A = 0;
pub const LETTERGP_B = 1;
pub const LETTERGP_C = 2;
pub const LETTERGP_H = 3;
pub const LETTERGP_F = 4;
pub const LETTERGP_G = 5;
pub const LETTERGP_Y = 6;
pub const LETTERGP_VOWEL2 = 7;

// Punctuation types returned by readClause()
pub const CLAUSE_PAUSE = 0x00000FFF;
pub const CLAUSE_INTONATION_TYPE = 0x00007000;
pub const CLAUSE_OPTIONAL_SPACE_AFTER = 0x00008000;
pub const CLAUSE_TYPE = 0x000F0000;
pub const CLAUSE_PUNCTUATION_IN_WORD = 0x00100000;
pub const CLAUSE_SPEAK_PUNCTUATION_NAME = 0x00200000;
pub const CLAUSE_DOT_AFTER_LAST_WORD = 0x00400000;
pub const CLAUSE_PAUSE_LONG = 0x00800000;

pub const CLAUSE_INTONATION_FULL_STOP = 0x00000000;
pub const CLAUSE_INTONATION_COMMA = 0x00001000;
pub const CLAUSE_INTONATION_QUESTION = 0x00002000;
pub const CLAUSE_INTONATION_EXCLAMATION = 0x00003000;
pub const CLAUSE_INTONATION_NONE = 0x00004000;

pub const CLAUSE_TYPE_NONE = 0x00000000;
pub const CLAUSE_TYPE_EOF = 0x00010000;
pub const CLAUSE_TYPE_VOICE_CHANGE = 0x00020000;
pub const CLAUSE_TYPE_CLAUSE = 0x00040000;
pub const CLAUSE_TYPE_SENTENCE = 0x00080000;

pub const CLAUSE_NONE = 0 | CLAUSE_INTONATION_NONE | CLAUSE_TYPE_NONE;
pub const CLAUSE_PARAGRAPH = 70 | CLAUSE_INTONATION_FULL_STOP | CLAUSE_TYPE_SENTENCE;
pub const CLAUSE_EOF = 40 | CLAUSE_INTONATION_FULL_STOP | CLAUSE_TYPE_SENTENCE | CLAUSE_TYPE_EOF;
pub const CLAUSE_VOICE = 0 | CLAUSE_INTONATION_NONE | CLAUSE_TYPE_VOICE_CHANGE;
pub const CLAUSE_PERIOD = 40 | CLAUSE_INTONATION_FULL_STOP | CLAUSE_TYPE_SENTENCE;
pub const CLAUSE_COMMA = 20 | CLAUSE_INTONATION_COMMA | CLAUSE_TYPE_CLAUSE;
pub const CLAUSE_SHORTCOMMA = 4 | CLAUSE_INTONATION_COMMA | CLAUSE_TYPE_CLAUSE;
pub const CLAUSE_SHORTFALL = 4 | CLAUSE_INTONATION_FULL_STOP | CLAUSE_TYPE_CLAUSE;
pub const CLAUSE_QUESTION = 40 | CLAUSE_INTONATION_QUESTION | CLAUSE_TYPE_SENTENCE;
pub const CLAUSE_EXCLAMATION = 45 | CLAUSE_INTONATION_EXCLAMATION | CLAUSE_TYPE_SENTENCE;
pub const CLAUSE_COLON = 30 | CLAUSE_INTONATION_FULL_STOP | CLAUSE_TYPE_CLAUSE;
pub const CLAUSE_SEMICOLON = 30 | CLAUSE_INTONATION_COMMA | CLAUSE_TYPE_CLAUSE;

pub const SAYAS_CHARS = 0x12;
pub const SAYAS_GLYPHS = 0x13;
pub const SAYAS_SINGLE_CHARS = 0x14;
pub const SAYAS_KEY = 0x24;
pub const SAYAS_DIGITS = 0x40;
pub const SAYAS_DIGITS1 = 0xc1;

pub const CHAR_EMPHASIS = 0x0530;
pub const CHAR_COMMA_BREAK = 0x0557;

// used to mark words with the source[] buffer
pub const WordTab = struct {
    flags: WordFlags = .{},
    start: u16 = 0,
    pre_pause: u8 = 0,
    sourceix: u16 = 0,
    length: u8 = 0,
};

pub const AL_DONT_NAME = 0x01;
pub const AL_NOT_LETTERS = 0x02;
pub const AL_WORDS = 0x04;
pub const AL_NOT_CODE = 0x08;
pub const AL_NO_SYMBOL = 0x10;
pub const AL_IDEOGRAPHS = 0x20;

pub const N_LOPTS = 18;
pub const LOPT_DIERESES = 0;
pub const LOPT_IT_LENGTHEN = 1;
pub const LOPT_PREFIXES = 2;
pub const LOPT_REGRESSIVE_VOICING = 3;
pub const LOPT_UNPRONOUNCABLE = 4;
pub const LOPT_SONORANT_MIN = 5;
pub const LOPT_WORD_MERGE = 6;
pub const LOPT_MAXAMP_EOC = 7;
pub const LOPT_REDUCE = 8;
pub const LOPT_COMBINE_WORDS = 9;
pub const LOPT_CAPS_IN_WORD = 10;
pub const LOPT_ALT = 11;
pub const LOPT_BRACKET_PAUSE = 12;
pub const LOPT_ANNOUNCE_PUNCT = 13;
pub const LOPT_LONG_VOWEL_THRESHOLD = 14;
pub const LOPT_SUFFIX = 15;
pub const LOPT_APOSTROPHE = 16;
pub const LOPT_BRACKET_PAUSE_ANNOUNCED = 17;

pub const STRESSPOSN_1L = 0;
pub const STRESSPOSN_2L = 1;
pub const STRESSPOSN_2R = 2;
pub const STRESSPOSN_1R = 3;
pub const STRESSPOSN_3R = 4;
pub const STRESSPOSN_SYLCOUNT = 5;
pub const STRESSPOSN_1RH = 6;
pub const STRESSPOSN_1RU = 7;
pub const STRESSPOSN_2LLH = 8;
pub const STRESSPOSN_ALL = 9;
pub const STRESSPOSN_GREENLANDIC = 12;
pub const STRESSPOSN_1SL = 13;
pub const STRESSPOSN_EU = 15;

pub const S_NO_DIM = 0x02;
pub const S_FINAL_DIM = 0x04;
pub const S_FINAL_DIM_ONLY = 0x06;
pub const S_FINAL_NO_2 = 0x10;
pub const S_NO_AUTO_2 = 0x20;
pub const S_2_TO_HEAVY = 0x40;
pub const S_FIRST_PRIMARY = 0x80;
pub const S_FINAL_VOWEL_UNSTRESSED = 0x100;
pub const S_FINAL_SPANISH = 0x200;
pub const S_2_SYL_2 = 0x1000;
pub const S_INITIAL_2 = 0x2000;
pub const S_MID_DIM = 0x10000;
pub const S_PRIORITY_STRESS = 0x20000;
pub const S_EO_CLAUSE1 = 0x40000;
pub const S_FINAL_LONG = 0x80000;
pub const S_HYPEN_UNSTRESS = 0x100000;
pub const S_NO_EOC_LENGTHEN = 0x200000;

pub const NUM_DEFAULT = 0x00000001;
pub const NUM_THOUS_SPACE = 0x00000004;
pub const NUM_DECIMAL_COMMA = 0x00000008;
pub const NUM_SWAP_TENS = 0x00000010;
pub const NUM_AND_UNITS = 0x00000020;
pub const NUM_HUNDRED_AND = 0x00000040;
pub const NUM_SINGLE_AND = 0x00000080;
pub const NUM_SINGLE_STRESS = 0x00000100;
pub const NUM_SINGLE_VOWEL = 0x00000200;
pub const NUM_OMIT_1_HUNDRED = 0x00000400;
pub const NUM_1900 = 0x00000800;
pub const NUM_ALLOW_SPACE = 0x00001000;
pub const NUM_DFRACTION_BITS = 0x0000e000;
pub const NUM_ORDINAL_DOT = 0x00010000;
pub const NUM_NOPAUSE = 0x00020000;
pub const NUM_AND_HUNDRED = 0x00040000;
pub const NUM_THOUSAND_AND = 0x00080000;
pub const NUM_VIGESIMAL = 0x00100000;
pub const NUM_OMIT_1_THOUSAND = 0x00200000;
pub const NUM_ZERO_HUNDRED = 0x00400000;
pub const NUM_HUNDRED_AND_DIGIT = 0x00800000;
pub const NUM_ROMAN = 0x01000000;
pub const NUM_ROMAN_CAPITALS = 0x02000000;
pub const NUM_ROMAN_AFTER = 0x04000000;
pub const NUM_ROMAN_ORDINAL = 0x08000000;
pub const NUM_SINGLE_STRESS_L = 0x10000000;

pub const NUM2_THOUSANDS_VAR_BITS = 0x000001c0;
pub const NUM2_SWAP_THOUSANDS = 0x00000200;
pub const NUM2_ORDINAL_NO_AND = 0x00000800;
pub const NUM2_MULTIPLE_ORDINAL = 0x00001000;
pub const NUM2_NO_TEEN_ORDINALS = 0x00002000;
pub const NUM2_MYRIADS = 0x00004000;
pub const NUM2_ENGLISH_NUMERALS = 0x00008000;
pub const NUM2_PERCENT_BEFORE = 0x00010000;
pub const NUM2_OMIT_1_HUNDRED_ONLY = 0x00020000;
pub const NUM2_ORDINAL_AND_THOUSANDS = 0x00040000;
pub const NUM2_ORDINAL_DROP_VOWEL = 0x00080000;
pub const NUM2_ZERO_TENS = 0x00100000;
pub const NUM2_FRACTION_FEMININE = 0x00200000;

pub const NUM2_THOUSANDPLEX_VAR_THOUSANDS = 0x00000002;
pub const NUM2_THOUSANDPLEX_VAR_MILLIARDS = 0x00000008;
pub const NUM2_THOUSANDPLEX_VAR_ALL = 0x0000001e;

pub const NUM2_THOUSANDS_VAR1 = 0x00000040;
pub const NUM2_THOUSANDS_VAR2 = 0x00000080;
pub const NUM2_THOUSANDS_VAR3 = 0x000000c0;
pub const NUM2_THOUSANDS_VAR4 = 0x00000100;
pub const NUM2_THOUSANDS_VAR5 = 0x00000140;

pub const BREAK_THOUSANDS: u32 = 0x49249248;
pub const BREAK_MYRIADS: u32 = 0x11111110;
pub const BREAK_LAKH: u32 = 0xaaaaaaa8;
pub const BREAK_INDIVIDUAL: u32 = 0x00000018;

pub const INTONATION_TYPES = 8;
pub const PUNCT_INTONATIONS = 6;

pub const LanguageOptions = struct {
    word_gap: i32 = 0,
    vowel_pause: i32 = 0,
    stress_rule: i32 = STRESSPOSN_2R,
    stress_flags: i32 = 0,
    unstressed_wd1: i32 = 1,
    unstressed_wd2: i32 = 3,
    param: [N_LOPTS]i32 = @splat(0),
    numbers: i32 = NUM_DEFAULT,
    numbers2: i32 = 0,
    break_numbers: u32 = BREAK_THOUSANDS,
    max_roman: i32 = 49,
    min_roman: i32 = 2,
    thousands_sep: u21 = ',',
    decimal_sep: u21 = '.',
    max_digits: i32 = 14,
    ordinal_indicator: []const u8 = "",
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
    replace_chars: ?[*]const u8 = null,
    our_alphabet: i32 = 0,
    alt_alphabet: i32 = 0,
    alt_alphabet_lang: i32 = ('e' << 8) + 'n',
    max_lengthmod: i32 = 500,
    lengthen_tonic: i32 = 20,
    suffix_add_e: i32 = 0,
    lowercase_sentence: bool = false,
};

// phoneme types
pub const phPAUSE = 0;
pub const phSTRESS = 1;
pub const phVOWEL = 2;
pub const phLIQUID = 3;
pub const phSTOP = 4;
pub const phVSTOP = 5;
pub const phFRICATIVE = 6;
pub const phVFRICATIVE = 7;
pub const phNASAL = 8;
pub const phVIRTUAL = 9;
pub const phDELETED = 14;
pub const phINVALID = 15;

// phoneme flags
pub const phUNSTRESSED: u32 = 1 << 1;
pub const phVOICELESS: u32 = 1 << 3;
pub const phVOICED: u32 = 1 << 4;
pub const phSIBILANT: u32 = 1 << 5;
pub const phNOLINK: u32 = 1 << 6;
pub const phTRILL: u32 = 1 << 7;
pub const phPALATAL: u32 = 1 << 9;
pub const phBRKAFTER: u32 = 1 << 14;
pub const phNONSYLLABIC: u32 = 1 << 20;
pub const phLONG: u32 = 1 << 21;
pub const phLENGTHENSTOP: u32 = 1 << 22;
pub const phRHOTIC: u32 = 1 << 23;
pub const phNOPAUSE: u32 = 1 << 24;
pub const phPREVOICE: u32 = 1 << 25;
pub const phFLAG1: u32 = 1 << 28;
pub const phFLAG2: u32 = 1 << 29;

// fixed phoneme code numbers
pub const phonCONTROL = 1;
pub const phonSTRESS_U = 2;
pub const phonSTRESS_D = 3;
pub const phonSTRESS_2 = 4;
pub const phonSTRESS_3 = 5;
pub const phonSTRESS_P = 6;
pub const phonSTRESS_P2 = 7;
pub const phonSTRESS_PREV = 8;
pub const phonPAUSE = 9;
pub const phonPAUSE_SHORT = 10;
pub const phonPAUSE_NOLINK = 11;
pub const phonLENGTHEN = 12;
pub const phonSCHWA = 13;
pub const phonSCHWA_SHORT = 14;
pub const phonEND_WORD = 15;
pub const phonDEFAULTTONE = 17;
pub const phonCAPITAL = 18;
pub const phonGLOTTALSTOP = 19;
pub const phonSYLLABIC = 20;
pub const phonSWITCH = 21;
pub const phonX1 = 22;
pub const phonPAUSE_VSHORT = 23;
pub const phonPAUSE_LONG = 24;
pub const phonT_REDUCED = 25;
pub const phonSTRESS_TONIC = 26;
pub const phonPAUSE_CLAUSE = 27;
pub const phonVOWELTYPES = 28;

pub const N_PHONEME_TABS = 150;
pub const N_PHONEME_TAB = 256;
pub const N_PHONEME_TAB_NAME = 32;

pub const PhonemeTab = @import("../phonemes/table.zig").PhonemeTab;

pub const STRESS_IS_DIMINISHED = 0;
pub const STRESS_IS_UNSTRESSED = 1;
pub const STRESS_IS_NOT_STRESSED = 2;
pub const STRESS_IS_SECONDARY = 3;
pub const STRESS_IS_PRIMARY = 4;
pub const STRESS_IS_PRIORITY = 5;

pub const SFLAG_SEQCONTINUE = 0x01;
pub const SFLAG_EMBEDDED = 0x02;
pub const SFLAG_SYLLABLE = 0x04;
pub const SFLAG_LENGTHEN = 0x08;
pub const SFLAG_DICTIONARY = 0x10;
pub const SFLAG_SWITCHED_LANG = 0x20;
pub const SFLAG_PROMOTE_STRESS = 0x40;
pub const SFLAG_NEXT_PAUSE = 0x2000;

pub const PHLIST_START_OF_WORD = 1;
pub const PHLIST_END_OF_CLAUSE = 2;
pub const PHLIST_START_OF_SENTENCE = 4;
pub const PHLIST_START_OF_CLAUSE = 8;

pub const N_PHONEME_LIST = 1000;

/// One entry of the clause's phoneme list (PHONEME_LIST in synthesize.h).
/// `ph` is the phoneme code's table entry; `tone_ph_data` is resolved by the
/// front end while the word's phoneme table is active.
pub const PhonemeList = struct {
    synthflags: u16 = 0,
    phcode: u8 = 0,
    stresslevel: u8 = 0,
    sourceix: u16 = 0,
    wordstress: u8 = 0,
    tone_ph: u8 = 0,
    ph: ?*const PhonemeTab = null,
    tone_ph_data: ?*const PhonemeTab = null,
    length: u32 = 0,
    env: u8 = 0,
    type: u8 = 0,
    prepause: u8 = 0,
    amp: u8 = 0,
    newword: u8 = 0,
    pitch1: u8 = 0,
    pitch2: u8 = 0,
    std_length: u8 = 0,
    phontab_addr: u32 = 0,
    sound_param: i32 = 0,
};

pub const INTONATION_TUNE_SIZE = 100;

pub fn langCode(c1: u8, c2: u8) i32 {
    return (@as(i32, c1) << 8) + c2;
}
