// Ported from eSpeak NG (readclause.c: ReadClause, clause_type_from_codepoint,
// AnnouncePunctuation; encoding.c: UTF-8 text decoder).
//
// Copyright (C) 2005 to 2015 by Jonathan Duddington
// email: jonsd@users.sourceforge.net
// Copyright (C) 2015-2017 Reece H. Dunn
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

//! Reads plain UTF-8 text and splits it into clauses.
//!
//! Differences from the C code (this port is en-us, plain text only):
//!  * only UTF-8 input (no 8-bit code pages, UCS-2 or wchar_t input);
//!  * no SSML, `<sub>`/`<audio>`, embedded commands (`\001` ...), sound icons,
//!    phoneme-input mode, skip_characters/end_character_position, or
//!    espeakSILENCE;
//!  * the voice-change result is dropped (always empty);
//!  * the "speed up" embedded commands around repeated punctuation names are
//!    not generated;
//!  * a punctuation/symbol name missing from the dictionary is never retried
//!    in a second (English) translator, as the only translator is English.
//!
//! The text decoder, like the C one, treats the terminating NUL of the input
//! as a character (the string length passed to the decoder includes it).

const std = @import("std");
const defs = @import("translate_defs.zig");
const st = @import("translate_state.zig");
const util = @import("translate_util.zig");
const dict = @import("dict.zig");

const Translator = st.Translator;
const CP = util.CP;
const L = defs.L;

const N_PUNCTLIST = 60;

// A character's or symbol's spoken name: dictionary phonemes (up to N_PHONEME_BYTES),
// decoded into mnemonics (at most 4 characters each), then wrapped in brackets.
const N_DECODED_PHONEMES = defs.N_PHONEME_BYTES * 4 + 4;
pub const N_CHARNAME_BUF = N_DECODED_PHONEMES + 40;

// clause constants as i32 (the values in translate_defs.zig are comptime ints)
const C_PERIOD: i32 = defs.CLAUSE_PERIOD;
const C_NONE: i32 = defs.CLAUSE_NONE;
const C_QUESTION: i32 = defs.CLAUSE_QUESTION;
const C_EXCLAMATION: i32 = defs.CLAUSE_EXCLAMATION;
const C_OPT_SPACE: i32 = defs.CLAUSE_OPTIONAL_SPACE_AFTER;
const C_INTONATION_TYPE: i32 = defs.CLAUSE_INTONATION_TYPE;

// ---------------------------------------------------------------------------
// reader state

/// the text being read, including its terminating NUL
var text: []const u8 = "";
var text_pos: usize = 0;

var ungot_char: i32 = 0;
var ungot_char2: i32 = 0;

/// number of characters read so far (starts at -1, as in InitText2())
pub var count_characters: i32 = -1;
/// value of count_characters at the start of the current clause (set by the caller)
pub var clause_start_char: i32 = 0;

/// punctuation characters to be spoken when option_punctuation == 2 (0 terminated)
pub var option_punctlist: [N_PUNCTLIST]u32 = @splat(0);

/// Start reading a new text (text_decoder_decode_string with length -1, UTF-8).
pub fn SetText(string: [:0]const u8) void {
    text = @as([*]const u8, string.ptr)[0 .. string.len + 1];
    text_pos = 0;
}

/// Reset the reader before a new text (the relevant part of InitText2()).
pub fn InitText2() void {
    ungot_char = 0;
    ungot_char2 = 0;
    count_characters = -1;
}

const Decoded = struct { c: u32, next: usize };

/// string_decoder_getc_utf_8
fn decodeAt(pos: usize) Decoded {
    const end = text.len;
    var p = pos;
    const c: u8 = text[p];
    p += 1;
    var n_tail: usize = 0;
    switch (c & 0xF0) {
        0x80...0xB0 => return .{ .c = 0xFFFD, .next = p }, // tail byte, invalid in isolation
        0xC0...0xD0 => n_tail = 1,
        0xE0 => n_tail = 2,
        0xF0 => n_tail = 3,
        else => return .{ .c = c, .next = p },
    }
    if (p + n_tail > end) return .{ .c = 0xFFFD, .next = end };
    var ret: u32 = if (n_tail == 1) (c & 0x1F) else (c & 0x0F);
    var i: usize = 0;
    while (i < n_tail) : (i += 1) {
        const t = text[p];
        if ((t & 0xC0) != 0x80) return .{ .c = 0xFFFD, .next = p };
        ret = (ret << 6) + (t & 0x3F);
        p += 1;
    }
    if (n_tail == 2 and ret == 0xFFFD) return .{ .c = 0x1A, .next = p }; // fix the "I umlaut a half" bug
    if (n_tail == 3 and ret > 0x10FFFF) return .{ .c = 0xFFFD, .next = p };
    return .{ .c = ret, .next = p };
}

fn text_decoder_eof() bool {
    return text_pos >= text.len;
}

fn text_decoder_getc() i32 {
    if (text_pos >= text.len) return 0;
    const d = decodeAt(text_pos);
    text_pos = d.next;
    return @intCast(d.c);
}

fn text_decoder_peekc() i32 {
    if (text_pos >= text.len) return 0;
    return @intCast(decodeAt(text_pos).c);
}

pub fn Eof() bool {
    if (ungot_char != 0) return false;
    return text_decoder_eof();
}

fn GetC() i32 {
    const c1 = ungot_char;
    if (c1 != 0) {
        ungot_char = 0;
        return c1;
    }
    count_characters += 1;
    return text_decoder_getc();
}

fn UngetC(c: i32) void {
    ungot_char = c;
}

// ---------------------------------------------------------------------------
// character classification helpers (ucd-tools / libc wide char functions)

inline fn u(c: i32) u32 {
    return @intCast(c);
}

/// iswalnum(): alphabetic (see util.iswalpha) or a decimal digit 0-9.
/// Gap: other-script decimal digits (e.g. Arabic-Indic) are not alphanumeric here.
pub fn iswalnum(c: u32) bool {
    return util.iswalpha(c) or util.iswdigit(c);
}

/// iswpunct(): graphic, non-alphanumeric characters.  Exact for ASCII and
/// Latin-1; for higher code points only the General Punctuation, currency,
/// arrows/math/technical/box/dingbat symbols, CJK punctuation, small-form and
/// full-width punctuation blocks are recognised.  Only used when the
/// "speak punctuation" option is set.
pub fn iswpunct(c: u32) bool {
    if (c < 0x80) return c > 0x20 and c < 0x7f and !util.isAlphaAscii(@intCast(c)) and !(c >= '0' and c <= '9');
    if (c < 0xa1) return false;
    if (c < 0x100) return !util.iswalpha(c);
    if (util.iswalpha(c)) return false;
    return (c >= 0x2010 and c <= 0x2027) or (c >= 0x2030 and c <= 0x205e) or
        (c >= 0x20a0 and c <= 0x20bf) or (c >= 0x2190 and c <= 0x23ff) or
        (c >= 0x2500 and c <= 0x27bf) or (c >= 0x3001 and c <= 0x303f) or
        (c >= 0xfe30 and c <= 0xfe6f) or (c >= 0xff01 and c <= 0xff0f) or
        (c >= 0xff1a and c <= 0xff20) or (c >= 0xff3b and c <= 0xff40) or
        (c >= 0xff5b and c <= 0xff65);
}

fn IsRomanU(c: i32) bool {
    return c == 'I' or c == 'V' or c == 'X' or c == 'L';
}

/// Clause type of a punctuation code point (the eSpeak NG properties that
/// ucd-tools assigns, mapped to CLAUSE_* values), or CLAUSE_NONE.
pub fn clause_type_from_codepoint(c: u32) i32 {
    switch (c) {
        // FULL_STOP
        '.', 0x06d4, 0x0701, 0x0704, 0x1362, 0x166e, 0x1803, 0x1809, 0x2488...0x249b, 0x2cf9, 0x2cfe, 0x2e33, 0x2e3c, 0xa4ff, 0xa60e, 0xa6f3, 0xfe12, 0xfe52, 0xff61, 0x16af5, 0x1bc9f, 0x1da88, 0x1f100, 0xe002e => return defs.CLAUSE_PERIOD,
        // FULL_STOP | OPTIONAL_SPACE_AFTER
        0x0589, 0x0964, 0x0df4, 0x0f0d, 0x3002, 0xff0e => return defs.CLAUSE_PERIOD | defs.CLAUSE_OPTIONAL_SPACE_AFTER,
        // QUESTION_MARK
        '?', 0x037e, 0x061f, 0x0709, 0x1367, 0x1945, 0x2047, 0x2cfa...0x2cfb, 0x2753...0x2754, 0xa60f, 0xa6f7, 0xfe16, 0xfe56, 0x11143, 0x1e95f, 0xe003f => return defs.CLAUSE_QUESTION,
        0xff1f => return defs.CLAUSE_QUESTION | defs.CLAUSE_OPTIONAL_SPACE_AFTER,
        0x055e => return defs.CLAUSE_QUESTION | defs.CLAUSE_PUNCTUATION_IN_WORD,
        // EXCLAMATION_MARK
        '!', 0x0703, 0x07f9, 0x1944, 0x203c, 0x2755, 0x2757, 0x2762, 0x2763, 0xfe15, 0xfe57, 0x1e95e, 0xe0021 => return defs.CLAUSE_EXCLAMATION,
        0xff01 => return defs.CLAUSE_EXCLAMATION | defs.CLAUSE_OPTIONAL_SPACE_AFTER,
        0x055b...0x055c => return defs.CLAUSE_EXCLAMATION | defs.CLAUSE_PUNCTUATION_IN_WORD,
        // COMMA
        ',', 0x055d, 0x060c, 0x0702, 0x07f8, 0x0f14, 0x1363, 0x1802, 0x1808, 0x2e32, 0x2e34, 0x2e41, 0xa4fe, 0xa60d, 0xa6f5, 0xfe10...0xfe11, 0xfe50...0xfe51, 0xff64, 0x1144d, 0x1da87, 0x1f101...0x1f10a, 0xe002c => return defs.CLAUSE_COMMA,
        0x3001, 0xff0c => return defs.CLAUSE_COMMA | defs.CLAUSE_OPTIONAL_SPACE_AFTER,
        // COLON
        ':', 0x0706...0x0707, 0x1365...0x1366, 0x1804, 0x2982, 0xa6f4, 0xfe13, 0xfe55, 0x12471...0x12472, 0x1da8a, 0xe003a => return defs.CLAUSE_COLON,
        0xff1a => return defs.CLAUSE_COLON | defs.CLAUSE_OPTIONAL_SPACE_AFTER,
        // SEMI_COLON and EXTENDED_DASH
        ';', 0x0387, 0x061b, 0x0708, 0x1364, 0x204f, 0x2e35, 0xa6f6, 0xfe14, 0xfe54, 0x1da89, 0xe003b, 0x2013...0x2014, 0x2e3a...0x2e3b, 0xfe31...0xfe32 => return defs.CLAUSE_SEMICOLON,
        // SEMI_COLON | OPTIONAL_SPACE_AFTER, and the inverted ? and ! (U+00BF, U+00A1)
        0xff1b, 0x00bf, 0x00a1 => return defs.CLAUSE_SEMICOLON | defs.CLAUSE_OPTIONAL_SPACE_AFTER,
        // ELLIPSIS
        0x0eaf, 0x1801, 0x2026, 0xfe19, 0x22ee...0x22f1 => return defs.CLAUSE_SEMICOLON | defs.CLAUSE_SPEAK_PUNCTUATION_NAME | defs.CLAUSE_OPTIONAL_SPACE_AFTER,
        // PARAGRAPH_SEPARATOR (including category Zp, U+2029)
        0x0700, 0x0965, 0x0f0e, 0x10fb, 0x1368, 0x2029 => return defs.CLAUSE_PARAGRAPH,
        else => return defs.CLAUSE_NONE,
    }
}

// ---------------------------------------------------------------------------
// small buffer helpers

fn appendBytes(dst: []u8, len: *usize, s: []const u8) void {
    for (s) |ch| {
        if (len.* >= dst.len) return;
        dst[len.*] = ch;
        len.* += 1;
    }
}

fn appendInt(dst: []u8, len: *usize, v: u32) void {
    var tmp: [10]u8 = undefined;
    var n: usize = 0;
    var x = v;
    if (x == 0) {
        tmp[0] = '0';
        n = 1;
    } else {
        while (x > 0) : (x /= 10) {
            tmp[n] = '0' + @as(u8, @intCast(x % 10));
            n += 1;
        }
    }
    while (n > 0) {
        n -= 1;
        appendBytes(dst, len, tmp[n..][0..1]);
    }
}

fn TerminateBufWithSpaceAndZero(buf: []u8, index: usize, unget: ?*const i32) void {
    buf[index] = ' ';
    buf[index + 1] = 0;
    if (unget) |c| UngetC(c.*);
}

// ---------------------------------------------------------------------------
// names of characters and symbols

/// Write "[\002<phoneme mnemonics>]]" to `buf` (DecodeWithPhonemeMode, single translator).
fn DecodeWithPhonemeMode(buf: []u8, phonemes: [*]u8, tr: *Translator, flags: *[2]u32) void {
    dict.SetWordStress(tr, phonemes, &flags[0], -1, 0);
    var phonemes2: [N_DECODED_PHONEMES]u8 = @splat(0);
    dict.DecodePhonemes(phonemes, &phonemes2);
    var n: usize = 0;
    const lim = buf[0 .. buf.len - 1];
    appendBytes(lim, &n, "[\x02");
    appendBytes(lim, &n, std.mem.sliceTo(&phonemes2, 0));
    appendBytes(lim, &n, "]]");
    buf[n] = 0;
}

/// Look up a special dictionary entry such as "_cap" or "_.p" and return its
/// pronunciation in the "[\002...]]" phoneme-mode form, or null.
fn LookupSpecial(tr: *Translator, string: CP, text_out: []u8) ?[]const u8 {
    var flags: [2]u32 = .{ 0, 0 };
    var phonemes: [defs.N_PHONEME_BYTES]u8 = @splat(0);
    var string1: CP = string;
    if (dict.LookupDictList(tr, &string1, &phonemes, &flags, 0, null, 0) != 0) {
        DecodeWithPhonemeMode(text_out, &phonemes, tr, &flags);
        return std.mem.sliceTo(text_out, 0);
    }
    return null;
}

/// Find the phoneme string (in ascii) to speak the name of character c.
/// Used for punctuation characters and symbols.  `buf` must hold N_CHARNAME_BUF bytes.
fn LookupCharName(buf: []u8, tr: *Translator, c: u32, only: bool) []const u8 {
    var flags: [2]u32 = .{ 0, 0 };
    var single_letter: [24]u8 = @splat(0);
    var phonemes: [defs.N_PHONEME_BYTES]u8 = @splat(0);

    buf[0] = 0;
    single_letter[0] = 0;
    single_letter[1] = '_';
    const ix = util.utf8_out(c, single_letter[2..].ptr);
    single_letter[2 + ix] = 0;

    if (only) {
        var string: CP = single_letter[2..].ptr;
        _ = dict.LookupDictList(tr, &string, &phonemes, &flags, 0, null, 0);
    } else {
        var string: CP = single_letter[1..].ptr;
        if (dict.LookupDictList(tr, &string, &phonemes, &flags, 0, null, 0) == 0) {
            // try _* then *
            string = single_letter[2..].ptr;
            if (dict.LookupDictList(tr, &string, &phonemes, &flags, 0, null, 0) == 0) {
                // now try the rules
                single_letter[1] = ' ';
                _ = dict.TranslateRules(tr, single_letter[2..].ptr, &phonemes, phonemes.len, null, 0, null);
            }
        }
    }

    if (phonemes[0] != 0) {
        DecodeWithPhonemeMode(buf, &phonemes, tr, &flags);
    } else if (!only) {
        appendCString(buf, "[\x02(X1)(X1)(X1)]]");
    }
    return std.mem.sliceTo(buf, 0);
}

fn appendCString(buf: []u8, s: []const u8) void {
    var n: usize = 0;
    appendBytes(buf[0 .. buf.len - 1], &n, s);
    buf[n] = 0;
}

/// Announce punctuation names.
/// c1:  the punctuation character
/// c2:  the following character
/// Returns the clause type if the clause ends here, or -1 to carry on.
fn AnnouncePunctuation(tr: *Translator, c1: i32, c2_ptr: *i32, output: []u8, bufix: *usize, end_clause: bool) i32 {
    const n_buf = output.len;
    var punctname: ?[]const u8 = null;
    var c2 = c2_ptr.*;
    var buf: [3 * (N_CHARNAME_BUF + 1) + 40]u8 = undefined;
    var ph_buf: [N_CHARNAME_BUF]u8 = undefined;
    var cn_buf: [N_CHARNAME_BUF]u8 = undefined;
    var len: usize = 0;

    if (c1 == '.' and end_clause and c2 != '.') {
        if (LookupSpecial(tr, "_.p", &ph_buf)) |name| punctname = name; // use word for 'period' instead of 'dot'
    }
    if (punctname == null) punctname = LookupCharName(&cn_buf, tr, u(c1), false);
    const pname = punctname.?;

    if (bufix.* == 0 or !end_clause or (tr.langopts.param[defs.LOPT_ANNOUNCE_PUNCT] & 2) != 0) {
        var punct_count: u32 = 1;
        while (!Eof() and c2 == c1 and c1 != '<') { // don't eat extra '<', it can miss XML tags
            punct_count += 1;
            c2 = GetC();
        }
        c2_ptr.* = c2;
        if (end_clause) UngetC(c2);

        if (punct_count == 1) {
            // we need the space before punctname, to ensure it doesn't merge with the previous word  (eg.  "2.-a")
            appendBytes(&buf, &len, " ");
            appendBytes(&buf, &len, pname);
        } else if (punct_count < 4) {
            while (punct_count > 0) : (punct_count -= 1) {
                appendBytes(&buf, &len, " ");
                appendBytes(&buf, &len, pname);
            }
        } else {
            appendBytes(&buf, &len, " ");
            appendBytes(&buf, &len, pname);
            appendBytes(&buf, &len, " ");
            appendInt(&buf, &len, punct_count);
            appendBytes(&buf, &len, " ");
            appendBytes(&buf, &len, pname);
        }
    } else {
        // end the clause now and pick up the punctuation next time
        ungot_char2 = c1;
        buf[0] = ' ';
        len = 1;
        UngetC(c2);
    }

    const bufix1 = bufix.*;
    if (bufix.* + len + 4 >= n_buf) {
        // Repeated long names (emoji) don't fit in what is left of the clause:
        // say the name once, or leave it out rather than write past the end
        // of the clause buffer.
        len = 0;
        appendBytes(&buf, &len, " ");
        appendBytes(&buf, &len, pname);
        if (bufix.* + len + 4 >= n_buf) len = 0;
    }
    if (len >= n_buf - bufix.*) len = n_buf - bufix.* - 1;
    @memcpy(output[bufix.*..][0..len], buf[0..len]);
    output[bufix.* + len] = 0;
    bufix.* += len;

    if (!end_clause) return -1;

    if (c1 == '-') return C_NONE; // no pause

    const attributes = clause_type_from_codepoint(u(c1));

    var short_pause: i32 = defs.CLAUSE_SHORTFALL;
    if ((attributes & C_INTONATION_TYPE) == 0x1000) short_pause = defs.CLAUSE_SHORTCOMMA;

    if (bufix1 > 0 and (tr.langopts.param[defs.LOPT_ANNOUNCE_PUNCT] & 2) == 0) {
        if ((attributes & ~C_OPT_SPACE) == defs.CLAUSE_SEMICOLON) return defs.CLAUSE_SHORTFALL;
        return short_pause;
    }

    if ((attributes & defs.CLAUSE_TYPE_SENTENCE) != 0) return attributes;

    return short_pause;
}

/// Replace character c by another character.
/// Returns 0 = not found, 1 = delete character (lookupwchar2)
fn lookupwchar2(list: []const [2]u16, c: i32) i32 {
    for (list) |e| {
        if (e[0] == 0) break;
        if (e[0] == c) return e[1];
    }
    return 0;
}

fn IgnoreOrReplaceChar(tr: *Translator, c1: *i32) bool {
    const i = lookupwchar2(tr.chars_ignore, c1.*);
    if (i != 0) {
        if (i == 1) return true; // ignore this character
        c1.* = i; // replace current character with the result
    }
    return false;
}

fn inPunctList(c: i32) bool {
    for (option_punctlist) |p| {
        if (p == 0) return false;
        if (p == c) return true;
    }
    return false;
}

/// Find the end of the current clause.
/// Write the clause (UTF-8, NUL terminated, ending with a space) into `buf`.
///
/// charix[n]  is set for the first byte after each non-space/bracket character
///            written to buf (count_characters - clause_start_char), -1 for the
///            continuation bytes of a multi-byte character.  `charix` needs at
///            least buf.len entries; `buf` should be at least 100 bytes.
/// charix_top is set to the number of bytes written to buf.
/// tone_type  is set to an intonation type overriding the clause's own (0 = none).
///
/// returns: clause type (bits 0-11: pause x10mS, bits 12-14 intonation type, ...)
///
/// Also checks for blank line (paragraph) as end-of-clause indicator.
///
/// Does not end clause for:
///     punctuation immediately followed by alphanumeric  eg.  1.23  !Speak  :path
///     repeated punctuation, eg.   ...   !!!
pub fn ReadClause(tr: *Translator, buf: []u8, charix: []i16, charix_top: *i32, tone_type: *i32) i32 {
    const n_buf = buf.len;
    var c1: i32 = ' '; // current character
    var c2: i32 = undefined; // next character
    var cprev: i32 = ' '; // previous character
    var c_next: i32 = 0;
    var parag: i32 = undefined;
    var ix: usize = 0;
    var linelength: i32 = 0;
    var any_alnum = false;
    var punct_data: i32 = 0;
    var is_end_clause: bool = undefined;
    var announced_punctuation: i32 = 0;
    var stressed_word = false;

    tr.phonemes_repeat_count = 0;
    tr.clause_upper_count = 0;
    tr.clause_lower_count = 0;
    tone_type.* = 0;

    if (ungot_char2 != 0) {
        c2 = ungot_char2;
    } else if (Eof()) {
        c2 = 0;
    } else {
        c2 = GetC();
    }

    while (!Eof() or ungot_char != 0 or ungot_char2 != 0) {
        const cprev2 = cprev;
        cprev = c1;
        c1 = c2;

        if (Eof()) {
            c2 = ' ';
        } else {
            c2 = GetC();
        }

        ungot_char2 = 0;

        if (c2 == '\n' and st.option_linelength == -1) {
            // single-line mode, return immediately on NL
            var terminator = clause_type_from_codepoint(u(c1));
            if (terminator == C_NONE) {
                charix[ix] = @truncate(count_characters - clause_start_char);
                charix_top.* = @intCast(ix);
                ix += util.utf8_out(u(c1), buf[ix..].ptr);
                terminator = defs.CLAUSE_PERIOD; // line doesn't end in punctuation, assume period
            }
            TerminateBufWithSpaceAndZero(buf, ix, null);
            return terminator;
        }

        linelength += 1;

        if (IgnoreOrReplaceChar(tr, &c1)) continue;

        if (iswalnum(u(c1))) {
            any_alnum = true;
        } else {
            if (stressed_word) {
                stressed_word = false;
                c1 = defs.CHAR_EMPHASIS; // indicate this word is stressed
                UngetC(c2);
                c2 = ' ';
            }

            if (c1 == 0xf0b) c1 = ' '; // Tibet inter-syllabic mark, ?? replace by space ??

            if (c1 == 0xd4d) {
                // Malayalam virama, check if next character is Zero-width-joiner
                if (c2 == 0x200d) c1 = 0xd4e; // use this unofficial code for chillu-virama
            }

            if (c1 == 0xdca and c2 == 0x200d and !Eof()) {
                // Sinhala virama followed by Zero-width-joiner: the ZWJ only
                // selects a touching-conjunct glyph and has no effect on
                // pronunciation, so drop it.
                c2 = GetC();
            }
        }

        if (util.iswupper(u(c1))) {
            tr.clause_upper_count += 1;

            if (st.option_capitals == 2 and !util.iswupper(u(cprev))) {
                var text_buf: [N_CHARNAME_BUF]u8 = undefined;
                if (LookupSpecial(tr, "_cap", &text_buf)) |s| {
                    if (ix + s.len < n_buf) {
                        @memcpy(buf[ix..][0..s.len], s);
                        buf[ix + s.len] = 0;
                        ix += s.len;
                    }
                }
            }
        } else if (util.iswalpha(u(c1))) {
            tr.clause_lower_count += 1;
        }

        if (c1 == '\n') {
            parag = 0;

            // count consecutive newlines, ignoring other spaces
            while (!Eof() and util.iswspace(u(c2))) {
                if (c2 == '\n') parag += 1;
                c2 = GetC();
            }
            if (parag > 0) {
                // 2nd newline, assume paragraph
                TerminateBufWithSpaceAndZero(buf, ix, &c2);
                if (parag > 3) parag = 3;
                return (defs.CLAUSE_PARAGRAPH - 30) + 30 * parag; // several blank lines, longer pause
            }

            if (linelength <= st.option_linelength) {
                // treat lines shorter than a specified length as end-of-clause
                TerminateBufWithSpaceAndZero(buf, ix, &c2);
                return defs.CLAUSE_COLON;
            }

            linelength = 0;
        }

        announced_punctuation = 0;

        is_end_clause = false;

        if (c1 == '.' and c2 == '.') {
            while (!Eof()) {
                c_next = GetC();
                if (c_next != '.') break;
                // 3 or more dots, replace by elipsis
                c1 = 0x2026;
                c2 = ' ';
            }
            if (c1 == 0x2026) {
                c2 = c_next;
            } else {
                UngetC(c_next);
            }
        }

        punct_data = clause_type_from_codepoint(u(c1));
        if (punct_data != C_NONE) {
            // Handling of sequences of ? and ! like ??!?, !!??!, ?!! etc
            // Use only first char as determinant
            if ((punct_data & (C_QUESTION | C_EXCLAMATION)) != 0) {
                while (!Eof() and (clause_type_from_codepoint(u(c2)) & (C_QUESTION | C_EXCLAMATION)) != 0) {
                    c_next = GetC();
                    c2 = c_next;
                }
            }

            if ((punct_data & defs.CLAUSE_PUNCTUATION_IN_WORD) != 0) {
                // Armenian punctuation inside a word
                stressed_word = true;
                tone_type.* = (punct_data >> 12) & 0xf; // override the end-of-sentence type
                continue;
            }

            if (util.iswspace(u(c2)) or (punct_data & C_OPT_SPACE) != 0 or util.IsBracket(c2) or c2 == '?' or Eof() or c2 == defs.CTRL_EMBEDDED) { // don't check for '-' because it prevents recognizing ':-)'
                // note: (c2='?') is for when a smart-quote has been replaced by '?'
                is_end_clause = true;
            }
        }

        if (st.option_punctuation != 0 and iswpunct(u(c1))) {
            // option is set to explicitly speak punctuation characters
            // if a list of allowed punctuation has been set up, check whether the character is in it
            if (st.option_punctuation == 1 or inPunctList(c1)) {
                tr.phonemes_repeat_count = 0;
                const terminator = AnnouncePunctuation(tr, c1, &c2, buf, &ix, is_end_clause);
                if (terminator >= 0) return terminator;
                announced_punctuation = c1;
            }
        }

        if ((punct_data & defs.CLAUSE_SPEAK_PUNCTUATION_NAME) != 0 and announced_punctuation == 0) {
            // used for elipsis (and 3 dots) if a pronunciation for elipsis is given in *_list
            var cn_buf: [N_CHARNAME_BUF]u8 = undefined;
            const name = LookupCharName(&cn_buf, tr, u(c1), true);
            buf[ix] = 0;
            if (ix + name.len < n_buf - 4) { // only if it fits in the clause
                @memcpy(buf[ix..][0..name.len], name);
                buf[ix + name.len] = 0;
            }
            if (buf[ix] != 0) {
                ix += std.mem.sliceTo(buf[ix..], 0).len;
                announced_punctuation = c1;
                punct_data = punct_data & ~C_INTONATION_TYPE; // change intonation type to 0 (full-stop)
            }
        }

        if (is_end_clause) {
            var nl_count: i32 = 0;
            c_next = c2;

            if (util.iswspace(u(c_next))) {
                while (!Eof() and util.iswspace(u(c_next))) {
                    if (c_next == '\n') nl_count += 1;
                    c_next = GetC(); // skip past space(s)
                }
            }

            if (c1 == '.' and nl_count < 2) punct_data |= defs.CLAUSE_DOT_AFTER_LAST_WORD;

            if (nl_count == 0) {
                if (c1 == ',' and cprev == '.' and tr.translator_name == L('h', 'u') and util.iswdigit(u(cprev2)) and (util.iswdigit(u(c_next)) or util.iswlower(u(c_next)))) {
                    // lang=hu, fix for ordinal numbers, eg:  "december 2., szerda", ignore ',' after ordinal number
                    c1 = defs.CHAR_COMMA_BREAK;
                    is_end_clause = false;
                }

                if (c1 == '.' and c_next == '\'' and text_decoder_peekc() == 's') {
                    // A special case to handle english acronym + genitive, eg. u.s.a.'s
                    // But avoid breaking clause handling if anything else follows the apostrophe.
                    is_end_clause = false;
                }

                if (c1 == '.') {
                    if ((tr.langopts.numbers & defs.NUM_ORDINAL_DOT) != 0 and
                        (util.iswdigit(u(cprev)) or (IsRomanU(cprev) and (IsRomanU(cprev2) or util.iswspace(u(cprev2))))))
                    { // lang=hu
                        // dot after a number indicates an ordinal number
                        if (!util.iswdigit(u(cprev))) {
                            is_end_clause = false; // Roman number followed by dot
                        } else if (util.iswlower(u(c_next)) or c_next == '-') { // hyphen is needed for lang-hu (eg. 2.-kal)
                            is_end_clause = false; // only if followed by lower-case, (or if there is a XML tag)
                        }
                    }
                    if (util.iswlower(u(c_next)) and !tr.langopts.lowercase_sentence) {
                        // next word has no capital letter, this dot is probably from an abbreviation
                        is_end_clause = false;
                    }
                    if (!any_alnum) {
                        // no letters or digits yet, so probably not a sentence terminator
                        // Here, dot is followed by space or bracket
                        c1 = ' ';
                        is_end_clause = false;
                    }
                } else {
                    if (!any_alnum) {
                        // no letters or digits yet, so probably not a sentence terminator
                        is_end_clause = false;
                    }
                }
            }

            if (is_end_clause) {
                TerminateBufWithSpaceAndZero(buf, ix, &c_next);

                if (util.iswdigit(u(cprev)) and !util.IsAlpha(u(c_next))) // ????
                    punct_data &= ~@as(i32, defs.CLAUSE_DOT_AFTER_LAST_WORD);
                if (nl_count > 1) {
                    if (punct_data == C_QUESTION or punct_data == C_EXCLAMATION)
                        return punct_data + 35; // with a longer pause
                    return defs.CLAUSE_PARAGRAPH;
                }
                return punct_data; // only recognise punctuation if followed by a blank or bracket/quote
            } else if (!Eof()) {
                if (util.iswspace(u(c2))) UngetC(c_next);
            }
        }

        if (c1 == announced_punctuation) {
            // This character has already been announced, so delete it so that it isn't spoken a second time.
            // Unless it's a hyphen or apostrophe (which is used by TranslateClause() )
            if (util.IsBracket(c1)) {
                c1 = 0xe000 + '('; // Unicode private useage area.  So TranslateRules() knows the bracket name has been spoken
            } else if (c1 != '-') {
                c1 = ' ';
            }
        }

        var j = ix + 1;

        ix += util.utf8_out(u(c1), buf[ix..].ptr);
        if (!util.iswspace(u(c1)) and !util.IsBracket(c1)) {
            charix[ix] = @truncate(count_characters - clause_start_char);
            while (j < ix) {
                charix[j] = -1; // subsequent bytes of a multibyte character
                j += 1;
            }
        }
        charix_top.* = @intCast(ix);

        if ((ix + 75 > n_buf and !util.IsAlpha(u(c1)) and !util.iswdigit(u(c1))) or (ix + 4 >= n_buf)) {
            // clause too long, getting near end of buffer, so break here
            // try to break at a word boundary (unless we actually reach the end of buffer).
            // (n_buf-4) is to allow for 3 bytes of multibyte character plus terminator.
            TerminateBufWithSpaceAndZero(buf, ix, &c2);
            return C_NONE;
        }
    }

    if (stressed_word) ix += util.utf8_out(defs.CHAR_EMPHASIS, buf[ix..].ptr);
    TerminateBufWithSpaceAndZero(buf, ix, null);
    return defs.CLAUSE_EOF; // end of file
}

test "clause types" {
    try std.testing.expectEqual(@as(i32, defs.CLAUSE_PERIOD), clause_type_from_codepoint('.'));
    try std.testing.expectEqual(@as(i32, defs.CLAUSE_COMMA), clause_type_from_codepoint(','));
    try std.testing.expectEqual(@as(i32, defs.CLAUSE_NONE), clause_type_from_codepoint('a'));
}
