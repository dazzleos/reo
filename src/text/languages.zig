//! The languages: each one's translator settings and voice (eSpeak NG's
//! language setup and voice files).
const std = @import("std");
const types = @import("types.zig");
const chars = @import("characters.zig");
const translator = @import("translator.zig");
const dictionary = @import("dictionary.zig");
const lengths = @import("../phonemes/lengths.zig");
const phoneme_table = @import("../phonemes/table.zig");
const phoneme_list = @import("../phonemes/list.zig");
const intonation = @import("../phonemes/intonation.zig");

const Translator = translator.Translator;

pub const Language = enum {
    /// English (America), eSpeak NG's "en-us" voice
    en_us,
    /// English (Great Britain), eSpeak NG's "en" voice
    en_gb,
    /// English (New Zealand): eSpeak NG has none, so its "en" voice, with
    /// Māori words said in Māori (see foreign.zig)
    en_nz,
    /// Māori, eSpeak NG's "mi" voice
    mi,
    /// Hindi, eSpeak NG's "hi" voice
    hi,
    /// Marathi, eSpeak NG's "mr" voice
    mr,
    /// Bengali, eSpeak NG's "bn" voice
    bn,
    /// Telugu, eSpeak NG's "te" voice
    te,
    /// Tamil, eSpeak NG's "ta" voice
    ta,
    /// Urdu, eSpeak NG's "ur" voice
    ur,
    /// Spanish (Spain), eSpeak NG's "es" voice
    es,
    /// French (France), eSpeak NG's "fr" voice
    fr,
    /// German, eSpeak NG's "de" voice
    de,
    /// Portuguese (Brazil), eSpeak NG's "pt-br" voice
    pt_br,
    /// Portuguese (Portugal), eSpeak NG's "pt" voice
    pt_pt,
    /// Arabic, eSpeak NG's "ar" voice
    ar,
    /// Japanese (kana), eSpeak NG's "ja" voice
    ja,
    /// Chinese (Mandarin), eSpeak NG's "cmn" voice
    cmn,

    /// The language whose dictionary is called `name` ("es"), as another
    /// language's words are marked with it (`_^_ES`): English is eSpeak NG's
    /// "en" (British), Portuguese its "pt" (Portugal).
    pub fn fromDictionaryName(name: []const u8) ?Language {
        const all = [_]struct { []const u8, Language }{
            .{ "en", .en_gb }, .{ "mi", .mi }, .{ "es", .es },  .{ "fr", .fr },  .{ "de", .de },
            .{ "hi", .hi },    .{ "mr", .mr }, .{ "bn", .bn },  .{ "te", .te },  .{ "ta", .ta },
            .{ "ur", .ur },
            .{ "pt", .pt_pt }, .{ "ar", .ar }, .{ "ja", .ja }, .{ "cmn", .cmn },
        };
        for (all) |entry| if (std.ascii.eqlIgnoreCase(entry[0], name)) return entry[1];
        return null;
    }

    pub fn isEnglish(l: Language) bool {
        return switch (l) {
            .en_us, .en_gb, .en_nz => true,
            else => false,
        };
    }

    /// The name of the language's phoneme table.
    pub fn phonemeTable(l: Language) []const u8 {
        return switch (l) {
            .en_us => "en-us",
            .en_gb, .en_nz => "en",
            .mi => "mi",
            .hi => "hi",
            .mr => "mr",
            .bn => "bn",
            .te => "te",
            .ta => "ta",
            .ur => "ur",
            .es => "es",
            .fr => "fr",
            .de => "de",
            .pt_br => "pt",
            .pt_pt => "pt-pt",
            .ar => "ar",
            .ja => "ja",
            .cmn => "cmn",
        };
    }

    /// The name of the language's dictionary (its eSpeak NG file is
    /// <name>_dict).
    pub fn dictionaryName(l: Language) []const u8 {
        return switch (l) {
            .en_us, .en_gb, .en_nz => "en",
            .mi => "mi",
            .hi => "hi",
            .mr => "mr",
            .bn => "bn",
            .te => "te",
            .ta => "ta",
            .ur => "ur",
            .es => "es",
            .fr => "fr",
            .de => "de",
            .pt_br, .pt_pt => "pt",
            .ar => "ar",
            .ja => "ja",
            .cmn => "cmn",
        };
    }
};

pub const Error = error{ NoPhonemeTable, BadDictionary, UnknownTune };

/// English's dictionary (en_dict), built in.
pub const english_dictionary: []const u8 = @embedFile("en_dict");

/// Which alternate translator (eSpeak NG's translator2 or translator3).
pub const Alternate = enum(u1) { second, third };

/// The speaker's alternate translator `which` for `language` (empty means
/// English), with its phoneme table selected; null if that language is not
/// available (English is built in; the others need their dictionary given
/// to the speaker).  The caller selects the speaker's phoneme table again
/// when done.
pub fn alternate(shared: *translator.Shared, which: Alternate, language: []const u8) ?*Translator {
    const name = if (language.len == 0) "en" else language;
    const lang = Language.fromDictionaryName(name) orelse return null;
    const data = shared.dictionaryOf(lang) orelse return null;
    const slot = &shared.alternates[@backingInt(which)];
    const tr = slot.translator orelse return null;
    const table = phoneme_table.selectPhonemeTableName(lang.phonemeTable()) orelse return null;
    if (slot.language != lang) {
        // As eSpeak NG's SetTranslator2: the language's settings, not its
        // voice file's.
        slot.language = null;
        newTranslator(tr);
        const dict_name = lang.dictionaryName();
        @memcpy(tr.dictionary_name[0..dict_name.len], dict_name);
        settings(tr, lang);
        tr.translator_name = languageCode(dict_name);
        processLanguageOptions(&tr.langopts);
        dictionary.loadDictionary(tr, dict_name, data) catch return null;
        tr.phoneme_tab_ix = @intCast(table);
        slot.language = lang;
    }
    tr.phonemes_repeat[0] = 0;
    return tr;
}

/// The language's own settings (eSpeak NG's SelectTranslator).
fn settings(tr: *Translator, language: Language) void {
    switch (language) {
        .en_us, .en_gb, .en_nz => english(tr),
        .mi => tr.langopts.numbers = 0, // numbers are not defined yet
        .hi, .mr => hindi(tr),
        .bn => bengali(tr),
        .te, .ta => dravidian(tr, language),
        .ur => urdu(tr),
        .es => spanish(tr),
        .fr => french(tr),
        .de => german(tr),
        .pt_br, .pt_pt => portuguese(tr),
        .ar => arabic(tr),
        // languages without settings of their own
        .ja => tr.langopts.param[types.lopt_unpronouncable] = 1, // disable check for unpronouncable words
        .cmn => chinese(tr),
    }
}

/// Set up `tr` to translate `language`, with its compiled dictionary
/// `dictionary_data` (which must stay valid while `tr` is used).  The
/// active phoneme table selection must be the speaker's.
pub fn setUp(tr: *Translator, language: Language, dictionary_data: []const u8) Error!void {
    phoneme_table.init();
    const table = phoneme_table.selectPhonemeTableName(language.phonemeTable()) orelse return error.NoPhonemeTable;

    newTranslator(tr);
    const name = language.dictionaryName();
    @memcpy(tr.dictionary_name[0..name.len], name);
    settings(tr, language);
    tr.translator_name = languageCode(name);
    processLanguageOptions(&tr.langopts);
    tr.phoneme_tab_ix = @intCast(table);
    tr.shared.phoneme_tab_ix = table;

    // the voice file
    switch (language) {
        .en_us => {
            tr.dict_condition = (1 << 3) | (1 << 6); // dictrules 3 6
            tr.stress_lengths = .{ 140, 120, 190, 170, 0, 0, 255, 300 }; // stressLength
            tr.stress_amps = .{ 17, 16, 19, 19, 19, 19, 21, 19 }; // stressAmp
            phoneme_list.initReplacePhonemes(tr); // replace 03 I i, replace 03 I2 i
        },
        .en_gb, .en_nz => try setTunes(tr, &.{ "s1", "c1", "q1", "e1" }),
        .mi => {
            tr.langopts.word_gap = 1; // words 1 2
            tr.langopts.vowel_pause = 2;
        },
        .hi, .mr, .bn => {},
        .te, .ta => setIntonation(tr, 2), // intonation 2 (Tamil's consonants 80: its voice)
        .ur => tr.langopts.stress_rule = .last_heaviest, // stressRule 6
        .es => {
            tr.dict_condition = 1 << 1; // dictrules 1
            try setTunes(tr, &.{ "s6", "c6", "q6", "e6" });
        },
        .fr => {
            tr.dict_condition = 1 << 1; // dictrules 1
            try setTunes(tr, &.{ "s3", "c3", "q3", "e3" });
        },
        .de => try setTunes(tr, &.{ "s4", "c1", "q4", "e1" }),
        .pt_br => {
            tr.dict_condition = 1 << 2; // dictrules 2
            tr.stress_lengths = .{ 200, 115, 230, 230, 0, 0, 250, 270 }; // stressLength
        },
        .pt_pt => {
            tr.dict_condition = 1 << 1; // dictrules 1
            setIntonation(tr, 2);
        },
        .ar => tr.langopts.stress_rule = .antepenultimate, // stressRule 4
        .ja => setIntonation(tr, 4),
        .cmn => tr.langopts.word_gap = 1, // words 1
    }

    dictionary.loadDictionary(tr, name, dictionary_data) catch return error.BadDictionary;
    tr.shared.option_wordgap = 0;
}

/// A language's name as a code: its letters, one per byte ("en" is
/// 'e' << 8 | 'n').
fn languageCode(name: []const u8) i32 {
    var code: i32 = 0;
    for (name) |c| code = (code << 8) | c;
    return code;
}

/// The intonation option (its low byte is the intonation group).
fn setIntonation(tr: *Translator, option: i32) void {
    tr.shared.option_tone_flags = option;
    if ((option & 0xff) != 0) tr.langopts.intonation_group = option & 0xff;
}

/// The intonation tunes for statements, commas, questions and
/// exclamations, by name.
fn setTunes(tr: *Translator, names: []const []const u8) Error!void {
    tr.langopts.intonation_group = 0;
    for (names, 0..) |name, ix|
        tr.langopts.tunes[ix] = intonation.lookupTune(name) orelse return error.UnknownTune;
}

// ---------------------------------------------------------------------------
// settings shared by every language

const transpose_map_latin = [_]u8{
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, // 0x60
    16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 0, 0, 0, 0, 0, // 0x70
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x80
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x90
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0xa0
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0xb0
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0xc0
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0xd0
    27, 28, 29, 0, 0, 30, 31, 32, 33, 34, 35, 36, 0, 37, 38, 0, // 0xe0
    0, 0, 0, 39, 0, 0, 40, 0, 41, 0, 42, 0, 43, 0, 0, 0, // 0xf0
    0, 0, 0, 44, 0, 45, 0, 46, 0, 0, 0, 0, 0, 47, 0, 0, // 0x100
    0, 48, 0, 0, 0, 0, 0, 0, 0, 49, 0, 0, 0, 0, 0, 0, // 0x110
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x120
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x130
    0, 0, 50, 0, 51, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x140
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 52, 0, 0, 0, 0, // 0x150
    0, 53, 0, 54, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x160
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 55, 0, 56, 0, 57, 0, // 0x170
};

fn setLetterBits(tr: *Translator, group: u3, string: []const u8) void {
    const bits: u8 = @as(u8, 1) << group;
    for (string) |c| tr.letter_bits[c] |= bits;
}

/// Clear letter groups `groups` (a bit for each).
fn resetLetterBits(tr: *Translator, groups: u8) void {
    for (&tr.letter_bits) |*b| b.* &= ~groups;
}

/// Add the letters of the UTF-8 string `letters` (those above a space) to
/// letter group `group`; their codes are offset by `offset`.
fn setLetterBitsUtf8(tr: *Translator, group: u3, letters: []const u8, offset: u21) void {
    var p: usize = 0;
    while (p < letters.len) {
        var code: u21 = 0;
        p += chars.utf8In(&code, letters[p..]);
        if (code > 0x20) tr.letter_bits[code - offset] |= @as(u8, 1) << group;
    }
}

/// Make `c` a vowel in letter groups A and the vowels (keeping group Y).
fn setLetterVowel(tr: *Translator, c: u8) void {
    tr.letter_bits[c] = (tr.letter_bits[c] & 0x40) | 0x81;
}

const empty_wstring = [_]u21{};
const punct_in_word = [_]u21{'\''};

/// The settings every language starts with.
fn newTranslator(tr: *Translator) void {
    tr.* = .{ .shared = tr.shared };

    tr.transpose_min = 0x60;
    tr.transpose_max = 0x17f;
    tr.transpose_map = &transpose_map_latin;

    tr.letter_bits_offset = 0;
    tr.letter_bits = @splat(0);

    // 0-6 sets of characters matched by A B C H F G Y  in pronunciation rules
    setLetterBits(tr, 0, "aeiou"); // A  vowels, except y
    setLetterBits(tr, 1, "bcdfgjklmnpqstvxz"); // B  hard consonants, excluding h,r,w
    setLetterBits(tr, 2, "bcdfghjklmnpqrstvwxz"); // C  all consonants
    setLetterBits(tr, 3, "hlmnr"); // H  'soft' consonants
    setLetterBits(tr, 4, "cfhkpqstx"); // F  voiceless consonants
    setLetterBits(tr, 5, "bdgjlmnrvwyz"); // G voiced
    setLetterBits(tr, 6, "eiy"); // Letter group Y, front vowels
    setLetterBits(tr, 7, "aeiouy"); // vowels, including y

    tr.char_plus_apostrophe = &empty_wstring;
    tr.punct_within_word = &punct_in_word;

    tr.stress_amps = .{ 18, 18, 20, 20, 20, 22, 22, 20 };
    tr.stress_lengths = .{ 182, 140, 220, 220, 220, 240, 260, 280 };
    tr.langopts = .{};
    tr.langopts.max_lengthmod = 500;
    tr.langopts.lengthen_tonic = 20;

    tr.langopts.stress_rule = .penultimate;
    tr.langopts.unstressed_wd1 = 1;
    tr.langopts.unstressed_wd2 = 3;
    tr.langopts.param[types.lopt_sonorant_min] = 95;
    tr.langopts.param[types.lopt_long_vowel_threshold] = 190 / 2;
    tr.langopts.param[types.lopt_maxamp_eoc] = 19;
    tr.langopts.param[types.lopt_unpronouncable] = 's'; // don't count this character at start of word
    tr.langopts.param[types.lopt_bracket_pause] = 4; // pause at bracket
    tr.langopts.param[types.lopt_bracket_pause_announced] = 2; // pauses when announcing bracket names
    tr.langopts.spelling_stress = false;
    tr.langopts.max_initial_consonants = 3;
    tr.langopts.replace_chars = null;
    tr.langopts.alt_alphabet_lang = types.langCode('e', 'n');
    tr.langopts.lowercase_sentence = false;

    lengths.setLengthMods(tr, 201);

    tr.langopts.long_stop = 100;
    tr.langopts.max_roman = 49;
    tr.langopts.min_roman = 2;
    tr.langopts.thousands_sep = ',';
    tr.langopts.decimal_sep = '.';
    tr.langopts.numbers = types.num_default;
    tr.langopts.break_numbers = types.break_thousands;
    tr.langopts.max_digits = 14;

    // index by 0=. 1=, 2=?, 3=! 4=none, 5=emphasized
    tr.punct_to_tone = .{
        .{ 0, 1, 2, 3, 0, 4 },
        .{ 0, 1, 2, 3, 0, 4 },
        .{ 5, 6, 2, 3, 0, 4 },
        .{ 5, 7, 1, 3, 0, 4 },
        .{ 8, 9, 10, 3, 0, 0 },
        .{ 8, 8, 10, 3, 0, 0 },
        .{ 11, 11, 11, 11, 0, 0 }, // 6 test
        .{ 12, 12, 12, 12, 0, 0 },
    };
    tr.langopts.tunes = .{ 0, 1, 2, 3, 0, 0 };
}

/// The number options which imply others.
fn processLanguageOptions(langopts: *types.LanguageOptions) void {
    if ((langopts.numbers & types.num_decimal_comma) != 0) {
        // use . and , for thousands and decimal separators
        langopts.thousands_sep = '.';
        langopts.decimal_sep = ',';
    }
    if ((langopts.numbers & types.num_thous_space) != 0)
        langopts.thousands_sep = 0; // don't allow thousands separator, except space
}

// ---------------------------------------------------------------------------
// the languages

fn english(tr: *Translator) void {
    tr.stress_lengths = .{ 182, 140, 220, 220, 0, 0, 248, 275 };
    tr.langopts.stress_rule = .first;
    tr.langopts.stress_flags = 0x08;
    tr.langopts.numbers = types.num_hundred_and | types.num_roman | types.num_1900;
    tr.langopts.max_digits = 33;
    tr.langopts.param[types.lopt_combine_words] = 2; // allow "mc" to cmbine with the following word
    tr.langopts.suffix_add_e = 'e';
    tr.langopts.param[types.lopt_unpronouncable] = 2; // use en_rules for unpronouncable rules
    setLetterBits(tr, 6, "aeiouy"); // Group Y: vowels, including y
}

fn spanish(tr: *Translator) void {
    tr.stress_lengths = .{ 160, 145, 155, 150, 0, 0, 200, 245 };
    tr.stress_amps = .{ 16, 14, 15, 16, 20, 20, 22, 22 }; // 'diminished' is used to mark a quieter, final unstressed syllable

    tr.lengths.length_mods0 = tr.lengths.length_mods; // don't lengthen vowels in the last syllable
    tr.langopts.stress_rule = .penultimate;

    // stress last syllable if it doesn't end in vowel or "s" or "n"
    // 'diminished' is an unstressed final syllable
    tr.langopts.stress_flags = types.s_final_spanish | types.s_final_dim_only | types.s_final_no_2;
    tr.langopts.unstressed_wd1 = 0;
    tr.langopts.unstressed_wd2 = 2;
    tr.langopts.param[types.lopt_sonorant_min] = 120; // limit the shortening of sonorants before short vowels

    tr.langopts.numbers = types.num_single_stress | types.num_decimal_comma | types.num_and_units |
        types.num_omit_1_hundred | types.num_omit_1_thousand | types.num_roman | types.num_roman_after |
        types.num_dfraction_4;
    tr.langopts.numbers2 = types.num2_multiple_ordinal | types.num2_ordinal_no_and;
    tr.langopts.param[types.lopt_unpronouncable] = 2; // use es_rules for unpronouncable rules
}

fn french(tr: *Translator) void {
    tr.stress_lengths = .{ 190, 170, 190, 200, 0, 0, 190, 240 };
    tr.stress_amps = .{ 18, 16, 18, 18, 18, 18, 18, 18 };
    tr.langopts.stress_rule = .last; // stress on final syllable
    tr.langopts.stress_flags = types.s_no_auto_2 | types.s_final_dim; // don't use secondary stress
    tr.langopts.param[types.lopt_it_lengthen] = 1; // remove lengthen indicator from unstressed syllables
    tr.lengths.length_mods0 = tr.lengths.length_mods; // don't lengthen vowels in the last syllable
    tr.langopts.accents = 2; // say "capital" after the letter

    tr.langopts.numbers = types.num_single_stress | types.num_decimal_comma | types.num_allow_space |
        types.num_omit_1_hundred | types.num_nopause | types.num_roman | types.num_roman_capitals |
        types.num_roman_after | types.num_vigesimal | types.num_dfraction_4;
    setLetterVowel(tr, 'y');
}

fn german(tr: *Translator) void {
    tr.stress_lengths = .{ 150, 130, 200, 200, 0, 0, 270, 270 };
    tr.stress_amps = .{ 20, 20, 20, 20, 20, 22, 22, 20 };
    tr.langopts.stress_rule = .first;
    tr.langopts.word_gap = 0x8; // don't use linking phonemes
    tr.langopts.vowel_pause = 0x30;
    tr.langopts.param[types.lopt_prefixes] = 1;
    tr.langopts.param[types.lopt_regressive_voicing] = 0x100; // devoice at end of word
    tr.langopts.param[types.lopt_long_vowel_threshold] = 175 / 2;

    tr.langopts.numbers = types.num_decimal_comma | types.num_swap_tens | types.num_allow_space |
        types.num_ordinal_dot | types.num_roman;
    setLetterVowel(tr, 'y');
    tr.langopts.param[types.lopt_unpronouncable] = 2; // use de_rules for unpronouncable rules
}

fn portuguese(tr: *Translator) void {
    tr.stress_lengths = .{ 170, 115, 210, 240, 0, 0, 260, 280 };
    tr.stress_amps = .{ 16, 11, 19, 21, 20, 22, 22, 21 }; // 'diminished' is used to mark a quieter, final unstressed syllable
    tr.lengths.length_mods0 = tr.lengths.length_mods; // don't lengthen vowels in the last syllable

    tr.langopts.stress_rule = .last; // stress on final syllable
    tr.langopts.stress_flags = types.s_final_dim_only | types.s_final_no_2 | types.s_initial_2 | types.s_priority_stress;
    tr.langopts.numbers = types.num_decimal_comma | types.num_dfraction_2 | types.num_hundred_and |
        types.num_and_units | types.num_roman_capitals;
    tr.langopts.numbers2 = types.num2_multiple_ordinal | types.num2_no_teen_ordinals | types.num2_ordinal_no_and;
    tr.langopts.max_roman = 5000;
    setLetterVowel(tr, 'y');
    resetLetterBits(tr, 0x2);
    setLetterBits(tr, 1, "bcdfgjkmnpqstvxz"); // B  hard consonants, excluding h,l,r,w,y
    tr.langopts.param[types.lopt_alt] = 2; // applySpecialAttribute2() for words with $alt or $alt2
    tr.langopts.accents = 2; // 'capital' after letter name
}

/// Arabic letters are offset by this (as eSpeak NG's dictionary has them).
const offset_arabic = 0x600;
const offset_devanagari = 0x900;
const offset_bengali = 0x980;
const offset_tamil = 0xb80;
const offset_telugu = 0xc00;

/// Letters `first` to `last` (offset by the language's) in letter group
/// `group`.
fn setLetterBitsRange(tr: *Translator, group: u3, first: usize, last: usize) void {
    const bits: u8 = @as(u8, 1) << group;
    for (first..last + 1) |ix| tr.letter_bits[ix] |= bits;
}

/// The letter groups of Indic scripts (Devanagari, Tamil and the rest),
/// by their places in the script's block.
fn setIndicLetters(tr: *Translator) void {
    const consonants2 = [_]u8{ 0x02, 0x03, 0x58, 0x59, 0x5a, 0x5b, 0x5c, 0x5d, 0x5e, 0x5f, 0x7b, 0x7c, 0x7e, 0x7f };
    const vowels2 = [_]u8{ 0x60, 0x61, 0x55, 0x56, 0x57, 0x62, 0x63 }; // non-consecutive vowels and vowel signs

    tr.letter_bits = @splat(0);
    setLetterBitsRange(tr, types.lettergp_a, 0x04, 0x14); // vowel letters
    setLetterBitsRange(tr, types.lettergp_a, 0x3e, 0x4d); // + vowel signs, and virama
    setLetterBits(tr, types.lettergp_a, &vowels2); // + extra vowels and vowel signs

    setLetterBitsRange(tr, types.lettergp_b, 0x3e, 0x4d); // vowel signs, and virama
    setLetterBits(tr, types.lettergp_b, &vowels2);

    setLetterBitsRange(tr, types.lettergp_c, 0x15, 0x39); // the main consonant range
    setLetterBits(tr, types.lettergp_c, &consonants2); // + additional consonants

    setLetterBitsRange(tr, types.lettergp_y, 0x04, 0x14); // vowel letters
    setLetterBitsRange(tr, types.lettergp_y, 0x3e, 0x4c); // + vowel signs
    setLetterBits(tr, types.lettergp_y, &vowels2);

    tr.langopts.param[types.lopt_unpronouncable] = 1; // disable check for unpronouncable words
    tr.langopts.suffix_add_e = @intCast(tr.letter_bits_offset + 0x4d); // virama
}

/// Hindi and Marathi (eSpeak NG's case for them, with Nepali, Punjabi,
/// Gujarati and Oriya).
fn hindi(tr: *Translator) void {
    tr.stress_lengths = .{ 190, 190, 210, 210, 0, 0, 230, 250 };
    tr.stress_amps = .{ 17, 14, 20, 19, 20, 22, 22, 21 };
    tr.lengths.length_mods0 = tr.lengths.length_mods; // don't lengthen vowels in the last syllable
    tr.langopts.stress_rule = .last_heaviest; // stress on last heaviest syllable, excluding final syllable
    tr.langopts.stress_flags = types.s_mid_dim | types.s_final_dim; // use 'diminished' for unstressed final syllable
    tr.langopts.break_numbers = types.break_lakh_hi;
    tr.langopts.numbers = types.num_swap_tens;
    tr.letter_bits_offset = offset_devanagari;
    setIndicLetters(tr); // after setting the offset
}

fn bengali(tr: *Translator) void {
    tr.stress_lengths = .{ 180, 180, 210, 210, 0, 0, 230, 240 };
    tr.stress_amps = .{ 18, 18, 18, 18, 20, 20, 22, 22 };
    tr.lengths.length_mods0 = tr.lengths.length_mods; // don't lengthen vowels in the last syllable
    tr.langopts.stress_rule = .first;
    tr.langopts.stress_flags = types.s_mid_dim | types.s_final_dim; // use 'diminished' for unstressed final syllable
    tr.letter_bits_offset = offset_bengali;
    setIndicLetters(tr); // after setting the offset
    setLetterBitsRange(tr, types.lettergp_b, 0x01, 0x01); // candranindu
    setLetterBitsRange(tr, types.lettergp_f, 0x3e, 0x4c); // vowel signs, but not virama
    setLetterBits(tr, types.lettergp_c, &.{ 0x70, 0x71 });
    tr.langopts.numbers = types.num_swap_tens;
    tr.langopts.break_numbers = types.break_lakh_bn;
}

/// Telugu and Tamil (eSpeak NG's case for them, with Kannada and
/// Malayalam).
fn dravidian(tr: *Translator, language: Language) void {
    tr.stress_lengths = .{ 230, 230, 240, 240, 0, 0, 260, 260 };
    tr.stress_amps = .{ 18, 18, 18, 18, 20, 20, 22, 22 };
    tr.lengths.length_mods0 = tr.lengths.length_mods; // don't lengthen vowels in the last syllable
    tr.langopts.stress_rule = .first;
    tr.langopts.stress_flags = types.s_final_dim_only | types.s_final_no_2; // use 'diminished' for unstressed final syllable
    tr.langopts.spelling_stress = true;
    tr.langopts.break_numbers = types.break_lakh_dv;
    if (language == .ta) {
        tr.stress_lengths = .{ 200, 200, 210, 210, 0, 0, 230, 230 };
        tr.letter_bits_offset = offset_tamil;
        tr.langopts.numbers = types.num_omit_1_thousand;
        tr.langopts.numbers2 = types.num2_ordinal_and_thousands;
        tr.langopts.param[types.lopt_word_merge] = 1; // don't break vowels between words
    } else {
        tr.letter_bits_offset = offset_telugu;
        tr.langopts.numbers = types.num_default;
        tr.langopts.numbers2 = types.num2_ordinal_drop_vowel;
    }
    setIndicLetters(tr); // after setting the offset
    setLetterBitsRange(tr, types.lettergp_b, 0x4e, 0x4e); // chillu-virama (unofficial)
}

fn urdu(tr: *Translator) void {
    tr.letter_bits_offset = offset_arabic;
    tr.langopts.param[types.lopt_unpronouncable] = 1; // disable check for unpronouncable words
    tr.langopts.numbers = types.num_swap_tens;
    tr.langopts.break_numbers = types.break_lakh_ur;
}
/// The start of the CJK letters.
const offset_cjk = 0x3100;

fn arabic(tr: *Translator) void {
    tr.transpose_min = offset_arabic; // for ar_list, use 6-bit character codes
    tr.transpose_max = 0x65f;
    tr.transpose_map = null;
    tr.letter_bits_offset = offset_arabic;
    tr.langopts.numbers = types.num_swap_tens | types.num_and_units | types.num_hundred_and |
        types.num_omit_1_hundred | types.num_and_hundred | types.num_thousand_and | types.num_omit_1_thousand;
    tr.langopts.param[types.lopt_unpronouncable] = 1; // disable check for unpronouncable words
    // Han ideographs would be read in Mandarin
    tr.langopts.alt_alphabet = offset_cjk;
    tr.langopts.alt_alphabet_lang = ('c' << 16) | ('m' << 8) | 'n';

    setLetterBitsUtf8(tr, 0, "َ  ُ  ِ", offset_arabic); // A  vowels
    setLetterBitsUtf8(tr, 1, "ا و ي", offset_arabic); // B  consonants which are also vowels
    setLetterBitsUtf8(tr, 2, "ب پ ت ة ث ج ح خ د ذ ر ز س ش ص ض ط ظ ع غ ف ق ك ل م ن ئ ؤ ء أ آ إ ه", offset_arabic); // C  consonants
    setLetterBitsUtf8(tr, 4, "ص ض ط ظ", offset_arabic); // F  thick letters
    setLetterBitsUtf8(tr, 5, " ّ ", offset_arabic); // G  shadda
    setLetterBitsUtf8(tr, 3, " ّ ", offset_arabic); // H  hamza (as eSpeak NG has it: the shadda)
    setLetterBitsUtf8(tr, 6, " ّ ", offset_arabic); // Y  sukun (as eSpeak NG has it: the shadda)
}

fn chinese(tr: *Translator) void {
    tr.stress_lengths = .{ 230, 150, 230, 230, 230, 0, 240, 250 }; // 1=tone5. end-of-sentence, 6=tone 1&4, 7=tone 2&3
    tr.stress_amps = .{ 22, 16, 22, 22, 22, 22, 22, 22 };

    tr.langopts.stress_rule = .last; // stress on final syllable of a "word"
    tr.langopts.stress_flags = types.s_no_dim; // don't automatically set diminished stress (may be set in the intonation module)
    tr.langopts.vowel_pause = 0;
    tr.langopts.tone_language = 1; // a tone language: pitches from the tones
    tr.lengths.length_mods0 = tr.lengths.length_mods; // don't lengthen vowels in the last syllable
    tr.langopts.tone_numbers = 1; // a number after letters indicates a tone number (eg. pinyin or jyutping)
    tr.langopts.ideographs = 1;
    tr.langopts.our_alphabet = offset_cjk;
    tr.langopts.word_gap = 0x21; // length of a final vowel is less dependent on the next consonant, don't merge consonant with next word
    tr.langopts.textmode = true;
    tr.langopts.listx = 1; // compile *_listx after *_list
}
