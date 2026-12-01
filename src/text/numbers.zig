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

fn ptype(code: u8) i32 {
    if (dictionary.phtab(code)) |p| return @as(i32, p.type);
    return -1;
}

// ---------------------------------------------------------------------------
// letters and accents

const M_LIGATURE: u32 = 0x8000;
const M_NAME = 0;
const M_SMALLCAP = 1;
const M_TURNED = 2;
const M_REVERSED = 3;
const M_CURL = 4;

const M_ACUTE = 5;
const M_BREVE = 6;
const M_CARON = 7;
const M_CEDILLA = 8;
const M_CIRCUMFLEX = 9;
const M_DIAERESIS = 10;
const M_DOUBLE_ACUTE = 11;
const M_DOT_ABOVE = 12;
const M_GRAVE = 13;
const M_MACRON = 14;
const M_OGONEK = 15;
const M_RING = 16;
const M_STROKE = 17;
const M_TILDE = 18;

const M_BAR = 19;
const M_RETROFLEX = 20;
const M_HOOK = 21;

const M_MIDDLE_DOT = M_DOT_ABOVE; // duplicate of M_DOT_ABOVE
const M_IMPLOSIVE = M_HOOK;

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

const CAPITAL: u16 = 0;

fn lt(ch: u32, mod1: u32, mod2: u32) u16 {
    return @intCast((ch - 59) + (mod1 << 6) + (mod2 << 11));
}

fn lg(ch1: u32, ch2: u32, mod1: u32) u16 {
    return @intCast((ch1 - 59) + ((ch2 - 59) << 6) + (mod1 << 12) + M_LIGATURE);
}

const L_ALPHA = 60; // U+3B1
const L_SCHWA = 61; // U+259
const L_OPEN_E = 62; // U+25B
const L_GAMMA = 63; // U+3B3
const L_IOTA = 64; // U+3B9

const L_PHI = 67; // U+3C6
const L_ESH = 68; // U+283
const L_UPSILON = 69; // U+3C5
const L_EZH = 70; // U+292
const L_GLOTTAL = 71; // U+294
const L_RTAP = 72; // U+27E
const L_RLONG = 73; // U+27C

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
    lt('a', M_GRAVE, 0), // U+00e0
    lt('a', M_ACUTE, 0),
    lt('a', M_CIRCUMFLEX, 0),
    lt('a', M_TILDE, 0),
    lt('a', M_DIAERESIS, 0),
    lt('a', M_RING, 0),
    lg('a', 'e', 0),
    lt('c', M_CEDILLA, 0),
    lt('e', M_GRAVE, 0),
    lt('e', M_ACUTE, 0),
    lt('e', M_CIRCUMFLEX, 0),
    lt('e', M_DIAERESIS, 0),
    lt('i', M_GRAVE, 0),
    lt('i', M_ACUTE, 0),
    lt('i', M_CIRCUMFLEX, 0),
    lt('i', M_DIAERESIS, 0),
    lt('d', M_NAME, 0), // eth U+00f0
    lt('n', M_TILDE, 0),
    lt('o', M_GRAVE, 0),
    lt('o', M_ACUTE, 0),
    lt('o', M_CIRCUMFLEX, 0),
    lt('o', M_TILDE, 0),
    lt('o', M_DIAERESIS, 0),
    0, // division sign
    lt('o', M_STROKE, 0),
    lt('u', M_GRAVE, 0),
    lt('u', M_ACUTE, 0),
    lt('u', M_CIRCUMFLEX, 0),
    lt('u', M_DIAERESIS, 0),
    lt('y', M_ACUTE, 0),
    lt('t', M_NAME, 0), // thorn
    lt('y', M_DIAERESIS, 0),
    CAPITAL, // U+0100
    lt('a', M_MACRON, 0),
    CAPITAL,
    lt('a', M_BREVE, 0),
    CAPITAL,
    lt('a', M_OGONEK, 0),
    CAPITAL,
    lt('c', M_ACUTE, 0),
    CAPITAL,
    lt('c', M_CIRCUMFLEX, 0),
    CAPITAL,
    lt('c', M_DOT_ABOVE, 0),
    CAPITAL,
    lt('c', M_CARON, 0),
    CAPITAL,
    lt('d', M_CARON, 0),
    CAPITAL, // U+0110
    lt('d', M_STROKE, 0),
    CAPITAL,
    lt('e', M_MACRON, 0),
    CAPITAL,
    lt('e', M_BREVE, 0),
    CAPITAL,
    lt('e', M_DOT_ABOVE, 0),
    CAPITAL,
    lt('e', M_OGONEK, 0),
    CAPITAL,
    lt('e', M_CARON, 0),
    CAPITAL,
    lt('g', M_CIRCUMFLEX, 0),
    CAPITAL,
    lt('g', M_BREVE, 0),
    CAPITAL, // U+0120
    lt('g', M_DOT_ABOVE, 0),
    CAPITAL,
    lt('g', M_CEDILLA, 0),
    CAPITAL,
    lt('h', M_CIRCUMFLEX, 0),
    CAPITAL,
    lt('h', M_STROKE, 0),
    CAPITAL,
    lt('i', M_TILDE, 0),
    CAPITAL,
    lt('i', M_MACRON, 0),
    CAPITAL,
    lt('i', M_BREVE, 0),
    CAPITAL,
    lt('i', M_OGONEK, 0),
    CAPITAL, // U+0130
    lt('i', M_NAME, 0), // dotless i
    CAPITAL,
    lg('i', 'j', 0),
    CAPITAL,
    lt('j', M_CIRCUMFLEX, 0),
    CAPITAL,
    lt('k', M_CEDILLA, 0),
    lt('k', M_NAME, 0), // kra
    CAPITAL,
    lt('l', M_ACUTE, 0),
    CAPITAL,
    lt('l', M_CEDILLA, 0),
    CAPITAL,
    lt('l', M_CARON, 0),
    CAPITAL,
    lt('l', M_MIDDLE_DOT, 0), // U+0140
    CAPITAL,
    lt('l', M_STROKE, 0),
    CAPITAL,
    lt('n', M_ACUTE, 0),
    CAPITAL,
    lt('n', M_CEDILLA, 0),
    CAPITAL,
    lt('n', M_CARON, 0),
    lt('n', M_NAME, 0), // apostrophe n
    CAPITAL,
    lt('n', M_NAME, 0), // eng
    CAPITAL,
    lt('o', M_MACRON, 0),
    CAPITAL,
    lt('o', M_BREVE, 0),
    CAPITAL, // U+0150
    lt('o', M_DOUBLE_ACUTE, 0),
    CAPITAL,
    lg('o', 'e', 0),
    CAPITAL,
    lt('r', M_ACUTE, 0),
    CAPITAL,
    lt('r', M_CEDILLA, 0),
    CAPITAL,
    lt('r', M_CARON, 0),
    CAPITAL,
    lt('s', M_ACUTE, 0),
    CAPITAL,
    lt('s', M_CIRCUMFLEX, 0),
    CAPITAL,
    lt('s', M_CEDILLA, 0),
    CAPITAL, // U+0160
    lt('s', M_CARON, 0),
    CAPITAL,
    lt('t', M_CEDILLA, 0),
    CAPITAL,
    lt('t', M_CARON, 0),
    CAPITAL,
    lt('t', M_STROKE, 0),
    CAPITAL,
    lt('u', M_TILDE, 0),
    CAPITAL,
    lt('u', M_MACRON, 0),
    CAPITAL,
    lt('u', M_BREVE, 0),
    CAPITAL,
    lt('u', M_RING, 0),
    CAPITAL, // U+0170
    lt('u', M_DOUBLE_ACUTE, 0),
    CAPITAL,
    lt('u', M_OGONEK, 0),
    CAPITAL,
    lt('w', M_CIRCUMFLEX, 0),
    CAPITAL,
    lt('y', M_CIRCUMFLEX, 0),
    CAPITAL, // Y-DIAERESIS
    CAPITAL,
    lt('z', M_ACUTE, 0),
    CAPITAL,
    lt('z', M_DOT_ABOVE, 0),
    CAPITAL,
    lt('z', M_CARON, 0),
    lt('s', M_NAME, 0), // long-s U+17f
};

// characters U+0250 to U+029F
const letter_accents_250 = [_]u16{
    lt('a', M_TURNED, 0), // U+250
    lt(L_ALPHA, 0, 0),
    lt(L_ALPHA, M_TURNED, 0),
    lt('b', M_IMPLOSIVE, 0),
    0, // open-o
    lt('c', M_CURL, 0),
    lt('d', M_RETROFLEX, 0),
    lt('d', M_IMPLOSIVE, 0),
    lt('e', M_REVERSED, 0), // U+258
    0, // schwa
    lt(L_SCHWA, M_HOOK, 0),
    0, // open-e
    lt(L_OPEN_E, M_REVERSED, 0),
    lt(L_OPEN_E, M_HOOK, M_REVERSED),
    0,
    lt('j', M_BAR, 0),
    lt('g', M_IMPLOSIVE, 0), // U+260
    lt('g', 0, 0),
    lt('g', M_SMALLCAP, 0),
    lt(L_GAMMA, 0, 0),
    0, // ramshorn
    lt('h', M_TURNED, 0),
    lt('h', M_HOOK, 0),
    0,
    lt('i', M_BAR, 0), // U+268
    lt(L_IOTA, 0, 0),
    lt('i', M_SMALLCAP, 0),
    lt('l', M_TILDE, 0),
    lt('l', M_BAR, 0),
    lt('l', M_RETROFLEX, 0),
    lg('l', 'z', 0),
    lt('m', M_TURNED, 0),
    0,
    lt('m', M_HOOK, 0),
    0,
    lt('n', M_RETROFLEX, 0),
    lt('n', M_SMALLCAP, 0),
    lt('o', M_BAR, 0),
    lg('o', 'e', M_SMALLCAP),
    0,
    lt(L_PHI, 0, 0), // U+278
    lt('r', M_TURNED, 0),
    lt(L_RLONG, M_TURNED, 0),
    lt('r', M_RETROFLEX, M_TURNED),
    0,
    lt('r', M_RETROFLEX, 0),
    0, // r-tap
    lt(L_RTAP, M_REVERSED, 0),
    lt('r', M_SMALLCAP, 0), // U+280
    lt('r', M_TURNED, M_SMALLCAP),
    lt('s', M_RETROFLEX, 0),
    0, // esh
    lt('j', M_HOOK, 0),
    lt(L_ESH, M_REVERSED, 0),
    lt(L_ESH, M_CURL, 0),
    lt('t', M_TURNED, 0),
    lt('t', M_RETROFLEX, 0), // U+288
    lt('u', M_BAR, 0),
    lt(L_UPSILON, 0, 0),
    lt('v', M_HOOK, 0),
    lt('v', M_TURNED, 0),
    lt('w', M_TURNED, 0),
    lt('y', M_TURNED, 0),
    lt('y', M_SMALLCAP, 0),
    lt('z', M_RETROFLEX, 0), // U+290
    lt('z', M_CURL, 0),
    0, // ezh
    lt(L_EZH, M_CURL, 0),
    0, // glottal stop
    lt(L_GLOTTAL, M_REVERSED, 0),
    lt(L_GLOTTAL, M_TURNED, 0),
    0,
    0, // bilabial click U+298
    lt('b', M_SMALLCAP, 0),
    0,
    lt('g', M_IMPLOSIVE, M_SMALLCAP),
    lt('h', M_SMALLCAP, 0),
    lt('j', M_CURL, 0),
    lt('k', M_TURNED, 0),
    lt('l', M_SMALLCAP, 0),
    lt('q', M_HOOK, 0), // U+2a0
    lt(L_GLOTTAL, M_STROKE, 0),
    lt(L_GLOTTAL, M_STROKE, M_REVERSED),
    lg('d', 'z', 0),
    0, // dezh
    lg('d', 'z', M_CURL),
    lg('t', 's', 0),
    0, // tesh
    lg('t', 's', M_CURL),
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

    if ((accent_data & M_LIGATURE) != 0) {
        letter2 = @intCast((accent_data >> 6) & 0x3f);
        letter2 += 59;
        accent2 = (accent_data >> 12) & 0x7;
    } else {
        accent1 = (accent_data >> 6) & 0x1f;
        accent2 = (accent_data >> 11) & 0xf;
    }

    if (accent1 == 0 and (accent_data & M_LIGATURE) == 0) {
        // just a letter name, not an accented character or ligature
        return;
    }

    var out: []u8 = ph_buf;

    const flags1 = dictionary.lookup(tr, accents_tab[accent1].name.ptr, &ph_accent1);
    if (flags1 == 0) return;
    if (lookupLetter2(tr, basic_letter, &ph_letter1) == 0) return;

    if (accent2 != 0) {
        const flags2 = dictionary.lookup(tr, accents_tab[accent2].name.ptr, &ph_accent2);
        if ((flags2 & types.FLAG_ACCENT_BEFORE) != 0) {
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
        o.chr(types.phonPAUSE_VSHORT);
        o.str(cstr.span(&ph_letter1));
        o.chr(types.phonSTRESS_P);
        o.str(cstr.span(&ph_letter2));
        o.str(cstr.span(&ph_accent2));
        o.end();
    } else {
        if (accent1 == 0) {
            cstr.copy(out, cstr.span(&ph_letter1));
        } else if ((tr.langopts.accents & 1) != 0 or (flags1 & types.FLAG_ACCENT_BEFORE) != 0 or (accents_tab[accent1].accent_flags & 1) != 0) {
            var o = cstr.Builder{ .buf = out };
            o.str(cstr.span(&ph_accent1));
            o.chr(types.phonPAUSE_VSHORT);
            o.chr(types.phonSTRESS_P);
            o.str(cstr.span(&ph_letter1));
            o.end();
        } else {
            var o = cstr.Builder{ .buf = out };
            o.chr(types.phonSTRESS_2);
            o.str(cstr.span(&ph_letter1));
            o.chr(types.phonPAUSE_VSHORT);
            o.str(cstr.span(&ph_accent1));
            o.chr(types.phonPAUSE_VSHORT);
            o.end();
        }
    }
}

/// control, bit 0:  not the first letter of a word
pub fn lookupLetter(tr: *Translator, letter: u21, next_byte_in: i32, ph_buf1: []u8, control: i32) void {
    var next_byte = next_byte_in;
    var single_letter: [10]u8 = @splat(0);
    var dict_flags: types.DictFlags = .{};
    var ph_buf3: [types.N_PHONEME_BYTES]u8 = @splat(0);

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

    if (next_byte != ' ') next_byte = types.RULE_SPELLING;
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
    if (ph_buf1[0] == 0 or ph_buf1[0] == types.phonSWITCH) return;

    dict_flags.attrs = .{};
    dict_flags.conds = .{};
    dictionary.setWordStress(tr, ph_buf1, &dict_flags.attrs, -1, control & 1);
}

const L_SUB: u16 = 0x4000; // subscript
const L_SUP: u16 = 0x8000; // superscript

// this list must be in ascending order
const derived_letters = [_]u16{
    0x00aa, 'a' + L_SUP,
    0x00b2, '2' + L_SUP,
    0x00b3, '3' + L_SUP,
    0x00b9, '1' + L_SUP,
    0x00ba, 'o' + L_SUP,
    0x02b0, 'h' + L_SUP,
    0x02b1, 0x266 + L_SUP,
    0x02b2, 'j' + L_SUP,
    0x02b3, 'r' + L_SUP,
    0x02b4, 0x279 + L_SUP,
    0x02b5, 0x27b + L_SUP,
    0x02b6, 0x281 + L_SUP,
    0x02b7, 'w' + L_SUP,
    0x02b8, 'y' + L_SUP,
    0x02c0, 0x294 + L_SUP,
    0x02c1, 0x295 + L_SUP,
    0x02e0, 0x263 + L_SUP,
    0x02e1, 'l' + L_SUP,
    0x02e2, 's' + L_SUP,
    0x02e3, 'x' + L_SUP,
    0x2070, '0' + L_SUP,
    0x2071, 'i' + L_SUP,
    0x2074, '4' + L_SUP,
    0x2075, '5' + L_SUP,
    0x2076, '6' + L_SUP,
    0x2077, '7' + L_SUP,
    0x2078, '8' + L_SUP,
    0x2079, '9' + L_SUP,
    0x207a, '+' + L_SUP,
    0x207b, '-' + L_SUP,
    0x207c, '=' + L_SUP,
    0x207d, '(' + L_SUP,
    0x207e, ')' + L_SUP,
    0x207f, 'n' + L_SUP,
    0x2080, '0' + L_SUB,
    0x2081, '1' + L_SUB,
    0x2082, '2' + L_SUB,
    0x2083, '3' + L_SUB,
    0x2084, '4' + L_SUB,
    0x2085, '5' + L_SUB,
    0x2086, '6' + L_SUB,
    0x2087, '7' + L_SUB,
    0x2088, '8' + L_SUB,
    0x2089, '9' + L_SUB,
    0x208a, '+' + L_SUB,
    0x208b, '-' + L_SUB,
    0x208c, '=' + L_SUB,
    0x208d, '(' + L_SUB,
    0x208e, ')' + L_SUB,
    0x2090, 'a' + L_SUB,
    0x2091, 'e' + L_SUB,
    0x2092, 'o' + L_SUB,
    0x2093, 'x' + L_SUB,
    0x2094, 0x259 + L_SUB,
    0x2095, 'h' + L_SUB,
    0x2096, 'k' + L_SUB,
    0x2097, 'l' + L_SUB,
    0x2098, 'm' + L_SUB,
    0x2099, 'n' + L_SUB,
    0x209a, 'p' + L_SUB,
    0x209b, 's' + L_SUB,
    0x209c, 't' + L_SUB,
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
    var buf: [types.N_WORD_PHONEMES]u8 = @splat(0);

    var ix: usize = 0;
    while (phonemes[ix] != 0 and ix < buf.len - 1) : (ix += 1) {
        const c = phonemes[ix];
        if (c == types.phonSTRESS_P and prev != types.phonSWITCH) n_stress += 1;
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
        if (c == types.phonSTRESS_P and n_chars > 1 and prev != types.phonSWITCH) {
            count += 1;

            if (tr.langopts.spelling_stress) {
                // stress on initial letter when spelling
                if (count > 1) c = types.phonSTRESS_3;
            } else {
                if (count != n_stress) {
                    if ((@rem(count, 3) != 0) or (count == n_stress - 1))
                        c = types.phonSTRESS_3; // reduce to secondary stress
                }
            }
        } else if (c == 0xff) {
            if (control < 2 or i == 0) continue; // don't insert pauses

            if ((@rem(count, 3) == 0) or control > 2) {
                c = types.phonPAUSE_NOLINK; // pause following a primary stress
            } else {
                c = types.phonPAUSE_VSHORT;
            }
        }
        phonemes[out] = @intCast(c);
        prev = c;
        out += 1;
    }
    if (control >= 2) {
        phonemes[out] = types.phonPAUSE_NOLINK;
        out += 1;
    }
    phonemes[out] = 0;
}

// ---------------------------------------------------------------------------
// Numbers

/// State carried from one call to the next.
const State = struct {
    n_digit_lookup: i32 = 0,
    /// pronunciation of the last 1 or 2 digits found by lookupDictList (the C
    /// code points `digit_lookup` at a stack buffer in TranslateNumber_1)
    digit_lookup_buf: [types.N_PHONEME_BYTES]u8 = @splat(0),
    speak_missing_thousands: i32 = 0,
    number_control: i32 = 0,
    ph_ordinal2: [12]u8 = @splat(0),
    ph_ordinal2x: [12]u8 = @splat(0),
};

var g: State = .{};

/// Is the number followed by a dot which marks it as an ordinal?
/// (lang=hu specific handling is omitted)
fn checkDotOrdinal(tr: *Translator, word_end: [*]u8, wtab: [*]types.Word, wtab_remaining: i32, roman: bool) i32 {
    var ordinal: i32 = 0;
    var c2: u21 = 0;
    var next_wtab_flags: types.WordFlags = .{};

    if (wtab_remaining > 1) next_wtab_flags = wtab[1].flags;

    if ((tr.langopts.numbers & types.NUM_ORDINAL_DOT) != 0 and (word_end[0] == '.' or wtab[0].flags.has_dot) and !next_wtab_flags.nospace) {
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
    var number_chars: [types.N_WORD_BYTES + 3]u8 = @splat(' ');

    ph_out[0] = 0;

    if (((tr.langopts.numbers & types.NUM_ROMAN_CAPITALS) != 0 and !wtab[0].flags.all_upper) or chars.isDigit09(at(word, -2)))
        return 0; // not '2xx'

    if (word[1] == ' ') {
        if ((tr.langopts.numbers & (types.NUM_ROMAN_CAPITALS | types.NUM_ROMAN_ORDINAL | types.NUM_ORDINAL_DOT)) != 0 and wtab[0].flags.has_dot) {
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

    if ((tr.langopts.numbers & types.NUM_ROMAN_AFTER) == 0) {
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

    if ((tr.langopts.numbers & types.NUM_ROMAN_ORDINAL) != 0)
        wtab[0].flags.ordinal = true;

    _ = word_start;
    tr.prev_dict_flags = .{};
    _ = translateNumber(tr, number_chars[3..].ptr, ph_out[p_off..@max(out_size, p_off)], &flags, wtab, wtab_remaining, 0);

    if ((tr.langopts.numbers & types.NUM_ROMAN_AFTER) != 0)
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
    var ph_thousands: [types.N_PHONEME_BYTES]u8 = @splat(0);
    var ph_buf: [types.N_PHONEME_BYTES]u8 = @splat(0);
    const mv = mVariant(value);

    // first look for a match with the exact value of thousands
    if (value > 0) {
        if ((thousands_exact & 1) != 0) {
            if ((thousands_exact & 2) != 0) {
                // ordinal number
                found_value = dictionary.lookup(tr, cstr.print(&string, "_{d}M{d}o", .{ value, thousandplex }).ptr, &ph_thousands) != 0;
            }
            if (!found_value and (g.number_control & 1) != 0) {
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
            if (!found and (g.number_control & 1) != 0) {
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
                        g.speak_missing_thousands = 3;
                    }
                }
                if (ph_thousands[0] == 0) {
                    // repeat "thousand" if higher order names are not available
                    found_value = dictionary.lookup(tr, cstr.print(&string, "_{d}M1", .{value}).ptr, &ph_thousands) != 0;
                    if (!found_value) _ = dictionary.lookup(tr, "_0M1", &ph_thousands);
                    g.speak_missing_thousands = 2;
                }
            }
        }
    }
    var o = cstr.Builder{ .buf = ph_out };
    o.str(cstr.span(&ph_of));
    o.str(cstr.span(&ph_thousands));
    o.end();

    if (value == 1 and thousandplex == 1 and (tr.langopts.numbers & types.NUM_OMIT_1_THOUSAND) != 0)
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

    if ((control & 2) != 0 and g.n_digit_lookup == 2) {
        // pronunciation of the final 2 digits has already been found
        cstr.copy(ph_out, cstr.span(&g.digit_lookup_buf));
    } else {
        if (g.digit_lookup_buf[0] == 0) {
            // is there a special pronunciation for this 2-digit number
            if ((control & 8) != 0) {
                // is there a feminine or thousands-variant form?
                found = dictionary.lookup(tr, cstr.print(&string, "_{d}fx", .{value}).ptr, &ph_digits) != 0;
                if (!found) {
                    found = dictionary.lookup(tr, cstr.print(&string, "_{d}f", .{value}).ptr, &ph_digits) != 0;
                }
            } else if (is_ordinal) {
                cstr.copy(&ph_ordinal, cstr.span(&g.ph_ordinal2));

                if ((control & 4) != 0) {
                    found = dictionary.lookup(tr, cstr.print(&string, "_{d}{c}x", .{ value, ord_type }).ptr, &ph_digits) != 0; // LANG=hu, special word for 1. 2. when there are no higher digits
                    if (found) {
                        if (g.ph_ordinal2x[0] != 0)
                            cstr.copy(&ph_ordinal, cstr.span(&g.ph_ordinal2x)); // alternate pronunciation (lang=an)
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
                    if ((g.number_control & 1) != 0) {
                        // look for 'e' variant
                        found = dictionary.lookup(tr, cstr.print(&string, "_{d}e", .{value}).ptr, &ph_digits) != 0;
                    }
                } else {
                    // followed by hundreds or thousands etc
                    if ((tr.langopts.numbers2 & types.NUM2_ORDINAL_AND_THOUSANDS) != 0 and thousandplex <= 1) {
                        _ = cstr.print(&string, "_{d}o", .{value}).ptr; // LANG=TA
                    } else {
                        _ = cstr.print(&string, "_{d}a", .{value}).ptr;
                    }
                    found = dictionary.lookup(tr, &string, &ph_digits) != 0;
                }

                if (!found) {
                    if (is_ordinal and (tr.langopts.numbers2 & types.NUM2_NO_TEEN_ORDINALS) != 0) {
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

                        if (units != 0 and (tr.langopts.numbers2 & types.NUM2_MULTIPLE_ORDINAL) != 0) {
                            // Use the ordinal form of tens as well as units. Add the ordinal ending
                            cstr.cat(&ph_tens, cstr.span(&g.ph_ordinal2));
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

                if (ph_tens[0] == 0 and (tr.langopts.numbers & types.NUM_VIGESIMAL) != 0) {
                    // tens not found,  (for example) 73 is 60+13
                    units = @rem(value, 20);
                    _ = dictionary.lookup(tr, cstr.print(&string, "_{d}X", .{tens & 0xfe}).ptr, &ph_tens);
                }

                ph_digits[0] = 0;
                if (units > 0) {
                    found = false;

                    if ((control & 2) != 0 and g.digit_lookup_buf[0] != 0) {
                        // we have an entry for this digit (possibly together with the next word)
                        cstr.copy(&ph_digits, cstr.span(&g.digit_lookup_buf));
                        found_ordinal = true;
                        ph_ordinal[0] = 0;
                    } else {
                        if ((control & 8) != 0) {
                            // is there a variant form of this number?
                            found = dictionary.lookup(tr, cstr.print(&string, "_{d}f", .{units}).ptr, &ph_digits) != 0;
                        }
                        if (is_ordinal and (tr.langopts.numbers & types.NUM_SWAP_TENS) == 0) {
                            // ordinal
                            found = dictionary.lookup(tr, cstr.print(&string, "_{d}{c}", .{ units, ord_type }).ptr, &ph_digits) != 0;
                            if (found) found_ordinal = true;
                        }
                        if (!found) {
                            if ((g.number_control & 1) != 0 and (control & 2) != 0) {
                                // look for 'e' variant
                                found = dictionary.lookup(tr, cstr.print(&string, "_{d}e", .{units}).ptr, &ph_digits) != 0;
                            } else if ((control & 2) == 0 or (tr.langopts.numbers & types.NUM_SWAP_TENS) != 0) {
                                // followed by hundreds or thousands (or tens)
                                if ((tr.langopts.numbers2 & types.NUM2_ORDINAL_AND_THOUSANDS) != 0 and thousandplex <= 1) {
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
            if (value >= 20 and ((@rem(value, 10) == 0) or (tr.langopts.numbers & types.NUM_SWAP_TENS) != 0))
                _ = dictionary.lookup(tr, "_ord20", &ph_ordinal);
            if (ph_ordinal[0] == 0)
                _ = dictionary.lookup(tr, "_ord", &ph_ordinal);
        }

        if ((tr.langopts.numbers & (types.NUM_SWAP_TENS | types.NUM_AND_UNITS)) != 0 and ph_tens[0] != 0 and ph_digits[0] != 0) {
            _ = dictionary.lookup(tr, "_0and", &ph_and);

            if (is_ordinal and (tr.langopts.numbers2 & types.NUM2_ORDINAL_NO_AND) != 0)
                ph_and[0] = 0;

            var o = cstr.Builder{ .buf = ph_out };
            if ((tr.langopts.numbers & types.NUM_SWAP_TENS) != 0) {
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
            if ((tr.langopts.numbers & types.NUM_SINGLE_VOWEL) != 0) {
                // remove vowel from the end of tens if units starts with a vowel (LANG=Italian)
                const tl = cstr.len(&ph_tens);
                if (tl > 0 and ph_digits[0] != 0) {
                    const ix = tl - 1;
                    var next_phtype = ptype(ph_digits[0]);
                    if (next_phtype == types.phSTRESS) next_phtype = ptype(ph_digits[1]);

                    if (ptype(ph_tens[ix]) == types.phVOWEL and next_phtype == types.phVOWEL)
                        ph_tens[ix] = 0;
                }
            }

            var o = cstr.Builder{ .buf = ph_out };
            if ((tr.langopts.numbers2 & types.NUM2_ORDINAL_DROP_VOWEL) != 0 and ph_ordinal[0] != 0) {
                o.str(cstr.span(&ph_tens));
                o.str(cstr.span(&ph_digits));
                var ix = o.n;
                if (ix > 0 and ptype(ph_out[ix - 1]) == types.phVOWEL) ix -= 1;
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

    if ((tr.langopts.numbers & types.NUM_SINGLE_STRESS_L) != 0) {
        // only one primary stress, on the first part (tens)
        var f = false;
        const l = cstr.len(ph_out);
        var ix: usize = 0;
        while (ix < l) : (ix += 1) {
            if (ph_out[ix] == types.phonSTRESS_P) {
                if (f) {
                    ph_out[ix] = types.phonSTRESS_3;
                } else f = true;
            }
        }
    } else if ((tr.langopts.numbers & types.NUM_SINGLE_STRESS) != 0) {
        // only one primary stress
        var f = false;
        var ix = cstr.len(ph_out);
        while (ix > 0) {
            ix -= 1;
            if (ph_out[ix] == types.phonSTRESS_P) {
                if (f) {
                    ph_out[ix] = types.phonSTRESS_3;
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
    var ph_100: [types.N_PHONEME_BYTES]u8 = @splat(0);
    var ph_10T: [types.N_PHONEME_BYTES]u8 = @splat(0);
    var ph_digits: [50]u8 = @splat(0);
    var ph_thousands: [211]u8 = @splat(0);
    var ph_hundred_and: [12]u8 = @splat(0);
    var ph_thousand_and: [12]u8 = @splat(0);

    if ((tr.langopts.numbers & types.NUM_ZERO_HUNDRED) != 0 and ((control & 1) != 0 or hundreds >= 10))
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

        if ((tr.langopts.numbers & types.NUM_1900) != 0 and hundreds == 19) {
            // speak numbers such as 1984 as years: nineteen-eighty-four
        } else if (hundreds >= 10) {
            ph_digits[0] = 0;

            var exact: i32 = 0;
            if (@rem(value, 1000) == 0) exact = 1;

            var tplex = thousandplex + 1;
            if ((tr.langopts.numbers2 & types.NUM2_MYRIADS) != 0) tplex = 0;

            if (lookupThousands(tr, @divTrunc(hundreds, 10), tplex, exact | ordinal, &ph_10T) == 0) {
                var x: i32 = 0;
                if (tplex <= 3 and (tr.langopts.numbers2 & (@as(i32, 1) << @intCast(tplex))) != 0)
                    x = 8; // use variant (feminine) for before thousands and millions
                _ = lookupNum2(tr, @divTrunc(hundreds, 10), thousandplex, x, &ph_digits);
            }

            var o = cstr.Builder{ .buf = &ph_thousands };
            if ((tr.langopts.numbers2 & types.NUM2_SWAP_THOUSANDS) != 0) {
                o.str(cstr.span(&ph_10T));
                o.chr(types.phonEND_WORD);
                o.str(cstr.span(&ph_digits));
                o.chr(types.phonEND_WORD);
            } else {
                o.str(cstr.span(&ph_digits));
                o.chr(types.phonEND_WORD);
                o.str(cstr.span(&ph_10T));
                o.chr(types.phonEND_WORD);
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
            if ((tr.langopts.numbers & types.NUM_AND_HUNDRED) != 0 and ((control & 1) != 0 or ph_thousands[0] != 0))
                _ = dictionary.lookup(tr, "_0and", &ph_thousand_and);

            suppress_null = true;

            found = false;
            if (ordinal != 0 and (tensunits == 0 or (tr.langopts.numbers2 & types.NUM2_MULTIPLE_ORDINAL) != 0)) {
                // ordinal number
                found = dictionary.lookup(tr, cstr.print(&string, "_{d}Co", .{hundreds}).ptr, &ph_digits) != 0;

                if ((tr.langopts.numbers2 & types.NUM2_MULTIPLE_ORDINAL) != 0 and tensunits > 0) {
                    // Use ordinal form of hundreds, as well as for tens and units
                    // Add ordinal suffix to the hundreds
                    cstr.cat(&ph_digits, cstr.span(&g.ph_ordinal2));
                }
            }

            if (hundreds == 0 and say_zero_hundred) {
                _ = dictionary.lookup(tr, "_0", &ph_digits);
            } else {
                if (hundreds == 1 and (tr.langopts.numbers2 & types.NUM2_OMIT_1_HUNDRED_ONLY) != 0 and (control & 1) == 0) {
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
                        if ((tr.langopts.numbers & types.NUM_OMIT_1_HUNDRED) != 0)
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
        if ((control & 2) != 0 and (tr.langopts.numbers2 & types.NUM2_MULTIPLE_ORDINAL) != 0) {
            // Don't use "and" if we apply ordinal to both hundreds and units
        } else {
            if (value > 100 or ((control & 1) != 0 and thousandplex == 0)) {
                if ((tr.langopts.numbers & types.NUM_HUNDRED_AND) != 0 or ((tr.langopts.numbers & types.NUM_HUNDRED_AND_DIGIT) != 0 and tensunits < 10))
                    _ = dictionary.lookup(tr, "_0and", &ph_hundred_and);
            }
            if ((tr.langopts.numbers & types.NUM_THOUSAND_AND) != 0 and hundreds == 0 and ((control & 1) != 0 or ph_thousands[0] != 0))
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

        if ((tr.langopts.numbers2 & types.NUM2_ZERO_TENS) != 0 and ((control & 1) != 0 or hundreds > 0)) {
            // LANG=zh,
            x |= 0x10;
        }

        if (lookupNum2(tr, tensunits, thousandplex, x | (control & 0x100), &buf2) != 0) {
            if ((tr.langopts.numbers & types.NUM_SINGLE_AND) != 0)
                ph_hundred_and[0] = 0; // don't put 'and' after 'hundred' if there's 'and' between tens and units
        }
    } else {
        if (g.ph_ordinal2[0] != 0) {
            const ix = cstr.len(&buf1);
            if (ix > 0 and buf1[ix - 1] == types.phonPAUSE_SHORT)
                buf1[ix - 1] = 0; // remove pause before adding ordinal suffix
            cstr.copy(&buf2, cstr.span(&g.ph_ordinal2));
        }
    }

    var o = cstr.Builder{ .buf = ph_out };
    o.str(cstr.span(&buf1));
    o.str(cstr.span(&ph_hundred_and));
    o.chr(types.phonEND_WORD);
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
    g.n_digit_lookup = 0;
    g.digit_lookup_buf[0] = 0;
    g.number_control = control;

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
    if ((tr.langopts.numbers2 & types.NUM2_MYRIADS) != 0) group_len = 4;

    // is there a previous thousands part (as a previous "word") ?
    if (n_digits == group_len and at(word, -2) == tr.langopts.thousands_sep and chars.isDigit09(at(word, -3))) {
        prev_thousands = 1;
    } else if (tr.langopts.thousands_sep == ' ' or (tr.langopts.numbers & types.NUM_ALLOW_SPACE) != 0) {
        // thousands groups can be separated by spaces
        if (n_digits == 3 and !wtab[0].flags.multiple_spaces and chars.isDigit09(at(word, -2)))
            prev_thousands = 1;
    }
    if (prev_thousands == 0)
        g.speak_missing_thousands = 0;

    g.ph_ordinal2[0] = 0;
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
                if (dictionary.lookup(tr, cstr.print(&string, "_#{s}", .{sfx}).ptr, &g.ph_ordinal2) != 0) {
                    // this is an ordinal suffix
                    ordinal = 2;
                    flags.attrs.skipwords = true;
                    skipwords = 1;
                    _ = dictionary.lookup(tr, cstr.print(&string, "_x#{s}", .{sfx}).ptr, &g.ph_ordinal2x); // is there an alternate pronunciation?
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

    if ((tr.langopts.numbers & types.NUM_ALLOW_SPACE) != 0 and word[n_digits] == ' ') {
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
            if (@as(i32, word[digix]) == tr.langopts.thousands_sep or ((tr.langopts.numbers & types.NUM_ALLOW_SPACE) != 0 and word[digix] == ' ')) {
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
    } else if (g.speak_missing_thousands == 1) {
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
            if (dictionary.lookupDictList(tr, &p2, &g.digit_lookup_buf, flags, types.FLAG_SUFX, wtab, wtab_remaining) != 0) // lookup 2 digits
                g.n_digit_lookup = 2;
        }

        if (g.digit_lookup_buf[0] == 0 and p[0] != '0') {
            // LANG=hu ?
            // not found, lookup only the last digit (?? but not if dot-ordinal has been found)
            var p3: CP = p;
            if (dictionary.lookupDictList(tr, &p3, &g.digit_lookup_buf, flags, types.FLAG_SUFX, wtab, wtab_remaining) != 0) // don't match '0', or entries with $only
                g.n_digit_lookup = 1;
        }

        if (prev_thousands == 0) {
            if (decimal_point == 0 and ordinal == 0) {
                // Look for special pronunciation for this number in isolation (LANG=kl)
                if (dictionary.lookup(tr, cstr.print(&string, "_{d}n", .{value}).ptr, ph_out) != 0)
                    return 1;
            }

            if ((tr.langopts.numbers2 & types.NUM2_PERCENT_BEFORE) != 0) {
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
        if (thousandplex > 0 and (tr.langopts.numbers2 & types.NUM2_SWAP_THOUSANDS) != 0) {
            o.str(cstr.span(&ph_zeros));
            o.str(cstr.span(&ph_append));
            o.chr(types.phonEND_WORD);
            o.str(cstr.span(&ph_buf));
        } else {
            o.str(cstr.span(&ph_zeros));
            o.str(cstr.span(&ph_buf));
            o.chr(types.phonEND_WORD);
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
                if (!(chars.isDigit09(c) and cstr.len(ph_out) < (types.N_WORD_PHONEMES - 10))) break;

                // speak any remaining decimal fraction digits individually
                const dvalue: i32 = word[n_digits] - '0';
                n_digits += 1;
                _ = lookupNum2(tr, dvalue, 0, 2, &buf1);

                const len = cstr.len(&buf1);
                if (cur + 1 + len + 1 > ph_out.len) break :stop;
                ph_out[cur] = types.phonEND_WORD;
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

    if (ph_out[0] != 0 and ph_out[0] != types.phonSWITCH) {
        var next_char: u21 = 0;
        var p: CP = word + (n_digits + 1);

        p += chars.utf8In(&next_char, p);
        if ((tr.langopts.numbers & types.NUM_NOPAUSE) != 0 and next_char == ' ')
            _ = chars.utf8In(&next_char, p);

        if (!chars.iswalpha(next_char) and thousands_exact == 0) {
            // don't add pause for 100s,  6th, etc.
            if (cur + 2 > ph_out.len) cur = ph_out.len -| 2;
            if (cur + 1 < ph_out.len) {
                ph_out[cur] = types.phonPAUSE_NOLINK;
                ph_out[cur + 1] = 0;
            }
        }
    }

    flags.attrs.found = true;
    g.speak_missing_thousands -= 1;

    if (skipwords != 0)
        translator.dictionary_skipwords = skipwords;
    return 1;
}

/// Translate the number "word" `word1` (preceded by at least two readable
/// characters, e.g. "  123  ").  Phonemes are written to `ph_out`
/// (`ph_out_size` bytes).  Returns 1 if the number was translated, 0 if it
/// should be spoken as individual digits.
///
/// control: bit 0 is for the 'e' variant of numbers (lang=hu)
pub fn translateNumber(tr: *Translator, word1: [*]u8, ph_out: []u8, flags: *types.DictFlags, wtab: [*]types.Word, wtab_remaining: i32, control: i32) i32 {
    if (translator.option_sayas == types.SAYAS_DIGITS1 or wtab[0].flags.individual_digits)
        return 0; // speak digits individually

    if (tr.langopts.numbers != 0)
        return translateNumber1(tr, word1, ph_out, flags, wtab, wtab_remaining, control);
    return 0;
}
