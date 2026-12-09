//! Letter names, accented letters, Roman numerals and numbers.
//!
//! Code only other languages need is not ported: most decimal fraction
//! modes (all but Spanish's and Polish's), the variant names of thousands,
//! and some of Hungarian's and Malayalam's number forms.

const std = @import("std");
const types = @import("types.zig");
const Cursor = @import("cursor.zig").Cursor;
const translator = @import("translator.zig");
const chars = @import("characters.zig");
const dictionary = @import("dictionary.zig");
const languages = @import("languages.zig");
const phoneme_table = @import("../phonemes/table.zig");

const Translator = translator.Translator;

fn ptype(code: u8) ?types.PhonemeType {
    if (dictionary.phtab(code)) |p| return p.type;
    return null;
}

// ---------------------------------------------------------------------------
// letters and accents

const m_ligature: u32 = 0x8000;
const m_name = 0;
const m_smallcap = 1;
const m_turned = 2;
const m_reversed = 3;
const m_curl = 4;

const m_acute = 5;
const m_breve = 6;
const m_caron = 7;
const m_cedilla = 8;
const m_circumflex = 9;
const m_diaeresis = 10;
const m_double_acute = 11;
const m_dot_above = 12;
const m_grave = 13;
const m_macron = 14;
const m_ogonek = 15;
const m_ring = 16;
const m_stroke = 17;
const m_tilde = 18;

const m_bar = 19;
const m_retroflex = 20;
const m_hook = 21;

const m_middle_dot = m_dot_above; // duplicate of m_dot_above
const m_implosive = m_hook;

const Accent = struct {
    name: [:0]const u8,
    accent_flags: i32, // bit 0, say before the letter name
};

// these are tokens to look up in the *_list file.
const accents_tab = [_]Accent{
    .{ .name = "_lig", .accent_flags = 1 },
    .{ .name = "_smc", .accent_flags = 0 }, // smallcap
    .{ .name = "_tur", .accent_flags = 0 }, // turned
    .{ .name = "_rev", .accent_flags = 0 }, // reversed
    .{ .name = "_crl", .accent_flags = 0 }, // curl

    .{ .name = "_acu", .accent_flags = 0 }, // acute
    .{ .name = "_brv", .accent_flags = 0 }, // breve
    .{ .name = "_hac", .accent_flags = 0 }, // caron/hacek
    .{ .name = "_ced", .accent_flags = 0 }, // cedilla
    .{ .name = "_cir", .accent_flags = 0 }, // circumflex
    .{ .name = "_dia", .accent_flags = 0 }, // diaeresis
    .{ .name = "_ac2", .accent_flags = 0 }, // double acute
    .{ .name = "_dot", .accent_flags = 0 }, // dot
    .{ .name = "_grv", .accent_flags = 0 }, // grave
    .{ .name = "_mcn", .accent_flags = 0 }, // macron
    .{ .name = "_ogo", .accent_flags = 0 }, // ogonek
    .{ .name = "_rng", .accent_flags = 0 }, // ring
    .{ .name = "_stk", .accent_flags = 0 }, // stroke
    .{ .name = "_tld", .accent_flags = 0 }, // tilde

    .{ .name = "_bar", .accent_flags = 0 }, // bar
    .{ .name = "_rfx", .accent_flags = 0 }, // retroflex
    .{ .name = "_hok", .accent_flags = 0 }, // hook
};

const accent_capital: u16 = 0;

/// A dictionary key such as "_12M1", formatted into `buf`.
fn key(buf: []u8, comptime fmt: []const u8, args: anytype) []const u8 {
    return std.fmt.bufPrint(buf, fmt, args) catch "";
}

fn lt(ch: u32, mod1: u32, mod2: u32) u16 {
    return @intCast((ch - 59) + (mod1 << 6) + (mod2 << 11));
}

fn lg(ch1: u32, ch2: u32, mod1: u32) u16 {
    return @intCast((ch1 - 59) + ((ch2 - 59) << 6) + (mod1 << 12) + m_ligature);
}

const l_alpha = 60; // U+3B1
const l_schwa = 61; // U+259
const l_open_e = 62; // U+25B
const l_gamma = 63; // U+3B3
const l_iota = 64; // U+3B9

const l_phi = 67; // U+3C6
const l_esh = 68; // U+283
const l_upsilon = 69; // U+3C5
const l_ezh = 70; // U+292
const l_glottal = 71; // U+294
const l_rtap = 72; // U+27E
const l_rlong = 73; // U+27C

const non_ascii_tab = [_]u16{
    0,
    0x3b1,
    0x259,
    0x25b,
    0x3b3,
    0x3b9,
    0x153,
    0x3c9,
    0x3c6,
    0x283,
    0x3c5,
    0x292,
    0x294,
    0x27e,
    0x27c,
};

// characters U+00e0 to U+017f
const letter_accents_0e0 = [_]u16{
    lt('a', m_grave, 0), // U+00e0
    lt('a', m_acute, 0),
    lt('a', m_circumflex, 0),
    lt('a', m_tilde, 0),
    lt('a', m_diaeresis, 0),
    lt('a', m_ring, 0),
    lg('a', 'e', 0),
    lt('c', m_cedilla, 0),
    lt('e', m_grave, 0),
    lt('e', m_acute, 0),
    lt('e', m_circumflex, 0),
    lt('e', m_diaeresis, 0),
    lt('i', m_grave, 0),
    lt('i', m_acute, 0),
    lt('i', m_circumflex, 0),
    lt('i', m_diaeresis, 0),
    lt('d', m_name, 0), // eth U+00f0
    lt('n', m_tilde, 0),
    lt('o', m_grave, 0),
    lt('o', m_acute, 0),
    lt('o', m_circumflex, 0),
    lt('o', m_tilde, 0),
    lt('o', m_diaeresis, 0),
    0, // division sign
    lt('o', m_stroke, 0),
    lt('u', m_grave, 0),
    lt('u', m_acute, 0),
    lt('u', m_circumflex, 0),
    lt('u', m_diaeresis, 0),
    lt('y', m_acute, 0),
    lt('t', m_name, 0), // thorn
    lt('y', m_diaeresis, 0),
    accent_capital, // U+0100
    lt('a', m_macron, 0),
    accent_capital,
    lt('a', m_breve, 0),
    accent_capital,
    lt('a', m_ogonek, 0),
    accent_capital,
    lt('c', m_acute, 0),
    accent_capital,
    lt('c', m_circumflex, 0),
    accent_capital,
    lt('c', m_dot_above, 0),
    accent_capital,
    lt('c', m_caron, 0),
    accent_capital,
    lt('d', m_caron, 0),
    accent_capital, // U+0110
    lt('d', m_stroke, 0),
    accent_capital,
    lt('e', m_macron, 0),
    accent_capital,
    lt('e', m_breve, 0),
    accent_capital,
    lt('e', m_dot_above, 0),
    accent_capital,
    lt('e', m_ogonek, 0),
    accent_capital,
    lt('e', m_caron, 0),
    accent_capital,
    lt('g', m_circumflex, 0),
    accent_capital,
    lt('g', m_breve, 0),
    accent_capital, // U+0120
    lt('g', m_dot_above, 0),
    accent_capital,
    lt('g', m_cedilla, 0),
    accent_capital,
    lt('h', m_circumflex, 0),
    accent_capital,
    lt('h', m_stroke, 0),
    accent_capital,
    lt('i', m_tilde, 0),
    accent_capital,
    lt('i', m_macron, 0),
    accent_capital,
    lt('i', m_breve, 0),
    accent_capital,
    lt('i', m_ogonek, 0),
    accent_capital, // U+0130
    lt('i', m_name, 0), // dotless i
    accent_capital,
    lg('i', 'j', 0),
    accent_capital,
    lt('j', m_circumflex, 0),
    accent_capital,
    lt('k', m_cedilla, 0),
    lt('k', m_name, 0), // kra
    accent_capital,
    lt('l', m_acute, 0),
    accent_capital,
    lt('l', m_cedilla, 0),
    accent_capital,
    lt('l', m_caron, 0),
    accent_capital,
    lt('l', m_middle_dot, 0), // U+0140
    accent_capital,
    lt('l', m_stroke, 0),
    accent_capital,
    lt('n', m_acute, 0),
    accent_capital,
    lt('n', m_cedilla, 0),
    accent_capital,
    lt('n', m_caron, 0),
    lt('n', m_name, 0), // apostrophe n
    accent_capital,
    lt('n', m_name, 0), // eng
    accent_capital,
    lt('o', m_macron, 0),
    accent_capital,
    lt('o', m_breve, 0),
    accent_capital, // U+0150
    lt('o', m_double_acute, 0),
    accent_capital,
    lg('o', 'e', 0),
    accent_capital,
    lt('r', m_acute, 0),
    accent_capital,
    lt('r', m_cedilla, 0),
    accent_capital,
    lt('r', m_caron, 0),
    accent_capital,
    lt('s', m_acute, 0),
    accent_capital,
    lt('s', m_circumflex, 0),
    accent_capital,
    lt('s', m_cedilla, 0),
    accent_capital, // U+0160
    lt('s', m_caron, 0),
    accent_capital,
    lt('t', m_cedilla, 0),
    accent_capital,
    lt('t', m_caron, 0),
    accent_capital,
    lt('t', m_stroke, 0),
    accent_capital,
    lt('u', m_tilde, 0),
    accent_capital,
    lt('u', m_macron, 0),
    accent_capital,
    lt('u', m_breve, 0),
    accent_capital,
    lt('u', m_ring, 0),
    accent_capital, // U+0170
    lt('u', m_double_acute, 0),
    accent_capital,
    lt('u', m_ogonek, 0),
    accent_capital,
    lt('w', m_circumflex, 0),
    accent_capital,
    lt('y', m_circumflex, 0),
    accent_capital, // Y-DIAERESIS
    accent_capital,
    lt('z', m_acute, 0),
    accent_capital,
    lt('z', m_dot_above, 0),
    accent_capital,
    lt('z', m_caron, 0),
    lt('s', m_name, 0), // long-s U+17f
};

// characters U+0250 to U+029F
const letter_accents_250 = [_]u16{
    lt('a', m_turned, 0), // U+250
    lt(l_alpha, 0, 0),
    lt(l_alpha, m_turned, 0),
    lt('b', m_implosive, 0),
    0, // open-o
    lt('c', m_curl, 0),
    lt('d', m_retroflex, 0),
    lt('d', m_implosive, 0),
    lt('e', m_reversed, 0), // U+258
    0, // schwa
    lt(l_schwa, m_hook, 0),
    0, // open-e
    lt(l_open_e, m_reversed, 0),
    lt(l_open_e, m_hook, m_reversed),
    0,
    lt('j', m_bar, 0),
    lt('g', m_implosive, 0), // U+260
    lt('g', 0, 0),
    lt('g', m_smallcap, 0),
    lt(l_gamma, 0, 0),
    0, // ramshorn
    lt('h', m_turned, 0),
    lt('h', m_hook, 0),
    0,
    lt('i', m_bar, 0), // U+268
    lt(l_iota, 0, 0),
    lt('i', m_smallcap, 0),
    lt('l', m_tilde, 0),
    lt('l', m_bar, 0),
    lt('l', m_retroflex, 0),
    lg('l', 'z', 0),
    lt('m', m_turned, 0),
    0,
    lt('m', m_hook, 0),
    0,
    lt('n', m_retroflex, 0),
    lt('n', m_smallcap, 0),
    lt('o', m_bar, 0),
    lg('o', 'e', m_smallcap),
    0,
    lt(l_phi, 0, 0), // U+278
    lt('r', m_turned, 0),
    lt(l_rlong, m_turned, 0),
    lt('r', m_retroflex, m_turned),
    0,
    lt('r', m_retroflex, 0),
    0, // r-tap
    lt(l_rtap, m_reversed, 0),
    lt('r', m_smallcap, 0), // U+280
    lt('r', m_turned, m_smallcap),
    lt('s', m_retroflex, 0),
    0, // esh
    lt('j', m_hook, 0),
    lt(l_esh, m_reversed, 0),
    lt(l_esh, m_curl, 0),
    lt('t', m_turned, 0),
    lt('t', m_retroflex, 0), // U+288
    lt('u', m_bar, 0),
    lt(l_upsilon, 0, 0),
    lt('v', m_hook, 0),
    lt('v', m_turned, 0),
    lt('w', m_turned, 0),
    lt('y', m_turned, 0),
    lt('y', m_smallcap, 0),
    lt('z', m_retroflex, 0), // U+290
    lt('z', m_curl, 0),
    0, // ezh
    lt(l_ezh, m_curl, 0),
    0, // glottal stop
    lt(l_glottal, m_reversed, 0),
    lt(l_glottal, m_turned, 0),
    0,
    0, // bilabial click U+298
    lt('b', m_smallcap, 0),
    0,
    lt('g', m_implosive, m_smallcap),
    lt('h', m_smallcap, 0),
    lt('j', m_curl, 0),
    lt('k', m_turned, 0),
    lt('l', m_smallcap, 0),
    lt('q', m_hook, 0), // U+2a0
    lt(l_glottal, m_stroke, 0),
    lt(l_glottal, m_stroke, m_reversed),
    lg('d', 'z', 0),
    0, // dezh
    lg('d', 'z', m_curl),
    lg('t', 's', 0),
    0, // tesh
    lg('t', 's', m_curl),
};

comptime {
    std.debug.assert(letter_accents_0e0.len == 160);
    std.debug.assert(letter_accents_250.len == 89);
}

fn lookupLetter2(tr: *Translator, letter: u21, ph_buf: *types.Phonemes) u8 {
    var single_letter: [10]u8 = @splat(0);

    single_letter[0] = 0;
    single_letter[1] = '_';
    const len = chars.utf8Out(letter, single_letter[2..]);
    single_letter[len + 2] = ' ';
    single_letter[len + 3] = 0;

    if (dictionary.lookup(tr, single_letter[1 .. len + 3], ph_buf) == null) {
        single_letter[1] = ' ';
        if (dictionary.lookup(tr, single_letter[2 .. len + 3], ph_buf) == null) {
            var rules: types.Phonemes = .{ .capacity = 20 };
            _ = dictionary.translateRules(tr, .{ .buf = &single_letter, .pos = 2 }, &rules, null, .{}, null);
            ph_buf.set(rules.items());
        }
    }
    return ph_buf.first();
}

pub fn lookupAccentedLetter(tr: *Translator, letter: u21, ph_buf: *types.Phonemes) void {
    // lookup the character in the accents table
    var accent_data: u32 = 0;
    var accent1: u32 = 0;
    var accent2: u32 = 0;
    var letter2: u21 = 0;
    var ph_letter1: types.Phonemes = .{};
    var ph_letter2: types.Phonemes = .{};
    var ph_accent1: types.Phonemes = .{};
    var ph_accent2: types.Phonemes = .{};

    ph_accent2.clear();

    if (letter >= 0xe0 and letter < 0x17f) {
        accent_data = letter_accents_0e0[letter - 0xe0];
    } else if (letter >= 0x250 and letter <= 0x2a8) {
        accent_data = letter_accents_250[letter - 0x250];
    }

    if (accent_data == 0) return;

    var basic_letter: u21 = @intCast((accent_data & 0x3f) + 59);
    if (basic_letter < 'a') {
        const ix = basic_letter - 59;
        basic_letter = if (ix < non_ascii_tab.len) non_ascii_tab[ix] else 0;
    }

    if ((accent_data & m_ligature) != 0) {
        letter2 = @intCast((accent_data >> 6) & 0x3f);
        letter2 += 59;
        accent2 = (accent_data >> 12) & 0x7;
    } else {
        accent1 = (accent_data >> 6) & 0x1f;
        accent2 = (accent_data >> 11) & 0xf;
    }

    if (accent1 == 0 and (accent_data & m_ligature) == 0) {
        // just a letter name, not an accented character or ligature
        return;
    }

    const flags1 = dictionary.lookup(tr, accents_tab[accent1].name, &ph_accent1) orelse return;
    if (lookupLetter2(tr, basic_letter, &ph_letter1) == 0) return;
    ph_buf.clear();

    if (accent2 != 0) {
        const flags2 = dictionary.lookup(tr, accents_tab[accent2].name, &ph_accent2);
        if (flags2 != null and flags2.?.accentBefore()) {
            ph_buf.append(ph_accent2.items());
            ph_accent2.clear();
        }
    }
    if (letter2 != 0) {
        // ligature
        _ = lookupLetter2(tr, letter2, &ph_letter2);
        ph_buf.append(ph_accent1.items());
        ph_buf.appendByte(types.phon_pause_vshort);
        ph_buf.append(ph_letter1.items());
        ph_buf.appendByte(types.phon_stress_p);
        ph_buf.append(ph_letter2.items());
        ph_buf.append(ph_accent2.items());
    } else {
        if (accent1 == 0) {
            ph_buf.append(ph_letter1.items());
        } else if ((tr.langopts.accents & 1) != 0 or flags1.accentBefore() or (accents_tab[accent1].accent_flags & 1) != 0) {
            ph_buf.append(ph_accent1.items());
            ph_buf.appendByte(types.phon_pause_vshort);
            ph_buf.appendByte(types.phon_stress_p);
            ph_buf.append(ph_letter1.items());
        } else {
            ph_buf.appendByte(types.phon_stress_2);
            ph_buf.append(ph_letter1.items());
            ph_buf.appendByte(types.phon_pause_vshort);
            ph_buf.append(ph_accent1.items());
            ph_buf.appendByte(types.phon_pause_vshort);
        }
    }
}

/// `non_initial`: not the first letter of a word
pub fn lookupLetter(tr: *Translator, letter: u21, next_byte_in: i32, ph_buf1: *types.Phonemes, non_initial: bool) void {
    var next_byte = next_byte_in;
    var single_letter: [10]u8 = @splat(0);
    var dict_flags: types.DictFlags = .{};
    var ph_buf3: types.Phonemes = .{ .capacity = types.max_phoneme_bytes };

    ph_buf1.clear();
    const len = chars.utf8Out(letter, single_letter[2..]);
    single_letter[len + 2] = ' ';

    if (next_byte == -1) {
        // speaking normal text, not individual characters
        if (dictionary.lookup(tr, single_letter[2 .. len + 3], ph_buf1) != null) return;

        single_letter[1] = '_';
        if (dictionary.lookup(tr, single_letter[1 .. len + 3], &ph_buf3) != null) return; // the character is specified as _* so ignore it when speaking normal text

        // check whether this character is specified for English
        if (tr.translator_name == types.langCode('e', 'n')) return; // we are already using English

        if (languages.alternate(tr.shared, .third, "")) |third| {
            if (dictionary.lookup(third, single_letter[2 .. len + 3], &ph_buf3) != null) {
                // yes, switch to English and re-translate the word
                ph_buf1.set(&.{types.phon_switch});
            }
        }
        phoneme_table.selectPhonemeTable(tr.shared.phoneme_tab_ix); // revert to the speaker's phoneme table
        return;
    }

    if (letter <= 32 or chars.iswspace(letter)) {
        // lookup space as _#32 etc.
        _ = dictionary.lookup(tr, key(single_letter[1..], "_#{d} ", .{letter}), ph_buf1);
        return;
    }

    if (next_byte != ' ') next_byte = types.rule_spelling;
    single_letter[3 + len] = @intCast(next_byte); // follow by space-space if the end of the word, or space-31

    single_letter[1] = '_';

    // if the $accent flag is set for this letter, use the accents table (below)
    dict_flags.conds = .{};

    if (dictionary.lookup(tr, single_letter[1 .. len + 4], &ph_buf3) == null) {
        single_letter[1] = ' ';
        if (dictionary.lookup(tr, single_letter[2 .. len + 4], &ph_buf3) == null)
            _ = dictionary.translateRules(tr, .{ .buf = &single_letter, .pos = 2 }, &ph_buf3, null, .{ .no_trace = true }, null);
    }

    if (ph_buf3.first() == 0) lookupAccentedLetter(tr, letter, &ph_buf3);

    ph_buf1.set(ph_buf3.items());
    if (ph_buf1.first() == 0 or ph_buf1.first() == types.phon_switch) return;

    dict_flags.attrs = .{};
    dict_flags.conds = .{};
    dictionary.setWordStress(tr, ph_buf1, &dict_flags.attrs, -1, .{ .symbol = non_initial });
}

const l_sub: u16 = 0x4000; // subscript
const l_sup: u16 = 0x8000; // superscript

// this list must be in ascending order
const derived_letters = [_]u16{
    0x00aa, 'a' + l_sup,
    0x00b2, '2' + l_sup,
    0x00b3, '3' + l_sup,
    0x00b9, '1' + l_sup,
    0x00ba, 'o' + l_sup,
    0x02b0, 'h' + l_sup,
    0x02b1, 0x266 + l_sup,
    0x02b2, 'j' + l_sup,
    0x02b3, 'r' + l_sup,
    0x02b4, 0x279 + l_sup,
    0x02b5, 0x27b + l_sup,
    0x02b6, 0x281 + l_sup,
    0x02b7, 'w' + l_sup,
    0x02b8, 'y' + l_sup,
    0x02c0, 0x294 + l_sup,
    0x02c1, 0x295 + l_sup,
    0x02e0, 0x263 + l_sup,
    0x02e1, 'l' + l_sup,
    0x02e2, 's' + l_sup,
    0x02e3, 'x' + l_sup,
    0x2070, '0' + l_sup,
    0x2071, 'i' + l_sup,
    0x2074, '4' + l_sup,
    0x2075, '5' + l_sup,
    0x2076, '6' + l_sup,
    0x2077, '7' + l_sup,
    0x2078, '8' + l_sup,
    0x2079, '9' + l_sup,
    0x207a, '+' + l_sup,
    0x207b, '-' + l_sup,
    0x207c, '=' + l_sup,
    0x207d, '(' + l_sup,
    0x207e, ')' + l_sup,
    0x207f, 'n' + l_sup,
    0x2080, '0' + l_sub,
    0x2081, '1' + l_sub,
    0x2082, '2' + l_sub,
    0x2083, '3' + l_sub,
    0x2084, '4' + l_sub,
    0x2085, '5' + l_sub,
    0x2086, '6' + l_sub,
    0x2087, '7' + l_sub,
    0x2088, '8' + l_sub,
    0x2089, '9' + l_sub,
    0x208a, '+' + l_sub,
    0x208b, '-' + l_sub,
    0x208c, '=' + l_sub,
    0x208d, '(' + l_sub,
    0x208e, ')' + l_sub,
    0x2090, 'a' + l_sub,
    0x2091, 'e' + l_sub,
    0x2092, 'o' + l_sub,
    0x2093, 'x' + l_sub,
    0x2094, 0x259 + l_sub,
    0x2095, 'h' + l_sub,
    0x2096, 'k' + l_sub,
    0x2097, 'l' + l_sub,
    0x2098, 'm' + l_sub,
    0x2099, 'n' + l_sub,
    0x209a, 'p' + l_sub,
    0x209b, 's' + l_sub,
    0x209c, 't' + l_sub,
    0,      0,
};

/// is this a subscript or superscript letter ?
pub fn isSuperscript(letter: u21) u21 {
    var ix: usize = 0;
    while (derived_letters[ix] != 0) : (ix += 2) {
        const c: i32 = derived_letters[ix];
        if (c > letter) break;
        if (c == letter) return derived_letters[ix + 1];
    }
    return 0;
}

/// Individual letter names, reduce the stress of some.
pub fn setSpellingStress(tr: *Translator, phonemes: *types.Phonemes, control: i32, n_chars: usize) void {
    var n_stress: i32 = 0;
    var prev: u32 = 0;
    const buf = phonemes.*;

    for (buf.items()) |c| {
        if (c == types.phon_stress_p and prev != types.phon_switch) n_stress += 1;
        prev = c;
    }

    var count: i32 = 0;
    prev = 0;
    phonemes.clear();
    for (buf.items(), 0..) |b, i| {
        var c: u32 = b;
        if (c == types.phon_stress_p and n_chars > 1 and prev != types.phon_switch) {
            count += 1;

            if (tr.langopts.spelling_stress) {
                // stress on initial letter when spelling
                if (count > 1) c = types.phon_stress_3;
            } else {
                if (count != n_stress) {
                    if ((@rem(count, 3) != 0) or (count == n_stress - 1))
                        c = types.phon_stress_3; // reduce to secondary stress
                }
            }
        } else if (c == 0xff) {
            if (control < 2 or i == 0) continue; // don't insert pauses

            if ((@rem(count, 3) == 0) or control > 2) {
                c = types.phon_pause_nolink; // pause following a primary stress
            } else {
                c = types.phon_pause_vshort;
            }
        }
        phonemes.appendByte(@intCast(c));
        prev = c;
    }
    if (control >= 2) phonemes.appendByte(types.phon_pause_nolink);
}

// ---------------------------------------------------------------------------
// Numbers

/// This module's state, in the translator (`tr.shared.numbers`).
pub const State = struct {
    n_digit_lookup: i32 = 0,
    /// pronunciation of the last 1 or 2 digits found by lookupDictList
    digit_lookup_buf: types.Phonemes = .{},
    speak_missing_thousands: i32 = 0,
    /// use the 'e' variants of numbers (lang=hu)
    e_variant: bool = false,
    ph_ordinal2: types.Phonemes = .{},
    ph_ordinal2x: types.Phonemes = .{},
};

/// Is the number followed by a dot which marks it as an ordinal?
/// (lang=hu specific handling is omitted)
fn checkDotOrdinal(tr: *Translator, word_end: Cursor, wtab: []types.Word, wtab_remaining: usize, roman: bool) bool {
    var ordinal = false;
    var c2: u21 = 0;
    var next_wtab_flags: types.WordFlags = .{};

    if (wtab_remaining > 1) next_wtab_flags = wtab[1].flags;

    if ((tr.langopts.numbers & types.num_ordinal_dot) != 0 and (word_end.get() == '.' or wtab[0].flags.has_dot) and !next_wtab_flags.nospace) {
        if (roman or !next_wtab_flags.first_upper) {
            if (word_end.get() == '.') {
                _ = word_end.plus(2).char(&c2);
            } else {
                _ = word_end.char(&c2);
            }

            if (word_end.get() != 0 and word_end.peek(1) != 0 and (c2 == 0 or wtab[0].flags.comma_after or chars.isAlpha(c2))) {
                // ordinal number is indicated by dot after the number
                // but not if the next word starts with an upper-case letter
                // (c2 == 0) is for cases such as, "2.,"
                ordinal = true;
                if (word_end.get() == '.') word_end.set(0, ' ');
            }
        }
    }
    return ordinal;
}

const roman_numbers = "ixcmvld";
const roman_values = [_]i32{ 1, 10, 100, 1000, 5, 50, 500 };

/// Speak a word consisting of Roman numerals as a number.
/// `word` must have two readable characters before it.
/// Returns whether it was, in which case `ph_out` holds the phonemes.
pub fn translateRoman(tr: *Translator, word: Cursor, ph_out: *types.Phonemes, wtab: []types.Word, wtab_remaining: usize) bool {
    var acc: i32 = 0;
    var prev: i32 = 0;
    var subtract: i32 = 0x7fff;
    var repeat: i32 = 0;
    var flags: types.DictFlags = .{};
    var ph_roman: types.Phonemes = .{};
    var number_chars: [types.max_word_bytes + 3]u8 = @splat(' ');

    ph_out.clear();

    if (((tr.langopts.numbers & types.num_roman_capitals) != 0 and !wtab[0].flags.all_upper) or chars.isDigit09(word.at(-2)))
        return false; // not '2xx'

    if (word.peek(1) == ' ') {
        if ((tr.langopts.numbers & (types.num_roman_capitals | types.num_roman_ordinal | types.num_ordinal_dot)) != 0 and wtab[0].flags.has_dot) {
            // allow single letter Roman ordinal followed by dot.
        } else return false; // only one letter, don't speak as a Roman Number
    }

    var w = word;
    while (true) {
        const c = w.get();
        w.pos += 1;
        if (c == ' ' or c == 0) break;

        const idx = std.mem.indexOfScalar(u8, roman_numbers, c) orelse return false;

        var value = roman_values[idx];
        if (value == prev) {
            repeat += 1;
            if (repeat >= 3) return false;
        } else repeat = 0;

        if (prev > 1 and prev != 10 and prev != 100) {
            if (value >= prev) return false;
        }
        if (prev != 0 and prev < value) {
            if ((@rem(acc, 10) != 0) or (prev * 10 < value)) return false;
            subtract = prev;
            value -= subtract;
        } else if (value >= subtract) {
            return false;
        } else acc += prev;
        prev = value;
    }

    if (chars.isDigit09(w.get())) return false; // e.g. 'xx2'

    acc += prev;
    if (acc < tr.langopts.min_roman) return false;

    if (acc > tr.langopts.max_roman) return false;

    _ = dictionary.lookup(tr, "_roman", &ph_roman); // precede by "roman" if _rom is defined in *_list
    if ((tr.langopts.numbers & types.num_roman_after) == 0)
        ph_out.set(ph_roman.items());

    // The number and the language's suffix; three leading spaces so that
    // the characters before the number can be inspected.
    const number_len = (std.fmt.bufPrint(&number_chars, "   {d} {s}    ", .{ acc, tr.langopts.roman_suffix }) catch unreachable).len;
    number_chars[number_len] = 0;

    if (w.get() == '.') {
        // dot has not been removed.  This implies that there was no space after it
        return false;
    }

    if (checkDotOrdinal(tr, w, wtab, wtab_remaining, true))
        wtab[0].flags.ordinal = true;

    if ((tr.langopts.numbers & types.num_roman_ordinal) != 0)
        wtab[0].flags.ordinal = true;

    tr.prev_dict_flags = .{};
    var number: types.Phonemes = .{ .capacity = ph_out.capacity - ph_out.len };
    if ((tr.langopts.numbers & types.num_roman_after) != 0) number.capacity -|= ph_roman.len;
    _ = translateNumber(tr, .{ .buf = &number_chars, .pos = 3 }, &number, &flags, wtab, wtab_remaining, false);
    ph_out.append(number.items());

    if ((tr.langopts.numbers & types.num_roman_after) != 0)
        ph_out.append(ph_roman.items());

    return true;
}

/// The key of "thousand" for `value` thousands: "0M", or in languages
/// whose word for it changes with the number before it, "1MA", "0MA" or
/// the like (Russian's тысяча, тысячи, тысяч).
fn mVariant(tr: *const Translator, value: i32) []const u8 {
    const teens = @rem(value, 100) > 10 and @rem(value, 100) < 20;
    const units = @rem(value, 10);
    switch (tr.langopts.numbers2 & types.num2_thousands_var_bits) {
        types.num2_thousands_var1 => if (!teens) { // Russian
            if (units == 1) return "1MA";
            if (units >= 2 and units <= 4) return "0MA";
        },
        types.num2_thousands_var2 => if (value >= 2 and value <= 4) return "0MA", // Czech, Slovak
        types.num2_thousands_var3 => if (!teens and units >= 2 and units <= 4) return "0MA", // Polish
        types.num2_thousands_var4 => { // Lithuanian
            if (teens or units == 0) return "0MB";
            if (units == 1) return "0MA";
        },
        types.num2_thousands_var5 => if (!teens) { // Bosnian, Croatian, Serbian
            if (units == 1) return "1M";
            if (units >= 2 and units <= 4) return "0MA";
        },
        else => {},
    }
    return "0M";
}

/// How lookupNum2 says a 2 digit number.
const Num2Options = struct {
    ordinal: bool = false,
    /// the final tens and units, not a number of thousands (some languages
    /// say 1 differently there)
    final: bool = false,
    /// tens and units only, no higher digits
    tens_units_only: bool = false,
    /// the variant (feminine) form, as before thousands
    feminine: bool = false,
    /// speak zero tens
    zero_tens: bool = false,
    /// the variant form of an ordinal (lang=hu)
    ordinal_variant: bool = false,
    /// the "f" form of both tens and units (lang=ml)
    f_form: bool = false,
};

/// A decimal fraction of `count` digits (more than lookupNum3 takes) as
/// one number, in groups of three with their thousands' names; false if
/// it is too long to name.
fn lookupDecimal(tr: *Translator, digits: Cursor, count_in: usize, ph_out: *types.Phonemes) bool {
    var count = count_in;
    var group_len = (count - 1) % 3 + 1;
    var group: i32 = @intCast((count - 1) / 3);
    var opts: Num3Options = .{ .feminine = (tr.langopts.numbers2 & types.num2_fraction_feminine) != 0 };
    ph_out.clear();
    if (group > 10) return false; // beyond the thousands' names
    var d: usize = 0;
    while (count > 0) {
        var value: i32 = 0;
        for (0..group_len) |_| {
            value = value * 10 + (digits.peek(d) - '0');
            d += 1;
        }
        count -= group_len;
        if (value != 0 or (group == 0 and ph_out.len == 0)) {
            var scale: types.Phonemes = .{};
            const exact = group > 0 and lookupThousands(tr, value, group, false, false, &scale);
            var number: types.Phonemes = .{};
            if (!exact) lookupNum3(tr, value, &number, false, group, opts);
            const len = number.len + scale.len + @as(usize, if (group > 0) (if (exact) 1 else 2) else 0);
            if (ph_out.len + len + 1 > ph_out.capacity) return false;
            if (group == 0) {
                ph_out.append(number.items());
            } else if (exact) {
                ph_out.append(scale.items());
                ph_out.appendByte(types.phon_end_word);
            } else if ((tr.langopts.numbers2 & types.num2_swap_thousands) != 0) {
                ph_out.append(scale.items());
                ph_out.appendByte(types.phon_end_word);
                ph_out.append(number.items());
                ph_out.appendByte(types.phon_end_word);
            } else {
                ph_out.append(number.items());
                ph_out.appendByte(types.phon_end_word);
                ph_out.append(scale.items());
                ph_out.appendByte(types.phon_end_word);
            }
            opts.prev_thousands = true;
        }
        group -= 1;
        group_len = 3;
    }
    return true;
}

/// How lookupNum3 says a 3 digit number.
const Num3Options = struct {
    /// there were thousands before it
    prev_thousands: bool = false,
    ordinal: bool = false,
    /// the variant form of an ordinal (lang=hu)
    ordinal_variant: bool = false,
    /// followed by a decimal fraction
    decimal_fraction: bool = false,
    feminine: bool = false,
};

/// The name of a power of a thousand, such as "thousand" or "million";
/// returns whether there was a name for exactly this value.
/// `exact`: there are no hundreds, tens or units after it.
fn lookupThousands(tr: *Translator, value: i32, thousandplex: i32, exact: bool, ordinal: bool, ph_out: *types.Phonemes) bool {
    var found = false;
    var found_value = false;
    var string: [26]u8 = @splat(0);
    var ph_of: types.Phonemes = .{};
    var ph_thousands: types.Phonemes = .{};
    var ph_buf: types.Phonemes = .{};
    const mv = mVariant(tr, value);

    // first look for a match with the exact value of thousands
    if (value > 0) {
        if (exact) {
            if (ordinal) {
                // ordinal number
                found_value = dictionary.lookup(tr, key(&string, "_{d}M{d}o", .{ value, thousandplex }), &ph_thousands) != null;
            }
            if (!found_value and tr.shared.numbers.e_variant) {
                // look for the 'e' variant
                found_value = dictionary.lookup(tr, key(&string, "_{d}M{d}e", .{ value, thousandplex }), &ph_thousands) != null;
            }
            if (!found_value) {
                // is there a different pronunciation if there are no hundreds,tens,or units ? (LANG=ta)
                found_value = dictionary.lookup(tr, key(&string, "_{d}M{d}x", .{ value, thousandplex }), &ph_thousands) != null;
            }
        }
        if (!found_value) {
            found_value = dictionary.lookup(tr, key(&string, "_{d}M{d}", .{ value, thousandplex }), &ph_thousands) != null;
        }
    }

    if (!found_value) {
        if (@rem(value, 100) >= 20) _ = dictionary.lookup(tr, "_0of", &ph_of);

        found = false;
        if (exact) {
            if (ordinal) {
                // ordinal number
                found = dictionary.lookup(tr, key(&string, "_{s}{d}o", .{ mv, thousandplex }), &ph_thousands) != null;
            }
            if (!found and tr.shared.numbers.e_variant) {
                // look for the 'e' variant
                found = dictionary.lookup(tr, key(&string, "_{s}{d}e", .{ mv, thousandplex }), &ph_thousands) != null;
            }
            if (!found) {
                // is there a different pronunciation if there are no hundreds,tens,or units ?
                found = dictionary.lookup(tr, key(&string, "_{s}{d}x", .{ mv, thousandplex }), &ph_thousands) != null;
            }
        }
        if (!found) {
            if (dictionary.lookup(tr, key(&string, "_{s}{d}", .{ mv, thousandplex }), &ph_thousands) == null) {
                if (thousandplex > 3) {
                    if (dictionary.lookup(tr, key(&string, "_0M{d}", .{thousandplex - 1}), &ph_buf) == null) {
                        // say "millions" if this name is not available and neither is the next lower
                        _ = dictionary.lookup(tr, "_0M2", &ph_thousands);
                        tr.shared.numbers.speak_missing_thousands = 3;
                    }
                }
                if (ph_thousands.first() == 0) {
                    // repeat "thousand" if higher order names are not available
                    found_value = dictionary.lookup(tr, key(&string, "_{d}M1", .{value}), &ph_thousands) != null;
                    if (!found_value) _ = dictionary.lookup(tr, "_0M1", &ph_thousands);
                    tr.shared.numbers.speak_missing_thousands = 2;
                }
            }
        }
    }
    ph_out.clear();
    ph_out.append(ph_of.items());
    ph_out.append(ph_thousands.items());

    if (value == 1 and thousandplex == 1 and (tr.langopts.numbers & types.num_omit_1_thousand) != 0)
        return true;

    return found_value;
}

/// Look up a 2 digit number; returns whether "and" was put between the
/// tens and the units.
fn lookupNum2(tr: *Translator, value: i32, thousandplex: i32, opts: Num2Options, ph_out: *types.Phonemes) bool {
    var units = @rem(value, 10);
    const tens = @divTrunc(value, 10);

    var found = false;
    var used_and = false;
    var found_ordinal = false;
    var ord_type: u8 = 'o';
    var string: [14]u8 = @splat(0); // for looking up entries in *_list
    var k: []const u8 = undefined;
    var ph_ordinal: types.Phonemes = .{};
    var ph_tens: types.Phonemes = .{};
    var ph_digits: types.Phonemes = .{};
    var ph_and: types.Phonemes = .{};

    if (opts.ordinal_variant) ord_type = 'q';

    const is_ordinal = opts.ordinal;

    if (opts.final and tr.shared.numbers.n_digit_lookup == 2) {
        // pronunciation of the final 2 digits has already been found
        ph_out.set(tr.shared.numbers.digit_lookup_buf.items());
    } else {
        if (tr.shared.numbers.digit_lookup_buf.first() == 0) {
            // is there a special pronunciation for this 2-digit number
            if (opts.feminine) {
                // is there a feminine or thousands-variant form?
                found = dictionary.lookup(tr, key(&string, "_{d}fx", .{value}), &ph_digits) != null;
                if (!found) {
                    found = dictionary.lookup(tr, key(&string, "_{d}f", .{value}), &ph_digits) != null;
                }
            } else if (is_ordinal) {
                ph_ordinal.set(tr.shared.numbers.ph_ordinal2.items());

                if (opts.tens_units_only) {
                    found = dictionary.lookup(tr, key(&string, "_{d}{c}x", .{ value, ord_type }), &ph_digits) != null; // LANG=hu, special word for 1. 2. when there are no higher digits
                    if (found) {
                        if (tr.shared.numbers.ph_ordinal2x.first() != 0)
                            ph_ordinal.set(tr.shared.numbers.ph_ordinal2x.items()); // alternate pronunciation (lang=an)
                    }
                }
                if (!found) {
                    found = dictionary.lookup(tr, key(&string, "_{d}{c}", .{ value, ord_type }), &ph_digits) != null;
                }
                found_ordinal = found;
            }

            if (!found) {
                if (opts.final) {
                    // the final tens and units of a number
                    if (tr.shared.numbers.e_variant) {
                        // look for 'e' variant
                        found = dictionary.lookup(tr, key(&string, "_{d}e", .{value}), &ph_digits) != null;
                    }
                } else {
                    // followed by hundreds or thousands etc
                    if ((tr.langopts.numbers2 & types.num2_ordinal_and_thousands) != 0 and thousandplex <= 1) {
                        k = key(&string, "_{d}o", .{value}); // LANG=TA
                    } else {
                        k = key(&string, "_{d}a", .{value});
                    }
                    found = dictionary.lookup(tr, k, &ph_digits) != null;
                }

                if (!found) {
                    if (is_ordinal and (tr.langopts.numbers2 & types.num2_no_teen_ordinals) != 0) {
                        // don't use numbers 10-99 to make ordinals, always use _1Xo etc (lang=pt)
                    } else {
                        found = dictionary.lookup(tr, key(&string, "_{d}", .{value}), &ph_digits) != null;
                    }
                }
            }
        }

        // no, speak as tens+units

        if (value < 10 and opts.zero_tens) {
            // speak leading zero
            _ = dictionary.lookup(tr, "_0", &ph_tens);
        } else {
            if (found) {
                ph_tens.clear();
            } else {
                if (is_ordinal) {
                    if (dictionary.lookup(tr, key(&string, "_{d}X{c}", .{ tens, ord_type }), &ph_tens) != null) {
                        found_ordinal = true;

                        if (units != 0 and (tr.langopts.numbers2 & types.num2_multiple_ordinal) != 0) {
                            // Use the ordinal form of tens as well as units. Add the ordinal ending
                            ph_tens.append(tr.shared.numbers.ph_ordinal2.items());
                        }
                    }
                }
                if (!found_ordinal) {
                    if (opts.f_form) {
                        k = key(&string, "_{d}Xf", .{tens});
                    } else {
                        k = key(&string, "_{d}X", .{tens});
                    }
                    _ = dictionary.lookup(tr, k, &ph_tens);
                }

                if (ph_tens.first() == 0 and (tr.langopts.numbers & types.num_vigesimal) != 0) {
                    // tens not found,  (for example) 73 is 60+13
                    units = @rem(value, 20);
                    _ = dictionary.lookup(tr, key(&string, "_{d}X", .{tens & 0xfe}), &ph_tens);
                }

                ph_digits.clear();
                if (units > 0) {
                    found = false;

                    if (opts.final and tr.shared.numbers.digit_lookup_buf.first() != 0) {
                        // we have an entry for this digit (possibly together with the next word)
                        ph_digits.set(tr.shared.numbers.digit_lookup_buf.items());
                        found_ordinal = true;
                        ph_ordinal.clear();
                    } else {
                        if (opts.feminine) {
                            // is there a variant form of this number?
                            found = dictionary.lookup(tr, key(&string, "_{d}f", .{units}), &ph_digits) != null;
                        }
                        if (is_ordinal and (tr.langopts.numbers & types.num_swap_tens) == 0) {
                            // ordinal
                            found = dictionary.lookup(tr, key(&string, "_{d}{c}", .{ units, ord_type }), &ph_digits) != null;
                            if (found) found_ordinal = true;
                        }
                        if (!found) {
                            if (tr.shared.numbers.e_variant and opts.final) {
                                // look for 'e' variant
                                found = dictionary.lookup(tr, key(&string, "_{d}e", .{units}), &ph_digits) != null;
                            } else if (!opts.final or (tr.langopts.numbers & types.num_swap_tens) != 0) {
                                // followed by hundreds or thousands (or tens)
                                if ((tr.langopts.numbers2 & types.num2_ordinal_and_thousands) != 0 and thousandplex <= 1) {
                                    k = key(&string, "_{d}o", .{units}); // LANG=TA,  only for 100s, 1000s
                                } else {
                                    k = key(&string, "_{d}a", .{units});
                                }
                                found = dictionary.lookup(tr, k, &ph_digits) != null;
                            }
                        }
                        if (!found) {
                            _ = dictionary.lookup(tr, key(&string, "_{d}", .{units}), &ph_digits);
                        }
                    }
                }
            }
        }

        if (is_ordinal and !found_ordinal and ph_ordinal.first() == 0) {
            if (value >= 20 and ((@rem(value, 10) == 0) or (tr.langopts.numbers & types.num_swap_tens) != 0))
                _ = dictionary.lookup(tr, "_ord20", &ph_ordinal);
            if (ph_ordinal.first() == 0)
                _ = dictionary.lookup(tr, "_ord", &ph_ordinal);
        }

        if ((tr.langopts.numbers & (types.num_swap_tens | types.num_and_units)) != 0 and ph_tens.first() != 0 and ph_digits.first() != 0) {
            _ = dictionary.lookup(tr, "_0and", &ph_and);

            if (is_ordinal and (tr.langopts.numbers2 & types.num2_ordinal_no_and) != 0)
                ph_and.clear();

            ph_out.clear();

            if ((tr.langopts.numbers & types.num_swap_tens) != 0) {
                ph_out.append(ph_digits.items());
                ph_out.append(ph_and.items());
                ph_out.append(ph_tens.items());
                ph_out.append(ph_ordinal.items());
            } else {
                ph_out.append(ph_tens.items());
                ph_out.append(ph_and.items());
                ph_out.append(ph_digits.items());
                ph_out.append(ph_ordinal.items());
            }
            used_and = true;
        } else {
            if ((tr.langopts.numbers & types.num_single_vowel) != 0) {
                // remove vowel from the end of tens if units starts with a vowel (LANG=Italian)
                if (ph_tens.len > 0 and ph_digits.first() != 0) {
                    const ix = ph_tens.len - 1;
                    var next_phtype = ptype(ph_digits.get(0));
                    if (next_phtype == .stress) next_phtype = ptype(ph_digits.get(1));

                    if (ptype(ph_tens.buf[ix]) == .vowel and next_phtype == .vowel)
                        ph_tens.len = ix;
                }
            }

            ph_out.clear();

            if ((tr.langopts.numbers2 & types.num2_ordinal_drop_vowel) != 0 and ph_ordinal.first() != 0) {
                ph_out.append(ph_tens.items());
                ph_out.append(ph_digits.items());
                if (ph_out.len > 0 and ptype(ph_out.buf[ph_out.len - 1]) == .vowel) ph_out.len -= 1;
                ph_out.append(ph_ordinal.items());
            } else {
                ph_out.append(ph_tens.items());
                ph_out.append(ph_digits.items());
                ph_out.append(ph_ordinal.items());
            }
        }
    }

    if ((tr.langopts.numbers & types.num_single_stress_l) != 0) {
        // only one primary stress, on the first part (tens)
        var f = false;
        for (ph_out.buf[0..ph_out.len]) |*code| {
            if (code.* == types.phon_stress_p) {
                if (f) {
                    code.* = types.phon_stress_3;
                } else f = true;
            }
        }
    } else if ((tr.langopts.numbers & types.num_single_stress) != 0) {
        // only one primary stress
        var f = false;
        var ix = ph_out.len;
        while (ix > 0) {
            ix -= 1;
            if (ph_out.buf[ix] == types.phon_stress_p) {
                if (f) {
                    ph_out.buf[ix] = types.phon_stress_3;
                } else f = true;
            }
        }
    }
    return used_and;
}

/// Translate a 3 digit number
fn lookupNum3(tr: *Translator, value: i32, ph_out: *types.Phonemes, suppress_null_in: bool, thousandplex: i32, opts_in: Num3Options) void {
    var suppress_null = suppress_null_in;
    var opts = opts_in;
    var hundreds = @divTrunc(value, 100);
    const tensunits = @rem(value, 100);
    const ordinal = opts.ordinal or opts.ordinal_variant;
    var say_zero_hundred = false;
    var string: [14]u8 = @splat(0); // for looking up entries in **_list
    var buf1: types.Phonemes = .{};
    var buf2: types.Phonemes = .{};
    var ph_100: types.Phonemes = .{};
    var ph_10T: types.Phonemes = .{};
    var ph_digits: types.Phonemes = .{};
    var ph_thousands: types.Phonemes = .{};
    var ph_hundred_and: types.Phonemes = .{};
    var ph_thousand_and: types.Phonemes = .{};

    if ((tr.langopts.numbers & types.num_zero_hundred) != 0 and (opts.prev_thousands or hundreds >= 10))
        say_zero_hundred = true; // lang=vi

    if (hundreds > 0 or say_zero_hundred) {
        var found = false;
        if (ordinal and tensunits == 0) {
            // ordinal number, with no tens or units
            found = dictionary.lookup(tr, "_0Co", &ph_100) != null;
        }
        if (!found) {
            if (tensunits == 0) {
                // special form for exact hundreds?
                found = dictionary.lookup(tr, "_0C0", &ph_100) != null;
            }
            if (!found)
                _ = dictionary.lookup(tr, "_0C", &ph_100);
        }

        if ((tr.langopts.numbers & types.num_1900) != 0 and hundreds == 19) {
            // speak numbers such as 1984 as years: nineteen-eighty-four
        } else if (hundreds >= 10) {
            ph_digits.clear();

            const exact = @rem(value, 1000) == 0;

            var tplex = thousandplex + 1;
            if ((tr.langopts.numbers2 & types.num2_myriads) != 0) tplex = 0;

            if (!lookupThousands(tr, @divTrunc(hundreds, 10), tplex, exact, opts.ordinal, &ph_10T)) {
                // use variant (feminine) for before thousands and millions
                const feminine = tplex <= 3 and (tr.langopts.numbers2 & (@as(i32, 1) << @intCast(tplex))) != 0;
                // Malayalam's "f" form of both tens and units
                const malayalam = tr.translator_name == types.langCode('m', 'l');
                _ = lookupNum2(tr, @divTrunc(hundreds, 10), thousandplex, .{ .feminine = feminine or malayalam, .f_form = malayalam }, &ph_digits);
            }

            ph_thousands.clear();
            if ((tr.langopts.numbers2 & types.num2_swap_thousands) != 0) {
                ph_thousands.append(ph_10T.items());
                ph_thousands.appendByte(types.phon_end_word);
                ph_thousands.append(ph_digits.items());
                ph_thousands.appendByte(types.phon_end_word);
            } else {
                ph_thousands.append(ph_digits.items());
                ph_thousands.appendByte(types.phon_end_word);
                ph_thousands.append(ph_10T.items());
                ph_thousands.appendByte(types.phon_end_word);
            }

            hundreds = @rem(hundreds, 10);
            if (hundreds == 0 and !say_zero_hundred)
                ph_100.clear();
            suppress_null = true;
            opts.prev_thousands = true;
        }

        ph_digits.clear();

        if (hundreds > 0 or say_zero_hundred) {
            if ((tr.langopts.numbers & types.num_and_hundred) != 0 and (opts.prev_thousands or ph_thousands.first() != 0))
                _ = dictionary.lookup(tr, "_0and", &ph_thousand_and);

            suppress_null = true;

            found = false;
            if (ordinal and (tensunits == 0 or (tr.langopts.numbers2 & types.num2_multiple_ordinal) != 0)) {
                // ordinal number
                found = dictionary.lookup(tr, key(&string, "_{d}Co", .{hundreds}), &ph_digits) != null;

                if ((tr.langopts.numbers2 & types.num2_multiple_ordinal) != 0 and tensunits > 0) {
                    // Use ordinal form of hundreds, as well as for tens and units
                    // Add ordinal suffix to the hundreds
                    ph_digits.append(tr.shared.numbers.ph_ordinal2.items());
                }
            }

            if (hundreds == 0 and say_zero_hundred) {
                _ = dictionary.lookup(tr, "_0", &ph_digits);
            } else {
                if (hundreds == 1 and (tr.langopts.numbers2 & types.num2_omit_1_hundred_only) != 0 and !opts.prev_thousands) {
                    // only look for special 100 if there are previous thousands
                } else {
                    if (!found and tensunits == 0) {
                        // is there a special pronunciation for exactly n00 ?
                        found = dictionary.lookup(tr, key(&string, "_{d}C0", .{hundreds}), &ph_digits) != null;
                    }

                    if (!found) {
                        found = dictionary.lookup(tr, key(&string, "_{d}C", .{hundreds}), &ph_digits) != null; // is there a specific pronunciation for n-hundred ?
                    }
                }

                if (found) {
                    ph_100.clear();
                } else {
                    var say_one_hundred = true;
                    if (hundreds == 1) {
                        if ((tr.langopts.numbers & types.num_omit_1_hundred) != 0)
                            say_one_hundred = false;
                    }

                    if (say_one_hundred)
                        _ = lookupNum2(tr, hundreds, thousandplex, .{}, &ph_digits);
                }
            }
        }

        buf1.clear();
        buf1.append(ph_thousands.items());
        buf1.append(ph_thousand_and.items());
        buf1.append(ph_digits.items());
        buf1.append(ph_100.items());
    }

    ph_hundred_and.clear();
    if (tensunits > 0) {
        if (opts.ordinal and (tr.langopts.numbers2 & types.num2_multiple_ordinal) != 0) {
            // Don't use "and" if we apply ordinal to both hundreds and units
        } else {
            if (value > 100 or (opts.prev_thousands and thousandplex == 0)) {
                if ((tr.langopts.numbers & types.num_hundred_and) != 0 or ((tr.langopts.numbers & types.num_hundred_and_digit) != 0 and tensunits < 10))
                    _ = dictionary.lookup(tr, "_0and", &ph_hundred_and);
            }
            if ((tr.langopts.numbers & types.num_thousand_and) != 0 and hundreds == 0 and (opts.prev_thousands or ph_thousands.first() != 0))
                _ = dictionary.lookup(tr, "_0and", &ph_hundred_and);
        }
    }

    buf2.clear();

    if (tensunits != 0 or !suppress_null) {
        var x: Num2Options = .{};
        if (thousandplex == 0) {
            x.final = true; // allow "eins" for 1 rather than "ein"
            x.feminine = opts.feminine;
            if (ordinal) x = .{ .ordinal = true, .final = true };
            if (value < 100 and !opts.prev_thousands)
                x.tens_units_only = true; // no higher digits
            if (opts.ordinal_variant) x.ordinal_variant = true;
        } else if (thousandplex <= 3 and (tr.langopts.numbers2 & (@as(i32, 1) << @intCast(thousandplex))) != 0) {
            x.feminine = true; // use variant (feminine) for before thousands and millions
        }

        if (tr.translator_name == types.langCode('m', 'l') and thousandplex == 1) {
            // Malayalam's "f" form of both tens and units before thousands
            x.feminine = true;
            x.f_form = true;
        }

        if ((tr.langopts.numbers2 & types.num2_zero_tens) != 0 and (opts.prev_thousands or hundreds > 0)) {
            // LANG=zh,
            x.zero_tens = true;
        }

        if (lookupNum2(tr, tensunits, thousandplex, x, &buf2)) {
            if ((tr.langopts.numbers & types.num_single_and) != 0)
                ph_hundred_and.clear(); // don't put 'and' after 'hundred' if there's 'and' between tens and units
        }
    } else {
        if (tr.shared.numbers.ph_ordinal2.first() != 0) {
            if (buf1.len > 0 and buf1.buf[buf1.len - 1] == types.phon_pause_short)
                buf1.len -= 1; // remove pause before adding ordinal suffix
            buf2.set(tr.shared.numbers.ph_ordinal2.items());
        }
    }

    ph_out.clear();

    ph_out.append(buf1.items());
    ph_out.append(ph_hundred_and.items());
    ph_out.appendByte(types.phon_end_word);
    ph_out.append(buf2.items());
}

/// Is this a group of 3 digits which looks like a thousands group?
fn checkThousandsGroup(word: Cursor, group_len: usize) bool {
    var ix: usize = 0;
    while (ix < group_len) : (ix += 1) {
        if (!chars.isDigit09(word.peek(ix))) return false;
    }

    if (chars.isDigit09(word.peek(group_len)) or chars.isDigit09(word.at(-1)))
        return false;

    return true;
}

/// Number translation with various options
/// the "word" may be up to 4 digits
/// "words" of 3 digits may be preceded by another number "word" for thousands or millions
fn translateNumber1(tr: *Translator, word: Cursor, ph_out: *types.Phonemes, flags: *types.DictFlags, wtab: []types.Word, wtab_remaining: usize, e_variant: bool) bool {
    var n_digits: usize = 0;
    var suppress_null = false;
    var decimal_point = false;
    var thousandplex: i32 = 0;
    var thousands_exact = true;
    var thousands_inc: usize = 0;
    var prev_thousands = false;
    var ordinal = false;
    var skipwords: i32 = 0;
    var string: [32]u8 = @splat(0); // for looking up entries in **_list
    var buf1: types.Phonemes = .{};
    var ph_append: types.Phonemes = .{};
    var ph_buf: types.Phonemes = .{};
    var ph_zeros: types.Phonemes = .{};
    var suffix: [30]u8 = undefined; // string[] must be long enough for the suffix + 2

    flags.attrs = .{};
    tr.shared.numbers.n_digit_lookup = 0;
    tr.shared.numbers.digit_lookup_buf.clear();
    tr.shared.numbers.e_variant = e_variant;

    while (chars.isDigit09(word.peek(n_digits))) n_digits += 1;
    if (n_digits == 0) return false;

    // strtol(): a long number is spoken as individual digits
    var value64: i64 = 0;
    {
        var i: usize = 0;
        while (i < n_digits) : (i += 1) {
            value64 = value64 * 10 + @as(i64, word.peek(i) - '0');
            if (value64 > 0x7fffffff) return false; // long number, speak as individual digits
        }
    }
    var value: i32 = @intCast(value64);

    var group_len: usize = 3;
    if ((tr.langopts.numbers2 & types.num2_myriads) != 0) group_len = 4;

    // is there a previous thousands part (as a previous "word") ?
    if (n_digits == group_len and word.at(-2) == tr.langopts.thousands_sep and chars.isDigit09(word.at(-3))) {
        prev_thousands = true;
    } else if (tr.langopts.thousands_sep == ' ' or (tr.langopts.numbers & types.num_allow_space) != 0) {
        // thousands groups can be separated by spaces
        if (n_digits == 3 and !wtab[0].flags.multiple_spaces and chars.isDigit09(word.at(-2)))
            prev_thousands = true;
    }
    if (!prev_thousands)
        tr.shared.numbers.speak_missing_thousands = 0;

    tr.shared.numbers.ph_ordinal2.clear();
    ph_zeros.clear();

    if (prev_thousands or word.get() != '0') {
        // don't check for ordinal if the number has a leading zero
        ordinal = checkDotOrdinal(tr, word.plus(n_digits), wtab, wtab_remaining, false);
    }

    if (word.peek(n_digits) == '.' and !chars.isDigit09(word.peek(n_digits + 1)) and !chars.isDigit09(word.peek(n_digits + 2)) and (wtab_remaining <= 1 or !wtab[1].flags.nospace)) {
        // remove dot unless followed by another number
        word.rest()[n_digits] = 0;
    }

    if (!ordinal) {
        // look for an ordinal number suffix after the number
        var ix = n_digits + 1;
        var sn: usize = 0;
        if (wtab[0].flags.hyphen_after) {
            suffix[sn] = '-';
            sn += 1;
            ix += 1;
        }
        while (word.peek(ix) != 0 and word.peek(ix) != ' ' and ix < suffix.len - 1) {
            suffix[sn] = word.peek(ix);
            sn += 1;
            ix += 1;
        }

        const sfx = suffix[0..sn];
        if (sfx.len != 0) {
            if (tr.langopts.ordinal_indicator.len > 0 and std.mem.eql(u8, sfx, tr.langopts.ordinal_indicator)) {
                // the indicator is part of the ordinal (Dutch 21e: eenentwintigste), don't speak it as a word
                ordinal = true;
                flags.attrs.skipwords = true;
                skipwords = 1;
            } else if (!chars.isDigit09(suffix[0])) { // not _#9 (tab)
                if (dictionary.lookup(tr, key(&string, "_#{s}", .{sfx}), &tr.shared.numbers.ph_ordinal2) != null) {
                    // this is an ordinal suffix
                    ordinal = true;
                    flags.attrs.skipwords = true;
                    skipwords = 1;
                    _ = dictionary.lookup(tr, key(&string, "_x#{s}", .{sfx}), &tr.shared.numbers.ph_ordinal2x); // is there an alternate pronunciation?
                }
            }
        }
    }

    if (wtab[0].flags.ordinal)
        ordinal = true;

    ph_append.clear();

    if (word.get() == '0' and !prev_thousands and word.peek(1) != ' ' and @as(i32, word.peek(1)) != tr.langopts.decimal_sep) {
        if (n_digits == 2 and word.peek(3) == ':' and chars.isDigit09(word.peek(5)) and chars.isSpaceAscii(word.peek(7))) {
            // looks like a time 02:30, omit the leading zero
        } else {
            if (n_digits > 3) {
                flags.attrs.skipwords = false;
                return false; // long number string with leading zero, speak as individual digits
            }

            // speak leading zeros
            var ix: usize = 0;
            while (word.peek(ix) == '0' and ix + 1 < n_digits) : (ix += 1) {
                var zero: types.Phonemes = .{};
                _ = dictionary.lookup(tr, "_0", &zero);
                ph_zeros.append(zero.items());
            }
        }
    }

    if ((tr.langopts.numbers & types.num_allow_space) != 0 and word.peek(n_digits) == ' ') {
        thousands_inc = 1;
    } else if (@as(i32, word.peek(n_digits)) == tr.langopts.thousands_sep) {
        thousands_inc = 2;
    }

    if (thousands_inc > 0) {
        // if the following "words" are three-digit groups, count them and add
        // a "thousand"/"million" suffix to this one
        var digix = n_digits + thousands_inc;

        while (thousandplex + 1 < wtab_remaining and !wtab[@intCast(thousandplex + 1)].flags.multiple_spaces and checkThousandsGroup(word.plus(digix), group_len)) {
            var ix: usize = 0;
            while (ix < group_len) : (ix += 1) {
                if (word.peek(digix + ix) != '0') {
                    thousands_exact = false;
                    break;
                }
            }

            thousandplex += 1;
            digix += group_len;
            if (@as(i32, word.peek(digix)) == tr.langopts.thousands_sep or ((tr.langopts.numbers & types.num_allow_space) != 0 and word.peek(digix) == ' ')) {
                digix += thousands_inc;
            } else break;
        }
    }

    if (value == 0 and prev_thousands)
        suppress_null = true;

    if (@as(i32, word.peek(n_digits)) == tr.langopts.decimal_sep and chars.isDigit09(word.peek(n_digits + 1))) {
        // this "word" ends with a decimal point
        _ = dictionary.lookup(tr, "_dpt", &ph_append);
        decimal_point = true;
    } else if (!suppress_null) {
        if (thousands_inc > 0) {
            if (thousandplex > 0) {
                if (!suppress_null and lookupThousands(tr, value, thousandplex, thousands_exact, false, &ph_append)) {
                    // found an exact match for N thousand
                    value = 0;
                    suppress_null = true;
                }
            }
        }
    } else if (tr.shared.numbers.speak_missing_thousands == 1) {
        // speak this thousandplex if there was no word for the previous thousandplex
        if (dictionary.lookup(tr, key(&string, "_0M{d}", .{thousandplex + 1}), &buf1) == null) {
            _ = dictionary.lookup(tr, key(&string, "_0M{d}", .{thousandplex}), &ph_append);
        }
    }

    if (ph_append.first() == 0 and word.peek(n_digits) == '.' and thousandplex == 0)
        _ = dictionary.lookup(tr, "_.", &ph_append);

    var percent_before = false;
    if (thousandplex == 0) {
        // look for combinations of the number with the next word
        var last: usize = 0;
        while (chars.isDigit09(word.peek(last + 1))) last += 1; // just use the last digit
        const p = word.plus(last);
        if (chars.isDigit09(p.at(-1))) {
            var p2 = p.minus(1);
            if (dictionary.lookupDictList(tr, &p2, &tr.shared.numbers.digit_lookup_buf, flags, .{ .suffix_removed = true }, wtab, wtab_remaining)) // lookup 2 digits
                tr.shared.numbers.n_digit_lookup = 2;
        }

        if (tr.shared.numbers.digit_lookup_buf.first() == 0 and p.get() != '0') {
            // LANG=hu ?
            // not found, lookup only the last digit (?? but not if dot-ordinal has been found)
            var p3 = p;
            if (dictionary.lookupDictList(tr, &p3, &tr.shared.numbers.digit_lookup_buf, flags, .{ .suffix_removed = true }, wtab, wtab_remaining)) // don't match '0', or entries with $only
                tr.shared.numbers.n_digit_lookup = 1;
        }

        if (!prev_thousands) {
            if (!decimal_point and !ordinal) {
                // Look for special pronunciation for this number in isolation (LANG=kl)
                if (dictionary.lookup(tr, key(&string, "_{d}n", .{value}), ph_out) != null)
                    return true;
            }

            if ((tr.langopts.numbers2 & types.num2_percent_before) != 0) {
                // LANG=si, say "percent" before the number
                var p2i: usize = 0;
                while (word.peek(p2i) != ' ' and word.peek(p2i) != 0) p2i += 1;
                if (word.peek(p2i + 1) == '%') {
                    _ = dictionary.lookup(tr, "%", ph_out);
                    percent_before = true;
                    word.rest()[p2i + 1] = ' ';
                }
            }
        }
    }

    lookupNum3(tr, value, &ph_buf, suppress_null, thousandplex, .{ .prev_thousands = prev_thousands, .ordinal = ordinal, .decimal_fraction = decimal_point });
    if (!percent_before) ph_out.clear();
    const number_start = ph_out.len;
    {
        if (thousandplex > 0 and (tr.langopts.numbers2 & types.num2_swap_thousands) != 0) {
            ph_out.append(ph_zeros.items());
            ph_out.append(ph_append.items());
            ph_out.appendByte(types.phon_end_word);
            ph_out.append(ph_buf.items());
        } else {
            ph_out.append(ph_zeros.items());
            ph_out.append(ph_buf.items());
            ph_out.appendByte(types.phon_end_word);
            ph_out.append(ph_append.items());
        }
    }

    stop: {
        while (decimal_point) {
            n_digits += 1;

            var decimal_count: usize = 0;
            while (chars.isDigit09(word.peek(n_digits + decimal_count))) decimal_count += 1;
            // said with "tenths", "hundredths" or the like
            var fraction_suffix = false;

            const mode = tr.langopts.numbers & types.num_dfraction_bits;
            if (mode == types.num_dfraction_2 or mode == types.num_dfraction_4) {
                // leading zeros one by one, then the rest as a number (if it
                // is short enough)
                const max_decimal_count: usize = if (mode == types.num_dfraction_4) 5 else 2;
                while (word.peek(n_digits) == '0') {
                    _ = dictionary.lookup(tr, "_0", &buf1);
                    if (ph_out.len + buf1.len + 1 > ph_out.capacity) break :stop;
                    ph_out.append(buf1.items());
                    decimal_count -= 1;
                    n_digits += 1;
                }
                if (decimal_count <= max_decimal_count and chars.isDigit09(word.peek(n_digits))) {
                    var fraction: i32 = 0;
                    for (0..decimal_count) |i| fraction = fraction * 10 + (word.peek(n_digits + i) - '0');
                    lookupNum3(tr, fraction, &buf1, false, 0, .{});
                    if (ph_out.len + buf1.len + 1 > ph_out.capacity) break :stop;
                    ph_out.append(buf1.items());
                    n_digits += decimal_count;
                }
            }
            if (mode == types.num_dfraction_1 or mode == types.num_dfraction_5 or mode == types.num_dfraction_6) fraction: {
                // The fraction as a number, with a "tenths" or "hundredths"
                // (always, or in Italian if it has leading zeros; Kazakh's
                // before it); only its last two digits choose the ph_suffix.
                var last2: i32 = word.peek(n_digits + decimal_count - 1) - '0';
                if (decimal_count > 1) last2 += 10 * @as(i32, word.peek(n_digits + decimal_count - 2) - '0');
                const feminine = (tr.langopts.numbers2 & types.num2_fraction_feminine) != 0;
                var ph_fraction: types.Phonemes = .{};
                if (decimal_count <= 5) {
                    var fraction: i32 = 0;
                    for (0..decimal_count) |i| fraction = fraction * 10 + (word.peek(n_digits + i) - '0');
                    lookupNum3(tr, fraction, &ph_fraction, false, 0, .{ .feminine = feminine });
                } else if (!lookupDecimal(tr, word.plus(n_digits), decimal_count, &ph_fraction)) break :fraction; // single digits instead

                if (word.peek(n_digits) == '0' or mode != types.num_dfraction_1) {
                    var ph_suffix: types.Phonemes = .{};
                    if (feminine and @mod(last2, 10) == 1 and @mod(last2, 100) != 11)
                        _ = dictionary.lookup(tr, key(&string, "_0Z{d}s", .{decimal_count}), &ph_suffix);
                    if (ph_suffix.isEmpty()) _ = dictionary.lookup(tr, key(&string, "_0Z{d}", .{decimal_count}), &ph_suffix);
                    if (ph_suffix.isEmpty()) break :fraction; // single digits instead

                    if (mode == types.num_dfraction_6) {
                        if (ph_out.len + ph_suffix.len + 1 > ph_out.capacity) break :stop;
                        ph_out.append(ph_suffix.items());
                    } else {
                        if (ph_fraction.len + ph_suffix.len + 1 > ph_fraction.capacity) break :fraction;
                        ph_fraction.append(ph_suffix.items());
                    }
                    fraction_suffix = true;
                }
                if (ph_out.len + ph_fraction.len + 1 > ph_out.capacity) break :stop;
                ph_out.append(ph_fraction.items());
                n_digits += decimal_count;
            }
            if (mode == types.num_dfraction_3 and decimal_count <= 4 and word.peek(n_digits) != '0') {
                var fraction: i32 = 0;
                for (0..decimal_count) |i| fraction = fraction * 10 + (word.peek(n_digits + i) - '0');
                lookupNum3(tr, fraction, &buf1, false, 0, .{});
                if (ph_out.len + buf1.len + 1 > ph_out.capacity) break :stop;
                ph_out.append(buf1.items());
                n_digits += decimal_count;
            }
            // (Sinhala's decimal fraction mode is not ported: its digits are
            // spoken one by one)

            var c: u8 = 0;
            while (true) {
                c = word.peek(n_digits);
                if (!(chars.isDigit09(c) and ph_out.len - number_start < (types.max_word_phonemes - 10))) break;

                // speak any remaining decimal fraction digits individually
                const dvalue: i32 = word.peek(n_digits) - '0';
                n_digits += 1;
                _ = lookupNum2(tr, dvalue, 0, .{ .final = true }, &buf1);

                if (ph_out.len + 1 + buf1.len + 1 > ph_out.capacity) break :stop;
                ph_out.appendByte(types.phon_end_word);
                ph_out.append(buf1.items());
            }

            // something after the decimal part ?
            if (!fraction_suffix and dictionary.lookup(tr, "_dpt2", &buf1) != null) {
                if (ph_out.len + buf1.len + 1 > ph_out.capacity) break :stop;
                ph_out.append(buf1.items());
            }

            if (@as(i32, c) == tr.langopts.decimal_sep and chars.isDigit09(word.peek(n_digits + 1))) {
                _ = dictionary.lookup(tr, "_dpt", &buf1);
                if (ph_out.len + buf1.len + 1 > ph_out.capacity) break :stop;
                ph_out.append(buf1.items());
            } else decimal_point = false;
        }
    }

    const first = ph_out.get(number_start);
    if (first != 0 and first != types.phon_switch) {
        var next_char: u21 = 0;
        var p = word.plus(n_digits + 1);

        p.pos += p.char(&next_char);
        if ((tr.langopts.numbers & types.num_nopause) != 0 and next_char == ' ')
            _ = p.char(&next_char);

        if (!chars.iswalpha(next_char) and !thousands_exact) {
            // don't add pause for 100s,  6th, etc.
            if (ph_out.len + 2 > ph_out.capacity) ph_out.len = ph_out.capacity -| 2;
            ph_out.appendByte(types.phon_pause_nolink);
        }
    }

    flags.attrs.found = true;
    tr.shared.numbers.speak_missing_thousands -= 1;

    if (skipwords != 0)
        tr.shared.dictionary_skipwords = @intCast(skipwords);
    return true;
}

/// Translate the number "word" `word1` (preceded by at least two readable
/// characters, e.g. "  123  ") into `ph_out`.  Returns false if it should be
/// spoken as individual digits instead.
///
/// `e_variant`: use the 'e' variants of numbers (lang=hu)
pub fn translateNumber(tr: *Translator, word1: Cursor, ph_out: *types.Phonemes, flags: *types.DictFlags, wtab: []types.Word, wtab_remaining: usize, e_variant: bool) bool {
    if (tr.shared.option_sayas == types.sayas_digits1 or wtab[0].flags.individual_digits)
        return false; // speak digits individually

    if (tr.langopts.numbers != 0)
        return translateNumber1(tr, word1, ph_out, flags, wtab, wtab_remaining, e_variant);
    return false;
}
