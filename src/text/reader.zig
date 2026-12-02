//! Reads plain UTF-8 text and splits it into clauses.
//!
//! Not supported (this port is en-us, plain text only):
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
//! The text decoder reads a terminating 0 after the input as a final
//! character (a virtual one, one past the end of the slice).

const std = @import("std");
const types = @import("types.zig");
const Cursor = @import("cursor.zig").Cursor;
const translator = @import("translator.zig");
const chars = @import("characters.zig");
const dictionary = @import("dictionary.zig");
const languages = @import("languages.zig");
const phoneme_table = @import("../phonemes/table.zig");

const Translator = translator.Translator;
const langCode = types.langCode;

const max_punctlist = 60;

// A character's or symbol's spoken name: dictionary phonemes (up to max_phoneme_bytes),
// decoded into mnemonics (at most 4 characters each), then wrapped in brackets.
const max_decoded_phonemes = types.max_phoneme_bytes * 4 + 4;
pub const max_charname_buf = max_decoded_phonemes + 40;

// clause constants as i32 (the values in translate_defs.zig are comptime ints)
const Terminator = types.Terminator;

// ---------------------------------------------------------------------------
// reader state

/// The reader's state, in the translator (`tr.shared.reader`).
pub const State = struct {
    /// the text being read
    text: []const u8 = "",
    text_pos: usize = 0,
    ungot_char: u21 = 0,
    ungot_char2: u21 = 0,
    /// number of characters read so far (starts at -1, as in initText2())
    count_characters: i32 = -1,
    /// value of count_characters at the start of the current clause (set by the caller)
    clause_start_char: i32 = 0,
    /// punctuation characters to be spoken when option_punctuation == 2 (0 terminated)
    option_punctlist: [max_punctlist]u32 = @splat(0),
};

/// Start reading a new text (text_decoder_decode_string with length -1, UTF-8).
pub fn setText(tr: *Translator, string: []const u8) void {
    tr.shared.reader.text = string;
    tr.shared.reader.text_pos = 0;
}

/// Byte `i` of the text, followed by a terminating 0.
fn byteAt(tr: *Translator, i: usize) u8 {
    return if (i < tr.shared.reader.text.len) tr.shared.reader.text[i] else 0;
}

/// Number of bytes to decode, including the terminating 0.
fn textEnd(tr: *Translator) usize {
    return tr.shared.reader.text.len + 1;
}

/// Reset the reader before a new text (the relevant part of initText2()).
pub fn initText2(tr: *Translator) void {
    tr.shared.reader.ungot_char = 0;
    tr.shared.reader.ungot_char2 = 0;
    tr.shared.reader.count_characters = -1;
}

const Decoded = struct { c: u32, next: usize };

/// string_decoder_getc_utf_8
fn decodeAt(tr: *Translator, pos: usize) Decoded {
    const end = textEnd(tr);
    var p = pos;
    const c: u8 = byteAt(tr, p);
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
        const t = byteAt(tr, p);
        if ((t & 0xC0) != 0x80) return .{ .c = 0xFFFD, .next = p };
        ret = (ret << 6) + (t & 0x3F);
        p += 1;
    }
    if (n_tail == 2 and ret == 0xFFFD) return .{ .c = 0x1A, .next = p }; // fix the "I umlaut a half" bug
    if (n_tail == 3 and ret > 0x10FFFF) return .{ .c = 0xFFFD, .next = p };
    return .{ .c = ret, .next = p };
}

fn textDecoderEof(tr: *Translator) bool {
    return tr.shared.reader.text_pos >= textEnd(tr);
}

fn textDecoderGetc(tr: *Translator) u21 {
    if (tr.shared.reader.text_pos >= textEnd(tr)) return 0;
    const d = decodeAt(tr, tr.shared.reader.text_pos);
    tr.shared.reader.text_pos = d.next;
    return @intCast(d.c);
}

fn textDecoderPeekc(tr: *Translator) u21 {
    if (tr.shared.reader.text_pos >= textEnd(tr)) return 0;
    return @intCast(decodeAt(tr, tr.shared.reader.text_pos).c);
}

pub fn eof(tr: *Translator) bool {
    if (tr.shared.reader.ungot_char != 0) return false;
    return textDecoderEof(tr);
}

fn getC(tr: *Translator) u21 {
    const c1 = tr.shared.reader.ungot_char;
    if (c1 != 0) {
        tr.shared.reader.ungot_char = 0;
        return c1;
    }
    tr.shared.reader.count_characters += 1;
    return textDecoderGetc(tr);
}

fn ungetC(tr: *Translator, c: u21) void {
    tr.shared.reader.ungot_char = c;
}

// ---------------------------------------------------------------------------
// character classification helpers (ucd-tools / libc wide char functions)

pub const iswalnum = chars.iswalnum;
pub const iswpunct = chars.iswpunct;

fn isRomanU(c: i32) bool {
    return c == 'I' or c == 'V' or c == 'X' or c == 'L';
}

/// Clause type of a punctuation code point (the eSpeak NG properties that
/// ucd-tools assigns, as Terminators), or Terminator.none.
pub fn clauseTypeFromCodepoint(c: u21) Terminator {
    switch (c) {
        // FULL_STOP
        '.', 0x06d4, 0x0701, 0x0704, 0x1362, 0x166e, 0x1803, 0x1809, 0x2488...0x249b, 0x2cf9, 0x2cfe, 0x2e33, 0x2e3c, 0xa4ff, 0xa60e, 0xa6f3, 0xfe12, 0xfe52, 0xff61, 0x16af5, 0x1bc9f, 0x1da88, 0x1f100, 0xe002e => return Terminator.period,
        // FULL_STOP | OPTIONAL_SPACE_AFTER
        0x0589, 0x0964, 0x0df4, 0x0f0d, 0x3002, 0xff0e => return Terminator.period.with(.{ .optional_space_after = true }),
        // QUESTION_MARK
        '?', 0x037e, 0x061f, 0x0709, 0x1367, 0x1945, 0x2047, 0x2cfa...0x2cfb, 0x2753...0x2754, 0xa60f, 0xa6f7, 0xfe16, 0xfe56, 0x11143, 0x1e95f, 0xe003f => return Terminator.question,
        0xff1f => return Terminator.question.with(.{ .optional_space_after = true }),
        0x055e => return Terminator.question.with(.{ .punctuation_in_word = true }),
        // EXCLAMATION_MARK
        '!', 0x0703, 0x07f9, 0x1944, 0x203c, 0x2755, 0x2757, 0x2762, 0x2763, 0xfe15, 0xfe57, 0x1e95e, 0xe0021 => return Terminator.exclamation,
        0xff01 => return Terminator.exclamation.with(.{ .optional_space_after = true }),
        0x055b...0x055c => return Terminator.exclamation.with(.{ .punctuation_in_word = true }),
        // COMMA
        ',', 0x055d, 0x060c, 0x0702, 0x07f8, 0x0f14, 0x1363, 0x1802, 0x1808, 0x2e32, 0x2e34, 0x2e41, 0xa4fe, 0xa60d, 0xa6f5, 0xfe10...0xfe11, 0xfe50...0xfe51, 0xff64, 0x1144d, 0x1da87, 0x1f101...0x1f10a, 0xe002c => return Terminator.comma,
        0x3001, 0xff0c => return Terminator.comma.with(.{ .optional_space_after = true }),
        // COLON
        ':', 0x0706...0x0707, 0x1365...0x1366, 0x1804, 0x2982, 0xa6f4, 0xfe13, 0xfe55, 0x12471...0x12472, 0x1da8a, 0xe003a => return Terminator.colon,
        0xff1a => return Terminator.colon.with(.{ .optional_space_after = true }),
        // SEMI_COLON and EXTENDED_DASH
        ';', 0x0387, 0x061b, 0x0708, 0x1364, 0x204f, 0x2e35, 0xa6f6, 0xfe14, 0xfe54, 0x1da89, 0xe003b, 0x2013...0x2014, 0x2e3a...0x2e3b, 0xfe31...0xfe32 => return Terminator.semicolon,
        // SEMI_COLON | OPTIONAL_SPACE_AFTER, and the inverted ? and ! (U+00BF, U+00A1)
        0xff1b, 0x00bf, 0x00a1 => return Terminator.semicolon.with(.{ .optional_space_after = true }),
        // ELLIPSIS
        0x0eaf, 0x1801, 0x2026, 0xfe19, 0x22ee...0x22f1 => return Terminator.semicolon.with(.{ .speak_punctuation_name = true, .optional_space_after = true }),
        // PARAGRAPH_SEPARATOR (including category Zp, U+2029)
        0x0700, 0x0965, 0x0f0e, 0x10fb, 0x1368, 0x2029 => return Terminator.paragraph,
        else => return Terminator.none,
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

fn terminateBufWithSpaceAndZero(tr: *Translator, buf: []u8, index: usize, unget: ?*const u21) void {
    buf[index] = ' ';
    buf[index + 1] = 0;
    if (unget) |c| ungetC(tr, c.*);
}

// ---------------------------------------------------------------------------
// names of characters and symbols

/// Write "[\002<phoneme mnemonics>]]" to `buf`.
/// With `english`, the phonemes are English's, switching to English and back.
fn decodeWithPhonemeMode(buf: []u8, phonemes: *types.Phonemes, tr: *Translator, english: ?*Translator, flags: *types.DictFlags) void {
    dictionary.setWordStress(english orelse tr, phonemes, &flags.attrs, -1, .{});
    var decoded_buf: [max_decoded_phonemes]u8 = undefined;
    const decoded = dictionary.decodePhonemes(phonemes.items(), &decoded_buf);
    var n: usize = 0;
    const lim = buf[0 .. buf.len - 1];
    appendBytes(lim, &n, "[\x02");
    if (english != null) appendBytes(lim, &n, "_^_en ");
    appendBytes(lim, &n, decoded);
    if (english != null) {
        const name = [2]u8{ @intCast((tr.translator_name >> 8) & 0xff), @intCast(tr.translator_name & 0xff) };
        appendBytes(lim, &n, " _^_");
        appendBytes(lim, &n, &name);
    }
    appendBytes(lim, &n, "]]");
    buf[n] = 0;
}

/// Look up a special dictionary entry such as "_cap" or "_.p" and return its
/// pronunciation in the "[\002...]]" phoneme-mode form, or null.
fn lookupSpecial(tr: *Translator, key: []const u8, text_out: []u8) ?[]const u8 {
    var flags: types.DictFlags = .{};
    var phonemes: types.Phonemes = .{ .capacity = types.max_phoneme_bytes };
    var key_buf: [16]u8 = @splat(0);
    @memcpy(key_buf[0..key.len], key);
    var word: Cursor = .{ .buf = &key_buf };
    if (dictionary.lookupDictList(tr, &word, &phonemes, &flags, .{}, null, 0)) {
        decodeWithPhonemeMode(text_out, &phonemes, tr, null, &flags);
        return std.mem.sliceTo(text_out, 0);
    }
    return null;
}

/// Find the phoneme string (in ascii) to speak the name of character c.
/// Used for punctuation characters and symbols.  `buf` must hold max_charname_buf bytes.
fn lookupCharName(buf: []u8, tr: *Translator, c: u21, only: bool) []const u8 {
    var flags: types.DictFlags = .{};
    var single_letter: [24]u8 = @splat(0);
    var phonemes: types.Phonemes = .{ .capacity = types.max_phoneme_bytes };
    // the English translator, if the name is English's
    var english: ?*Translator = null;

    buf[0] = 0;
    single_letter[0] = 0;
    single_letter[1] = '_';
    const ix = chars.utf8Out(c, single_letter[2..]);
    single_letter[2 + ix] = 0;

    if (only) {
        var string: Cursor = .{ .buf = &single_letter, .pos = 2 };
        _ = dictionary.lookupDictList(tr, &string, &phonemes, &flags, .{}, null, 0);
    } else {
        var string: Cursor = .{ .buf = &single_letter, .pos = 1 };
        if (!dictionary.lookupDictList(tr, &string, &phonemes, &flags, .{}, null, 0)) {
            // try _* then *
            string = .{ .buf = &single_letter, .pos = 2 };
            if (!dictionary.lookupDictList(tr, &string, &phonemes, &flags, .{}, null, 0)) {
                // now try the rules
                single_letter[1] = ' ';
                _ = dictionary.translateRules(tr, .{ .buf = &single_letter, .pos = 2 }, &phonemes, null, .{}, null);
            }
        }

        if ((phonemes.isEmpty() or phonemes.first() == types.phon_switch) and tr.translator_name != langCode('e', 'n')) {
            // not found, try English
            if (languages.alternate(tr.shared, .second, "")) |second| {
                string = .{ .buf = &single_letter, .pos = 1 };
                single_letter[1] = '_';
                if (!dictionary.lookupDictList(second, &string, &phonemes, &flags, .{}, null, 0)) {
                    string = .{ .buf = &single_letter, .pos = 2 };
                    _ = dictionary.lookupDictList(second, &string, &phonemes, &flags, .{}, null, 0);
                }
                if (!phonemes.isEmpty()) english = second else phoneme_table.selectPhonemeTable(tr.shared.phoneme_tab_ix);
            }
        }
    }

    if (!phonemes.isEmpty()) {
        decodeWithPhonemeMode(buf, &phonemes, tr, english, &flags);
        if (english != null) phoneme_table.selectPhonemeTable(tr.shared.phoneme_tab_ix);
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
/// Returns how the clause ends, or null if it does not end here.
fn announcePunctuation(tr: *Translator, c1: u21, c2_ptr: *u21, output: []u8, bufix: *usize, end_clause: bool) ?Terminator {
    const n_buf = output.len;
    var punctname: ?[]const u8 = null;
    var c2 = c2_ptr.*;
    var buf: [3 * (max_charname_buf + 1) + 40]u8 = undefined;
    var ph_buf: [max_charname_buf]u8 = undefined;
    var cn_buf: [max_charname_buf]u8 = undefined;
    var len: usize = 0;

    if (c1 == '.' and end_clause and c2 != '.') {
        if (lookupSpecial(tr, "_.p", &ph_buf)) |name| punctname = name; // use word for 'period' instead of 'dot'
    }
    if (punctname == null) punctname = lookupCharName(&cn_buf, tr, c1, false);
    const pname = punctname.?;

    if (bufix.* == 0 or !end_clause or (tr.langopts.param[types.lopt_announce_punct] & 2) != 0) {
        var punct_count: u32 = 1;
        while (!eof(tr) and c2 == c1 and c1 != '<') { // don't eat extra '<', it can miss XML tags
            punct_count += 1;
            c2 = getC(tr);
        }
        c2_ptr.* = c2;
        if (end_clause) ungetC(tr, c2);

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
        tr.shared.reader.ungot_char2 = c1;
        buf[0] = ' ';
        len = 1;
        ungetC(tr, c2);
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

    if (!end_clause) return null;

    if (c1 == '-') return Terminator.none; // no pause

    const attributes = clauseTypeFromCodepoint(c1);

    var short_pause = Terminator.short_fall;
    if (attributes.intonation == .comma) short_pause = Terminator.short_comma;

    if (bufix1 > 0 and (tr.langopts.param[types.lopt_announce_punct] & 2) == 0) {
        var a = attributes;
        a.optional_space_after = false;
        if (a == Terminator.semicolon) return Terminator.short_fall;
        return short_pause;
    }

    if (attributes.sentence) return attributes;

    return short_pause;
}

/// Replace character c by another character.
/// Returns 0 = not found, 1 = delete character (lookupwchar2)
fn lookupwchar2(list: []const [2]u16, c: u21) u21 {
    for (list) |e| {
        if (e[0] == 0) break;
        if (e[0] == c) return e[1];
    }
    return 0;
}

fn ignoreOrReplaceChar(tr: *Translator, c1: *u21) bool {
    const i = lookupwchar2(tr.chars_ignore, c1.*);
    if (i != 0) {
        if (i == 1) return true; // ignore this character
        c1.* = i; // replace current character with the result
    }
    return false;
}

fn inPunctList(tr: *Translator, c: i32) bool {
    for (tr.shared.reader.option_punctlist) |p| {
        if (p == 0) return false;
        if (p == c) return true;
    }
    return false;
}

/// Find the end of the current clause.
/// Write the clause (UTF-8, NUL terminated, ending with a space) into `buf`.
///
/// charix[n]  is set for the first byte after each non-space/bracket character
///            written to buf (tr.shared.reader.count_characters - tr.shared.reader.clause_start_char), -1 for the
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
pub fn readClause(tr: *Translator, buf: []u8, charix: []i16, charix_top: *usize, tone_type: *i32) types.Terminator {
    const n_buf = buf.len;
    var c1: u21 = ' '; // current character
    var c2: u21 = undefined; // next character
    var cprev: u21 = ' '; // previous character
    var c_next: u21 = 0;
    var parag: i32 = undefined;
    var ix: usize = 0;
    var linelength: i32 = 0;
    var any_alnum = false;
    var punct_data: Terminator = .{};
    var is_end_clause: bool = undefined;
    var announced_punctuation: u21 = 0;
    var stressed_word = false;

    tr.phonemes_repeat_count = 0;
    tr.clause_upper_count = 0;
    tr.clause_lower_count = 0;
    tone_type.* = 0;

    if (tr.shared.reader.ungot_char2 != 0) {
        c2 = tr.shared.reader.ungot_char2;
    } else if (eof(tr)) {
        c2 = 0;
    } else {
        c2 = getC(tr);
    }

    while (!eof(tr) or tr.shared.reader.ungot_char != 0 or tr.shared.reader.ungot_char2 != 0) {
        const cprev2 = cprev;
        cprev = c1;
        c1 = c2;

        if (eof(tr)) {
            c2 = ' ';
        } else {
            c2 = getC(tr);
        }

        tr.shared.reader.ungot_char2 = 0;

        if (c2 == '\n' and tr.shared.option_linelength == -1) {
            // single-line mode, return immediately on NL
            var terminator = clauseTypeFromCodepoint(c1);
            if (terminator == Terminator.none) {
                charix[ix] = @truncate(tr.shared.reader.count_characters - tr.shared.reader.clause_start_char);
                charix_top.* = @intCast(ix);
                ix += chars.utf8Out(c1, buf[ix..]);
                terminator = Terminator.period; // line doesn't end in punctuation, assume period
            }
            terminateBufWithSpaceAndZero(tr, buf, ix, null);
            return terminator;
        }

        linelength += 1;

        if (ignoreOrReplaceChar(tr, &c1)) continue;

        if (iswalnum(c1)) {
            any_alnum = true;
        } else {
            if (stressed_word) {
                stressed_word = false;
                c1 = types.char_emphasis; // indicate this word is stressed
                ungetC(tr, c2);
                c2 = ' ';
            }

            if (c1 == 0xf0b) c1 = ' '; // Tibet inter-syllabic mark, ?? replace by space ??

            if (c1 == 0xd4d) {
                // Malayalam virama, check if next character is Zero-width-joiner
                if (c2 == 0x200d) c1 = 0xd4e; // use this unofficial code for chillu-virama
            }

            if (c1 == 0xdca and c2 == 0x200d and !eof(tr)) {
                // Sinhala virama followed by Zero-width-joiner: the ZWJ only
                // selects a touching-conjunct glyph and has no effect on
                // pronunciation, so drop it.
                c2 = getC(tr);
            }
        }

        if (chars.iswupper(c1)) {
            tr.clause_upper_count += 1;

            if (tr.shared.option_capitals == 2 and !chars.iswupper(cprev)) {
                var text_buf: [max_charname_buf]u8 = undefined;
                if (lookupSpecial(tr, "_cap", &text_buf)) |s| {
                    if (ix + s.len < n_buf) {
                        @memcpy(buf[ix..][0..s.len], s);
                        buf[ix + s.len] = 0;
                        ix += s.len;
                    }
                }
            }
        } else if (chars.iswalpha(c1)) {
            tr.clause_lower_count += 1;
        }

        if (c1 == '\n') {
            parag = 0;

            // count consecutive newlines, ignoring other spaces
            while (!eof(tr) and chars.iswspace(c2)) {
                if (c2 == '\n') parag += 1;
                c2 = getC(tr);
            }
            if (parag > 0) {
                // 2nd newline, assume paragraph
                terminateBufWithSpaceAndZero(tr, buf, ix, &c2);
                if (parag > 3) parag = 3;
                var t = Terminator.paragraph;
                t.pause = @intCast(40 + 30 * parag); // several blank lines, longer pause
                return t;
            }

            if (linelength <= tr.shared.option_linelength) {
                // treat lines shorter than a specified length as end-of-clause
                terminateBufWithSpaceAndZero(tr, buf, ix, &c2);
                return Terminator.colon;
            }

            linelength = 0;
        }

        announced_punctuation = 0;

        is_end_clause = false;

        if (c1 == '.' and c2 == '.') {
            while (!eof(tr)) {
                c_next = getC(tr);
                if (c_next != '.') break;
                // 3 or more dots, replace by elipsis
                c1 = 0x2026;
                c2 = ' ';
            }
            if (c1 == 0x2026) {
                c2 = c_next;
            } else {
                ungetC(tr, c_next);
            }
        }

        punct_data = clauseTypeFromCodepoint(c1);
        if (punct_data != Terminator.none) {
            // Handling of sequences of ? and ! like ??!?, !!??!, ?!! etc
            // Use only first char as determinant
            // as eSpeak NG: any bit of either (so a full stop matches too)
            const question_or_exclamation = Terminator.question.bits() | Terminator.exclamation.bits();
            if ((punct_data.bits() & question_or_exclamation) != 0) {
                while (!eof(tr) and (clauseTypeFromCodepoint(c2).bits() & question_or_exclamation) != 0) {
                    c_next = getC(tr);
                    c2 = c_next;
                }
            }

            if (punct_data.punctuation_in_word) {
                // Armenian punctuation inside a word
                stressed_word = true;
                tone_type.* = @intCast((punct_data.bits() >> 12) & 0xf); // override the end-of-sentence type
                continue;
            }

            if (chars.iswspace(c2) or punct_data.optional_space_after or chars.isBracket(c2) or c2 == '?' or eof(tr) or c2 == types.ctrl_embedded) { // don't check for '-' because it prevents recognizing ':-)'
                // note: (c2='?') is for when a smart-quote has been replaced by '?'
                is_end_clause = true;
            }
        }

        if (tr.shared.option_punctuation != 0 and iswpunct(c1)) {
            // option is set to explicitly speak punctuation characters
            // if a list of allowed punctuation has been set up, check whether the character is in it
            if (tr.shared.option_punctuation == 1 or inPunctList(tr, c1)) {
                tr.phonemes_repeat_count = 0;
                const terminator = announcePunctuation(tr, c1, &c2, buf, &ix, is_end_clause);
                if (terminator) |t| return t;
                announced_punctuation = c1;
            }
        }

        if (punct_data.speak_punctuation_name and announced_punctuation == 0) {
            // used for elipsis (and 3 dots) if a pronunciation for elipsis is given in *_list
            var cn_buf: [max_charname_buf]u8 = undefined;
            const name = lookupCharName(&cn_buf, tr, c1, true);
            buf[ix] = 0;
            if (ix + name.len < n_buf - 4) { // only if it fits in the clause
                @memcpy(buf[ix..][0..name.len], name);
                buf[ix + name.len] = 0;
            }
            if (buf[ix] != 0) {
                ix += std.mem.sliceTo(buf[ix..], 0).len;
                announced_punctuation = c1;
                punct_data.intonation = .full_stop; // change intonation type to 0 (full-stop)
            }
        }

        if (is_end_clause) {
            var nl_count: i32 = 0;
            c_next = c2;

            if (chars.iswspace(c_next)) {
                while (!eof(tr) and chars.iswspace(c_next)) {
                    if (c_next == '\n') nl_count += 1;
                    c_next = getC(tr); // skip past space(s)
                }
            }

            if (c1 == '.' and nl_count < 2) punct_data.dot_after_last_word = true;

            if (nl_count == 0) {
                if (c1 == ',' and cprev == '.' and tr.translator_name == langCode('h', 'u') and chars.iswdigit(cprev2) and (chars.iswdigit(c_next) or chars.iswlower(c_next))) {
                    // lang=hu, fix for ordinal numbers, eg:  "december 2., szerda", ignore ',' after ordinal number
                    c1 = types.char_comma_break;
                    is_end_clause = false;
                }

                if (c1 == '.' and c_next == '\'' and textDecoderPeekc(tr) == 's') {
                    // A special case to handle english acronym + genitive, eg. u.s.a.'s
                    // But avoid breaking clause handling if anything else follows the apostrophe.
                    is_end_clause = false;
                }

                if (c1 == '.') {
                    if ((tr.langopts.numbers & types.num_ordinal_dot) != 0 and
                        (chars.iswdigit(cprev) or (isRomanU(cprev) and (isRomanU(cprev2) or chars.iswspace(cprev2)))))
                    { // lang=hu
                        // dot after a number indicates an ordinal number
                        if (!chars.iswdigit(cprev)) {
                            is_end_clause = false; // Roman number followed by dot
                        } else if (chars.iswlower(c_next) or c_next == '-') { // hyphen is needed for lang-hu (eg. 2.-kal)
                            is_end_clause = false; // only if followed by lower-case, (or if there is a XML tag)
                        }
                    }
                    if (chars.iswlower(c_next) and !tr.langopts.lowercase_sentence) {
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
                terminateBufWithSpaceAndZero(tr, buf, ix, &c_next);

                if (chars.iswdigit(cprev) and !chars.isAlpha(c_next)) // ????
                    punct_data.dot_after_last_word = false;
                if (nl_count > 1) {
                    if (punct_data == Terminator.question or punct_data == Terminator.exclamation) {
                        var t = punct_data;
                        t.pause += 35; // with a longer pause
                        return t;
                    }
                    return Terminator.paragraph;
                }
                return punct_data; // only recognise punctuation if followed by a blank or bracket/quote
            } else if (!eof(tr)) {
                if (chars.iswspace(c2)) ungetC(tr, c_next);
            }
        }

        if (c1 == announced_punctuation) {
            // This character has already been announced, so delete it so that it isn't spoken a second time.
            // Unless it's a hyphen or apostrophe (which clause translation uses)
            if (chars.isBracket(c1)) {
                c1 = 0xe000 + '('; // Unicode private useage area.  So translateRules() knows the bracket name has been spoken
            } else if (c1 != '-') {
                c1 = ' ';
            }
        }

        var j = ix + 1;

        ix += chars.utf8Out(c1, buf[ix..]);
        if (!chars.iswspace(c1) and !chars.isBracket(c1)) {
            charix[ix] = @truncate(tr.shared.reader.count_characters - tr.shared.reader.clause_start_char);
            while (j < ix) {
                charix[j] = -1; // subsequent bytes of a multibyte character
                j += 1;
            }
        }
        charix_top.* = @intCast(ix);

        if ((ix + 75 > n_buf and !chars.isAlpha(c1) and !chars.iswdigit(c1)) or (ix + 4 >= n_buf)) {
            // clause too long, getting near end of buffer, so break here
            // try to break at a word boundary (unless we actually reach the end of buffer).
            // (n_buf-4) is to allow for 3 bytes of multibyte character plus terminator.
            terminateBufWithSpaceAndZero(tr, buf, ix, &c2);
            return Terminator.none;
        }
    }

    if (stressed_word) ix += chars.utf8Out(types.char_emphasis, buf[ix..]);
    terminateBufWithSpaceAndZero(tr, buf, ix, null);
    return Terminator.eof; // end of file
}

test "clause types" {
    try std.testing.expectEqual(Terminator.period, clauseTypeFromCodepoint('.'));
    try std.testing.expectEqual(Terminator.comma, clauseTypeFromCodepoint(','));
    try std.testing.expectEqual(Terminator.none, clauseTypeFromCodepoint('a'));
}
