// Ported from eSpeak NG (translateword.c: translation of a single word).
//
// Copyright (C) 2005 to 2014 by Jonathan Duddington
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

//! Word translation.  This port supports English only: there is no
//! translator2/translator3 (language switching), AlphabetFromChar() is
//! always null (alphabets only matter for characters >= 0x380) and the
//! emoji predicates are stubbed out.  The phoneme tracing output is omitted.

const std = @import("std");
const defs = @import("translate_defs.zig");
const st = @import("translate_state.zig");
const util = @import("translate_util.zig");
const dict = @import("dict.zig");
const numbers = @import("numbers.zig");
const phon = @import("phonemes.zig");

const Translator = st.Translator;
const CP = util.CP;

const N_WORD_PHONEMES = defs.N_WORD_PHONEMES;
const N_WORD_BYTES = defs.N_WORD_BYTES;

const OPTION_EMPHASIZE_ALLCAPS = 0x100;
const ESPEAKNG_DEFAULT_VOICE = "en";

pub fn IsEmoji(c: i32) bool {
    return util.IsEmoji(@bitCast(c));
}

pub fn IsEmojiModifier(c: i32) bool {
    return util.IsEmojiModifier(@bitCast(c));
}

pub fn IsEmojiTag(c: i32) bool {
    return util.IsEmojiTag(@bitCast(c));
}

/// Lower case, with the Turkish-style dotless i handling.
pub fn towlower2(c: u32, tr: *Translator) u32 {
    if (c == 'I' and tr.langopts.dotless_i != 0) return 0x131;
    return util.towlower(c);
}

// ---------------------------------------------------------------------------
// C string helpers (phoneme strings are NUL terminated byte buffers)

fn cstrcpy(dst: [*]u8, src: CP) void {
    var i: usize = 0;
    while (true) : (i += 1) {
        dst[i] = src[i];
        if (src[i] == 0) break;
    }
}

/// strncat(dst, src, n)
fn cstrncat(dst: [*]u8, src: CP, n: usize) void {
    var d = util.strlen(dst);
    var i: usize = 0;
    while (i < n and src[i] != 0) : (i += 1) {
        dst[d] = src[i];
        d += 1;
    }
    dst[d] = 0;
}

/// strncpy0(to, from, size)
fn strncpy0(to: [*]u8, from: CP, size: usize) void {
    var i: usize = 0;
    while (i + 1 < size and from[i] != 0) : (i += 1) to[i] = from[i];
    to[i] = 0;
}

/// snprintf(dst, size, "%s%s...", parts)
fn snprintfCat(dst: [*]u8, size: usize, parts: []const CP) void {
    var pos: usize = 0;
    for (parts) |part| {
        var i: usize = 0;
        while (part[i] != 0) : (i += 1) {
            if (pos + 1 < size) {
                dst[pos] = part[i];
                pos += 1;
            }
        }
    }
    if (size > 0) dst[pos] = 0;
}

/// restore a word from word_copy: memcpy(word, copy, strlen(copy))
fn restoreWord(word: [*]u8, copy: CP) void {
    const n = util.strlen(copy);
    @memcpy(word[0..n], copy[0..n]);
}

/// byte before `p` (C: p[-1])
inline fn prevByte(p: [*]u8) *u8 {
    return &(p - 1)[0];
}

fn lookupList(tr: *Translator, wp: *[*]u8, ph_out: [*]u8, flags: *[2]u32, end_flags: u32, wtab: ?[*]const defs.WordTab, wtab_remaining: i32) bool {
    var cp: CP = wp.*;
    const r = dict.LookupDictList(tr, &cp, ph_out, flags, end_flags, wtab, wtab_remaining);
    wp.* = @constCast(cp);
    return r != 0;
}

// ---------------------------------------------------------------------------

var replacement: [N_WORD_BYTES]u8 = @splat(0);

fn LookupEmojiBaseSequence(tr: *Translator, wordptr: *[*]u8, flags: *u32, wtab: ?[*]const defs.WordTab, wtab_remaining: i32) bool {
    // An emoji sequence carrying skin tone modifiers (U+1F3FB..U+1F3FF) or tag
    // characters (U+E0020..U+E007F) often has no dictionary entry of its own.
    // Retry the lookup with those removed, and speak the modifier names after
    // the base sequence:
    // woman + medium skin tone + ZWJ + microscope -> "woman scientist medium skin tone"
    // Tag characters have no names, so an unlisted subdivision flag falls back
    // to the name of its base emoji ("black flag") rather than to silence.

    var stripped: [N_WORD_BYTES + 2]u8 = @splat(0);
    var skin_mods: [8]i32 = @splat(0);
    var n_modifiers: usize = 0;
    var n_stripped: usize = 0;
    var c: i32 = 0;
    var length: usize = 0;
    var ph_buf: [N_WORD_PHONEMES]u8 = @splat(0);
    var flags2: [2]u32 = .{ 0, 0 };

    var p: [*]u8 = wordptr.*;
    _ = util.utf8_in(&c, p);
    if (!IsEmoji(c)) return false;

    while (p[0] != 0 and p[0] != ' ') {
        const nbytes = util.utf8_in(&c, p);
        if (IsEmojiModifier(c)) {
            n_stripped += 1;
            if (n_modifiers < 8) {
                skin_mods[n_modifiers] = c;
                n_modifiers += 1;
            }
        } else if (IsEmojiTag(c)) {
            n_stripped += 1; // no spoken name for a tag character
        } else if (length + nbytes < N_WORD_BYTES) {
            @memcpy(stripped[length..][0..nbytes], p[0..nbytes]);
            length += nbytes;
        }
        p += nbytes;
    }

    if (n_stripped == 0 or length == 0) return false;

    stripped[length] = ' ';
    stripped[length + 1] = 0;

    flags2 = .{ 0, 0 };
    var wp: [*]u8 = &stripped;
    _ = lookupList(tr, &wp, &ph_buf, &flags2, defs.FLAG_ALLOW_TEXTMODE, wtab, wtab_remaining);
    if ((flags2[0] & defs.FLAG_TEXTMODE) == 0) {
        if (n_modifiers > 0) return false; // the base sequence has no replacement text either

        // Only tag characters were removed, and the base emoji has no entry in
        // this language. Hand the base back as the replacement text so that an
        // unlisted subdivision flag is read the way the bare base emoji is read
        // here, rather than falling silent. The retranslation cannot come back
        // through this function, as the base carries no tag characters.
        wp = &stripped;
    }

    // wp now points into a static buffer which the modifier lookups below
    // will overwrite, so copy the base replacement text out immediately
    length = util.strlen(wp);
    if (length > N_WORD_BYTES - 4) return false;
    replacement[0] = 0;
    replacement[1] = ' ';
    @memcpy(replacement[2..][0 .. length + 1], wp[0 .. length + 1]);
    length += 2;

    var ix: usize = 0;
    while (ix < n_modifiers) : (ix += 1) {
        var modifier_word: [8]u8 = @splat(0);

        const len2 = util.utf8_out(@intCast(skin_mods[ix]), &modifier_word);
        modifier_word[len2] = ' ';
        modifier_word[len2 + 1] = 0;

        flags2 = .{ 0, 0 };
        wp = &modifier_word;
        _ = lookupList(tr, &wp, &ph_buf, &flags2, defs.FLAG_ALLOW_TEXTMODE, wtab, wtab_remaining);
        if ((flags2[0] & defs.FLAG_TEXTMODE) == 0)
            continue; // no replacement text for the modifier in this language

        const len3 = util.strlen(wp);
        if (length + len3 >= N_WORD_BYTES - 1)
            break;
        @memcpy(replacement[length..][0 .. len3 + 1], wp[0 .. len3 + 1]);
        length += len3;
    }

    wordptr.* = replacement[2..].ptr;
    flags.* |= defs.FLAG_TEXTMODE;
    return true;
}

/// word1 is terminated by space (0x20) character
///
/// Returns the dictionary flags (plus FLAG_WAS_UNPRONOUNCABLE etc.) of the word.
/// `any_stressed_words` is only tested for being non-null (as in C).
pub fn TranslateWord3(tr: *Translator, word_start: [*]u8, wtab_in: ?[*]defs.WordTab, wtab_remaining_in: i32, word_out: ?[*]u8, any_stressed_words: ?*const bool, word_phonemes: [*]u8, size_word_phonemes: usize) u32 {
    var ix: usize = 0;
    var end_type: i32 = 0;
    var end_type1: i32 = 0;
    var prefix_type: i32 = 0;
    var prefix_stress: i32 = 0;
    var phonemes: [N_WORD_PHONEMES]u8 = @splat(0);
    var phonemes2: [N_WORD_PHONEMES]u8 = @splat(0);
    var prefix_phonemes: [N_WORD_PHONEMES]u8 = @splat(0);
    var unpron_phonemes: [N_WORD_PHONEMES]u8 = @splat(0);
    var end_phonemes: [N_WORD_PHONEMES]u8 = @splat(0);
    var end_phonemes2: [N_WORD_PHONEMES]u8 = @splat(0);
    var word_copy: [N_WORD_BYTES]u8 = @splat(0);
    var word_copy2: [N_WORD_BYTES]u8 = @splat(0);
    var prefix_chars: [0x3f + 2]u8 = @splat(0);
    var found = false;
    var end_flags: u32 = 0;
    var c_temp: u8 = 0; // save a character byte while we temporarily replace it with space
    var first_char: i32 = 0;
    var last_char: i32 = 0;
    var prefix_flags: i32 = 0;
    var spell_word: i32 = 0;
    var emphasize_allcaps: u32 = 0;
    var was_unpronouncable: u32 = 0;
    var add_suffix_phonemes: i32 = 0;
    var wtab_null: [8]defs.WordTab = @splat(.{});
    var dictionary_flags: [2]u32 = .{ 0, 0 };
    var dictionary_flags2: [2]u32 = .{ 0, 0 };

    var wtab: [*]defs.WordTab = undefined;
    var wtab_remaining: i32 = wtab_remaining_in;
    if (wtab_in) |w| {
        wtab = w;
    } else {
        wtab = &wtab_null;
        wtab_remaining = 0;
    }
    var wflags: u32 = wtab[0].flags;

    st.dictionary_skipwords = 0;

    phonemes[0] = 0;
    unpron_phonemes[0] = 0;
    prefix_phonemes[0] = 0;
    end_phonemes[0] = 0;

    if (tr.data_dictlist == null) {
        // dictionary is not loaded
        word_phonemes[0] = 0;
        return 0;
    }

    // count the length of the word
    var word1: [*]u8 = word_start;
    if (word1[0] == ' ') word1 += 1; // possibly a dot was replaced by space:  $dot
    var wordx: [*]u8 = word1;

    _ = util.utf8_in(&first_char, wordx);
    var word_length: i32 = 0;
    while (wordx[0] != 0 and wordx[0] != ' ') {
        wordx += util.utf8_in(&last_char, wordx);
        word_length += 1;
    }

    var word_copy_length: usize = @intFromPtr(wordx) - @intFromPtr(word_start);
    if (word_copy_length >= N_WORD_BYTES)
        word_copy_length = N_WORD_BYTES - 1;
    @memcpy(word_copy2[0..word_copy_length], word_start[0..word_copy_length]);

    spell_word = 0;

    if (word_length == 1 and (wflags & defs.FLAG_TRANSLATOR2) != 0) {
        // retranslating a 1-character word using a different language, say its name
        var c_next: i32 = 0;
        _ = util.utf8_in(&c_next, wordx + 1); // the next character
        // AlphabetFromChar() is always null here
        if (!util.IsAlpha(@intCast(c_next)))
            spell_word = 1;
    }

    if (st.option_sayas == defs.SAYAS_KEY) {
        if (word_length == 1) {
            spell_word = 4;
        } else {
            // is there a translation for this keyname ?
            word1 -= 1;
            word1[0] = '_'; // prefix keyname with '_'
            found = lookupList(tr, &word1, &phonemes, &dictionary_flags, 0, wtab, wtab_remaining);
        }
    }

    // try an initial lookup in the dictionary list, we may find a pronunciation specified, or
    // we may just find some flags
    if ((st.option_sayas & 0x10) != 0) {
        // SAYAS_CHAR, SAYAS_GYLPH, or SAYAS_SINGLE_CHAR
        spell_word = st.option_sayas & 0xf; // 2,3,4
    } else {
        if (!found)
            found = lookupList(tr, &word1, &phonemes, &dictionary_flags, defs.FLAG_ALLOW_TEXTMODE, wtab, wtab_remaining); // the original word

        if (!found and (dictionary_flags[0] & defs.FLAG_TEXTMODE) == 0 and IsEmoji(first_char))
            _ = LookupEmojiBaseSequence(tr, &word1, &dictionary_flags[0], wtab, wtab_remaining);

        if ((dictionary_flags[0] & (defs.FLAG_ALLOW_DOT | defs.FLAG_NEEDS_DOT)) != 0 and wordx[1] == '.')
            wordx[1] = ' '; // remove a Dot after this word

        if ((dictionary_flags[0] & defs.FLAG_TEXTMODE) != 0) {
            if (word_out) |wo|
                // an abbreviation match (a.b.c) leaves word1 pointing at the
                // whole joined span, so bound the copy to word_out, which is
                // &word_replaced[2] in a word_replaced[N_WORD_BYTES+1] buffer
                strncpy0(wo, word1, N_WORD_BYTES - 1);

            return dictionary_flags[0];
        } else if (!found and (dictionary_flags[0] & defs.FLAG_SKIPWORDS) != 0 and (dictionary_flags[0] & defs.FLAG_ABBREV) == 0) {
            // grouped words, but no translation.  Join the words with hyphens.
            wordx = word1;
            var n: i32 = 0;
            while (n < st.dictionary_skipwords) {
                if (wordx[0] == ' ') {
                    wordx[0] = '-';
                    n += 1;
                }
                wordx += 1;
            }
        }

        if (word_length == 1 and st.dictionary_skipwords == 0) {
            // is this a series of single letters separated by dots?
            if (CheckDottedAbbrev(word1) != 0) {
                dictionary_flags[0] = 0;
                dictionary_flags[1] = 0;
                spell_word = 1;
                if (st.dictionary_skipwords != 0)
                    dictionary_flags[0] = defs.FLAG_SKIPWORDS;
            }
        }

        if (phonemes[0] == defs.phonSWITCH) {
            // change to another language in order to translate this word
            cstrcpy(word_phonemes, &phonemes);
            return 0;
        }

        if (!found and (dictionary_flags[0] & defs.FLAG_ABBREV) != 0) {
            // the word has $abbrev flag, but no pronunciation specified.  Speak as individual letters
            spell_word = 1;
        }

        if (!found and util.iswdigit(@intCast(first_char))) {
            _ = dict.Lookup(tr, "_0lang", word_phonemes, size_word_phonemes);
            if (word_phonemes[0] == defs.phonSWITCH)
                return 0;

            if ((tr.langopts.numbers2 & defs.NUM2_ENGLISH_NUMERALS) != 0 and (wtab[0].flags & defs.FLAG_CHAR_REPLACED) == 0) {
                // for this language, speak English numerals (0-9) with the English voice
                word_phonemes[0] = defs.phonSWITCH;
                word_phonemes[1] = 0;
                return 0;
            }

            found = numbers.TranslateNumber(tr, word1, &phonemes, N_WORD_PHONEMES, &dictionary_flags, wtab, wtab_remaining, 0) != 0;
        }

        if (!found and (wflags & defs.FLAG_UPPERS) != defs.FLAG_FIRST_UPPER) {
            // either all upper or all lower case

            if ((tr.langopts.numbers & defs.NUM_ROMAN) != 0 or ((tr.langopts.numbers & defs.NUM_ROMAN_CAPITALS) != 0 and (wflags & defs.FLAG_ALL_UPPER) != 0)) {
                if ((wflags & defs.FLAG_LAST_WORD) != 0 or wtab_remaining <= 1 or (wtab[1].flags & defs.FLAG_NOSPACE) == 0) {
                    // don't use Roman number if this word is not separated from the next word (eg. "XLTest")
                    found = numbers.TranslateRoman(tr, word1, &phonemes, N_WORD_PHONEMES, wtab, wtab_remaining) != 0;
                    if (found)
                        dictionary_flags[0] |= defs.FLAG_ABBREV; // prevent emphasis if capitals
                }
            }
        }

        if ((wflags & defs.FLAG_ALL_UPPER) != 0 and word_length > 1 and util.iswalpha(@intCast(first_char))) {
            if ((st.option_tone_flags & OPTION_EMPHASIZE_ALLCAPS) != 0 and (dictionary_flags[0] & defs.FLAG_ABBREV) == 0) {
                // emphasize words which are in capitals
                emphasize_allcaps = defs.FLAG_EMPHASIZED;
            } else if (!found and (dictionary_flags[0] & defs.FLAG_SKIPWORDS) == 0 and word_length < 4 and tr.clause_lower_count > 3 and
                tr.clause_upper_count <= tr.clause_lower_count)
            {
                // An upper case word in a lower case clause. This could be an abbreviation.
                spell_word = 1;
            }
        }
    }

    if (spell_word > 0) {
        // Speak as individual letters
        phonemes[0] = 0;

        if (SpeakIndividualLetters(tr, word1, &phonemes, spell_word, word_phonemes) == null) {
            if (word_length > 1)
                return defs.FLAG_SPELLWORD; // a mixture of languages, retranslate as individual letters, separated by spaces
            return 0;
        }
        cstrcpy(word_phonemes, &phonemes);
        if ((wflags & defs.FLAG_TRANSLATOR2) != 0)
            return 0;

        addPluralSuffixes(wflags, tr, last_char, word_phonemes);
        return dictionary_flags[0] & defs.FLAG_SKIPWORDS; // for "b.c.d"
    } else if (!found) {
        // word's pronunciation is not given in the dictionary list, although
        // dictionary_flags may have ben set there

        var posn: i32 = 0;
        var non_initial = false;
        var length: i32 = 999;
        wordx = word1;

        while ((length < 3 and length > 0) or (word_length > 1 and Unpronouncable(tr, wordx, posn))) {
            // This word looks "unpronouncable", so speak letters individually until we
            // find a remainder that we can pronounce.
            was_unpronouncable = defs.FLAG_WAS_UNPRONOUNCABLE;
            emphasize_allcaps = 0;

            if (wordx[0] == '\'')
                break;

            if (posn > 0)
                non_initial = true;

            wordx += TranslateLetter(tr, wordx, &unpron_phonemes, @intFromBool(non_initial));
            posn += 1;
            if (unpron_phonemes[0] == defs.phonSWITCH) {
                // change to another language in order to translate this word
                cstrcpy(word_phonemes, &unpron_phonemes);
                if (std.mem.eql(u8, std.mem.sliceTo(unpron_phonemes[1..], 0), ESPEAKNG_DEFAULT_VOICE))
                    return defs.FLAG_SPELLWORD; // _^_en must have been set in TranslateLetter(), not *_rules which uses only _^_
                return 0;
            }

            length = 0;
            while (wordx[@intCast(length)] != ' ') length += 1;
        }
        numbers.SetSpellingStress(tr, &unpron_phonemes, 0, posn);

        // anything left ?
        if (wordx[0] != ' ') {
            // Exclude spelled letters when looking up the stem with its prefixes.
            var word_with_prefix: [*]u8 = wordx;

            if (unpron_phonemes[0] != 0 and wordx[0] != '\'') {
                // letters which have been spoken individually from affecting the pronunciation of the pronuncable part
                prevByte(wordx).* = ' ';
            }

            // Translate the stem
            end_type = dict.TranslateRules(tr, wordx, &phonemes, N_WORD_PHONEMES, &end_phonemes, wflags, &dictionary_flags);

            if (phonemes[0] == defs.phonSWITCH) {
                // change to another language in order to translate this word
                cstrcpy(word_phonemes, &phonemes);
                return 0;
            }

            if (phonemes[0] == 0 and end_phonemes[0] == 0) {
                var wc: i32 = 0;
                // characters not recognised, speak them individually
                // ?? should we say super/sub-script numbers and letters here?
                _ = util.utf8_in(&wc, wordx);
                if (word_length == 1 and (util.IsAlpha(@intCast(wc)) or numbers.IsSuperscript(wc) != 0)) {
                    if (SpeakIndividualLetters(tr, wordx, &phonemes, spell_word, word_phonemes) == null)
                        return 0;
                    cstrcpy(word_phonemes, &phonemes);
                    return 0;
                }
            }

            c_temp = prevByte(wordx).*;

            found = false;
            var confirm_prefix = true;
            var loopcount: i32 = 0;
            while (loopcount < 50 and (end_type & defs.SUFX_P) != 0) : (loopcount += 1) {
                // Found a standard prefix, remove it and retranslate
                // loopcount guards against an endless loop
                if (confirm_prefix and (end_type & defs.SUFX_B) == 0) {
                    // remove any standard suffix and confirm that the prefix is still recognised
                    phonemes2[0] = 0;
                    const end2 = dict.TranslateRules(tr, wordx, &phonemes2, N_WORD_PHONEMES, &end_phonemes2, wflags | defs.FLAG_NO_PREFIX | defs.FLAG_NO_TRACE, &dictionary_flags);
                    if (end2 != 0) {
                        _ = dict.RemoveEnding(tr, wordx, @bitCast(end2), &word_copy);
                        end_type = dict.TranslateRules(tr, wordx, &phonemes, N_WORD_PHONEMES, &end_phonemes, wflags | defs.FLAG_NO_TRACE, &dictionary_flags);
                        restoreWord(wordx, &word_copy);
                        if ((end_type & defs.SUFX_P) == 0) {
                            // after removing the suffix, the prefix is no longer recognised.
                            // Keep the suffix, but don't use the prefix
                            end_type = end2;
                            cstrcpy(&phonemes, &phonemes2);
                            cstrcpy(&end_phonemes, &end_phonemes2);
                        }
                        confirm_prefix = false;
                        continue;
                    }
                }

                prefix_type = end_type;

                if ((prefix_type & defs.SUFX_V) != 0)
                    tr.expect_verb = 1; // use the verb form of the word

                prevByte(wordx).* = c_temp;

                if ((prefix_type & defs.SUFX_B) == 0) {
                    var n: i32 = prefix_type & 0xf; // num. of characters to remove
                    while (n > 0) : (n -= 1) {
                        wordx += 1;
                        while ((wordx[0] & 0xc0) == 0x80) wordx += 1; // for multibyte characters
                    }
                } else {
                    var pfix: usize = 1;
                    prefix_chars[0] = 0;
                    const n_chars: usize = @intCast(prefix_type & 0x3f);

                    var k: usize = 0;
                    while (k < n_chars) : (k += 1) { // num. of bytes to remove
                        prefix_chars[pfix] = wordx[0];
                        pfix += 1;
                        wordx += 1;

                        if ((prefix_type & defs.SUFX_B) != 0 and k == (n_chars - 1))
                            prefix_chars[pfix - 1] = 0; // discard the last character of the prefix, this is the separator character
                    }
                    prefix_chars[pfix] = 0;
                }
                c_temp = prevByte(wordx).*;
                prevByte(wordx).* = ' ';
                confirm_prefix = true;
                wflags |= defs.FLAG_PREFIX_REMOVED;

                if ((prefix_type & defs.SUFX_B) != 0) {
                    // SUFX_B is used for Turkish, tr_rules contains " ' (Pb"
                    // examine the prefix part
                    var wordpf: [*]u8 = prefix_chars[1..].ptr;
                    cstrcpy(&prefix_phonemes, &phonemes);

                    // look for stress marker or $abbrev
                    found = lookupList(tr, &wordpf, &phonemes, &dictionary_flags, 0, wtab, wtab_remaining);
                    if (found)
                        cstrcpy(&prefix_phonemes, &phonemes);
                    if ((dictionary_flags[0] & defs.FLAG_ABBREV) != 0) {
                        prefix_phonemes[0] = 0;
                        _ = SpeakIndividualLetters(tr, wordpf, &prefix_phonemes, 1, word_phonemes);
                    }
                } else {
                    // this loop runs up to 50 times, so truncate rather than
                    // overflow prefix_phonemes
                    const len = util.strlen(&prefix_phonemes);
                    snprintfCat(prefix_phonemes[len..].ptr, N_WORD_PHONEMES - len, &[_]CP{&end_phonemes});
                }
                end_phonemes[0] = 0;

                end_type = 0;
                found = lookupList(tr, &wordx, &phonemes, &dictionary_flags2, defs.SUFX_P, wtab, wtab_remaining); // without prefix
                if (dictionary_flags[0] == 0) {
                    dictionary_flags[0] = dictionary_flags2[0];
                    dictionary_flags[1] = dictionary_flags2[1];
                } else prefix_flags = 1;
                if (!found) {
                    end_type = dict.TranslateRules(tr, wordx, &phonemes, N_WORD_PHONEMES, &end_phonemes, wflags & (defs.FLAG_HYPHEN_AFTER | defs.FLAG_PREFIX_REMOVED), &dictionary_flags);

                    if (phonemes[0] == defs.phonSWITCH) {
                        // change to another language in order to translate this word
                        prevByte(wordx).* = c_temp;
                        cstrcpy(word_phonemes, &phonemes);
                        return 0;
                    }
                }
            }

            if (end_type != 0 and (end_type & defs.SUFX_P) == 0) {
                end_type1 = end_type;
                cstrcpy(&phonemes2, &phonemes);

                // The word has a standard ending, re-translate without this ending
                end_flags = dict.RemoveEnding(tr, wordx, @bitCast(end_type), &word_copy);
                var more_suffixes = true;

                while (more_suffixes) {
                    more_suffixes = false;
                    phonemes[0] = 0;

                    if (prefix_phonemes[0] != 0) {
                        // lookup the stem without the prefix removed
                        prevByte(wordx).* = c_temp;
                        found = lookupList(tr, &word_with_prefix, &phonemes, &dictionary_flags2, end_flags, wtab, wtab_remaining); // include prefix, but not suffix
                        prevByte(wordx).* = ' ';
                        if (phonemes[0] == defs.phonSWITCH) {
                            // change to another language in order to translate this word
                            restoreWord(wordx, &word_copy);
                            cstrcpy(word_phonemes, &phonemes);
                            return 0;
                        }
                        if (dictionary_flags[0] == 0) {
                            dictionary_flags[0] = dictionary_flags2[0];
                            dictionary_flags[1] = dictionary_flags2[1];
                        }
                        if (found)
                            prefix_phonemes[0] = 0; // matched whole word, don't need prefix now

                        if (!found and dictionary_flags2[0] != 0)
                            prefix_flags = 1;
                    }
                    if (!found) {
                        found = lookupList(tr, &wordx, &phonemes, &dictionary_flags2, end_flags, wtab, wtab_remaining); // without prefix and suffix
                        if (phonemes[0] == defs.phonSWITCH) {
                            // change to another language in order to translate this word
                            restoreWord(wordx, &word_copy);
                            cstrcpy(word_phonemes, &phonemes);
                            return 0;
                        }

                        if (dictionary_flags[0] == 0) {
                            dictionary_flags[0] = dictionary_flags2[0];
                            dictionary_flags[1] = dictionary_flags2[1];
                        }
                    }
                    if (!found) {
                        if ((end_type & defs.SUFX_Q) != 0) {
                            // don't retranslate, use the original lookup result
                            cstrcpy(&phonemes, &phonemes2);
                        } else {
                            if ((end_flags & defs.FLAG_SUFX) != 0)
                                wflags |= defs.FLAG_SUFFIX_REMOVED;
                            if ((end_type & defs.SUFX_A) != 0)
                                wflags |= defs.FLAG_SUFFIX_VOWEL;

                            if ((end_type & defs.SUFX_M) != 0) {
                                // allow more suffixes before this suffix
                                cstrcpy(&end_phonemes2, &end_phonemes);
                                end_type = dict.TranslateRules(tr, wordx, &phonemes, N_WORD_PHONEMES, &end_phonemes, wflags, &dictionary_flags);
                                // add the phonemes for the previous suffixes after this one.
                                // A word can carry any number of suffixes (e.g. "s's's'..."), so
                                // truncate rather than overflow end_phonemes.
                                cstrncat(&end_phonemes, &end_phonemes2, N_WORD_PHONEMES - util.strlen(&end_phonemes) - 1);

                                if (end_type != 0 and (end_type & defs.SUFX_P) == 0) {
                                    // there is another suffix
                                    end_flags = dict.RemoveEnding(tr, wordx, @bitCast(end_type), null);
                                    more_suffixes = true;
                                }
                            } else {
                                // don't remove any previous suffix
                                _ = dict.TranslateRules(tr, wordx, &phonemes, N_WORD_PHONEMES, null, wflags, &dictionary_flags);
                                end_type = 0;
                            }

                            if (phonemes[0] == defs.phonSWITCH) {
                                // change to another language in order to translate this word
                                cstrcpy(word_phonemes, &phonemes);
                                restoreWord(wordx, &word_copy);
                                prevByte(wordx).* = c_temp;
                                return 0;
                            }
                        }
                    }
                }

                if ((end_type1 & defs.SUFX_T) == 0) {
                    // the default is to add the suffix and then determine the word's stress pattern
                    dict.AppendPhonemes(tr, &phonemes, N_WORD_PHONEMES, &end_phonemes);
                    end_phonemes[0] = 0;
                }
                restoreWord(wordx, &word_copy);
            }

            prevByte(wordx).* = c_temp;
        }
    }

    addPluralSuffixes(wflags, tr, last_char, word_phonemes);
    wflags |= emphasize_allcaps;

    // determine stress pattern for this word

    add_suffix_phonemes = 0;
    if (end_phonemes[0] != 0)
        add_suffix_phonemes = 2;

    prefix_stress = 0;
    for (prefix_phonemes) |pc| {
        if (pc == 0) break;
        if (pc == defs.phonSTRESS_P or pc == defs.phonSTRESS_P2)
            prefix_stress = pc;
    }
    if (prefix_flags != 0 or prefix_stress != 0) {
        if (tr.langopts.param[defs.LOPT_PREFIXES] != 0 or (prefix_type & defs.SUFX_T) != 0) {
            // German, keep a secondary stress on the stem
            dict.SetWordStress(tr, &phonemes, &dictionary_flags[0], 3, 0);

            // reduce all but the first primary stress
            var seen_primary = false;
            for (&prefix_phonemes) |*pp| {
                if (pp.* == 0) break;
                if (pp.* == defs.phonSTRESS_P) {
                    if (!seen_primary)
                        seen_primary = true
                    else
                        pp.* = defs.phonSTRESS_3;
                }
            }
            snprintfCat(word_phonemes, size_word_phonemes, &[_]CP{ &unpron_phonemes, &prefix_phonemes, &phonemes });

            word_phonemes[N_WORD_PHONEMES - 1] = 0;
            dict.SetWordStress(tr, word_phonemes, &dictionary_flags[0], -1, 0);
        } else {
            // stress position affects the whole word, including prefix
            snprintfCat(word_phonemes, size_word_phonemes, &[_]CP{ &unpron_phonemes, &prefix_phonemes, &phonemes });
            word_phonemes[N_WORD_PHONEMES - 1] = 0;
            dict.SetWordStress(tr, word_phonemes, &dictionary_flags[0], -1, 0);
        }
    } else {
        dict.SetWordStress(tr, &phonemes, &dictionary_flags[0], -1, add_suffix_phonemes);
        snprintfCat(word_phonemes, size_word_phonemes, &[_]CP{ &unpron_phonemes, &prefix_phonemes, &phonemes });
        word_phonemes[N_WORD_PHONEMES - 1] = 0;
    }

    if (end_phonemes[0] != 0) {
        // a suffix had the SUFX_T option set, add the suffix after the stress pattern has been determined
        ix = util.strlen(word_phonemes);
        end_phonemes[N_WORD_PHONEMES - 1 - ix] = 0; // ensure no buffer overflow
        cstrcpy(word_phonemes + ix, &end_phonemes);
    }

    if ((wflags & defs.FLAG_LAST_WORD) != 0) {
        // don't use $brk pause before the last word of a sentence
        // (but allow it for emphasis, see below
        dictionary_flags[0] &= ~@as(u32, defs.FLAG_PAUSE1);
    }

    if ((wflags & defs.FLAG_HYPHEN) != 0 and (tr.langopts.stress_flags & defs.S_HYPEN_UNSTRESS) != 0) {
        ChangeWordStress(tr, word_phonemes, 3);
    } else if ((wflags & defs.FLAG_EMPHASIZED2) != 0) {
        // A word is indicated in the source text as stressed
        // Give it stress level 6 (for the intonation module)
        ChangeWordStress(tr, word_phonemes, 6);

        if ((wflags & defs.FLAG_EMPHASIZED) != 0)
            dictionary_flags[0] |= defs.FLAG_PAUSE1; // precede by short pause
    } else if (st.dictionary_skipwords < wtab_remaining and (wtab[@intCast(st.dictionary_skipwords)].flags & defs.FLAG_LAST_WORD) != 0) {
        // the word has attribute to stress or unstress when at end of clause
        if ((dictionary_flags[0] & (defs.FLAG_STRESS_END | defs.FLAG_STRESS_END2)) != 0) {
            ChangeWordStress(tr, word_phonemes, 4);
        } else if ((dictionary_flags[0] & defs.FLAG_UNSTRESS_END) != 0 and any_stressed_words != null) {
            ChangeWordStress(tr, word_phonemes, 3);
        }
    }

    // dictionary flags for this word give a clue about which alternative pronunciations of
    // following words to use.
    if ((end_type1 & defs.SUFX_F) != 0) {
        // expect a verb form, with or without -s suffix
        tr.expect_verb = 2;
        tr.expect_verb_s = 2;
    }

    if ((dictionary_flags[1] & defs.FLAG_PASTF) != 0) {
        // expect perfect tense in next two words
        tr.expect_past = 3;
        tr.expect_verb = 0;
        tr.expect_noun = 0;
    } else if ((dictionary_flags[1] & defs.FLAG_VERBF) != 0) {
        // expect a verb in the next word
        tr.expect_verb = 2;
        tr.expect_verb_s = 0; // verb won't have -s suffix
        tr.expect_noun = 0;
    } else if ((dictionary_flags[1] & defs.FLAG_VERBSF) != 0) {
        // expect a verb, must have a -s suffix
        tr.expect_verb = 0;
        tr.expect_verb_s = 2;
        tr.expect_past = 0;
        tr.expect_noun = 0;
    } else if ((dictionary_flags[1] & defs.FLAG_NOUNF) != 0) {
        // not expecting a verb next
        tr.expect_noun = 2;
        tr.expect_verb = 0;
        tr.expect_verb_s = 0;
        tr.expect_past = 0;
    }

    if (wordx[0] != 0 and (dictionary_flags[1] & defs.FLAG_VERB_EXT) == 0) {
        if (tr.expect_verb > 0)
            tr.expect_verb -= 1;

        if (tr.expect_verb_s > 0)
            tr.expect_verb_s -= 1;

        if (tr.expect_noun > 0)
            tr.expect_noun -= 1;

        if (tr.expect_past > 0)
            tr.expect_past -= 1;
    }

    if (word_length == 1 and tr.translator_name == defs.L('e', 'n') and util.iswalpha(@intCast(first_char)) and first_char != 'i') {
        // English Specific !!!!
        // any single letter before a dot is an abbreviation, except 'I'
        dictionary_flags[0] |= defs.FLAG_ALLOW_DOT;
    }

    if ((tr.langopts.param[defs.LOPT_ALT] & 2) != 0 and (dictionary_flags[0] & (defs.FLAG_ALT_TRANS | defs.FLAG_ALT2_TRANS)) != 0)
        ApplySpecialAttribute2(tr, word_phonemes, dictionary_flags[0]);

    dictionary_flags[0] |= was_unpronouncable;
    @memcpy(word_start[0..word_copy_length], word_copy2[0..word_copy_length]);
    return dictionary_flags[0];
}

pub fn ApplySpecialAttribute2(tr: *Translator, phonemes: [*]u8, dict_flags: u32) void {
    // apply after the translation is complete
    const len = util.strlen(phonemes);

    if ((tr.langopts.param[defs.LOPT_ALT] & 2) != 0) {
        var ix: usize = 0;
        while (ix + 1 < len) : (ix += 1) {
            if (phonemes[ix] == defs.phonSTRESS_P) {
                const p = &phonemes[ix + 1];
                if ((dict_flags & defs.FLAG_ALT2_TRANS) != 0) {
                    if (p.* == phon.phonemeCode('E'))
                        p.* = phon.phonemeCode('e');
                    if (p.* == phon.phonemeCode('O'))
                        p.* = phon.phonemeCode('o');
                } else {
                    if (p.* == phon.phonemeCode('e'))
                        p.* = phon.phonemeCode('E');
                    if (p.* == phon.phonemeCode('o'))
                        p.* = phon.phonemeCode('O');
                }
                break;
            }
        }
    }
}

pub fn ChangeWordStress(tr: *Translator, word_in: [*]u8, new_stress: i32) void {
    var word = word_in;
    var phonetic: [N_WORD_PHONEMES]u8 = @splat(0);
    var vowel_stress: [N_WORD_PHONEMES / 2]i32 = @splat(0);
    var vowel_count: i32 = 0; // num of vowels + 1
    var stressed_syllable: i32 = 0; // position of stressed syllable

    cstrcpy(&phonetic, word);
    const max_stress = dict.GetVowelStress(tr, &phonetic, &vowel_stress, &vowel_count, &stressed_syllable, 0);

    const vc: usize = @intCast(vowel_count);
    if (new_stress >= defs.STRESS_IS_PRIMARY) {
        // promote to primary stress
        var ix: usize = 1;
        while (ix < vc) : (ix += 1) {
            if (vowel_stress[ix] >= max_stress) {
                vowel_stress[ix] = new_stress;
                break;
            }
        }
    } else {
        // remove primary stress
        var ix: usize = 1;
        while (ix < vc) : (ix += 1) {
            if (vowel_stress[ix] > new_stress) // >= allows for diminished stress (=1)
                vowel_stress[ix] = new_stress;
        }
    }

    // write out phonemes
    var ix: usize = 1;
    var p: [*]u8 = &phonetic;
    while (p[0] != 0) {
        if (dict.phtab(p[0])) |ph| {
            if (ph.type == defs.phVOWEL and (ph.phflags & defs.phNONSYLLABIC) == 0) {
                const vs = vowel_stress[ix];
                if (vs == defs.STRESS_IS_DIMINISHED or vs > defs.STRESS_IS_UNSTRESSED) {
                    word[0] = dict.stress_phonemes[@intCast(vs)];
                    word += 1;
                }

                ix += 1;
            }
        }
        word[0] = p[0];
        word += 1;
        p += 1;
    }
    word[0] = 0;
}

fn SpeakIndividualLetters(tr: *Translator, word_in: CP, phonemes: [*]u8, spell_word: i32, word_phonemes: [*]u8) ?CP {
    var word = word_in;
    var posn: i32 = 0;
    var capitals: i32 = 0;
    var non_initial = false;

    if (spell_word > 2)
        capitals = 2; // speak 'capital'
    if (spell_word > 1)
        capitals |= 4; // speak character code for unknown letters

    while (word[0] != ' ' and word[0] != 0) {
        word += TranslateLetter(tr, word, phonemes, capitals | @as(i32, @intFromBool(non_initial)));
        posn += 1;
        non_initial = true;
        if (phonemes[0] == defs.phonSWITCH) {
            // change to another language in order to translate this word
            cstrcpy(word_phonemes, phonemes);
            return null;
        }
    }
    numbers.SetSpellingStress(tr, phonemes, spell_word, posn);
    return word;
}

/// Stand-in for translating a word in another language (only English is
/// ported): name each letter as an unknown character of its alphabet.
pub fn SpellForeignWord(tr: *Translator, word_in: CP, phonemes: [*]u8) void {
    var word = word_in;
    var posn: i32 = 0;
    phonemes[0] = 0;
    while (word[0] != ' ' and word[0] != 0) {
        word += TranslateLetter(tr, word, phonemes, 8 | @as(i32, @intFromBool(posn > 0)));
        posn += 1;
    }
    numbers.SetSpellingStress(tr, phonemes, 0, posn);
}

const hex_letters = [6][:0]const u8{ "'e:j", "b'i:", "s'i:", "d'i:", "'i:", "'ef" };
const letter_modifiers = [4]?[:0]const u8{ null, "_sub", "_sup", null };
// unicode ranges for non-ascii digits 0-9 (these must be in ascending order)
const number_ranges = [_]i32{
    0x660,  0x6f0, // arabic
    0x966,  0x9e6,  0xa66, 0xae6, 0xb66, 0xbe6, 0xc66, 0xce6, 0xd66, // indic
    0xe50,  0xed0,  0xf20, 0x1040, 0x1090,
    0,
};

/// get pronunciation for an isolated letter
/// return number of bytes used by the letter
/// control bit 0:  a non-initial letter in a word
///         bit 1:  say 'capital'
///         bit 2:  say character code for unknown letters
/// control bit 0: a non-initial letter in a word
///         bit 1: say 'capital'
///         bit 2: say character code for unknown letters
///         bit 3: a letter of another language is an unknown letter
pub fn TranslateLetter(tr: *Translator, word: CP, phonemes: [*]u8, control: i32) usize {
    var letter: i32 = 0;
    var capital: [30]u8 = @splat(0);
    var ph_buf: [80]u8 = @splat(0);
    var ph_buf2: [80]u8 = @splat(0);
    var hexbuf: [12]u8 = @splat(0);
    const pause_string = [2]u8{ defs.phonPAUSE, 0 };

    var ph_alphabet: [80]u8 = @splat(0);

    const n_bytes = util.utf8_in(&letter, word);
    // next byte as a (signed) C char
    const next_byte: i32 = @as(i8, @bitCast(word[n_bytes]));

    if ((letter & 0xfff00) == 0x0e000)
        letter &= 0xff; // uncode private usage area

    if ((control & 2) != 0) {
        // include CAPITAL information
        if (util.iswupper(@intCast(letter)))
            _ = dict.Lookup(tr, "_cap", &capital, capital.len);
    }
    letter = @intCast(towlower2(@intCast(letter), tr));
    numbers.LookupLetter(tr, @intCast(letter), next_byte, &ph_buf, ph_buf.len, control & 1);

    if (ph_buf[0] == 0) {
        // is this a subscript or superscript letter ?
        const c = numbers.IsSuperscript(letter);
        if (c != 0) {
            letter = c & 0x3fff;

            if ((control & 4) != 0) {
                if (letter_modifiers[@intCast(c >> 14)]) |modifier| {
                    // don't say "superscript" during normal text reading
                    _ = dict.Lookup(tr, modifier.ptr, &capital, capital.len);
                    // (no translator3: no fallback to the English name)
                }
            }
        }
        numbers.LookupLetter(tr, @intCast(letter), next_byte, &ph_buf, ph_buf.len, control & 1);
    }

    if (ph_buf[0] == defs.phonSWITCH) {
        if ((control & 8) == 0) {
            cstrcpy(phonemes, &ph_buf);
            return 0;
        }
        ph_buf[0] = 0; // that language is not available: an unknown letter
    }

    if (ph_buf[0] == 0) {
        const number = NonAsciiNumber(letter);
        if (number > 0) {
            // convert a non-ascii number to 0-9
            numbers.LookupLetter(tr, @intCast(number), 0, &ph_buf, ph_buf.len, control & 1);
        }
    }

    var al_offset: u32 = 0;
    var al_flags: u8 = 0;
    const alphabet = util.AlphabetFromChar(@intCast(letter));
    if (alphabet) |a| {
        al_offset = a.offset;
        al_flags = a.flags;
    }

    // speak the name of the alphabet (current_alphabet is always null in C)
    if (alphabet != null and (al_flags & util.AL_DONT_NAME) == 0 and al_offset != 0) {
        // if English has no name for it either, nothing is said
        _ = dict.Lookup(tr, alphabet.?.name.ptr, &ph_alphabet, ph_alphabet.len);
    }

    // caution: SetWordStress() etc don't expect phonSWITCH + phoneme table number

    // (A letter of an alphabet with its own language would be named by that
    // language here; only English is ported, so it is treated as unknown.)

    if (ph_buf[0] == 0) {
        // character name not found
        var speak_letter_number = true;
        if ((al_flags & util.AL_NO_SYMBOL) == 0) {
            if (util.iswalpha(@intCast(letter)))
                _ = dict.Lookup(tr, "_?A", &ph_buf, ph_buf.len);

            if (ph_buf[0] == 0 and !util.iswspace(@intCast(letter)))
                _ = dict.Lookup(tr, "_??", &ph_buf, ph_buf.len);

            if (ph_buf[0] == 0)
                _ = dict.EncodePhonemes("l'et@", &ph_buf, null);
        }

        if ((control & 4) == 0 and (al_flags & util.AL_NOT_CODE) != 0) {
            // don't speak the character code number, unless we want full details of this character
            speak_letter_number = false;
        }

        if (speak_letter_number) {
            var hex: []const u8 = undefined;
            if (al_offset == 0x2800) {
                // braille dots symbol, list the numbered dots
                var n: usize = 0;
                for (0..8) |ix| {
                    if ((letter & (@as(i32, 1) << @intCast(ix))) != 0) {
                        hexbuf[n] = '1' + @as(u8, @intCast(ix));
                        n += 1;
                    }
                }
                hex = hexbuf[0..n];
            } else {
                // speak the hexadecimal number of the character code
                hex = std.fmt.bufPrint(&hexbuf, "{x}", .{@as(u32, @intCast(letter))}) catch unreachable;
            }
            hexbuf[hex.len] = 0;

            var pbuf: [*]u8 = &ph_buf;
            for (hex) |hc| {
                pbuf += util.strlen(pbuf);
                pbuf[0] = defs.phonPAUSE_VSHORT;
                pbuf += 1;
                numbers.LookupLetter(tr, hc, 0, pbuf, ph_buf.len - (@intFromPtr(pbuf) - @intFromPtr(&ph_buf)), 1);
                if ((pbuf[0] == 0 or pbuf[0] == defs.phonSWITCH) and hc >= 'a') {
                    // This language has no translation for 'a' to 'f', speak English names using base phonemes
                    _ = dict.EncodePhonemes(hex_letters[hc - 'a'].ptr, pbuf, null);
                }
            }
            cstrcpy(pbuf + util.strlen(pbuf), &pause_string);
        }
    }

    const len = util.strlen(phonemes);

    // the 0xff marker will be removed or replaced in SetSpellingStress()
    const marker = [2]u8{ 0xff, 0 };
    if ((tr.langopts.accents & 2) != 0) // 'capital' before or after the word ?
        snprintfCat(&ph_buf2, ph_buf2.len, &[_]CP{ &marker, &ph_alphabet, &ph_buf, &capital })
    else
        snprintfCat(&ph_buf2, ph_buf2.len, &[_]CP{ &marker, &ph_alphabet, &capital, &ph_buf });
    if ((len + util.strlen(&ph_buf2)) < N_WORD_PHONEMES)
        cstrcpy(phonemes + len, &ph_buf2);
    return n_bytes;
}

/// append plural suffixes depending on preceding letter
fn addPluralSuffixes(flags: u32, tr: *Translator, last_char_in: i32, word_phonemes: [*]u8) void {
    // the C parameter is a `char`, so the character code is truncated
    const last_char: u8 = @truncate(@as(u32, @bitCast(last_char_in)));
    var word_zz = [5]u8{ 0, ' ', 'z', 'z', 0 };
    var word_iz = [5]u8{ 0, ' ', 'i', 'z', 0 };
    var word_ss = [5]u8{ 0, ' ', 's', 's', 0 };
    if ((flags & defs.FLAG_HAS_PLURAL) != 0) {
        // s or 's suffix, append [s], [z] or [Iz] depending on previous letter
        if (last_char == 'f') {
            _ = dict.TranslateRules(tr, word_ss[2..].ptr, word_phonemes, N_WORD_PHONEMES, null, 0, null);
        } else if (last_char == 0 or std.mem.indexOfScalar(u8, "hsx", last_char) == null) {
            _ = dict.TranslateRules(tr, word_zz[2..].ptr, word_phonemes, N_WORD_PHONEMES, null, 0, null);
        } else {
            _ = dict.TranslateRules(tr, word_iz[2..].ptr, word_phonemes, N_WORD_PHONEMES, null, 0, null);
        }
    }
}

fn CheckDottedAbbrev(word1: [*]u8) i32 {
    var count: i32 = 0;
    var word: [*]u8 = word1;
    var word_buf: [80]u8 = @splat(0);
    var wbuf: usize = 0;

    while (true) {
        var ok: i32 = 0;
        var wc: i32 = 0;
        var nbytes: usize = util.utf8_in(&wc, word);
        if (word[nbytes] == ' ' and util.IsAlpha(@intCast(wc))) {
            if (word[nbytes + 1] == '.') {
                if (word[nbytes + 2] == ' ') {
                    ok = 1;
                } else if (word[nbytes + 2] == '\'' and word[nbytes + 3] == 's') {
                    nbytes += 2; // delete the final dot (eg. u.s.a.'s)
                    ok = 2;
                }
            } else if (count > 0) {
                ok = 2;
            }
        }

        if (ok == 0)
            break;

        if (nbytes == 0 or nbytes > word_buf.len - wbuf)
            return 0;

        var ix: usize = 0;
        while (ix < nbytes) : (ix += 1) {
            word_buf[wbuf] = word[ix];
            wbuf += 1;
        }

        count += 1;

        if (ok == 2) {
            word += nbytes;
            break;
        }

        word += nbytes + 3;
    }

    if (count > 1) {
        var ix = wbuf;
        @memcpy(word1[0..ix], word_buf[0..ix]);
        while (@intFromPtr(word1 + ix) < @intFromPtr(word)) {
            word1[ix] = ' ';
            ix += 1;
        }
        st.dictionary_skipwords = (count - 1) * 2;
    }
    return count;
}

/// Change non-ascii digit into ascii digit '0' to '9', (or -1 if not)
fn NonAsciiNumber(letter: i32) i32 {
    for (number_ranges) |base| {
        if (base == 0) break;
        if (letter < base)
            break; // not found
        if (letter < (base + 10))
            return letter - base + '0';
    }
    return -1;
}

/// Determines whether a word in 'unpronouncable', i.e. whether it should
/// be spoken as individual letters.
///
/// This function may be language specific. This is a generic version.
pub fn Unpronouncable(tr: *Translator, word: [*]u8, posn: i32) bool {
    var c: i32 = 0;
    var c1: i32 = 0;
    var vowel_posn: i32 = 9;
    var index: usize = 0;
    var count: i32 = 0;

    _ = util.utf8_in(&c, word);
    if (tr.letter_bits_offset > 0 and c < 0x241) {
        // Latin characters for a language with a non-latin alphabet
        return false; // so we can re-translate the word as English
    }

    if (util.AlphabetFromChar(@bitCast(c)) != null) {
        // Character is not in our alphabet
        return false;
    }

    if (tr.langopts.param[defs.LOPT_UNPRONOUNCABLE] == 1)
        return false;

    c = word[0];
    if (c == ' ' or c == 0 or c == '\'')
        return false;

    while (true) {
        index += util.utf8_in(&c, word + index);
        if (c == 0 or c == ' ')
            break;

        if (c == '\'' and (count > 1 or posn > 0))
            break; // "tv'" but not "l'"

        if (count == 0)
            c1 = c;

        if (c == '\'' and tr.langopts.param[defs.LOPT_UNPRONOUNCABLE] == 3) {
            // don't count apostrophe
        } else {
            count += 1;
        }

        if (dict.IsVowel(tr, c)) {
            vowel_posn = count; // position of the first vowel
            break;
        }

        if (c != '\'' and !util.iswalpha(@intCast(c)))
            return false;
    }

    if (vowel_posn > 2 and tr.langopts.param[defs.LOPT_UNPRONOUNCABLE] == 2) {
        // Lookup unpronounable rules in *_rules
        return Unpronouncable2(tr, word);
    }

    if (c1 == tr.langopts.param[defs.LOPT_UNPRONOUNCABLE])
        vowel_posn -= 1; // disregard this as the initial letter when counting

    if (vowel_posn > (tr.langopts.max_initial_consonants + 1))
        return true; // no vowel, or no vowel in first few letters

    return false;
}

fn Unpronouncable2(tr: *Translator, word: [*]u8) bool {
    var ph_buf: [N_WORD_PHONEMES]u8 = @splat(0);

    ph_buf[0] = 0;
    const c = prevByte(word).*;
    prevByte(word).* = ' '; // ensure there is a space before the "word"
    const end_flags = dict.TranslateRules(tr, word, &ph_buf, ph_buf.len, null, defs.FLAG_UNPRON_TEST, null);
    prevByte(word).* = c;
    if (end_flags == 0 or (end_flags & defs.SUFX_UNPRON) != 0)
        return true;
    return false;
}
