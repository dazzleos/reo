// Ported from eSpeak NG (numbers.c: letter names, accented letters, Roman
// numerals and number translation).
//
// Copyright (C) 2005 to 2015 by Jonathan Duddington
// email: jonsd@users.sourceforge.net
// Copyright (C) 2015-2016, 2020 Reece H. Dunn
// Copyright (C) 2026 contributors to the Zig port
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

//! English-only port of numbers.c.  Language specific code for other
//! languages (hu, ml, the decimal-fraction modes NUM_DFRACTION_*, the
//! thousands variants of M_Variant, the switch to translator3) is omitted.
//!
//! Output buffers which C passes as (pointer, end-pointer) are passed here as
//! (pointer, size) or as slices.  Output is truncated (and zero terminated)
//! rather than overflowing.

const std = @import("std");
const defs = @import("translate_defs.zig");
const st = @import("translate_state.zig");
const util = @import("translate_util.zig");
const dict = @import("dict.zig");

const Translator = st.Translator;
const CP = util.CP;

// ---------------------------------------------------------------------------
// small string helpers (C string semantics on fixed buffers)

/// A bounded, zero terminated string builder (snprintf semantics).
const Out = struct {
    buf: []u8,
    n: usize = 0,

    fn str(self: *Out, s: []const u8) void {
        for (s) |c| self.chr(c);
    }

    fn chr(self: *Out, c: u8) void {
        if (self.n + 1 < self.buf.len) {
            self.buf[self.n] = c;
            self.n += 1;
        }
    }

    fn end(self: *Out) void {
        if (self.buf.len > 0) self.buf[self.n] = 0;
    }
};

/// The zero terminated string at `p`.
fn z(p: CP) []const u8 {
    return p[0..util.strlen(p)];
}

/// strlen of a zero terminated string inside a slice.
fn slen(s: []const u8) usize {
    return std.mem.indexOfScalar(u8, s, 0) orelse s.len;
}

/// strcpy, bounded by dst.len
fn setz(dst: []u8, src: []const u8) void {
    if (dst.len == 0) return;
    const n = @min(src.len, dst.len - 1);
    @memcpy(dst[0..n], src[0..n]);
    dst[n] = 0;
}

/// strcat, bounded by dst.len
fn strcatz(dst: []u8, src: []const u8) void {
    const l = slen(dst);
    if (l >= dst.len) return;
    setz(dst[l..], src);
}

/// sprintf into `buf` (zero terminated); returns a pointer to `buf`.
fn fmtz(buf: []u8, comptime fmt: []const u8, args: anytype) CP {
    const s = std.fmt.bufPrint(buf[0 .. buf.len - 1], fmt, args) catch buf[0..0];
    buf[s.len] = 0;
    return buf.ptr;
}

/// Lookup() into a buffer.
fn lk(tr: *Translator, word: CP, out: []u8) i32 {
    return dict.Lookup(tr, word, out.ptr, out.len);
}

/// p[off], where off may be negative
inline fn at(p: CP, off: isize) u8 {
    if (off >= 0) return p[@intCast(off)];
    return (p - @as(usize, @intCast(-off)))[0];
}

inline fn uw(x: i32) u32 {
    return @bitCast(x);
}

fn ptype(code: u8) i32 {
    if (dict.phtab(code)) |p| return @as(i32, p.type);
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
    0x3b1, 0x259, 0x25b, 0x3b3, 0x3b9, 0x153, 0x3c9,
    0x3c6, 0x283, 0x3c5, 0x292, 0x294, 0x27e, 0x27c,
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

fn LookupLetter2(tr: *Translator, letter: u32, ph_buf: []u8) i32 {
    var single_letter: [10]u8 = @splat(0);

    single_letter[0] = 0;
    single_letter[1] = '_';
    const len = util.utf8_out(letter, single_letter[2..].ptr);
    single_letter[len + 2] = ' ';
    single_letter[len + 3] = 0;

    if (lk(tr, single_letter[1..].ptr, ph_buf) == 0) {
        single_letter[1] = ' ';
        if (lk(tr, single_letter[2..].ptr, ph_buf) == 0)
            _ = dict.TranslateRules(tr, single_letter[2..].ptr, ph_buf.ptr, 20, null, 0, null);
    }
    return ph_buf[0];
}

pub fn LookupAccentedLetter(tr: *Translator, letter: u32, ph_buf: [*]u8, ph_buf_size: usize) void {
    // lookup the character in the accents table
    var accent_data: u32 = 0;
    var accent1: u32 = 0;
    var accent2: u32 = 0;
    var letter2: u32 = 0;
    var ph_letter1: [30]u8 = @splat(0);
    var ph_letter2: [30]u8 = @splat(0);
    var ph_accent1: [30]u8 = @splat(0);
    var ph_accent2: [30]u8 = @splat(0);

    if (letter >= 0xe0 and letter < 0x17f) {
        accent_data = letter_accents_0e0[letter - 0xe0];
    } else if (letter >= 0x250 and letter <= 0x2a8) {
        accent_data = letter_accents_250[letter - 0x250];
    }

    if (accent_data == 0) return;

    var basic_letter: u32 = (accent_data & 0x3f) + 59;
    if (basic_letter < 'a') {
        const ix = basic_letter - 59;
        basic_letter = if (ix < non_ascii_tab.len) non_ascii_tab[ix] else 0;
    }

    if ((accent_data & M_LIGATURE) != 0) {
        letter2 = (accent_data >> 6) & 0x3f;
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

    var out: []u8 = ph_buf[0..ph_buf_size];

    const flags1 = lk(tr, accents_tab[accent1].name.ptr, &ph_accent1);
    if (flags1 == 0) return;
    if (LookupLetter2(tr, basic_letter, &ph_letter1) == 0) return;

    if (accent2 != 0) {
        const flags2 = lk(tr, accents_tab[accent2].name.ptr, &ph_accent2);
        if ((flags2 & defs.FLAG_ACCENT_BEFORE) != 0) {
            setz(out, z(&ph_accent2));
            const used = slen(out);
            out = out[used..];
            ph_accent2[0] = 0;
        }
    }
    if (letter2 != 0) {
        // ligature
        _ = LookupLetter2(tr, letter2, &ph_letter2);
        var o = Out{ .buf = out };
        o.str(z(&ph_accent1));
        o.chr(defs.phonPAUSE_VSHORT);
        o.str(z(&ph_letter1));
        o.chr(defs.phonSTRESS_P);
        o.str(z(&ph_letter2));
        o.str(z(&ph_accent2));
        o.end();
    } else {
        if (accent1 == 0) {
            setz(out, z(&ph_letter1));
        } else if ((flags1 & defs.FLAG_ACCENT_BEFORE) != 0 or (accents_tab[accent1].accent_flags & 1) != 0) {
            var o = Out{ .buf = out };
            o.str(z(&ph_accent1));
            o.chr(defs.phonPAUSE_VSHORT);
            o.chr(defs.phonSTRESS_P);
            o.str(z(&ph_letter1));
            o.end();
        } else {
            var o = Out{ .buf = out };
            o.chr(defs.phonSTRESS_2);
            o.str(z(&ph_letter1));
            o.chr(defs.phonPAUSE_VSHORT);
            o.str(z(&ph_accent1));
            o.chr(defs.phonPAUSE_VSHORT);
            o.end();
        }
    }
}

/// control, bit 0:  not the first letter of a word
pub fn LookupLetter(tr: *Translator, letter: u32, next_byte_in: i32, ph_buf1: [*]u8, ph_buf1_size: usize, control: i32) void {
    var next_byte = next_byte_in;
    var single_letter: [10]u8 = @splat(0);
    var dict_flags: [2]u32 = .{ 0, 0 };
    var ph_buf3: [defs.N_PHONEME_BYTES]u8 = @splat(0);

    ph_buf1[0] = 0;
    const len = util.utf8_out(letter, single_letter[2..].ptr);
    single_letter[len + 2] = ' ';

    if (next_byte == -1) {
        // speaking normal text, not individual characters
        if (dict.Lookup(tr, single_letter[2..].ptr, ph_buf1, ph_buf1_size) != 0) return;

        single_letter[1] = '_';
        if (lk(tr, single_letter[1..].ptr, &ph_buf3) != 0) return; // the character is specified as _* so ignore it when speaking normal text

        // (English only: we are already using English, there is no other translator to try)
        return;
    }

    if (letter <= 32 or util.iswspace(letter)) {
        // lookup space as _#32 etc.
        _ = fmtz(single_letter[1..], "_#{d} ", .{letter});
        _ = dict.Lookup(tr, single_letter[1..].ptr, ph_buf1, ph_buf1_size);
        return;
    }

    if (next_byte != ' ') next_byte = defs.RULE_SPELLING;
    single_letter[3 + len] = @intCast(next_byte); // follow by space-space if the end of the word, or space-31

    single_letter[1] = '_';

    // if the $accent flag is set for this letter, use the accents table (below)
    dict_flags[1] = 0;

    if (lk(tr, single_letter[1..].ptr, &ph_buf3) == 0) {
        single_letter[1] = ' ';
        if (lk(tr, single_letter[2..].ptr, &ph_buf3) == 0)
            _ = dict.TranslateRules(tr, single_letter[2..].ptr, &ph_buf3, ph_buf3.len, null, defs.FLAG_NO_TRACE, null);
    }

    if (ph_buf3[0] == 0) LookupAccentedLetter(tr, letter, &ph_buf3, ph_buf3.len);

    setz(ph_buf1[0..ph_buf1_size], z(&ph_buf3));
    if (ph_buf1[0] == 0 or ph_buf1[0] == defs.phonSWITCH) return;

    dict_flags[0] = 0;
    dict_flags[1] = 0;
    dict.SetWordStress(tr, ph_buf1, &dict_flags[0], -1, control & 1);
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
pub fn IsSuperscript(letter: i32) i32 {
    var ix: usize = 0;
    while (derived_letters[ix] != 0) : (ix += 2) {
        const c: i32 = derived_letters[ix];
        if (c > letter) break;
        if (c == letter) return derived_letters[ix + 1];
    }
    return 0;
}

/// Individual letter names, reduce the stress of some.
pub fn SetSpellingStress(phonemes: [*]u8, control: i32, n_chars: i32) void {
    var n_stress: i32 = 0;
    var prev: u32 = 0;
    var buf: [defs.N_WORD_PHONEMES]u8 = @splat(0);

    var ix: usize = 0;
    while (phonemes[ix] != 0 and ix < buf.len - 1) : (ix += 1) {
        const c = phonemes[ix];
        if (c == defs.phonSTRESS_P and prev != defs.phonSWITCH) n_stress += 1;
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
        if (c == defs.phonSTRESS_P and n_chars > 1 and prev != defs.phonSWITCH) {
            count += 1;

            if (count != n_stress) {
                if ((@rem(count, 3) != 0) or (count == n_stress - 1))
                    c = defs.phonSTRESS_3; // reduce to secondary stress
            }
        } else if (c == 0xff) {
            if (control < 2 or i == 0) continue; // don't insert pauses

            if ((@rem(count, 3) == 0) or control > 2) {
                c = defs.phonPAUSE_NOLINK; // pause following a primary stress
            } else {
                c = defs.phonPAUSE_VSHORT;
            }
        }
        phonemes[out] = @intCast(c);
        prev = c;
        out += 1;
    }
    if (control >= 2) {
        phonemes[out] = defs.phonPAUSE_NOLINK;
        out += 1;
    }
    phonemes[out] = 0;
}

// ---------------------------------------------------------------------------
// Numbers

// English number options (the values set for en in translate.zig).
const thousands_sep = ',';
const decimal_sep = '.';
const min_roman = 2;
const max_roman = 49;

var n_digit_lookup: i32 = 0;
/// pronunciation of the last 1 or 2 digits found by LookupDictList (the C
/// code points `digit_lookup` at a stack buffer in TranslateNumber_1)
var digit_lookup_buf: [defs.N_PHONEME_BYTES]u8 = @splat(0);
var speak_missing_thousands: i32 = 0;

var ph_ordinal2: [12]u8 = @splat(0);
var ph_ordinal2x: [12]u8 = @splat(0);

const roman_numbers = "ixcmvld";
const roman_values = [_]i32{ 1, 10, 100, 1000, 5, 50, 500 };

/// Speak a word consisting of Roman numerals as a number.
/// `word` must have two readable characters before it.
/// Returns 1 if it was translated, in which case `ph_out` holds the phonemes.
pub fn TranslateRoman(tr: *Translator, word: [*]u8, ph_out: [*]u8, ph_out_size: usize, wtab: [*]defs.WordTab, wtab_remaining: i32) i32 {
    var acc: i32 = 0;
    var prev: i32 = 0;
    var subtract: i32 = 0x7fff;
    var repeat: i32 = 0;
    var flags: [2]u32 = .{ 0, 0 };
    var ph_roman: [30]u8 = @splat(0);
    var number_chars: [defs.N_WORD_BYTES + 3]u8 = @splat(' ');

    ph_out[0] = 0;

    if (util.IsDigit09(at(word, -2)))
        return 0; // not '2xx'

    if (word[1] == ' ') return 0; // only one letter, don't speak as a Roman Number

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

    if (util.IsDigit09(w[0])) return 0; // e.g. 'xx2'

    acc += prev;
    if (acc < min_roman) return 0;

    if (acc > max_roman) return 0;

    _ = lk(tr, "_roman", &ph_roman); // precede by "roman" if _rom is defined in *_list
    setz(ph_out[0..ph_out_size], z(&ph_roman));
    const p_off = slen(&ph_roman);

    // three leading spaces so that the characters before the number can be inspected.
    _ = fmtz(number_chars[0..], "   {d}     ", .{acc});

    if (w[0] == '.') {
        // dot has not been removed.  This implies that there was no space after it
        return 0;
    }

    tr.prev_dict_flags[0] = 0;
    tr.prev_dict_flags[1] = 0;
    _ = TranslateNumber(tr, number_chars[3..].ptr, ph_out + p_off, ph_out_size -| p_off, &flags, wtab, wtab_remaining);

    return 1;
}

/// thousands_exact:  bit 0  no hundreds,tens,or units,  bit 1  ordinal number
fn LookupThousands(tr: *Translator, value: i32, thousandplex: i32, thousands_exact: i32, ph_out: []u8) i32 {
    var found = false;
    var found_value = false;
    var string: [26]u8 = @splat(0);
    var ph_of: [12]u8 = @splat(0);
    var ph_thousands: [defs.N_PHONEME_BYTES]u8 = @splat(0);
    var ph_buf: [defs.N_PHONEME_BYTES]u8 = @splat(0);

    // first look for a match with the exact value of thousands
    if (value > 0) {
        if ((thousands_exact & 1) != 0) {
            if ((thousands_exact & 2) != 0) {
                // ordinal number
                found_value = lk(tr, fmtz(&string, "_{d}M{d}o", .{ value, thousandplex }), &ph_thousands) != 0;
            }
            if (!found_value) {
                // is there a different pronunciation if there are no hundreds,tens,or units ? (LANG=ta)
                found_value = lk(tr, fmtz(&string, "_{d}M{d}x", .{ value, thousandplex }), &ph_thousands) != 0;
            }
        }
        if (!found_value) {
            found_value = lk(tr, fmtz(&string, "_{d}M{d}", .{ value, thousandplex }), &ph_thousands) != 0;
        }
    }

    if (!found_value) {
        if (@rem(value, 100) >= 20) _ = lk(tr, "_0of", &ph_of);

        if ((thousands_exact & 1) != 0) {
            if ((thousands_exact & 2) != 0) {
                // ordinal number
                found = lk(tr, fmtz(&string, "_0M{d}o", .{thousandplex}), &ph_thousands) != 0;
            }
            if (!found) {
                // is there a different pronunciation if there are no hundreds,tens,or units ?
                found = lk(tr, fmtz(&string, "_0M{d}x", .{thousandplex}), &ph_thousands) != 0;
            }
        }
        if (!found) {
            if (lk(tr, fmtz(&string, "_0M{d}", .{thousandplex}), &ph_thousands) == 0) {
                if (thousandplex > 3) {
                    if (lk(tr, fmtz(&string, "_0M{d}", .{thousandplex - 1}), &ph_buf) == 0) {
                        // say "millions" if this name is not available and neither is the next lower
                        _ = lk(tr, "_0M2", &ph_thousands);
                        speak_missing_thousands = 3;
                    }
                }
                if (ph_thousands[0] == 0) {
                    // repeat "thousand" if higher order names are not available
                    found_value = lk(tr, fmtz(&string, "_{d}M1", .{value}), &ph_thousands) != 0;
                    if (!found_value) _ = lk(tr, "_0M1", &ph_thousands);
                    speak_missing_thousands = 2;
                }
            }
        }
    }
    var o = Out{ .buf = ph_out };
    o.str(z(&ph_of));
    o.str(z(&ph_thousands));
    o.end();

    return if (found_value) 1 else 0;
}

/// Lookup a 2 digit number
/// control bit 0: ordinal number
/// control bit 1: final tens and units (not number of thousands)
/// control bit 2: tens and units only, no higher digits
fn LookupNum2(tr: *Translator, value: i32, control: i32, ph_out: []u8) void {
    const units = @rem(value, 10);
    const tens = @divTrunc(value, 10);

    var found = false;
    var found_ordinal = false;
    var string: [14]u8 = @splat(0); // for looking up entries in *_list
    var ph_ordinal: [20]u8 = @splat(0);
    var ph_tens: [50]u8 = @splat(0);
    var ph_digits: [50]u8 = @splat(0);

    const is_ordinal = (control & 1) != 0;

    if ((control & 2) != 0 and n_digit_lookup == 2) {
        // pronunciation of the final 2 digits has already been found
        setz(ph_out, z(&digit_lookup_buf));
        return;
    }

    if (digit_lookup_buf[0] == 0) {
        // is there a special pronunciation for this 2-digit number
        if (is_ordinal) {
            setz(&ph_ordinal, z(&ph_ordinal2));

            if ((control & 4) != 0) {
                found = lk(tr, fmtz(&string, "_{d}ox", .{value}), &ph_digits) != 0; // LANG=hu, special word for 1. 2. when there are no higher digits
                if (found) {
                    if (ph_ordinal2x[0] != 0)
                        setz(&ph_ordinal, z(&ph_ordinal2x)); // alternate pronunciation (lang=an)
                }
            }
            if (!found) {
                found = lk(tr, fmtz(&string, "_{d}o", .{value}), &ph_digits) != 0;
            }
            found_ordinal = found;
        }

        if (!found) {
            if ((control & 2) == 0) {
                // followed by hundreds or thousands etc
                found = lk(tr, fmtz(&string, "_{d}a", .{value}), &ph_digits) != 0;
            }

            if (!found) {
                found = lk(tr, fmtz(&string, "_{d}", .{value}), &ph_digits) != 0;
            }
        }
    }

    // no, speak as tens+units

    if (found) {
        ph_tens[0] = 0;
    } else {
        if (is_ordinal) {
            if (lk(tr, fmtz(&string, "_{d}Xo", .{tens}), &ph_tens) != 0)
                found_ordinal = true;
        }
        if (!found_ordinal) {
            _ = lk(tr, fmtz(&string, "_{d}X", .{tens}), &ph_tens);
        }

        ph_digits[0] = 0;
        if (units > 0) {
            found = false;

            if ((control & 2) != 0 and digit_lookup_buf[0] != 0) {
                // we have an entry for this digit (possibly together with the next word)
                setz(&ph_digits, z(&digit_lookup_buf));
                found_ordinal = true;
                ph_ordinal[0] = 0;
            } else {
                if (is_ordinal) {
                    found = lk(tr, fmtz(&string, "_{d}o", .{units}), &ph_digits) != 0;
                    if (found) found_ordinal = true;
                }
                if (!found and (control & 2) == 0) {
                    // followed by hundreds or thousands (or tens)
                    found = lk(tr, fmtz(&string, "_{d}a", .{units}), &ph_digits) != 0;
                }
                if (!found) {
                    _ = lk(tr, fmtz(&string, "_{d}", .{units}), &ph_digits);
                }
            }
        }
    }

    if (is_ordinal and !found_ordinal and ph_ordinal[0] == 0) {
        if (value >= 20 and @rem(value, 10) == 0)
            _ = lk(tr, "_ord20", &ph_ordinal);
        if (ph_ordinal[0] == 0)
            _ = lk(tr, "_ord", &ph_ordinal);
    }

    var o = Out{ .buf = ph_out };
    o.str(z(&ph_tens));
    o.str(z(&ph_digits));
    o.str(z(&ph_ordinal));
    o.end();
}

/// Translate a 3 digit number
///  control  bit 0,  previous thousands
///           bit 1,  ordinal number
fn LookupNum3(tr: *Translator, value: i32, ph_out: []u8, suppress_null_in: bool, thousandplex: i32, control_in: i32) void {
    var suppress_null = suppress_null_in;
    var control = control_in;
    var hundreds = @divTrunc(value, 100);
    const tensunits = @rem(value, 100);
    const ordinal = control & 2;
    var string: [14]u8 = @splat(0); // for looking up entries in **_list
    var buf1: [100]u8 = @splat(0);
    var buf2: [100]u8 = @splat(0);
    var ph_100: [defs.N_PHONEME_BYTES]u8 = @splat(0);
    var ph_10T: [defs.N_PHONEME_BYTES]u8 = @splat(0);
    var ph_digits: [50]u8 = @splat(0);
    var ph_thousands: [211]u8 = @splat(0);
    var ph_hundred_and: [12]u8 = @splat(0);

    if (hundreds > 0) {
        var found = false;
        if (ordinal != 0 and tensunits == 0) {
            // ordinal number, with no tens or units
            found = lk(tr, "_0Co", &ph_100) != 0;
        }
        if (!found) {
            if (tensunits == 0) {
                // special form for exact hundreds?
                found = lk(tr, "_0C0", &ph_100) != 0;
            }
            if (!found)
                _ = lk(tr, "_0C", &ph_100);
        }

        // numbers such as 1984 are spoken as years: nineteen-eighty-four
        if (hundreds >= 10 and hundreds != 19) {
            ph_digits[0] = 0;

            var exact: i32 = 0;
            if (@rem(value, 1000) == 0) exact = 1;

            const tplex = thousandplex + 1;

            if (LookupThousands(tr, @divTrunc(hundreds, 10), tplex, exact | ordinal, &ph_10T) == 0) {
                LookupNum2(tr, @divTrunc(hundreds, 10), 0, &ph_digits);
            }

            var o = Out{ .buf = &ph_thousands };
            o.str(z(&ph_digits));
            o.chr(defs.phonEND_WORD);
            o.str(z(&ph_10T));
            o.chr(defs.phonEND_WORD);
            o.end();

            hundreds = @rem(hundreds, 10);
            if (hundreds == 0)
                ph_100[0] = 0;
            suppress_null = true;
            control |= 1;
        }

        ph_digits[0] = 0;

        if (hundreds > 0) {
            suppress_null = true;

            found = false;
            if (ordinal != 0 and tensunits == 0) {
                // ordinal number
                found = lk(tr, fmtz(&string, "_{d}Co", .{hundreds}), &ph_digits) != 0;
            }

            if (!found and tensunits == 0) {
                // is there a special pronunciation for exactly n00 ?
                found = lk(tr, fmtz(&string, "_{d}C0", .{hundreds}), &ph_digits) != 0;
            }

            if (!found) {
                found = lk(tr, fmtz(&string, "_{d}C", .{hundreds}), &ph_digits) != 0; // is there a specific pronunciation for n-hundred ?
            }

            if (found) {
                ph_100[0] = 0;
            } else {
                LookupNum2(tr, hundreds, 0, &ph_digits);
            }
        }

        var o = Out{ .buf = &buf1 };
        o.str(z(&ph_thousands));
        o.str(z(&ph_digits));
        o.str(z(&ph_100));
        o.end();
    }

    ph_hundred_and[0] = 0;
    if (tensunits > 0 and (value > 100 or ((control & 1) != 0 and thousandplex == 0)))
        _ = lk(tr, "_0and", &ph_hundred_and);

    buf2[0] = 0;

    if (tensunits != 0 or !suppress_null) {
        var x: i32 = 0;
        if (thousandplex == 0) {
            x = 2; // allow "eins" for 1 rather than "ein"
            if (ordinal != 0)
                x = 3; // ordinal number
            if (value < 100 and (control & 1) == 0)
                x |= 4; // tens and units only, no higher digits
        }

        LookupNum2(tr, tensunits, x, &buf2);
    } else {
        if (ph_ordinal2[0] != 0) {
            const ix = slen(&buf1);
            if (ix > 0 and buf1[ix - 1] == defs.phonPAUSE_SHORT)
                buf1[ix - 1] = 0; // remove pause before adding ordinal suffix
            setz(&buf2, z(&ph_ordinal2));
        }
    }

    var o = Out{ .buf = ph_out };
    o.str(z(&buf1));
    o.str(z(&ph_hundred_and));
    o.chr(defs.phonEND_WORD);
    o.str(z(&buf2));
    o.end();
}

/// Is this a group of 3 digits which looks like a thousands group?
fn CheckThousandsGroup(word: CP) bool {
    var ix: usize = 0;
    while (ix < 3) : (ix += 1) {
        if (!util.IsDigit09(word[ix])) return false;
    }

    if (util.IsDigit09(word[3]) or util.IsDigit09(at(word, -1)))
        return false;

    return true;
}

/// Number translation with various options
/// the "word" may be up to 4 digits
/// "words" of 3 digits may be preceded by another number "word" for thousands or millions
fn TranslateNumber_1(tr: *Translator, word: [*]u8, ph_out_in: []u8, flags: *[2]u32, wtab: [*]defs.WordTab, wtab_remaining: i32) i32 {
    const ph_out = ph_out_in;
    var n_digits: usize = 0;
    var suppress_null = false;
    var decimal_point = false;
    var thousandplex: i32 = 0;
    var thousands_exact: i32 = 1;
    var prev_thousands: i32 = 0;
    var ordinal: i32 = 0;
    var skipwords: i32 = 0;
    var string: [32]u8 = @splat(0); // for looking up entries in **_list
    var buf1: [100]u8 = @splat(0);
    var ph_append: [50]u8 = @splat(0);
    var ph_buf: [200]u8 = @splat(0);
    var ph_zeros: [50]u8 = @splat(0);
    var suffix: [30]u8 = @splat(0); // string[] must be long enough for sizeof(suffix)+2

    flags[0] = 0;
    n_digit_lookup = 0;
    digit_lookup_buf[0] = 0;

    while (util.IsDigit09(word[n_digits])) n_digits += 1;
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

    // is there a previous thousands part (as a previous "word") ?
    if (n_digits == 3 and at(word, -2) == thousands_sep and util.IsDigit09(at(word, -3))) {
        prev_thousands = 1;
    }
    if (prev_thousands == 0)
        speak_missing_thousands = 0;

    ph_ordinal2[0] = 0;
    ph_zeros[0] = 0;

    if (word[n_digits] == '.' and !util.IsDigit09(word[n_digits + 1]) and !util.IsDigit09(word[n_digits + 2]) and (wtab_remaining <= 1 or (wtab[1].flags & defs.FLAG_NOSPACE) == 0)) {
        // remove dot unless followed by another number
        word[n_digits] = 0;
    }

    {
        // look for an ordinal number suffix after the number
        var ix = n_digits + 1;
        var sn: usize = 0;
        if ((wtab[0].flags & defs.FLAG_HYPHEN_AFTER) != 0) {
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

        const sfx = z(&suffix);
        if (sfx.len != 0 and !util.IsDigit09(suffix[0])) { // not _#9 (tab)
            if (lk(tr, fmtz(&string, "_#{s}", .{sfx}), &ph_ordinal2) != 0) {
                // this is an ordinal suffix
                ordinal = 2;
                flags[0] |= defs.FLAG_SKIPWORDS;
                skipwords = 1;
                _ = lk(tr, fmtz(&string, "_x#{s}", .{sfx}), &ph_ordinal2x); // is there an alternate pronunciation?
            }
        }
    }

    if ((wtab[0].flags & defs.FLAG_ORDINAL) != 0)
        ordinal = 2;

    if (word[0] == '0' and prev_thousands == 0 and word[1] != ' ' and word[1] != decimal_sep) {
        if (n_digits == 2 and word[3] == ':' and util.IsDigit09(word[5]) and util.isSpaceAscii(word[7])) {
            // looks like a time 02:30, omit the leading zero
        } else {
            if (n_digits > 3) {
                flags[0] &= ~@as(u32, defs.FLAG_SKIPWORDS);
                return 0; // long number string with leading zero, speak as individual digits
            }

            // speak leading zeros
            var ix: usize = 0;
            while (word[ix] == '0' and ix + 1 < n_digits) : (ix += 1) {
                const l = slen(&ph_zeros);
                _ = lk(tr, "_0", ph_zeros[l..]);
            }
        }
    }

    const thousands_inc: usize = if (word[n_digits] == thousands_sep) 2 else 0;

    if (thousands_inc > 0) {
        // if the following "words" are three-digit groups, count them and add
        // a "thousand"/"million" suffix to this one
        var digix = n_digits + thousands_inc;

        while (thousandplex + 1 < wtab_remaining and (wtab[@intCast(thousandplex + 1)].flags & defs.FLAG_MULTIPLE_SPACES) == 0 and CheckThousandsGroup(word + digix)) {
            var ix: usize = 0;
            while (ix < 3) : (ix += 1) {
                if (word[digix + ix] != '0') {
                    thousands_exact = 0;
                    break;
                }
            }

            thousandplex += 1;
            digix += 3;
            if (word[digix] == thousands_sep) {
                digix += thousands_inc;
            } else break;
        }
    }

    if (value == 0 and prev_thousands != 0)
        suppress_null = true;

    if (word[n_digits] == decimal_sep and util.IsDigit09(word[n_digits + 1])) {
        // this "word" ends with a decimal point
        _ = lk(tr, "_dpt", &ph_append);
        decimal_point = true;
    } else if (!suppress_null) {
        if (thousands_inc > 0) {
            if (thousandplex > 0) {
                if (LookupThousands(tr, value, thousandplex, thousands_exact, &ph_append) != 0) {
                    // found an exact match for N thousand
                    value = 0;
                    suppress_null = true;
                }
            }
        }
    } else if (speak_missing_thousands == 1) {
        // speak this thousandplex if there was no word for the previous thousandplex
        if (lk(tr, fmtz(&string, "_0M{d}", .{thousandplex + 1}), &buf1) == 0) {
            _ = lk(tr, fmtz(&string, "_0M{d}", .{thousandplex}), &ph_append);
        }
    }

    if (ph_append[0] == 0 and word[n_digits] == '.' and thousandplex == 0)
        _ = lk(tr, "_.", &ph_append);

    if (thousandplex == 0) {
        // look for combinations of the number with the next word
        var p: [*]u8 = word;
        while (util.IsDigit09(p[1])) p += 1; // just use the last digit
        if (util.IsDigit09(at(p, -1))) {
            var p2: CP = p - 1;
            if (dict.LookupDictList(tr, &p2, &digit_lookup_buf, flags, defs.FLAG_SUFX, wtab, wtab_remaining) != 0) // lookup 2 digits
                n_digit_lookup = 2;
        }

        if (digit_lookup_buf[0] == 0 and p[0] != '0') {
            // not found, lookup only the last digit (?? but not if dot-ordinal has been found)
            var p3: CP = p;
            if (dict.LookupDictList(tr, &p3, &digit_lookup_buf, flags, defs.FLAG_SUFX, wtab, wtab_remaining) != 0) // don't match '0', or entries with $only
                n_digit_lookup = 1;
        }

        if (prev_thousands == 0) {
            if (!decimal_point and ordinal == 0) {
                // Look for special pronunciation for this number in isolation (LANG=kl)
                if (dict.Lookup(tr, fmtz(&string, "_{d}n", .{value}), ph_out.ptr, ph_out.len) != 0)
                    return 1;
            }
        }
    }

    LookupNum3(tr, value, &ph_buf, suppress_null, thousandplex, prev_thousands | ordinal);
    var cur: usize = 0; // ph_cur - ph_out
    {
        var o = Out{ .buf = ph_out };
        o.str(z(&ph_zeros));
        o.str(z(&ph_buf));
        o.chr(defs.phonEND_WORD);
        o.str(z(&ph_append));
        o.end();
        cur = o.n;
    }

    // English speaks decimal fractions as individual digits
    stop: {
        while (decimal_point) {
            n_digits += 1;

            var c: u8 = 0;
            while (true) {
                c = word[n_digits];
                if (!(util.IsDigit09(c) and slen(ph_out) < (defs.N_WORD_PHONEMES - 10))) break;

                // speak any remaining decimal fraction digits individually
                const dvalue: i32 = word[n_digits] - '0';
                n_digits += 1;
                LookupNum2(tr, dvalue, 2, &buf1);

                const len = slen(&buf1);
                if (cur + 1 + len + 1 > ph_out.len) break :stop;
                ph_out[cur] = defs.phonEND_WORD;
                setz(ph_out[cur + 1 ..], z(&buf1));
                cur += 1 + len;
            }

            // something after the decimal part ?
            if (lk(tr, "_dpt2", &buf1) != 0) {
                const len = slen(&buf1);
                if (cur + len + 1 > ph_out.len) break :stop;
                setz(ph_out[cur..], z(&buf1));
                cur += len;
            }

            if (c == decimal_sep and util.IsDigit09(word[n_digits + 1])) {
                _ = lk(tr, "_dpt", &buf1);
                const len = slen(&buf1);
                if (cur + len + 1 > ph_out.len) break :stop;
                setz(ph_out[cur..], z(&buf1));
                cur += len;
            } else decimal_point = false;
        }
    }

    if (ph_out[0] != 0 and ph_out[0] != defs.phonSWITCH) {
        var next_char: i32 = 0;
        const p: CP = word + (n_digits + 1);

        _ = util.utf8_in(&next_char, p);

        if (!util.iswalpha(uw(next_char)) and thousands_exact == 0) {
            // don't add pause for 100s,  6th, etc.
            if (cur + 2 > ph_out.len) cur = ph_out.len -| 2;
            if (cur + 1 < ph_out.len) {
                ph_out[cur] = defs.phonPAUSE_NOLINK;
                ph_out[cur + 1] = 0;
            }
        }
    }

    flags[0] |= defs.FLAG_FOUND;
    speak_missing_thousands -= 1;

    if (skipwords != 0)
        st.dictionary_skipwords = skipwords;
    return 1;
}

/// Translate the number "word" `word1` (preceded by at least two readable
/// characters, e.g. "  123  ").  Phonemes are written to `ph_out`
/// (`ph_out_size` bytes).  Returns 1 if the number was translated, 0 if it
/// should be spoken as individual digits.
pub fn TranslateNumber(tr: *Translator, word1: [*]u8, ph_out: [*]u8, ph_out_size: usize, flags: *[2]u32, wtab: [*]defs.WordTab, wtab_remaining: i32) i32 {
    if (st.option_sayas == defs.SAYAS_DIGITS1 or (wtab[0].flags & defs.FLAG_INDIVIDUAL_DIGITS) != 0)
        return 0; // speak digits individually

    return TranslateNumber_1(tr, word1, ph_out[0..ph_out_size], flags, wtab, wtab_remaining);
}
