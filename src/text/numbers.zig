//! Letter names, accented letters, Roman numerals and numbers.
//!
//! Language specific code for some other languages (hu, ml, the
//! decimal-fraction modes NUM_DFRACTION_*, the thousands variants of
//! M_Variant, the switch to translator3) is omitted.
//!
//! Output buffers which C passes as (pointer, end-pointer) are passed here as
//! (pointer, size) or as slices.  Output is truncated (and zero terminated)
//! rather than overflowing.

const std = @import("std");
const types = @import("types.zig");
const translator = @import("translator.zig");
const chars = @import("characters.zig");
const cstr = @import("cstr.zig");
const dictionary = @import("dictionary.zig");

const Translator = translator.Translator;
const CP = chars.CP;

// ---------------------------------------------------------------------------

/// p[off], where off may be negative
inline fn at(p: CP, off: isize) u8 {
    if (off >= 0) return p[@intCast(off)];
    return (p - @as(usize, @intCast(-off)))[0];
}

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

fn lookupLetter2(tr: *Translator, letter: u21, ph_buf: []u8) i32 {
    var single_letter: [10]u8 = @splat(0);

    single_letter[0] = 0;
    single_letter[1] = '_';
    const len = chars.utf8Out(letter, single_letter[2..].ptr);
    single_letter[len + 2] = ' ';
    single_letter[len + 3] = 0;

    if (dictionary.lookup(tr, single_letter[1..].ptr, ph_buf) == 0) {
        single_letter[1] = ' ';
        if (dictionary.lookup(tr, single_letter[2..].ptr, ph_buf) == 0)
            _ = dictionary.translateRules(tr, single_letter[2..].ptr, ph_buf[0..20], null, .{}, null);
    }
    return ph_buf[0];
}

pub fn lookupAccentedLetter(tr: *Translator, letter: u21, ph_buf: []u8) void {
    // lookup the character in the accents table
    var accent_data: u32 = 0;
    var accent1: u32 = 0;
    var accent2: u32 = 0;
    var letter2: u21 = 0;
    var ph_letter1: [30]u8 = @splat(0);
    var ph_letter2: [30]u8 = @splat(0);
    var ph_accent1: [30]u8 = @splat(0);
    var ph_accent2: [30]u8 = @splat(0);

    ph_accent2[0] = 0;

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

    var out: []u8 = ph_buf;

    const flags1 = dictionary.lookup(tr, accents_tab[accent1].name.ptr, &ph_accent1);
    if (flags1 == 0) return;
    if (lookupLetter2(tr, basic_letter, &ph_letter1) == 0) return;

    if (accent2 != 0) {
        const flags2 = dictionary.lookup(tr, accents_tab[accent2].name.ptr, &ph_accent2);
        if ((flags2 & types.flag_accent_before) != 0) {
            cstr.copy(out, cstr.span(&ph_accent2));
            const used = cstr.len(out);
            out = out[used..];
            ph_accent2[0] = 0;
        }
    }
    if (letter2 != 0) {
        // ligature
        _ = lookupLetter2(tr, letter2, &ph_letter2);
        var o = cstr.Builder{ .buf = out };
        o.str(cstr.span(&ph_accent1));
        o.chr(types.phon_pause_vshort);
        o.str(cstr.span(&ph_letter1));
        o.chr(types.phon_stress_p);
        o.str(cstr.span(&ph_letter2));
        o.str(cstr.span(&ph_accent2));
        o.end();
    } else {
        if (accent1 == 0) {
            cstr.copy(out, cstr.span(&ph_letter1));
        } else if ((tr.langopts.accents & 1) != 0 or (flags1 & types.flag_accent_before) != 0 or (accents_tab[accent1].accent_flags & 1) != 0) {
            var o = cstr.Builder{ .buf = out };
            o.str(cstr.span(&ph_accent1));
            o.chr(types.phon_pause_vshort);
            o.chr(types.phon_stress_p);
            o.str(cstr.span(&ph_letter1));
            o.end();
        } else {
            var o = cstr.Builder{ .buf = out };
            o.chr(types.phon_stress_2);
            o.str(cstr.span(&ph_letter1));
            o.chr(types.phon_pause_vshort);
            o.str(cstr.span(&ph_accent1));
            o.chr(types.phon_pause_vshort);
            o.end();
        }
    }
}

/// control, bit 0:  not the first letter of a word
pub fn lookupLetter(tr: *Translator, letter: u21, next_byte_in: i32, ph_buf1: []u8, control: i32) void {
    var next_byte = next_byte_in;
    var single_letter: [10]u8 = @splat(0);
    var dict_flags: types.DictFlags = .{};
    var ph_buf3: [types.max_phoneme_bytes]u8 = @splat(0);

    ph_buf1[0] = 0;
    const len = chars.utf8Out(letter, single_letter[2..].ptr);
    single_letter[len + 2] = ' ';

    if (next_byte == -1) {
        // speaking normal text, not individual characters
        if (dictionary.lookup(tr, single_letter[2..].ptr, ph_buf1) != 0) return;

        single_letter[1] = '_';
        if (dictionary.lookup(tr, single_letter[1..].ptr, &ph_buf3) != 0) return; // the character is specified as _* so ignore it when speaking normal text

        // (English only: we are already using English, there is no other translator to try)
        return;
    }

    if (letter <= 32 or chars.iswspace(letter)) {
        // lookup space as _#32 etc.
        _ = cstr.print(single_letter[1..], "_#{d} ", .{letter}).ptr;
        _ = dictionary.lookup(tr, single_letter[1..].ptr, ph_buf1);
        return;
    }

    if (next_byte != ' ') next_byte = types.rule_spelling;
    single_letter[3 + len] = @intCast(next_byte); // follow by space-space if the end of the word, or space-31

    single_letter[1] = '_';

    // if the $accent flag is set for this letter, use the accents table (below)
    dict_flags.conds = .{};

    if (dictionary.lookup(tr, single_letter[1..].ptr, &ph_buf3) == 0) {
        single_letter[1] = ' ';
        if (dictionary.lookup(tr, single_letter[2..].ptr, &ph_buf3) == 0)
            _ = dictionary.translateRules(tr, single_letter[2..].ptr, &ph_buf3, null, .{ .no_trace = true }, null);
    }

    if (ph_buf3[0] == 0) lookupAccentedLetter(tr, letter, &ph_buf3);

    cstr.copy(ph_buf1, cstr.span(&ph_buf3));
    if (ph_buf1[0] == 0 or ph_buf1[0] == types.phon_switch) return;

    dict_flags.attrs = .{};
    dict_flags.conds = .{};
    dictionary.setWordStress(tr, ph_buf1, &dict_flags.attrs, -1, control & 1);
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
pub fn setSpellingStress(tr: *Translator, phonemes: []u8, control: i32, n_chars: i32) void {
    var n_stress: i32 = 0;
    var prev: u32 = 0;
    var buf: [types.max_word_phonemes]u8 = @splat(0);

    var ix: usize = 0;
    while (phonemes[ix] != 0 and ix < buf.len - 1) : (ix += 1) {
        const c = phonemes[ix];
        if (c == types.phon_stress_p and prev != types.phon_switch) n_stress += 1;
        prev = c;
        buf[ix] = c;
    }
    buf[ix] = 0;

    var count: i32 = 0;
    prev = 0;
    var out: usize = 0;
    var i: usize = 0;
    while (buf[i] != 0) : (i += 1) {
        var c: u32 = buf[i];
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
        phonemes[out] = @intCast(c);
        prev = c;
        out += 1;
    }
    if (control >= 2) {
        phonemes[out] = types.phon_pause_nolink;
        out += 1;
    }
    phonemes[out] = 0;
}

// ---------------------------------------------------------------------------
// Numbers

/// This module's state, in the translator (`tr.numbers`).
pub const State = struct {
    n_digit_lookup: i32 = 0,
    /// pronunciation of the last 1 or 2 digits found by lookupDictList (the C
    /// code points `digit_lookup` at a stack buffer in TranslateNumber_1)
    digit_lookup_buf: [types.max_phoneme_bytes]u8 = @splat(0),
    speak_missing_thousands: i32 = 0,
    number_control: i32 = 0,
    ph_ordinal2: [12]u8 = @splat(0),
    ph_ordinal2x: [12]u8 = @splat(0),
};

/// Is the number followed by a dot which marks it as an ordinal?
/// (lang=hu specific handling is omitted)
fn checkDotOrdinal(tr: *Translator, word_end: [*]u8, wtab: [*]types.Word, wtab_remaining: i32, roman: bool) i32 {
    var ordinal: i32 = 0;
    var c2: u21 = 0;
    var next_wtab_flags: types.WordFlags = .{};

    if (wtab_remaining > 1) next_wtab_flags = wtab[1].flags;

    if ((tr.langopts.numbers & types.num_ordinal_dot) != 0 and (word_end[0] == '.' or wtab[0].flags.has_dot) and !next_wtab_flags.nospace) {
        if (roman or !next_wtab_flags.first_upper) {
            if (word_end[0] == '.') {
                _ = chars.utf8In(&c2, word_end + 2);
            } else {
                _ = chars.utf8In(&c2, word_end);
            }

            if (word_end[0] != 0 and word_end[1] != 0 and (c2 == 0 or wtab[0].flags.comma_after or chars.isAlpha(c2))) {
                // ordinal number is indicated by dot after the number
                // but not if the next word starts with an upper-case letter
                // (c2 == 0) is for cases such as, "2.,"
                ordinal = 2;
                if (word_end[0] == '.') word_end[0] = ' ';
            }
        }
    }
    return ordinal;
}

const roman_numbers = "ixcmvld";
const roman_values = [_]i32{ 1, 10, 100, 1000, 5, 50, 500 };

/// Speak a word consisting of Roman numerals as a number.
/// `word` must have two readable characters before it.
/// Returns 1 if it was translated, in which case `ph_out` holds the phonemes.
pub fn translateRoman(tr: *Translator, word: [*]u8, ph_out: []u8, wtab: [*]types.Word, wtab_remaining: i32) i32 {
    var acc: i32 = 0;
    var prev: i32 = 0;
    var subtract: i32 = 0x7fff;
    var repeat: i32 = 0;
    var flags: types.DictFlags = .{};
    var ph_roman: [30]u8 = @splat(0);
    var number_chars: [types.max_word_bytes + 3]u8 = @splat(' ');

    ph_out[0] = 0;

    if (((tr.langopts.numbers & types.num_roman_capitals) != 0 and !wtab[0].flags.all_upper) or chars.isDigit09(at(word, -2)))
        return 0; // not '2xx'

    if (word[1] == ' ') {
        if ((tr.langopts.numbers & (types.num_roman_capitals | types.num_roman_ordinal | types.num_ordinal_dot)) != 0 and wtab[0].flags.has_dot) {
            // allow single letter Roman ordinal followed by dot.
        } else return 0; // only one letter, don't speak as a Roman Number
    }

    const word_start = word;
    var w: [*]u8 = word;
    while (true) {
        const c = w[0];
        w += 1;
        if (c == ' ' or c == 0) break;

        const idx = std.mem.indexOfScalar(u8, roman_numbers, c) orelse return 0;

        var value = roman_values[idx];
        if (value == prev) {
            repeat += 1;
            if (repeat >= 3) return 0;
        } else repeat = 0;

        if (prev > 1 and prev != 10 and prev != 100) {
            if (value >= prev) return 0;
        }
        if (prev != 0 and prev < value) {
            if ((@rem(acc, 10) != 0) or (prev * 10 < value)) return 0;
            subtract = prev;
            value -= subtract;
        } else if (value >= subtract) {
            return 0;
        } else acc += prev;
        prev = value;
    }

    if (chars.isDigit09(w[0])) return 0; // e.g. 'xx2'

    acc += prev;
    if (acc < tr.langopts.min_roman) return 0;

    if (acc > tr.langopts.max_roman) return 0;

    _ = dictionary.lookup(tr, "_roman", &ph_roman); // precede by "roman" if _rom is defined in *_list
    const roman_len = cstr.len(&ph_roman);
    var p_off: usize = 0;
    var out_size = ph_out.len;

    if ((tr.langopts.numbers & types.num_roman_after) == 0) {
        cstr.copy(ph_out, cstr.span(&ph_roman));
        p_off = roman_len;
    } else {
        out_size -|= roman_len;
    }

    // "  %d %s    " (roman_suffix is empty for English); three leading
    // spaces so that the characters before the number can be inspected.
    _ = cstr.print(number_chars[0..], "   {d}     ", .{acc});

    if (w[0] == '.') {
        // dot has not been removed.  This implies that there was no space after it
        return 0;
    }

    if (checkDotOrdinal(tr, w, wtab, wtab_remaining, true) != 0)
        wtab[0].flags.ordinal = true;

    if ((tr.langopts.numbers & types.num_roman_ordinal) != 0)
        wtab[0].flags.ordinal = true;

    _ = word_start;
    tr.prev_dict_flags = .{};
    _ = translateNumber(tr, number_chars[3..].ptr, ph_out[p_off..@max(out_size, p_off)], &flags, wtab, wtab_remaining, 0);

    if ((tr.langopts.numbers & types.num_roman_after) != 0)
        cstr.cat(ph_out, cstr.span(&ph_roman));

    return 1;
}

/// returns M, or perhaps MA or MB for some cases (English: always "0M")
fn mVariant(value: i32) []const u8 {
    _ = value;
    return "0M";
}

/// thousands_exact:  bit 0  no hundreds,tens,or units,  bit 1  ordinal number
fn lookupThousands(tr: *Translator, value: i32, thousandplex: i32, thousands_exact: i32, ph_out: []u8) i32 {
    var found = false;
    var found_value = false;
    var string: [26]u8 = @splat(0);
    var ph_of: [12]u8 = @splat(0);
    var ph_thousands: [types.max_phoneme_bytes]u8 = @splat(0);
    var ph_buf: [types.max_phoneme_bytes]u8 = @splat(0);
    const mv = mVariant(value);

    // first look for a match with the exact value of thousands
    if (value > 0) {
        if ((thousands_exact & 1) != 0) {
            if ((thousands_exact & 2) != 0) {
                // ordinal number
                found_value = dictionary.lookup(tr, cstr.print(&string, "_{d}M{d}o", .{ value, thousandplex }).ptr, &ph_thousands) != 0;
            }
            if (!found_value and (tr.numbers.number_control & 1) != 0) {
                // look for the 'e' variant
                found_value = dictionary.lookup(tr, cstr.print(&string, "_{d}M{d}e", .{ value, thousandplex }).ptr, &ph_thousands) != 0;
            }
            if (!found_value) {
                // is there a different pronunciation if there are no hundreds,tens,or units ? (LANG=ta)
                found_value = dictionary.lookup(tr, cstr.print(&string, "_{d}M{d}x", .{ value, thousandplex }).ptr, &ph_thousands) != 0;
            }
        }
        if (!found_value) {
            found_value = dictionary.lookup(tr, cstr.print(&string, "_{d}M{d}", .{ value, thousandplex }).ptr, &ph_thousands) != 0;
        }
    }

    if (!found_value) {
        if (@rem(value, 100) >= 20) _ = dictionary.lookup(tr, "_0of", &ph_of);

        found = false;
        if ((thousands_exact & 1) != 0) {
            if ((thousands_exact & 2) != 0) {
                // ordinal number
                found = dictionary.lookup(tr, cstr.print(&string, "_{s}{d}o", .{ mv, thousandplex }).ptr, &ph_thousands) != 0;
            }
            if (!found and (tr.numbers.number_control & 1) != 0) {
                // look for the 'e' variant
                found = dictionary.lookup(tr, cstr.print(&string, "_{s}{d}e", .{ mv, thousandplex }).ptr, &ph_thousands) != 0;
            }
            if (!found) {
                // is there a different pronunciation if there are no hundreds,tens,or units ?
                found = dictionary.lookup(tr, cstr.print(&string, "_{s}{d}x", .{ mv, thousandplex }).ptr, &ph_thousands) != 0;
            }
        }
        if (!found) {
            if (dictionary.lookup(tr, cstr.print(&string, "_{s}{d}", .{ mv, thousandplex }).ptr, &ph_thousands) == 0) {
                if (thousandplex > 3) {
                    if (dictionary.lookup(tr, cstr.print(&string, "_0M{d}", .{thousandplex - 1}).ptr, &ph_buf) == 0) {
                        // say "millions" if this name is not available and neither is the next lower
                        _ = dictionary.lookup(tr, "_0M2", &ph_thousands);
                        tr.numbers.speak_missing_thousands = 3;
                    }
                }
                if (ph_thousands[0] == 0) {
                    // repeat "thousand" if higher order names are not available
                    found_value = dictionary.lookup(tr, cstr.print(&string, "_{d}M1", .{value}).ptr, &ph_thousands) != 0;
                    if (!found_value) _ = dictionary.lookup(tr, "_0M1", &ph_thousands);
                    tr.numbers.speak_missing_thousands = 2;
                }
            }
        }
    }
    var o = cstr.Builder{ .buf = ph_out };
    o.str(cstr.span(&ph_of));
    o.str(cstr.span(&ph_thousands));
    o.end();

    if (value == 1 and thousandplex == 1 and (tr.langopts.numbers & types.num_omit_1_thousand) != 0)
        return 1;

    return if (found_value) 1 else 0;
}

/// Lookup a 2 digit number
/// control bit 0: ordinal number
/// control bit 1: final tens and units (not number of thousands) (use special form of '1', LANG=de "eins")
/// control bit 2: tens and units only, no higher digits
/// control bit 3: use feminine form of '2' (for thousands
/// control bit 4: speak zero tens
/// control bit 5: variant of ordinal number (lang=hu)
///         bit 8   followed by decimal fraction
///         bit 9: use #f form for both tens and units (lang=ml)
fn lookupNum2(tr: *Translator, value: i32, thousandplex: i32, control: i32, ph_out: []u8) i32 {
    var units = @rem(value, 10);
    const tens = @divTrunc(value, 10);

    var found = false;
    var used_and: i32 = 0;
    var found_ordinal = false;
    var ord_type: u8 = 'o';
    var string: [14]u8 = @splat(0); // for looking up entries in *_list
    var ph_ordinal: [20]u8 = @splat(0);
    var ph_tens: [50]u8 = @splat(0);
    var ph_digits: [50]u8 = @splat(0);
    var ph_and: [12]u8 = @splat(0);

    if ((control & 0x20) != 0) ord_type = 'q';

    const is_ordinal = (control & 1) != 0;

    if ((control & 2) != 0 and tr.numbers.n_digit_lookup == 2) {
        // pronunciation of the final 2 digits has already been found
        cstr.copy(ph_out, cstr.span(&tr.numbers.digit_lookup_buf));
    } else {
        if (tr.numbers.digit_lookup_buf[0] == 0) {
            // is there a special pronunciation for this 2-digit number
            if ((control & 8) != 0) {
                // is there a feminine or thousands-variant form?
                found = dictionary.lookup(tr, cstr.print(&string, "_{d}fx", .{value}).ptr, &ph_digits) != 0;
                if (!found) {
                    found = dictionary.lookup(tr, cstr.print(&string, "_{d}f", .{value}).ptr, &ph_digits) != 0;
                }
            } else if (is_ordinal) {
                cstr.copy(&ph_ordinal, cstr.span(&tr.numbers.ph_ordinal2));

                if ((control & 4) != 0) {
                    found = dictionary.lookup(tr, cstr.print(&string, "_{d}{c}x", .{ value, ord_type }).ptr, &ph_digits) != 0; // LANG=hu, special word for 1. 2. when there are no higher digits
                    if (found) {
                        if (tr.numbers.ph_ordinal2x[0] != 0)
                            cstr.copy(&ph_ordinal, cstr.span(&tr.numbers.ph_ordinal2x)); // alternate pronunciation (lang=an)
                    }
                }
                if (!found) {
                    found = dictionary.lookup(tr, cstr.print(&string, "_{d}{c}", .{ value, ord_type }).ptr, &ph_digits) != 0;
                }
                found_ordinal = found;
            }

            if (!found) {
                if ((control & 2) != 0) {
                    // the final tens and units of a number
                    if ((tr.numbers.number_control & 1) != 0) {
                        // look for 'e' variant
                        found = dictionary.lookup(tr, cstr.print(&string, "_{d}e", .{value}).ptr, &ph_digits) != 0;
                    }
                } else {
                    // followed by hundreds or thousands etc
                    if ((tr.langopts.numbers2 & types.num2_ordinal_and_thousands) != 0 and thousandplex <= 1) {
                        _ = cstr.print(&string, "_{d}o", .{value}).ptr; // LANG=TA
                    } else {
                        _ = cstr.print(&string, "_{d}a", .{value}).ptr;
                    }
                    found = dictionary.lookup(tr, &string, &ph_digits) != 0;
                }

                if (!found) {
                    if (is_ordinal and (tr.langopts.numbers2 & types.num2_no_teen_ordinals) != 0) {
                        // don't use numbers 10-99 to make ordinals, always use _1Xo etc (lang=pt)
                    } else {
                        found = dictionary.lookup(tr, cstr.print(&string, "_{d}", .{value}).ptr, &ph_digits) != 0;
                    }
                }
            }
        }

        // no, speak as tens+units

        if (value < 10 and (control & 0x10) != 0) {
            // speak leading zero
            _ = dictionary.lookup(tr, "_0", &ph_tens);
        } else {
            if (found) {
                ph_tens[0] = 0;
            } else {
                if (is_ordinal) {
                    if (dictionary.lookup(tr, cstr.print(&string, "_{d}X{c}", .{ tens, ord_type }).ptr, &ph_tens) != 0) {
                        found_ordinal = true;

                        if (units != 0 and (tr.langopts.numbers2 & types.num2_multiple_ordinal) != 0) {
                            // Use the ordinal form of tens as well as units. Add the ordinal ending
                            cstr.cat(&ph_tens, cstr.span(&tr.numbers.ph_ordinal2));
                        }
                    }
                }
                if (!found_ordinal) {
                    if ((control & 0x200) != 0) {
                        _ = cstr.print(&string, "_{d}Xf", .{tens}).ptr;
                    } else {
                        _ = cstr.print(&string, "_{d}X", .{tens}).ptr;
                    }
                    _ = dictionary.lookup(tr, &string, &ph_tens);
                }

                if (ph_tens[0] == 0 and (tr.langopts.numbers & types.num_vigesimal) != 0) {
                    // tens not found,  (for example) 73 is 60+13
                    units = @rem(value, 20);
                    _ = dictionary.lookup(tr, cstr.print(&string, "_{d}X", .{tens & 0xfe}).ptr, &ph_tens);
                }

                ph_digits[0] = 0;
                if (units > 0) {
                    found = false;

                    if ((control & 2) != 0 and tr.numbers.digit_lookup_buf[0] != 0) {
                        // we have an entry for this digit (possibly together with the next word)
                        cstr.copy(&ph_digits, cstr.span(&tr.numbers.digit_lookup_buf));
                        found_ordinal = true;
                        ph_ordinal[0] = 0;
                    } else {
                        if ((control & 8) != 0) {
                            // is there a variant form of this number?
                            found = dictionary.lookup(tr, cstr.print(&string, "_{d}f", .{units}).ptr, &ph_digits) != 0;
                        }
                        if (is_ordinal and (tr.langopts.numbers & types.num_swap_tens) == 0) {
                            // ordinal
                            found = dictionary.lookup(tr, cstr.print(&string, "_{d}{c}", .{ units, ord_type }).ptr, &ph_digits) != 0;
                            if (found) found_ordinal = true;
                        }
                        if (!found) {
                            if ((tr.numbers.number_control & 1) != 0 and (control & 2) != 0) {
                                // look for 'e' variant
                                found = dictionary.lookup(tr, cstr.print(&string, "_{d}e", .{units}).ptr, &ph_digits) != 0;
                            } else if ((control & 2) == 0 or (tr.langopts.numbers & types.num_swap_tens) != 0) {
                                // followed by hundreds or thousands (or tens)
                                if ((tr.langopts.numbers2 & types.num2_ordinal_and_thousands) != 0 and thousandplex <= 1) {
                                    _ = cstr.print(&string, "_{d}o", .{units}).ptr; // LANG=TA,  only for 100s, 1000s
                                } else {
                                    _ = cstr.print(&string, "_{d}a", .{units}).ptr;
                                }
                                found = dictionary.lookup(tr, &string, &ph_digits) != 0;
                            }
                        }
                        if (!found) {
                            _ = dictionary.lookup(tr, cstr.print(&string, "_{d}", .{units}).ptr, &ph_digits);
                        }
                    }
                }
            }
        }

        if (is_ordinal and !found_ordinal and ph_ordinal[0] == 0) {
            if (value >= 20 and ((@rem(value, 10) == 0) or (tr.langopts.numbers & types.num_swap_tens) != 0))
                _ = dictionary.lookup(tr, "_ord20", &ph_ordinal);
            if (ph_ordinal[0] == 0)
                _ = dictionary.lookup(tr, "_ord", &ph_ordinal);
        }

        if ((tr.langopts.numbers & (types.num_swap_tens | types.num_and_units)) != 0 and ph_tens[0] != 0 and ph_digits[0] != 0) {
            _ = dictionary.lookup(tr, "_0and", &ph_and);

            if (is_ordinal and (tr.langopts.numbers2 & types.num2_ordinal_no_and) != 0)
                ph_and[0] = 0;

            var o = cstr.Builder{ .buf = ph_out };
            if ((tr.langopts.numbers & types.num_swap_tens) != 0) {
                o.str(cstr.span(&ph_digits));
                o.str(cstr.span(&ph_and));
                o.str(cstr.span(&ph_tens));
                o.str(cstr.span(&ph_ordinal));
            } else {
                o.str(cstr.span(&ph_tens));
                o.str(cstr.span(&ph_and));
                o.str(cstr.span(&ph_digits));
                o.str(cstr.span(&ph_ordinal));
            }
            o.end();
            used_and = 1;
        } else {
            if ((tr.langopts.numbers & types.num_single_vowel) != 0) {
                // remove vowel from the end of tens if units starts with a vowel (LANG=Italian)
                const tl = cstr.len(&ph_tens);
                if (tl > 0 and ph_digits[0] != 0) {
                    const ix = tl - 1;
                    var next_phtype = ptype(ph_digits[0]);
                    if (next_phtype == .stress) next_phtype = ptype(ph_digits[1]);

                    if (ptype(ph_tens[ix]) == .vowel and next_phtype == .vowel)
                        ph_tens[ix] = 0;
                }
            }

            var o = cstr.Builder{ .buf = ph_out };
            if ((tr.langopts.numbers2 & types.num2_ordinal_drop_vowel) != 0 and ph_ordinal[0] != 0) {
                o.str(cstr.span(&ph_tens));
                o.str(cstr.span(&ph_digits));
                var ix = o.n;
                if (ix > 0 and ptype(ph_out[ix - 1]) == .vowel) ix -= 1;
                o.n = ix;
                o.str(cstr.span(&ph_ordinal));
            } else {
                o.str(cstr.span(&ph_tens));
                o.str(cstr.span(&ph_digits));
                o.str(cstr.span(&ph_ordinal));
            }
            o.end();
        }
    }

    if ((tr.langopts.numbers & types.num_single_stress_l) != 0) {
        // only one primary stress, on the first part (tens)
        var f = false;
        const l = cstr.len(ph_out);
        var ix: usize = 0;
        while (ix < l) : (ix += 1) {
            if (ph_out[ix] == types.phon_stress_p) {
                if (f) {
                    ph_out[ix] = types.phon_stress_3;
                } else f = true;
            }
        }
    } else if ((tr.langopts.numbers & types.num_single_stress) != 0) {
        // only one primary stress
        var f = false;
        var ix = cstr.len(ph_out);
        while (ix > 0) {
            ix -= 1;
            if (ph_out[ix] == types.phon_stress_p) {
                if (f) {
                    ph_out[ix] = types.phon_stress_3;
                } else f = true;
            }
        }
    }
    return used_and;
}

/// Translate a 3 digit number
///  control  bit 0,  previous thousands
///           bit 1,  ordinal number
///           bit 5   variant form of ordinal number
///           bit 8   followed by decimal fraction
///           bit 10  feminine number
fn lookupNum3(tr: *Translator, value: i32, ph_out: []u8, suppress_null_in: bool, thousandplex: i32, control_in: i32) i32 {
    var suppress_null = suppress_null_in;
    var control = control_in;
    var hundreds = @divTrunc(value, 100);
    const tensunits = @rem(value, 100);
    const ordinal = control & 0x22;
    var say_zero_hundred = false;
    var string: [14]u8 = @splat(0); // for looking up entries in **_list
    var buf1: [100]u8 = @splat(0);
    var buf2: [100]u8 = @splat(0);
    var ph_100: [types.max_phoneme_bytes]u8 = @splat(0);
    var ph_10T: [types.max_phoneme_bytes]u8 = @splat(0);
    var ph_digits: [50]u8 = @splat(0);
    var ph_thousands: [211]u8 = @splat(0);
    var ph_hundred_and: [12]u8 = @splat(0);
    var ph_thousand_and: [12]u8 = @splat(0);

    if ((tr.langopts.numbers & types.num_zero_hundred) != 0 and ((control & 1) != 0 or hundreds >= 10))
        say_zero_hundred = true; // lang=vi

    if (hundreds > 0 or say_zero_hundred) {
        var found = false;
        if (ordinal != 0 and tensunits == 0) {
            // ordinal number, with no tens or units
            found = dictionary.lookup(tr, "_0Co", &ph_100) != 0;
        }
        if (!found) {
            if (tensunits == 0) {
                // special form for exact hundreds?
                found = dictionary.lookup(tr, "_0C0", &ph_100) != 0;
            }
            if (!found)
                _ = dictionary.lookup(tr, "_0C", &ph_100);
        }

        if ((tr.langopts.numbers & types.num_1900) != 0 and hundreds == 19) {
            // speak numbers such as 1984 as years: nineteen-eighty-four
        } else if (hundreds >= 10) {
            ph_digits[0] = 0;

            var exact: i32 = 0;
            if (@rem(value, 1000) == 0) exact = 1;

            var tplex = thousandplex + 1;
            if ((tr.langopts.numbers2 & types.num2_myriads) != 0) tplex = 0;

            if (lookupThousands(tr, @divTrunc(hundreds, 10), tplex, exact | ordinal, &ph_10T) == 0) {
                var x: i32 = 0;
                if (tplex <= 3 and (tr.langopts.numbers2 & (@as(i32, 1) << @intCast(tplex))) != 0)
                    x = 8; // use variant (feminine) for before thousands and millions
                _ = lookupNum2(tr, @divTrunc(hundreds, 10), thousandplex, x, &ph_digits);
            }

            var o = cstr.Builder{ .buf = &ph_thousands };
            if ((tr.langopts.numbers2 & types.num2_swap_thousands) != 0) {
                o.str(cstr.span(&ph_10T));
                o.chr(types.phon_end_word);
                o.str(cstr.span(&ph_digits));
                o.chr(types.phon_end_word);
            } else {
                o.str(cstr.span(&ph_digits));
                o.chr(types.phon_end_word);
                o.str(cstr.span(&ph_10T));
                o.chr(types.phon_end_word);
            }
            o.end();

            hundreds = @rem(hundreds, 10);
            if (hundreds == 0 and !say_zero_hundred)
                ph_100[0] = 0;
            suppress_null = true;
            control |= 1;
        }

        ph_digits[0] = 0;

        if (hundreds > 0 or say_zero_hundred) {
            if ((tr.langopts.numbers & types.num_and_hundred) != 0 and ((control & 1) != 0 or ph_thousands[0] != 0))
                _ = dictionary.lookup(tr, "_0and", &ph_thousand_and);

            suppress_null = true;

            found = false;
            if (ordinal != 0 and (tensunits == 0 or (tr.langopts.numbers2 & types.num2_multiple_ordinal) != 0)) {
                // ordinal number
                found = dictionary.lookup(tr, cstr.print(&string, "_{d}Co", .{hundreds}).ptr, &ph_digits) != 0;

                if ((tr.langopts.numbers2 & types.num2_multiple_ordinal) != 0 and tensunits > 0) {
                    // Use ordinal form of hundreds, as well as for tens and units
                    // Add ordinal suffix to the hundreds
                    cstr.cat(&ph_digits, cstr.span(&tr.numbers.ph_ordinal2));
                }
            }

            if (hundreds == 0 and say_zero_hundred) {
                _ = dictionary.lookup(tr, "_0", &ph_digits);
            } else {
                if (hundreds == 1 and (tr.langopts.numbers2 & types.num2_omit_1_hundred_only) != 0 and (control & 1) == 0) {
                    // only look for special 100 if there are previous thousands
                } else {
                    if (!found and tensunits == 0) {
                        // is there a special pronunciation for exactly n00 ?
                        found = dictionary.lookup(tr, cstr.print(&string, "_{d}C0", .{hundreds}).ptr, &ph_digits) != 0;
                    }

                    if (!found) {
                        found = dictionary.lookup(tr, cstr.print(&string, "_{d}C", .{hundreds}).ptr, &ph_digits) != 0; // is there a specific pronunciation for n-hundred ?
                    }
                }

                if (found) {
                    ph_100[0] = 0;
                } else {
                    var say_one_hundred = true;
                    if (hundreds == 1) {
                        if ((tr.langopts.numbers & types.num_omit_1_hundred) != 0)
                            say_one_hundred = false;
                    }

                    if (say_one_hundred)
                        _ = lookupNum2(tr, hundreds, thousandplex, 0, &ph_digits);
                }
            }
        }

        var o = cstr.Builder{ .buf = &buf1 };
        o.str(cstr.span(&ph_thousands));
        o.str(cstr.span(&ph_thousand_and));
        o.str(cstr.span(&ph_digits));
        o.str(cstr.span(&ph_100));
        o.end();
    }

    ph_hundred_and[0] = 0;
    if (tensunits > 0) {
        if ((control & 2) != 0 and (tr.langopts.numbers2 & types.num2_multiple_ordinal) != 0) {
            // Don't use "and" if we apply ordinal to both hundreds and units
        } else {
            if (value > 100 or ((control & 1) != 0 and thousandplex == 0)) {
                if ((tr.langopts.numbers & types.num_hundred_and) != 0 or ((tr.langopts.numbers & types.num_hundred_and_digit) != 0 and tensunits < 10))
                    _ = dictionary.lookup(tr, "_0and", &ph_hundred_and);
            }
            if ((tr.langopts.numbers & types.num_thousand_and) != 0 and hundreds == 0 and ((control & 1) != 0 or ph_thousands[0] != 0))
                _ = dictionary.lookup(tr, "_0and", &ph_hundred_and);
        }
    }

    buf2[0] = 0;

    if (tensunits != 0 or !suppress_null) {
        var x: i32 = 0;
        if (thousandplex == 0) {
            x = 2; // allow "eins" for 1 rather than "ein"
            if ((control & 0x400) != 0)
                x |= 8; // use feminine form
            if (ordinal != 0)
                x = 3; // ordinal number
            if (value < 100 and (control & 1) == 0)
                x |= 4; // tens and units only, no higher digits
            if ((ordinal & 0x20) != 0)
                x |= 0x20; // variant form of ordinal number
        } else if (thousandplex <= 3 and (tr.langopts.numbers2 & (@as(i32, 1) << @intCast(thousandplex))) != 0) {
            x = 8; // use variant (feminine) for before thousands and millions
        }

        if ((tr.langopts.numbers2 & types.num2_zero_tens) != 0 and ((control & 1) != 0 or hundreds > 0)) {
            // LANG=zh,
            x |= 0x10;
        }

        if (lookupNum2(tr, tensunits, thousandplex, x | (control & 0x100), &buf2) != 0) {
            if ((tr.langopts.numbers & types.num_single_and) != 0)
                ph_hundred_and[0] = 0; // don't put 'and' after 'hundred' if there's 'and' between tens and units
        }
    } else {
        if (tr.numbers.ph_ordinal2[0] != 0) {
            const ix = cstr.len(&buf1);
            if (ix > 0 and buf1[ix - 1] == types.phon_pause_short)
                buf1[ix - 1] = 0; // remove pause before adding ordinal suffix
            cstr.copy(&buf2, cstr.span(&tr.numbers.ph_ordinal2));
        }
    }

    var o = cstr.Builder{ .buf = ph_out };
    o.str(cstr.span(&buf1));
    o.str(cstr.span(&ph_hundred_and));
    o.chr(types.phon_end_word);
    o.str(cstr.span(&buf2));
    o.end();

    return 0;
}

/// Is this a group of 3 digits which looks like a thousands group?
fn checkThousandsGroup(word: CP, group_len: usize) bool {
    var ix: usize = 0;
    while (ix < group_len) : (ix += 1) {
        if (!chars.isDigit09(word[ix])) return false;
    }

    if (chars.isDigit09(word[group_len]) or chars.isDigit09(at(word, -1)))
        return false;

    return true;
}

/// Number translation with various options
/// the "word" may be up to 4 digits
/// "words" of 3 digits may be preceded by another number "word" for thousands or millions
fn translateNumber1(tr: *Translator, word: [*]u8, ph_out_in: []u8, flags: *types.DictFlags, wtab: [*]types.Word, wtab_remaining: i32, control: i32) i32 {
    var ph_out = ph_out_in;
    var n_digits: usize = 0;
    var suppress_null = false;
    var decimal_point: i32 = 0;
    var thousandplex: i32 = 0;
    var thousands_exact: i32 = 1;
    var thousands_inc: usize = 0;
    var prev_thousands: i32 = 0;
    var ordinal: i32 = 0;
    var skipwords: i32 = 0;
    var string: [32]u8 = @splat(0); // for looking up entries in **_list
    var buf1: [100]u8 = @splat(0);
    var ph_append: [50]u8 = @splat(0);
    var ph_buf: [200]u8 = @splat(0);
    var ph_zeros: [50]u8 = @splat(0);
    var suffix: [30]u8 = @splat(0); // string[] must be long enough for sizeof(suffix)+2

    flags.attrs = .{};
    tr.numbers.n_digit_lookup = 0;
    tr.numbers.digit_lookup_buf[0] = 0;
    tr.numbers.number_control = control;

    while (chars.isDigit09(word[n_digits])) n_digits += 1;
    if (n_digits == 0) return 0;

    // strtol(): a long number is spoken as individual digits
    var value64: i64 = 0;
    {
        var i: usize = 0;
        while (i < n_digits) : (i += 1) {
            value64 = value64 * 10 + @as(i64, word[i] - '0');
            if (value64 > 0x7fffffff) return 0; // long number, speak as individual digits
        }
    }
    var value: i32 = @intCast(value64);

    var group_len: usize = 3;
    if ((tr.langopts.numbers2 & types.num2_myriads) != 0) group_len = 4;

    // is there a previous thousands part (as a previous "word") ?
    if (n_digits == group_len and at(word, -2) == tr.langopts.thousands_sep and chars.isDigit09(at(word, -3))) {
        prev_thousands = 1;
    } else if (tr.langopts.thousands_sep == ' ' or (tr.langopts.numbers & types.num_allow_space) != 0) {
        // thousands groups can be separated by spaces
        if (n_digits == 3 and !wtab[0].flags.multiple_spaces and chars.isDigit09(at(word, -2)))
            prev_thousands = 1;
    }
    if (prev_thousands == 0)
        tr.numbers.speak_missing_thousands = 0;

    tr.numbers.ph_ordinal2[0] = 0;
    ph_zeros[0] = 0;

    if (prev_thousands != 0 or word[0] != '0') {
        // don't check for ordinal if the number has a leading zero
        ordinal = checkDotOrdinal(tr, word + n_digits, wtab, wtab_remaining, false);
    }

    if (word[n_digits] == '.' and !chars.isDigit09(word[n_digits + 1]) and !chars.isDigit09(word[n_digits + 2]) and (wtab_remaining <= 1 or !wtab[1].flags.nospace)) {
        // remove dot unless followed by another number
        word[n_digits] = 0;
    }

    if (ordinal == 0) {
        // look for an ordinal number suffix after the number
        var ix = n_digits + 1;
        var sn: usize = 0;
        if (wtab[0].flags.hyphen_after) {
            suffix[sn] = '-';
            sn += 1;
            ix += 1;
        }
        while (word[ix] != 0 and word[ix] != ' ' and ix < suffix.len - 1) {
            suffix[sn] = word[ix];
            sn += 1;
            ix += 1;
        }
        suffix[sn] = 0;

        const sfx = cstr.span(&suffix);
        if (sfx.len != 0) {
            if (tr.langopts.ordinal_indicator.len > 0 and std.mem.eql(u8, sfx, tr.langopts.ordinal_indicator)) {
                // the indicator is part of the ordinal (Dutch 21e: eenentwintigste), don't speak it as a word
                ordinal = 2;
                flags.attrs.skipwords = true;
                skipwords = 1;
            } else if (!chars.isDigit09(suffix[0])) { // not _#9 (tab)
                if (dictionary.lookup(tr, cstr.print(&string, "_#{s}", .{sfx}).ptr, &tr.numbers.ph_ordinal2) != 0) {
                    // this is an ordinal suffix
                    ordinal = 2;
                    flags.attrs.skipwords = true;
                    skipwords = 1;
                    _ = dictionary.lookup(tr, cstr.print(&string, "_x#{s}", .{sfx}).ptr, &tr.numbers.ph_ordinal2x); // is there an alternate pronunciation?
                }
            }
        }
    }

    if (wtab[0].flags.ordinal)
        ordinal = 2;

    ph_append[0] = 0;

    if (word[0] == '0' and prev_thousands == 0 and word[1] != ' ' and @as(i32, word[1]) != tr.langopts.decimal_sep) {
        if (n_digits == 2 and word[3] == ':' and chars.isDigit09(word[5]) and chars.isSpaceAscii(word[7])) {
            // looks like a time 02:30, omit the leading zero
        } else {
            if (n_digits > 3) {
                flags.attrs.skipwords = false;
                return 0; // long number string with leading zero, speak as individual digits
            }

            // speak leading zeros
            var ix: usize = 0;
            while (word[ix] == '0' and ix + 1 < n_digits) : (ix += 1) {
                const l = cstr.len(&ph_zeros);
                _ = dictionary.lookup(tr, "_0", ph_zeros[l..]);
            }
        }
    }

    if ((tr.langopts.numbers & types.num_allow_space) != 0 and word[n_digits] == ' ') {
        thousands_inc = 1;
    } else if (@as(i32, word[n_digits]) == tr.langopts.thousands_sep) {
        thousands_inc = 2;
    }

    if (thousands_inc > 0) {
        // if the following "words" are three-digit groups, count them and add
        // a "thousand"/"million" suffix to this one
        var digix = n_digits + thousands_inc;

        while (thousandplex + 1 < wtab_remaining and !wtab[@intCast(thousandplex + 1)].flags.multiple_spaces and checkThousandsGroup(word + digix, group_len)) {
            var ix: usize = 0;
            while (ix < group_len) : (ix += 1) {
                if (word[digix + ix] != '0') {
                    thousands_exact = 0;
                    break;
                }
            }

            thousandplex += 1;
            digix += group_len;
            if (@as(i32, word[digix]) == tr.langopts.thousands_sep or ((tr.langopts.numbers & types.num_allow_space) != 0 and word[digix] == ' ')) {
                digix += thousands_inc;
            } else break;
        }
    }

    if (value == 0 and prev_thousands != 0)
        suppress_null = true;

    if (@as(i32, word[n_digits]) == tr.langopts.decimal_sep and chars.isDigit09(word[n_digits + 1])) {
        // this "word" ends with a decimal point
        _ = dictionary.lookup(tr, "_dpt", &ph_append);
        decimal_point = 0x100;
    } else if (!suppress_null) {
        if (thousands_inc > 0) {
            if (thousandplex > 0) {
                if (!suppress_null and lookupThousands(tr, value, thousandplex, thousands_exact, &ph_append) != 0) {
                    // found an exact match for N thousand
                    value = 0;
                    suppress_null = true;
                }
            }
        }
    } else if (tr.numbers.speak_missing_thousands == 1) {
        // speak this thousandplex if there was no word for the previous thousandplex
        if (dictionary.lookup(tr, cstr.print(&string, "_0M{d}", .{thousandplex + 1}).ptr, &buf1) == 0) {
            _ = dictionary.lookup(tr, cstr.print(&string, "_0M{d}", .{thousandplex}).ptr, &ph_append);
        }
    }

    if (ph_append[0] == 0 and word[n_digits] == '.' and thousandplex == 0)
        _ = dictionary.lookup(tr, "_.", &ph_append);

    if (thousandplex == 0) {
        // look for combinations of the number with the next word
        var p: [*]u8 = word;
        while (chars.isDigit09(p[1])) p += 1; // just use the last digit
        if (chars.isDigit09(at(p, -1))) {
            var p2: CP = p - 1;
            if (dictionary.lookupDictList(tr, &p2, &tr.numbers.digit_lookup_buf, flags, .{ .suffix_removed = true }, wtab, wtab_remaining) != 0) // lookup 2 digits
                tr.numbers.n_digit_lookup = 2;
        }

        if (tr.numbers.digit_lookup_buf[0] == 0 and p[0] != '0') {
            // LANG=hu ?
            // not found, lookup only the last digit (?? but not if dot-ordinal has been found)
            var p3: CP = p;
            if (dictionary.lookupDictList(tr, &p3, &tr.numbers.digit_lookup_buf, flags, .{ .suffix_removed = true }, wtab, wtab_remaining) != 0) // don't match '0', or entries with $only
                tr.numbers.n_digit_lookup = 1;
        }

        if (prev_thousands == 0) {
            if (decimal_point == 0 and ordinal == 0) {
                // Look for special pronunciation for this number in isolation (LANG=kl)
                if (dictionary.lookup(tr, cstr.print(&string, "_{d}n", .{value}).ptr, ph_out) != 0)
                    return 1;
            }

            if ((tr.langopts.numbers2 & types.num2_percent_before) != 0) {
                // LANG=si, say "percent" before the number
                var p2i: usize = 0;
                while (word[p2i] != ' ' and word[p2i] != 0) p2i += 1;
                if (word[p2i + 1] == '%') {
                    _ = dictionary.lookup(tr, "%", ph_out);
                    ph_out = ph_out[cstr.len(ph_out)..];
                    word[p2i + 1] = ' ';
                }
            }
        }
    }

    _ = lookupNum3(tr, value, &ph_buf, suppress_null, thousandplex, prev_thousands | ordinal | decimal_point);
    var cur: usize = 0; // ph_cur - ph_out
    {
        var o = cstr.Builder{ .buf = ph_out };
        if (thousandplex > 0 and (tr.langopts.numbers2 & types.num2_swap_thousands) != 0) {
            o.str(cstr.span(&ph_zeros));
            o.str(cstr.span(&ph_append));
            o.chr(types.phon_end_word);
            o.str(cstr.span(&ph_buf));
        } else {
            o.str(cstr.span(&ph_zeros));
            o.str(cstr.span(&ph_buf));
            o.chr(types.phon_end_word);
            o.str(cstr.span(&ph_append));
        }
        o.end();
        cur = o.n;
    }

    // (the NUM_DFRACTION_* modes of other languages are omitted; English
    // speaks decimal fractions as individual digits)
    stop: {
        while (decimal_point != 0) {
            n_digits += 1;

            var c: u8 = 0;
            while (true) {
                c = word[n_digits];
                if (!(chars.isDigit09(c) and cstr.len(ph_out) < (types.max_word_phonemes - 10))) break;

                // speak any remaining decimal fraction digits individually
                const dvalue: i32 = word[n_digits] - '0';
                n_digits += 1;
                _ = lookupNum2(tr, dvalue, 0, 2, &buf1);

                const len = cstr.len(&buf1);
                if (cur + 1 + len + 1 > ph_out.len) break :stop;
                ph_out[cur] = types.phon_end_word;
                cstr.copy(ph_out[cur + 1 ..], cstr.span(&buf1));
                cur += 1 + len;
            }

            // something after the decimal part ?
            if (dictionary.lookup(tr, "_dpt2", &buf1) != 0) {
                const len = cstr.len(&buf1);
                if (cur + len + 1 > ph_out.len) break :stop;
                cstr.copy(ph_out[cur..], cstr.span(&buf1));
                cur += len;
            }

            if (@as(i32, c) == tr.langopts.decimal_sep and chars.isDigit09(word[n_digits + 1])) {
                _ = dictionary.lookup(tr, "_dpt", &buf1);
                const len = cstr.len(&buf1);
                if (cur + len + 1 > ph_out.len) break :stop;
                cstr.copy(ph_out[cur..], cstr.span(&buf1));
                cur += len;
            } else decimal_point = 0;
        }
    }

    if (ph_out[0] != 0 and ph_out[0] != types.phon_switch) {
        var next_char: u21 = 0;
        var p: CP = word + (n_digits + 1);

        p += chars.utf8In(&next_char, p);
        if ((tr.langopts.numbers & types.num_nopause) != 0 and next_char == ' ')
            _ = chars.utf8In(&next_char, p);

        if (!chars.iswalpha(next_char) and thousands_exact == 0) {
            // don't add pause for 100s,  6th, etc.
            if (cur + 2 > ph_out.len) cur = ph_out.len -| 2;
            if (cur + 1 < ph_out.len) {
                ph_out[cur] = types.phon_pause_nolink;
                ph_out[cur + 1] = 0;
            }
        }
    }

    flags.attrs.found = true;
    tr.numbers.speak_missing_thousands -= 1;

    if (skipwords != 0)
        tr.dictionary_skipwords = skipwords;
    return 1;
}

/// Translate the number "word" `word1` (preceded by at least two readable
/// characters, e.g. "  123  ").  Phonemes are written to `ph_out`
/// (`ph_out_size` bytes).  Returns 1 if the number was translated, 0 if it
/// should be spoken as individual digits.
///
/// control: bit 0 is for the 'e' variant of numbers (lang=hu)
pub fn translateNumber(tr: *Translator, word1: [*]u8, ph_out: []u8, flags: *types.DictFlags, wtab: [*]types.Word, wtab_remaining: i32, control: i32) i32 {
    if (tr.option_sayas == types.sayas_digits1 or wtab[0].flags.individual_digits)
        return 0; // speak digits individually

    if (tr.langopts.numbers != 0)
        return translateNumber1(tr, word1, ph_out, flags, wtab, wtab_remaining, control);
    return 0;
}
