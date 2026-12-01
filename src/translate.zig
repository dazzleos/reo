// Ported from eSpeak NG (translate.c, plus the English parts of tr_languages.c
// and voices.c: SelectTranslator, NewTranslator and the "en-us" voice).
//
// Copyright (C) 2005 to 2014 by Jonathan Duddington
// email: jonsd@users.sourceforge.net
// Copyright (C) 2015-2017 Reece H. Dunn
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

//! Clause translation: text clause -> words -> first-stage phoneme list
//! (`ph_list2`) -> `MakePhonemeList`.  English ("en-us") only.
//!
//! Not ported (unreachable for plain English text input):
//!  * SSML / embedded commands (`EmbeddedCommand`, `Word_EmbeddedCmd`), say-as
//!  * emoji handling, alphabet based word splitting (AlphabetFromChar is null
//!    for English text), ideograph splitting
//!  * language switching: translator2/translator3 do not exist, so a word whose
//!    phonemes start with phonSWITCH is simply re-spelled letter by letter
//!  * language specific character rules of other languages (af, nl, ga)

const std = @import("std");
const defs = @import("translate_defs.zig");
const st = @import("translate_state.zig");
const util = @import("translate_util.zig");
const phonemes = @import("phonemes.zig");
const dict = @import("dict.zig");
const readclause = @import("readclause.zig");
const tw = @import("translateword.zig");
const phonemelist = @import("phonemelist.zig");

const Translator = st.Translator;
const WordTab = defs.WordTab;
const CP = util.CP;

inline fn U(x: i32) usize {
    return @intCast(x);
}

inline fn isEmoji(c: i32) bool {
    return util.IsEmoji(@bitCast(c));
}
inline fn isEmojiTag(c: i32) bool {
    return util.IsEmojiTag(@bitCast(c));
}
inline fn isRegionalIndicator(c: i32) bool {
    return c >= 0x1f1e6 and c <= 0x1f1ff;
}

inline fn isAlpha(c: i32) bool {
    return util.IsAlpha(@bitCast(c));
}
inline fn isSpace(c: i32) bool {
    return util.IsSpace(@bitCast(c));
}
inline fn isDigit09(c: i32) bool {
    return util.IsDigit09(@bitCast(c));
}
inline fn isDigit(c: i32) bool {
    return util.IsDigit(@bitCast(c));
}
inline fn iswdigit(c: i32) bool {
    return util.iswdigit(@bitCast(c));
}
inline fn iswupper(c: i32) bool {
    return util.iswupper(@bitCast(c));
}
inline fn iswlower(c: i32) bool {
    return util.iswlower(@bitCast(c));
}
inline fn iswalpha(c: i32) bool {
    return util.iswalpha(@bitCast(c));
}
inline fn iswalnum(c: i32) bool {
    return readclause.iswalnum(@bitCast(c));
}

/// towlower2(): lower case, with the dotless-i special case.
pub fn towlower2(c: i32, tr: *const Translator) i32 {
    if (c == 'I' and tr.langopts.dotless_i != 0) return 0x131;
    return @bitCast(util.towlower(@bitCast(c)));
}

/// wcschr(list, c) != NULL (note that wcschr also "finds" the terminating 0)
fn inWList(list: []const u21, c: i32) bool {
    if (c == 0) return true;
    for (list) |x| {
        if (@as(i32, x) == c) return true;
    }
    return false;
}

// ---------------------------------------------------------------------------
// globals (translate.c)

pub var count_sentences: i32 = 0;
pub var count_words: i32 = 0;
pub var skip_sentences: i32 = 0;
pub var skip_words: i32 = 0;
pub var skipping_text: bool = false;
var new_sentence: bool = true;
var max_clause_pause: i32 = 0;
var any_stressed_words: bool = false;
var option_phoneme_input: bool = false;

/// the source text of a single clause (UTF8 bytes); extra space at the end
var source: [defs.N_TR_SOURCE + 40]u8 = @splat(0);
var sbuf: [defs.N_TR_SOURCE + 16]u8 = @splat(0);
var charix: [defs.N_TR_SOURCE + 4]i16 = @splat(0);
/// words[] has one spare entry in front (wtab[-1] may be read for words[0])
var words_store: [defs.N_CLAUSE_WORDS + 3]WordTab = @splat(.{});
var num_wtab_store: [defs.N_CLAUSE_WORDS + 3]WordTab = @splat(.{});

// ---------------------------------------------------------------------------
// text/clause helpers

/// Apply the word-splitting rules of the clause tokenizer to dictionary
/// replacement text (SegmentReplacement).
fn segmentReplacement(tr: *Translator, text: CP, out: [*]u8, out_size: usize) void {
    var ix: usize = 0;
    var out_ix: usize = 0;
    var c: i32 = 0;

    while (text[ix] != 0) {
        const prev = c;
        const nbytes = util.utf8_in(&c, text + ix);
        var insert_space = false;

        if (isAlpha(prev)) {
            if (isAlpha(c)) {
                // (ideograph splitting does not apply to English)
            } else if (c == '-') {
                var next: i32 = 0;
                _ = util.utf8_in(&next, text + ix + nbytes);
                if (isAlpha(next)) {
                    // hyphen between two letters: a word break, drop the hyphen
                    if (out_ix + 2 > out_size) break;
                    out[out_ix] = ' ';
                    out_ix += 1;
                    ix += nbytes;
                    c = ' ';
                    continue;
                }
            } else if (!isSpace(c) and c >= 0x80 and !inWList(tr.punct_within_word, c)) {
                insert_space = true;
            }
        } else if (prev >= 0x80 and !isSpace(prev) and isAlpha(c) and !inWList(tr.punct_within_word, prev)) {
            insert_space = true;
        }

        if (out_ix + nbytes + 2 > out_size) break;
        if (insert_space) {
            out[out_ix] = ' ';
            out_ix += 1;
        }
        @memcpy(out[out_ix..][0..nbytes], text[ix..][0..nbytes]);
        out_ix += nbytes;
        ix += nbytes;
    }
    out[out_ix] = 0;
}

/// snprintf(dst, size, "%s", src) for a NUL terminated src; returns strlen(src)
fn snprintfStr(dst: [*]u8, size: usize, src: [*]const u8) usize {
    const n = util.strlen(src);
    if (size > 0) {
        const m = @min(n, size - 1);
        @memcpy(dst[0..m], src[0..m]);
        dst[m] = 0;
    }
    return n;
}

fn translateWordWithBounds(tr: *Translator, word_start: [*]u8, wtab: ?[*]WordTab, wtab_remaining: i32, word_out_in: ?[*]u8, depth: i32) u32 {
    var words_phonemes: [defs.N_WORD_PHONEMES]u8 = @splat(0);
    var phon_ptr: [*]u8 = &words_phonemes;

    const flags = tw.TranslateWord3(tr, word_start, wtab, wtab_remaining, word_out_in, &any_stressed_words, &st.word_phonemes, st.word_phonemes.len);
    if ((flags & defs.FLAG_TEXTMODE) != 0 and word_out_in != null) {
        // Ensure that start of word rules match with the replaced text
        var word: [2 + defs.N_WORD_BYTES * 2]u8 = @splat(0);
        word[0] = 0;
        word[1] = ' ';
        segmentReplacement(tr, word_out_in.?, word[2..].ptr, word.len - 2);
        var word_out: [*]u8 = word[2..].ptr;

        var first_word = true;
        var available: i32 = defs.N_WORD_PHONEMES;
        while (word_out[0] != 0 and available > 1) {
            var c: i32 = 0;
            const nbytes = util.utf8_in(&c, word_out);
            if (iswupper(c)) {
                var lower_buf: [8]u8 = undefined;
                wtab.?[0].flags |= defs.FLAG_FIRST_UPPER;
                const n_lower = util.utf8_out(@bitCast(towlower2(c, tr)), &lower_buf);
                if (n_lower == nbytes) @memcpy(word_out[0..nbytes], lower_buf[0..nbytes]);
            } else {
                wtab.?[0].flags &= ~@as(u32, defs.FLAG_FIRST_UPPER);
            }

            // dictionary_skipwords is reset by TranslateWord3, but is needed outside this scope
            const skipwords = st.dictionary_skipwords;
            if (depth < 3) {
                var word_replacement2: [defs.N_WORD_BYTES + 1]u8 = @splat(0);
                _ = translateWordWithBounds(tr, word_out, wtab, wtab_remaining, &word_replacement2, depth + 1);
            } else {
                _ = tw.TranslateWord3(tr, word_out, wtab, wtab_remaining, null, &any_stressed_words, &st.word_phonemes, st.word_phonemes.len);
            }

            var n: usize = undefined;
            const avail: usize = @intCast(available);
            if (first_word) {
                n = snprintfStr(phon_ptr, avail, &st.word_phonemes);
                first_word = false;
            } else {
                var tmp: [defs.N_WORD_PHONEMES + 2]u8 = undefined;
                tmp[0] = defs.phonEND_WORD;
                const l = util.strlen(&st.word_phonemes);
                @memcpy(tmp[1..][0..l], st.word_phonemes[0..l]);
                tmp[1 + l] = 0;
                n = snprintfStr(phon_ptr, avail, &tmp);
            }
            available -= @intCast(n);
            phon_ptr += @min(n, avail);

            // skip to the next word in a multi-word replacement. Always skip at least one word.
            st.dictionary_skipwords += 1;
            while (st.dictionary_skipwords > 0) : (st.dictionary_skipwords -= 1) {
                while (word_out[0] != 0 and !util.isSpaceAscii(word_out[0])) word_out += 1;
                while (util.isSpaceAscii(word_out[0])) word_out += 1;
            }
            st.dictionary_skipwords = skipwords;
        }

        // If no phonemes have been written in this loop, the phonemes have
        // already been calculated by TranslateWord3, so don't override them.
        if (@intFromPtr(phon_ptr) != @intFromPtr(&words_phonemes)) {
            _ = snprintfStr(&st.word_phonemes, st.word_phonemes.len, &words_phonemes);
        }
    }
    return flags;
}

pub fn TranslateWord(tr: *Translator, word_start: [*]u8, wtab: ?[*]WordTab, word_out: ?[*]u8) u32 {
    return translateWordWithBounds(tr, word_start, wtab, 0, word_out, 0);
}

fn setPlist2(p: *defs.PhonemeList, phcode: u8) void {
    p.phcode = phcode;
    p.stresslevel = 0;
    p.tone_ph = 0;
    p.synthflags = 0; // (embedded_flag)
    p.sourceix = 0;
}

fn countSyllables(p_in: [*]const u8) i32 {
    var count: i32 = 0;
    var p = p_in;
    while (p[0] != 0) : (p += 1) {
        if (phonemes.phoneme_tab[p[0]].?.type == defs.phVOWEL) count += 1;
    }
    return count;
}

/// combine a preposition with the following word
fn combineFlag(tr: *Translator, wtab: [*]WordTab, wtab_remaining: i32, word: [*]u8, flags: *u32, p: [*]u8, word_phonemes: [*]u8) void {
    const sylimit = tr.langopts.param[defs.LOPT_COMBINE_WORDS];

    var p2 = word;
    while (p2[0] != ' ') p2 += 1;

    var ok = true;
    var c_word2: i32 = 0;

    if (wtab_remaining <= 1) ok = false;
    _ = util.utf8_in(&c_word2, p2 + 1); // first character of the next word
    if (!iswalpha(c_word2)) ok = false;

    var flags2: u32 = 0;

    if (ok) {
        var ph_buf: [defs.N_WORD_PHONEMES]u8 = undefined;
        _ = snprintfStr(&ph_buf, ph_buf.len, word_phonemes);

        flags2 = translateWordWithBounds(tr, p2 + 1, wtab + 1, wtab_remaining - 1, null, 0);
        if ((flags2 & defs.FLAG_WAS_UNPRONOUNCABLE) != 0 or word_phonemes[0] == defs.phonSWITCH) ok = false;

        if ((sylimit & 0x100) != 0 and (flags2 & defs.FLAG_ALT_TRANS) == 0) {
            // only if the second word has $alt attribute
            ok = false;
        }
        if ((sylimit & 0x200) != 0 and wtab_remaining > 1 and ((wtab + 1)[0].flags & defs.FLAG_LAST_WORD) != 0) {
            // not if the next word is end-of-sentence
            ok = false;
        }
        if (!ok) _ = snprintfStr(word_phonemes, defs.N_WORD_PHONEMES, &ph_buf);
    }

    if (ok) {
        p2[0] = '-'; // replace next space by hyphen
        wtab[0].flags &= ~@as(u32, defs.FLAG_ALL_UPPER); // prevent it being considered an abbreviation
        flags.* = translateWordWithBounds(tr, word, wtab, wtab_remaining, null, 0); // translate the combined word
        if (sylimit > 0 and countSyllables(p) > (sylimit & 0x1f)) {
            // revert to separate words
            p2[0] = ' ';
            flags.* = translateWordWithBounds(tr, word, wtab, wtab_remaining, null, 0);
        } else {
            if (flags.* == 0) flags.* = flags2; // no flags for the combined word, so use flags from the second word
            flags.* |= defs.FLAG_SKIPWORDS;
            st.dictionary_skipwords = 1;
        }
    }
}

/// "_^_xx" in phoneme input: switch phoneme table
fn switchLanguage(word_in: [*]const u8, word_phonemes: [*]u8) void {
    var lang_name: [12]u8 = @splat(0);
    var word = word_in + 3;
    var ix: usize = 0;
    while (true) {
        const c1 = word[0];
        word += 1;
        if (c1 == ' ' or c1 == 0) break;
        if (ix < lang_name.len - 1) {
            lang_name[ix] = std.ascii.toLower(c1);
            ix += 1;
        }
    }
    if (phonemes.lookupPhonemeTable(lang_name[0..ix])) |n| {
        if (n > 0) {
            phonemes.selectPhonemeTable(n);
            word_phonemes[0] = defs.phonSWITCH;
            word_phonemes[1] = @intCast(n);
            word_phonemes[2] = 0;
        }
    }
}

fn translateWord2(tr: *Translator, word: [*]u8, wtab: [*]WordTab, wtab_remaining: i32, pre_pause_in: i32) u32 {
    var pre_pause = pre_pause_in;
    var flags: u32 = 0;
    var stress: i32 = 0;
    var next_stress: i32 = 1;
    var next_tone: u8 = 0;
    var srcix: u16 = 0;
    var found_dict_flag: u16 = 0;
    var max_stress: i32 = -1;
    var max_stress_ix: usize = 0;
    var prev_vowel: i32 = -1;
    var first_phoneme = true;
    var bad_phoneme: i32 = 0;
    var word_copy: [defs.N_WORD_BYTES + 1]u8 = @splat(0);
    var word_replaced: [defs.N_WORD_BYTES + 32]u8 = @splat(0);

    var len: u32 = wtab[0].length;
    if (len > 31) len = 31;
    const source_ix: u16 = @intCast((@as(u32, wtab[0].sourceix) & 0x7ff) | (len << 11)); // bits 0-10 sourceix, bits 11-15 word length

    const word_flags: u32 = wtab[0].flags;

    if (st.n_ph_list2 >= defs.N_PHONEME_LIST - 2) {
        // No room, can't translate anything
        return 0;
    }

    if (word[0] == 0 or (word_flags & defs.FLAG_DELETE_WORD) != 0) {
        // nothing to translate.
        st.word_phonemes[0] = 0;
        return 0;
    }

    if (st.n_ph_list2 >= defs.N_PHONEME_LIST - 7 - 2) {
        // We may require up to 7 phonemes, plus the 2 phonemes from the caller, can't translate safely
        return 0;
    }

    // after a $pause word attribute, ignore a $pause attribute on the next two words
    if (tr.prepause_timeout > 0) tr.prepause_timeout -= 1;

    if ((st.option_sayas & 0xf0) == 0x10) {
        if ((word_flags & defs.FLAG_FIRST_WORD) == 0) {
            // SAYAS_CHARS, SAYAS_GLYPHS, or SAYAS_SINGLECHARS.  Pause between each word.
            pre_pause += 4;
        }
    }

    var p: [*]u8 = &st.word_phonemes;
    if ((word_flags & defs.FLAG_PHONEMES) != 0) {
        // The input is in phoneme mnemonics, not language text
        if (word[0] == '_' and word[1] == '^' and word[2] == '_') {
            switchLanguage(word, &st.word_phonemes);
        } else {
            _ = dict.EncodePhonemes(word, &st.word_phonemes, &bad_phoneme);
        }
        flags = defs.FLAG_FOUND;
    } else {
        var ix: usize = 0;
        while (true) {
            const c2 = word[ix];
            word_copy[ix] = c2;
            if (!(c2 != ' ' and c2 != 0 and ix < defs.N_WORD_BYTES)) break;
            ix += 1;
        }
        const word_copy_len = ix;

        word_replaced[2] = 0;
        flags = translateWordWithBounds(tr, word, wtab, wtab_remaining, word_replaced[2..].ptr, 0);

        if ((flags & defs.FLAG_SPELLWORD) != 0) {
            // re-translate the word as individual letters, separated by spaces
            @memcpy(word[0..word_copy_len], word_copy[0..word_copy_len]);
            return flags;
        }

        if ((flags & defs.FLAG_COMBINE) != 0 and wtab_remaining > 1 and ((wtab + 1)[0].flags & defs.FLAG_PHONEMES) == 0) {
            combineFlag(tr, wtab, wtab_remaining, word, &flags, p, &st.word_phonemes);
        }

        if (p[0] == defs.phonSWITCH) {
            // This word uses a different language, which is not ported yet
            // (C translates it with translator2): name its letters instead.
            @memcpy(word[0..word_copy_len], word_copy[0..word_copy_len]);
            tw.SpellForeignWord(tr, word, &st.word_phonemes);
        }

        if ((word_flags & defs.FLAG_HYPHEN) == 0) {
            if ((flags & defs.FLAG_PAUSE1) != 0) {
                if (pre_pause < 1) pre_pause = 1;
            }
            if ((flags & defs.FLAG_PREPAUSE) != 0 and (word_flags & (defs.FLAG_LAST_WORD | defs.FLAG_FIRST_WORD)) == 0 and
                ((wtab - 1)[0].flags & defs.FLAG_FIRST_WORD) == 0 and tr.prepause_timeout == 0)
            {
                // the word is marked in the dictionary list with $pause
                if (pre_pause < 4) pre_pause = 4;
                tr.prepause_timeout = 3;
            }
        }
        // (option_emphasis >= 3 is only set by embedded commands)
    }

    stress = 0;
    next_stress = 1;
    srcix = 0;
    max_stress = -1;

    found_dict_flag = 0;
    if ((flags & defs.FLAG_FOUND) != 0 and (flags & defs.FLAG_TEXTMODE) == 0) found_dict_flag = defs.SFLAG_DICTIONARY;

    // Each iteration may require up to 1 phoneme
    // and after this loop we may require up to 7 phonemes
    // and our caller requires 2 phonemes
    while (pre_pause > 0 and st.n_ph_list2 < defs.N_PHONEME_LIST - 7 - 2) {
        // add pause phonemes here. Either because of punctuation (brackets or quotes) in the
        // text, or because the word is marked in the dictionary lookup as a conjunction
        if (pre_pause > 1) {
            setPlist2(&st.ph_list2[st.n_ph_list2], defs.phonPAUSE);
            st.n_ph_list2 += 1;
            pre_pause -= 2;
        } else {
            setPlist2(&st.ph_list2[st.n_ph_list2], defs.phonPAUSE_NOLINK);
            st.n_ph_list2 += 1;
            pre_pause -= 1;
        }
        tr.end_stressed_vowel = 0; // forget about the previous word
        tr.prev_dict_flags[0] = 0;
        tr.prev_dict_flags[1] = 0;
    }
    const plist2_ix = st.n_ph_list2;
    // From here we may require up to 4+1+3 phonemes

    // This may require up to 4 phonemes
    if (st.option_capitals == 1 and (word_flags & defs.FLAG_FIRST_UPPER) != 0) {
        setPlist2(&st.ph_list2[st.n_ph_list2], defs.phonPAUSE_SHORT);
        st.n_ph_list2 += 1;
        setPlist2(&st.ph_list2[st.n_ph_list2], defs.phonCAPITAL);
        st.n_ph_list2 += 1;
        if ((word_flags & defs.FLAG_ALL_UPPER) != 0 and isAlpha(word[1])) {
            // word > 1 letter and all capitals
            setPlist2(&st.ph_list2[st.n_ph_list2], defs.phonPAUSE_SHORT);
            st.n_ph_list2 += 1;
            setPlist2(&st.ph_list2[st.n_ph_list2], defs.phonCAPITAL);
            st.n_ph_list2 += 1;
        }
    }

    // remove initial pause from a word if it follows a hyphen
    if ((word_flags & defs.FLAG_HYPHEN) != 0 and phonemes.phoneme_tab[p[0]].?.type == defs.phPAUSE) p += 1;

    // Each iteration may require up to 1 phoneme
    // and after this loop we may require up to 3 phonemes
    // and our caller requires 2 phonemes
    while (true) {
        const ph_code = p[0];
        p += 1;
        if (ph_code == 0 or st.n_ph_list2 >= defs.N_PHONEME_LIST - 3 - 2) break;

        if (ph_code == 255) continue; // unknown phoneme

        // Add the phonemes to the first stage phoneme list (ph_list2)
        const ph = phonemes.phoneme_tab[ph_code] orelse {
            std.debug.print("Invalid phoneme code {d}\n", .{ph_code});
            continue;
        };

        const n = st.n_ph_list2;
        if (ph_code == defs.phonSWITCH) {
            st.ph_list2[n].phcode = ph_code;
            st.ph_list2[n].stresslevel = 0;
            st.ph_list2[n].sourceix = 0;
            st.ph_list2[n].synthflags = 0;
            st.ph_list2[n].tone_ph = p[0];
            st.n_ph_list2 += 1;
            phonemes.selectPhonemeTable(p[0]);
            p += 1;
        } else if (ph.type == defs.phSTRESS) {
            // don't add stress phonemes codes to the list, but give their stress
            // value to the next vowel phoneme
            // std_length is used to hold stress number or (if >10) a tone number for a tone language
            if (ph.program == 0) {
                next_stress = ph.std_length;
            } else {
                // for tone languages, the tone number for a syllable follows the vowel
                if (prev_vowel >= 0) {
                    st.ph_list2[U(prev_vowel)].tone_ph = ph_code;
                } else {
                    next_tone = ph_code; // no previous vowel, apply to the next vowel
                }
            }
        } else if (ph_code == defs.phonSYLLABIC) {
            // mark the previous phoneme as a syllabic consonant
            prev_vowel = @as(i32, @intCast(n)) - 1;
            st.ph_list2[U(prev_vowel)].synthflags |= defs.SFLAG_SYLLABLE;
            st.ph_list2[U(prev_vowel)].stresslevel = @intCast(next_stress);
        } else if (ph_code == defs.phonLENGTHEN) {
            st.ph_list2[n - 1].synthflags |= defs.SFLAG_LENGTHEN;
        } else if (ph_code == defs.phonEND_WORD) {
            // a || symbol in a phoneme string was used to indicate a word boundary
            // Don't add this phoneme to the list, but make sure the next phoneme has
            // a newword indication
            srcix = source_ix + 1;
        } else if (ph_code == defs.phonX1) {
            // a language specific action
            flags |= defs.FLAG_DOUBLING;
        } else {
            st.ph_list2[n].phcode = ph_code;
            st.ph_list2[n].tone_ph = 0;
            st.ph_list2[n].synthflags = found_dict_flag;
            st.ph_list2[n].sourceix = srcix;
            srcix = 0;

            if (ph.type == defs.phVOWEL) {
                stress = next_stress;
                next_stress = 1; // default is 'unstressed'

                if (stress >= 4) any_stressed_words = true;

                if (prev_vowel >= 0 and (@as(i32, @intCast(n)) - 1) != prev_vowel) {
                    st.ph_list2[n - 1].stresslevel = @intCast(stress); // set stress for previous consonant
                }

                st.ph_list2[n].synthflags |= defs.SFLAG_SYLLABLE;
                prev_vowel = @intCast(n);

                if (stress > max_stress) {
                    max_stress = stress;
                    max_stress_ix = n;
                }
                if (next_tone != 0) {
                    st.ph_list2[n].tone_ph = next_tone;
                    next_tone = 0;
                }
            } else {
                if (first_phoneme and (tr.prev_dict_flags[0] & defs.FLAG_DOUBLING) != 0) {
                    // double the initial consonant if the previous word is marked with a flag
                    st.ph_list2[n].synthflags |= defs.SFLAG_LENGTHEN;
                }
            }

            st.ph_list2[n].stresslevel = @intCast(stress);
            st.n_ph_list2 += 1;
            first_phoneme = false;
        }
    }
    // From here, we may require up to 3 phonemes

    // This may require up to 1 phoneme
    if ((word_flags & defs.FLAG_COMMA_AFTER) != 0) {
        setPlist2(&st.ph_list2[st.n_ph_list2], defs.phonPAUSE_CLAUSE);
        st.n_ph_list2 += 1;
    }

    // don't set new-word if there is a hyphen before it
    if ((word_flags & defs.FLAG_HYPHEN) == 0) st.ph_list2[plist2_ix].sourceix = source_ix;

    tr.end_stressed_vowel = 0;
    if (stress >= 4 and phonemes.phoneme_tab[st.ph_list2[st.n_ph_list2 - 1].phcode].?.type == defs.phVOWEL) {
        tr.end_stressed_vowel = 1; // word ends with a stressed vowel
    }

    if ((flags & defs.FLAG_STRESS_END2) != 0) {
        // this's word's stress could be increased later
        st.ph_list2[max_stress_ix].synthflags |= defs.SFLAG_PROMOTE_STRESS;
    }

    tr.prev_dict_flags[0] = @bitCast(flags);
    return flags;
}

/// handle .replace rule in xx_rules file
fn isStrTotallyNull(p: [*]const u8, size: usize) bool {
    for (0..size) |i| {
        if (p[i] != 0) return false;
    }
    return true;
}

var ignore_next_n: i32 = 0;

fn findReplacementChars(tr: *Translator, pfrom: *[*]const u8, c: i32, next: CP, ignore_n: *i32) ?CP {
    _ = tr;
    var from = pfrom.*;
    while (!isStrTotallyNull(from, 4)) {
        var fc: i32 = 0; // from character
        var nc: i32 = c; // next character
        var match_next = next;

        pfrom.* = from;

        from += util.utf8_in(&fc, from);
        if (nc == fc) {
            if (from[0] == 0) return from + 1;

            var matched = true;
            var nmatched: i32 = 0;
            while (from[0] != 0) {
                from += util.utf8_in(&fc, from);

                match_next += util.utf8_in(&nc, match_next);
                nc = towlower2Static(nc);

                if (nc != fc) {
                    matched = false;
                } else {
                    nmatched += 1;
                }
            }

            if (matched) {
                ignore_n.* = nmatched;
                return from + 1;
            }
        }

        // replacement 'from' string (skip the remaining part, if any)
        while (from[0] != 0) from += 1;
        from += 1;

        // replacement 'to' string
        while (from[0] != 0) from += 1;
        from += 1;
    }
    return null;
}

fn towlower2Static(c: i32) i32 {
    return towlower2(c, &st.translator);
}

/// handle .replace rule in xx_rules file
fn substituteChar(tr: *Translator, c: i32, next_in: i32, next: CP, insert: *i32, wordflags: *u32) i32 {
    var c2: i32 = ' ';
    var upper_case = false;

    if (ignore_next_n > 0) {
        ignore_next_n -= 1;
        return 8;
    }

    if (c == 0) return 0;

    var from: [*]const u8 = tr.langopts.replace_chars orelse return c;

    // there is a list of character codes to be substituted with alternative codes
    var c_lower = c;
    if (iswupper(c)) {
        c_lower = towlower2(c, tr);
        upper_case = true;
    }

    var to: CP = findReplacementChars(tr, &from, c_lower, next, &ignore_next_n) orelse return c; // no substitution

    var new_c: i32 = 0;
    to += util.utf8_in(&new_c, to);
    if (to[0] != 0) {
        // there is a second character to be inserted
        // don't convert the case of the second character unless the next letter is also upper case
        to += util.utf8_in(&c2, to);
        if (upper_case and iswupper(next_in)) c2 = @bitCast(util.towupper(@bitCast(c2)));
        insert.* = c2;
    }

    if (upper_case) new_c = @bitCast(util.towupper(@bitCast(new_c)));

    wordflags.* |= defs.FLAG_CHAR_REPLACED;
    return new_c;
}

/// Map a stylized Latin letter or digit to plain ASCII. Returns 0 if c is not one of these.
fn normalizeStyledLatin(c: i32) i32 {
    // Mathematical Alphanumeric Symbols
    if (c >= 0x1d400 and c <= 0x1d7ff) {
        if (c >= 0x1d7ce) return '0' + @mod(c - 0x1d7ce, 10); // five styles of digits 0-9
        if (c <= 0x1d6a3) {
            // 13 styles of 52 letters, each laid out A-Z then a-z
            const o = @mod(c - 0x1d400, 52);
            return if (o < 26) 'A' + o else 'a' + (o - 26);
        }
        if (c == 0x1d6a4) return 'i'; // italic dotless i
        if (c == 0x1d6a5) return 'j'; // italic dotless j
        return 0; // Greek styles (1d6a8..1d7cd): left unchanged
    }

    // Fullwidth Latin letters and digits
    if (c >= 0xff21 and c <= 0xff3a) return 'A' + (c - 0xff21);
    if (c >= 0xff41 and c <= 0xff5a) return 'a' + (c - 0xff41);
    if (c >= 0xff10 and c <= 0xff19) return '0' + (c - 0xff10);

    // Letters reserved in the math block because they are unified with the Letterlike Symbols block
    return switch (c) {
        0x210e => 'h',
        0x212c => 'B',
        0x2130 => 'E',
        0x2131 => 'F',
        0x210b => 'H',
        0x2110 => 'I',
        0x2112 => 'L',
        0x2133 => 'M',
        0x211b => 'R',
        0x212f => 'e',
        0x210a => 'g',
        0x2134 => 'o',
        0x212d => 'C',
        0x210c => 'H',
        0x2111 => 'I',
        0x211c => 'R',
        0x2128 => 'Z',
        0x2102 => 'C',
        0x210d => 'H',
        0x2115 => 'N',
        0x2119 => 'P',
        0x211a => 'Q',
        0x211d => 'R',
        0x2124 => 'Z',
        else => 0,
    };
}

const hangul_compatibility = [0x34]u8{
    0,    0x00, 0x01, 0xaa, 0x02, 0xac, 0xad, 0x03,
    0x04, 0x05, 0xb0, 0xb1, 0xb2, 0xb3, 0xb4, 0xb4,
    0xb6, 0x06, 0x07, 0x08, 0xb9, 0x09, 0x0a, 0xbc,
    0x0c, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12, 0x61,
    0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
    0x6a, 0x6b, 0x6c, 0x6d, 0x6e, 0x6f, 0x70, 0x71,
    0x72, 0x73, 0x74, 0x75,
};

/// To allow language specific examination and replacement of characters
fn translateChar(tr: *Translator, ptr: CP, c_in: i32, next_in: i32, insert: *i32, wordflags: *u32) i32 {
    var c = c_in;
    const styled = normalizeStyledLatin(c);
    if (styled != 0) return styled;

    // check for Korean Hangul letters
    var code = c - 0xac00;
    if (code >= 0 and c <= 0xd7af) {
        // break a syllable hangul into 2 or 3 individual jamo
        const initial = @divTrunc(@divTrunc(code, 28), 21);
        const medial = @mod(@divTrunc(code, 28), 21);
        const final = @mod(code, 28);

        if (initial == 11) {
            // null initial
            c = medial + 0x1161;
            if (final > 0) insert.* = final + 0x11a7;
        } else {
            // extract the initial and insert the remainder with a null initial
            c = initial + 0x1100;
            insert.* = (11 * 28 * 21) + (medial * 28) + final + 0xac00;
        }
        return c;
    }
    code = c - 0x3130;
    if (code >= 0 and code < 0x34) {
        // Hangul compatibility jamo
        return @as(i32, hangul_compatibility[U(code)]) + 0x1100;
    }

    // handle .replace rule in xx_rules file
    return substituteChar(tr, c, next_in, ptr, insert, wordflags);
}

fn calcWordLength(source_index: i32, charix_top: i32, words: []WordTab, word_count: usize) u8 {
    var j: i32 = source_index;
    while (j < charix_top and charix[U(j)] <= 0) j += 1; // skip blanks
    words[word_count].sourceix = @bitCast(charix[U(j)]);
    var k: i32 = 0;
    while (charix[U(j)] != 0) {
        // count the number of characters (excluding multibyte continuation bytes)
        if (charix[U(j)] != -1) k += 1;
        j += 1;
    }
    return @truncate(@as(u32, @intCast(k)));
}

// ---------------------------------------------------------------------------
// TranslateClause

/// Translate the next clause of the text set with readclause.SetText().  The
/// result is in st.phoneme_list / st.n_phoneme_list.  Same as TranslateClause
/// except we also get the clause terminator used (full stop, comma, etc.).
pub fn TranslateClauseWithTerminator(tr: *Translator, tone_out: ?*i32, terminator_out: ?*i32) void {
    var ix: i32 = 0;
    var c: i32 = 0;
    var cc: i32 = 0;
    var source_index: i32 = 0;
    var source_index_word: i32 = 0;
    var prev_in: i32 = 0;
    var prev_out: i32 = ' ';
    var prev_in_save: i32 = 0;
    var next_in: i32 = 0;
    var next_in_nbytes: usize = 0;
    var char_inserted: i32 = 0;
    var clause_pause: i32 = 0;
    var pre_pause_add: i32 = 0;
    var all_upper_case: u32 = defs.FLAG_ALL_UPPER;
    var alpha_count: i32 = 0;
    var finished = false;
    var single_quoted = false;
    var phoneme_mode = false;
    var dict_flags: u32 = 0; // returned from dictionary lookup
    var word_flags: u32 = 0; // set here
    var next_word_flags: u32 = 0;
    var new_sentence2: bool = false;
    var letter_count: i32 = 0;
    var space_inserted = false;
    var syllable_marked = false;
    var decimal_sep_count = false;
    var charix_top: i32 = 0;

    const words = words_store[1..];
    var word_count: usize = 0; // index into words
    var tone: i32 = 0;

    st.pre_pause = 0;
    any_stressed_words = false;

    readclause.clause_start_char = readclause.count_characters;
    if (readclause.clause_start_char < 0) readclause.clause_start_char = 0;

    @memset(&charix, 0);
    @memset(&words_store, .{});
    @memset(&num_wtab_store, .{});
    const terminator_rc = readclause.ReadClause(tr, source[0..defs.N_TR_SOURCE], &charix, &charix_top, &tone);
    var terminator: i32 = terminator_rc;

    if (terminator_out) |t| t.* = terminator;

    if (tone_out) |t| {
        if (tone == 0) {
            t.* = (terminator & defs.CLAUSE_INTONATION_TYPE) >> 12; // tone type not overridden in ReadClause, use default
        } else {
            t.* = tone; // override tone type
        }
    }

    charix[U(charix_top + 1)] = 0;
    charix[U(charix_top + 2)] = 0x7fff;
    charix[U(charix_top + 3)] = 0;

    clause_pause = (terminator & defs.CLAUSE_PAUSE) * 10; // mS
    if ((terminator & defs.CLAUSE_PAUSE_LONG) != 0) clause_pause = clause_pause * 32; // pause value is *320mS not *10mS

    {
        var pi: usize = 0;
        while (source[pi] != 0) : (pi += 1) {
            if (!util.isspace2(source[pi])) break;
        }
        if (source[pi] == 0) {
            // No characters except spaces. This is not a sentence.
            // Don't add this pause, just make up the previous pause to this value;
            clause_pause -= max_clause_pause;
            if (clause_pause < 0) clause_pause = 0;

            if (new_sentence) terminator |= defs.CLAUSE_TYPE_SENTENCE; // carry forward an end-of-sentence indicator
            max_clause_pause += clause_pause;
            new_sentence2 = false;
        } else {
            max_clause_pause = clause_pause;
            new_sentence2 = new_sentence;
        }
    }
    tr.clause_terminator = terminator;

    if (new_sentence2) {
        count_sentences += 1;
        if (skip_sentences > 0) {
            skip_sentences -= 1;
            if (skip_sentences == 0) skipping_text = false;
        }
    }

    st.ph_list2[0] = .{};
    st.ph_list2[0].phcode = defs.phonPAUSE_SHORT;

    st.n_ph_list2 = 1;
    tr.prev_last_stress = 0;
    tr.prepause_timeout = 0;
    tr.expect_verb = 0;
    tr.expect_noun = 0;
    tr.expect_past = 0;
    tr.expect_verb_s = 0;
    tr.phonemes_repeat_count = 0;
    tr.end_stressed_vowel = 0;
    tr.prev_dict_flags[0] = 0;
    tr.prev_dict_flags[1] = 0;

    word_count = 0;
    word_flags = 0;
    next_word_flags = 0;

    sbuf[0] = 0;
    sbuf[1] = ' ';
    sbuf[2] = ' ';
    ix = 3;
    prev_in = ' ';

    words[0].start = @intCast(ix);
    words[0].flags = 0;

    words[0].length = calcWordLength(source_index, charix_top, words, 0);

    var prev_out2: i32 = 0;
    while (!finished and ix < @as(i32, sbuf.len - 16) - 1) {
        prev_out2 = prev_out;
        _ = util.utf8_in2(&prev_out, sbuf[U(ix - 1)..].ptr, true);

        if (tr.langopts.tone_numbers != 0 and isDigit09(prev_out) and isAlpha(prev_out2)) {
            // tone numbers can be part of a word, consider them as alphabetic
            prev_out = 'a';
        }

        if (prev_in_save != 0) {
            prev_in = prev_in_save;
            prev_in_save = 0;
        } else if (source_index > 0) {
            _ = util.utf8_in2(&prev_in, source[U(source_index - 1)..].ptr, true);
        }

        const prev_source_index = source_index;

        if (char_inserted != 0) {
            c = char_inserted;
            char_inserted = 0;
        } else {
            source_index += @intCast(util.utf8_in(&cc, source[U(source_index)..].ptr));
            c = cc;
        }

        if (c == 0) {
            finished = true;
            c = ' ';
            next_in = ' ';
            next_in_nbytes = 0;
        } else {
            next_in_nbytes = util.utf8_in(&next_in, source[U(source_index)..].ptr);
        }

        // (embedded commands, CTRL_EMBEDDED, are not supported)

        if (phoneme_mode) {
            all_upper_case = defs.FLAG_PHONEMES;

            if (c == ']' and next_in == ']') {
                phoneme_mode = false;
                source_index += 1;
                c = ' ';
            }
        } else {
            // speak as words
            if (c == 0x92 or c == 0xb4 or c == 0x2019 or c == 0x2032) {
                c = '\''; // 'microsoft' quote or sexed closing single quote, or prime - possibly used as apostrophe
            }

            if ((c == 0x2018 or c == '?') and isAlpha(prev_out) and isAlpha(next_in)) {
                // ? between two letters may be a smart-quote replaced by ?
                c = '\'';
            }

            if (c == defs.CHAR_EMPHASIS) {
                // this character is a marker that the previous word is the focus of the clause
                c = ' ';
                word_flags |= defs.FLAG_FOCUS;
            }

            if (c == defs.CHAR_COMMA_BREAK) {
                c = ' ';
                word_flags |= defs.FLAG_COMMA_AFTER;
            }
            // language specific character translations
            c = translateChar(tr, source[U(source_index)..].ptr, c, next_in, &char_inserted, &word_flags);
            if (c == 8) continue; // ignore this character

            if (c == 0xfe0e or c == 0xfe0f) continue; // variation selector (text/emoji presentation style), not spoken

            if (char_inserted != 0) next_in = char_inserted;

            // allow certain punctuation within a word (usually only apostrophe)
            if (!isAlpha(c) and !isSpace(c) and !inWList(tr.punct_within_word, c)) {
                if (isAlpha(prev_out)) {
                    if (tr.langopts.tone_numbers != 0 and isDigit09(c) and !isDigit09(next_in)) {
                        // allow a tone number as part of the word
                    } else if (c == 0x200d and isEmoji(prev_out) and isEmoji(next_in)) {
                        // keep U+200D ZERO WIDTH JOINER between two emoji in the word,
                        // so the sequence can match a multi-codepoint emoji dictionary entry
                    } else if (isEmojiTag(c) and isEmoji(prev_out)) {
                        // keep the tag characters of an emoji tag sequence in the word
                        // (black flag + tag letters "gbsct" + cancel tag = flag of Scotland)
                    } else {
                        c = ' '; // ensure we have an end-of-word terminator
                        space_inserted = true;
                    }
                }
            }

            if (iswdigit(prev_out)) {
                if (!iswdigit(c) and c != '.' and c != ',' and c != ' ') {
                    c = ' '; // terminate digit string with a space
                    space_inserted = true;
                }
            } else { // Prev output is not digit
                if (prev_in == ',') {
                    // Workaround for several consecutive commas — replace current character with space
                    if (c == ',') c = ' ';
                } else {
                    decimal_sep_count = false;
                }
            }

            if (c == '[') {
                if (next_in == 2 or (next_in == '[' and option_phoneme_input)) {
                    //  "[\002" is used internally to start phoneme mode
                    phoneme_mode = true;
                    source_index += 1;
                    continue;
                }
            }

            if (isAlpha(c)) {
                var emoji_join = false;
                var emoji_break = false;

                alpha_count += 1;
                if (prev_out == 0x200d and isEmoji(c)) {
                    // ZWJ: continue the emoji sequence only if the current word began with an emoji
                    var wc_first: i32 = 0;
                    _ = util.utf8_in(&wc_first, sbuf[words[word_count].start..].ptr);
                    emoji_join = isEmoji(wc_first);
                } else if (isEmoji(c) and isEmoji(prev_out)) {
                    // Two adjacent emoji only share a token when they form a sequence
                    // that the emoji dictionary has a key for.
                    if (util.IsEmojiModifier(@bitCast(c))) {
                        // skin tone modifier, part of the preceding emoji
                    } else if (isRegionalIndicator(c) and isRegionalIndicator(prev_out)) {
                        // A flag is exactly two regional indicators: an odd count in
                        // the word so far completes a flag, an even one starts the next.
                        var n_ri: u32 = 0;
                        var j: i32 = ix;
                        while (j > words[word_count].start) {
                            var wc_ri: i32 = 0;
                            _ = util.utf8_in2(&wc_ri, sbuf[U(j - 1)..].ptr, true);
                            if (!isRegionalIndicator(wc_ri)) break;
                            n_ri += 1;
                            j -= 4; // a regional indicator is 4 bytes in UTF-8
                        }
                        emoji_break = (n_ri & 1) == 0;
                    } else {
                        emoji_break = true;
                    }
                }
                // Start a new word where an adjacent letter's script is foreign to
                // English, so each run is translated on its own.
                const c_foreign = util.isForeignAlphabet(@bitCast(c));
                const prev_foreign = util.isForeignAlphabet(@bitCast(prev_out));

                if (emoji_join) {
                    // continuation of a ZWJ emoji sequence: not a word boundary
                } else if (emoji_break or !isAlpha(prev_out) or isEmoji(c) != isEmoji(prev_out) or c_foreign != prev_foreign) {
                    if (!inWList(tr.punct_within_word, prev_out)) letter_count = 0; // don't reset count for an apostrophy within a word

                    if (prev_out != ' ' and !inWList(tr.punct_within_word, prev_out)) {
                        // start of word, insert space if not one there already
                        c = ' ';
                        space_inserted = true;

                        if (!util.IsBracket(prev_out)) next_word_flags |= defs.FLAG_NOSPACE; // ?? perhaps only set FLAG_NOSPACE for . - /  (hyphenated words, URLs, etc)
                    } else {
                        if (iswupper(c)) word_flags |= defs.FLAG_FIRST_UPPER;

                        if (prev_out == ' ' and iswdigit(sbuf[U(ix - 2)]) and !iswdigit(prev_in)) {
                            // word, following a number, but with a space between
                            // Add an extra space, to distinguish "2 a" from "2a"
                            sbuf[U(ix)] = ' ';
                            ix += 1;
                            words[word_count].start += 1;
                        }
                    }
                }

                if (c != ' ') {
                    letter_count += 1;
                    // (letter_bits_offset is 0 for English)
                }

                if (iswupper(c)) {
                    c = towlower2(c, tr);

                    if (tr.langopts.param[defs.LOPT_CAPS_IN_WORD] != 0) {
                        if (!syllable_marked) {
                            char_inserted = c;
                            c = 0x2c8; // stress marker
                            syllable_marked = true;
                        }
                    } else {
                        if (iswlower(prev_in)) {
                            // lower case followed by upper case, possibly CamelCase
                            // (UpperCaseInWord() is always false for English)
                            if (prev_out != ' ') { // start a new word
                                c = ' ';
                                space_inserted = true;
                                prev_in_save = c;
                            }
                        } else if (c != ' ' and iswupper(prev_in) and iswlower(next_in)) {
                            var next2_in: i32 = 0;
                            _ = util.utf8_in(&next2_in, source[U(source_index) + next_in_nbytes ..].ptr);

                            if (prev_out != ' ' and isAlpha(next2_in)) {
                                // changing from upper to lower case, start new word at the last uppercase, if 3 or more letters
                                c = ' ';
                                space_inserted = true;
                                prev_in_save = c;
                                next_word_flags |= defs.FLAG_NOSPACE;
                            }
                        }
                    }
                } else {
                    if (all_upper_case != 0 and letter_count > 2) {
                        // Flag as plural only English
                        if (tr.translator_name == defs.L('e', 'n') and c == 's' and next_in == ' ') {
                            c = ' ';
                            all_upper_case |= defs.FLAG_HAS_PLURAL;

                            if (sbuf[U(ix - 1)] == '\'') sbuf[U(ix - 1)] = ' ';
                        } else {
                            all_upper_case = 0; // current word contains lower case letters, not "'s"
                        }
                    } else {
                        all_upper_case = 0;
                    }
                }
            } else if (c == '-') {
                if (!isSpace(prev_in) and isAlpha(next_in)) {
                    if (prev_out != ' ') {
                        // previous 'word' not yet ended (not alpha or numeric), start new word now.
                        c = ' ';
                        space_inserted = true;
                    } else {
                        // '-' between two letters is a hyphen, treat as a space
                        word_flags |= defs.FLAG_HYPHEN;
                        if (word_count > 0) words[word_count - 1].flags |= defs.FLAG_HYPHEN_AFTER;
                        c = ' ';
                    }
                } else if (prev_in == ' ' and next_in == ' ') {
                    // ' - ' dash between two spaces, treat as pause
                    c = ' ';
                    pre_pause_add = 4;
                } else if (next_in == '-') {
                    // double hyphen, treat as pause
                    source_index += 1;
                    c = ' ';
                    pre_pause_add = 4;
                } else if (prev_out == ' ' and isAlpha(prev_out2) and !isAlpha(prev_in)) {
                    // insert extra space between a word + space + hyphen, to distinguish 'a -2' from 'a-2'
                    sbuf[U(ix)] = ' ';
                    ix += 1;
                    words[word_count].start += 1;
                }
            } else if (c == '.') {
                if (prev_out == '.') {
                    // multiple dots, separate by spaces. Note >3 dots has been replaced by elipsis
                    c = ' ';
                    space_inserted = true;
                } else if (word_count > 0 and (words[word_count - 1].flags & defs.FLAG_NOSPACE) == 0 and isAlpha(prev_in)) {
                    // dot after a word, with space following, probably an abbreviation
                    words[word_count - 1].flags |= defs.FLAG_HAS_DOT;

                    if (isSpace(next_in) or next_in == '-') c = ' '; // remove the dot if it's followed by a space or hyphen, so that it's not pronounced
                }
            } else if (c == '\'') {
                if (((prev_in == '.' and next_in == 's') or iswalnum(prev_in)) and isAlpha(next_in)) {
                    // between two letters, or in an abbreviation (eg. u.s.a.'s). Consider the apostrophe as part of the word
                    single_quoted = false;
                } else if ((tr.langopts.param[defs.LOPT_APOSTROPHE] & 1) != 0 and isAlpha(next_in)) {
                    single_quoted = false; // apostrophe at start of word is part of the word
                } else if ((tr.langopts.param[defs.LOPT_APOSTROPHE] & 2) != 0 and isAlpha(prev_in)) {
                    single_quoted = false; // apostrophe at end of word is part of the word
                } else if (inWList(tr.char_plus_apostrophe, prev_in) and prev_out2 == ' ') {
                    // consider single character plus apostrophe as a word
                    single_quoted = false;
                    if (next_in == ' ') source_index += 1; // skip following space
                } else {
                    if (prev_out == 's' and !single_quoted) {
                        // looks like apostrophe after an 's'
                        c = ' ';
                    } else {
                        single_quoted = isSpace(prev_out);

                        pre_pause_add = 4; // single quote
                        c = ' ';
                    }
                }
            } else if (c == '_') {
                c = ' '; // various characters to treat as space (breaks[])
            } else if (iswdigit(c)) {
                if (tr.langopts.tone_numbers != 0 and isAlpha(prev_out) and !isDigit(next_in)) {
                    //
                } else if (prev_out != ' ' and !iswdigit(prev_out)) {
                    if (prev_out != tr.langopts.decimal_sep or (decimal_sep_count and tr.langopts.decimal_sep == ',')) {
                        c = ' ';
                        space_inserted = true;
                    } else {
                        decimal_sep_count = true;
                    }
                } else if (prev_out == ' ' and isAlpha(prev_out2) and !isAlpha(prev_in)) {
                    // insert extra space between a word and a number, to distinguish 'a 2' from 'a2'
                    sbuf[U(ix)] = ' ';
                    ix += 1;
                    words[word_count].start += 1;
                }
            }
        }

        if (isSpace(c)) {
            if (prev_out == ' ') {
                word_flags |= defs.FLAG_MULTIPLE_SPACES;
                continue; // multiple spaces
            }

            if (cc == 0x09 or cc == 0x0a) next_word_flags |= defs.FLAG_MULTIPLE_SPACES; // tab or newline, not a simple space

            if (space_inserted) {
                // count the number of characters since the start of the word
                var j: i32 = 0;
                var k: i32 = source_index - 1;
                while (k >= source_index_word and charix[U(k)] != 0) {
                    if (charix[U(k)] > 0) j += 1; // don't count initial bytes of multi-byte character
                    k -= 1;
                }
                words[word_count].length = @truncate(@as(u32, @intCast(j)));
            }

            source_index_word = source_index;

            // end of 'word'
            sbuf[U(ix)] = ' ';
            ix += 1;

            if (word_count < defs.N_CLAUSE_WORDS - 1 and ix > words[word_count].start) {
                if (alpha_count == 0) {
                    all_upper_case &= ~@as(u32, defs.FLAG_ALL_UPPER);
                }
                words[word_count].pre_pause = @truncate(@as(u32, @intCast(st.pre_pause)));
                words[word_count].flags |= (all_upper_case | word_flags);

                if (st.pre_pause > 0) {
                    // insert an extra space before the word, to prevent influence from previous word across the pause
                    var j: i32 = ix;
                    while (j > words[word_count].start) : (j -= 1) sbuf[U(j)] = sbuf[U(j - 1)];
                    sbuf[U(j)] = ' ';
                    words[word_count].start += 1;
                    ix += 1;
                }

                word_count += 1;
                words[word_count].start = @intCast(ix);
                words[word_count].flags = 0;

                words[word_count].length = calcWordLength(source_index, charix_top, words, word_count);

                word_flags = next_word_flags;
                next_word_flags = 0;
                st.pre_pause = 0;
                all_upper_case = defs.FLAG_ALL_UPPER;
                alpha_count = 0;
                syllable_marked = false;
            }

            if (space_inserted) {
                source_index = prev_source_index; // rewind to the previous character
                char_inserted = 0;
                space_inserted = false;
            }
        } else {
            if (ix < defs.N_TR_SOURCE - 4) ix += @intCast(util.utf8_out(@bitCast(c), sbuf[U(ix)..].ptr));
        }
        if (pre_pause_add > st.pre_pause) st.pre_pause = pre_pause_add;
        pre_pause_add = 0;
    }

    tr.clause_buf = &sbuf;
    tr.clause_end = U(ix - 1);
    sbuf[U(ix)] = 0;
    words[0].pre_pause = 0; // don't add extra pause at beginning of clause
    words[word_count].pre_pause = 8;
    if (word_count > 0) {
        var wi: usize = word_count - 1;
        while (wi > 0 and util.IsBracket(sbuf[words[wi].start])) wi -= 1; // the last word is a bracket, mark the previous word as last
        words[wi].flags |= defs.FLAG_LAST_WORD;

        // FLAG_NOSPACE check to avoid recognizing  .mr  -mr
        if ((terminator & defs.CLAUSE_DOT_AFTER_LAST_WORD) != 0 and (words[word_count - 1].flags & defs.FLAG_NOSPACE) == 0) {
            words[word_count - 1].flags |= defs.FLAG_HAS_DOT;
        }
    }
    words[0].flags |= defs.FLAG_FIRST_WORD;

    // Each TranslateWord2 may require up to 7 phonemes
    // and after this loop we require 2 phonemes
    var wix: usize = 0;
    while (wix < word_count and st.n_ph_list2 < defs.N_PHONEME_LIST - 7 - 2) : (wix += 1) {
        var number_buf: [150]u8 = @splat(0);
        const num_wtab = num_wtab_store[1..];

        // start speaking at a specified word position in the text?
        count_words += 1;
        if (skip_words > 0) {
            skip_words -= 1;
            if (skip_words == 0) skipping_text = false;
        }
        if (skipping_text) continue;

        // digits should have been converted to Latin alphabet ('0' to '9')
        const word: [*]u8 = sbuf[words[wix].start..].ptr;
        var pw: [*]u8 = word;

        // (languages with 100000 numbers, break_numbers != BREAK_THOUSANDS, are not English)

        var n_digits: usize = 0;
        while (iswdigit(word[n_digits])) n_digits += 1; // count consecutive digits

        if (n_digits > 4 and n_digits <= 32) {
            // word is entirely digits, insert commas and break into 3 digit "words"
            var nw: usize = 0;

            number_buf[0] = ' ';
            number_buf[1] = ' ';
            number_buf[2] = ' ';
            var pn: [*]u8 = number_buf[3..].ptr;
            var nx: i32 = @intCast(n_digits);

            if (@as(i32, @intCast(n_digits)) > tr.langopts.max_digits or word[0] == '0') {
                words[wix].flags |= defs.FLAG_INDIVIDUAL_DIGITS;
            }

            const pn_limit = @intFromPtr(&number_buf) + number_buf.len - 20;
            while (@intFromPtr(pn) < pn_limit and nw < defs.N_CLAUSE_WORDS - 2) {
                const cx: i32 = pw[0];
                pw += 1;
                if (!isDigit09(cx) and cx != tr.langopts.decimal_sep) break;

                pn[0] = @intCast(cx);
                pn += 1;
                nx -= 1;
                if (nx > 0 and (tr.langopts.break_numbers & (@as(u32, 1) << @intCast(nx))) != 0) {
                    num_wtab[nw] = words[wix]; // copy the 'words' entry for each word of numbers
                    nw += 1;

                    if (tr.langopts.thousands_sep != ' ') {
                        pn[0] = @intCast(tr.langopts.thousands_sep);
                        pn += 1;
                    }
                    pn[0] = ' ';
                    pn += 1;

                    if ((words[wix].flags & defs.FLAG_INDIVIDUAL_DIGITS) == 0) {
                        if ((tr.langopts.break_numbers & (@as(u32, 1) << @intCast(nx - 1))) != 0) {
                            // the next group only has 1 digits, make it three
                            pn[0] = '0';
                            pn += 1;
                            pn[0] = '0';
                            pn += 1;
                        }
                        if ((tr.langopts.break_numbers & (@as(u32, 1) << @intCast(nx - 2))) != 0) {
                            // the next group only has 2 digits (eg. Indian languages), make it three
                            pn[0] = '0';
                            pn += 1;
                        }
                    }
                }
            }
            pw -= 1;
            num_wtab[nw] = words[wix]; // the original number word, and the word after it
            num_wtab[nw + 1] = words[wix + 1];
            const num_wtab_count: i32 = @intCast(nw + 2);

            var jj: usize = 1;
            while (jj <= nw) : (jj += 1) {
                num_wtab[jj].flags &= ~@as(u32, defs.FLAG_MULTIPLE_SPACES | defs.FLAG_EMBEDDED); // don't use these flags for subsequent parts when splitting a number
            }

            // include the next few characters, in case there are an ordinal indicator or other suffix
            {
                var copying = true;
                for (0..16) |si| {
                    if (copying and pw[si] == 0) copying = false;
                    pn[si] = if (copying) pw[si] else 0;
                }
                pn[16] = 0;
            }
            nw = 0;

            pw = number_buf[3..].ptr;
            while (@intFromPtr(pw) < @intFromPtr(pn) and nw < defs.N_CLAUSE_WORDS) {
                // keep wflags for each part, for FLAG_HYPHEN_AFTER
                dict_flags = translateWord2(tr, pw, num_wtab.ptr + nw, num_wtab_count - @as(i32, @intCast(nw)), words[wix].pre_pause);
                nw += 1;
                while (@intFromPtr(pw) < @intFromPtr(pn)) {
                    const ch = pw[0];
                    pw += 1;
                    if (ch == ' ') break;
                }
                words[wix].pre_pause = 0;
            }
        } else {
            st.pre_pause = 0;

            dict_flags = translateWord2(tr, word, words.ptr + wix, @as(i32, @intCast(word_count - wix)), words[wix].pre_pause);

            if (st.pre_pause > words[wix + 1].pre_pause) {
                words[wix + 1].pre_pause = @truncate(@as(u32, @intCast(st.pre_pause)));
                st.pre_pause = 0;
            }

            if ((dict_flags & defs.FLAG_SPELLWORD) != 0) {
                // redo the word, speaking single letters
                pw = word;
                while (pw[0] != ' ') {
                    @memset(&number_buf, 0);
                    @memset(number_buf[1..10], ' ');
                    var c_temp: i32 = 0;
                    const nb = util.utf8_in(&c_temp, pw);
                    @memcpy(number_buf[3..][0..nb], pw[0..nb]);
                    _ = translateWord2(tr, number_buf[3..].ptr, words.ptr + wix, @as(i32, @intCast(word_count - wix)), 0);
                    pw += nb;
                }
            }

            if ((dict_flags & (defs.FLAG_ALLOW_DOT | defs.FLAG_NEEDS_DOT)) != 0 and
                @as(i32, @intCast(wix)) == @as(i32, @intCast(word_count)) - 1 - st.dictionary_skipwords and
                (terminator & defs.CLAUSE_DOT_AFTER_LAST_WORD) != 0)
            {
                // probably an abbreviation such as Mr. or B. rather than end of sentence
                clause_pause = 10;
                if (tone_out) |t| t.* = 4;
            }
        }

        if ((dict_flags & defs.FLAG_SKIPWORDS) != 0) {
            // dictionary indicates skip next word(s)
            while (st.dictionary_skipwords > 0) {
                // Mark only words that exist in this clause.
                if (@as(i32, @intCast(wix)) + st.dictionary_skipwords < @as(i32, @intCast(word_count))) {
                    words[wix + U(st.dictionary_skipwords)].flags |= defs.FLAG_DELETE_WORD;
                }
                st.dictionary_skipwords -= 1;
            }
        }
    }

    // (embedded commands not yet processed: not supported)

    for (0..2) |k| {
        // terminate the clause with 2 PAUSE phonemes
        const p2 = &st.ph_list2[st.n_ph_list2 + k];
        p2.phcode = defs.phonPAUSE;
        p2.stresslevel = 0;
        p2.sourceix = @bitCast(@as(i16, @truncate(source_index)));
        p2.synthflags = 0;
    }
    st.n_ph_list2 += 2;

    if (readclause.Eof() and (word_count == 0 or st.option_endpause == 0)) clause_pause = 10;

    phonemelist.makePhonemeList(tr, clause_pause, new_sentence2);
    st.phoneme_list[defs.N_PHONEME_LIST].ph = null; // recognize end of phoneme_list array, in Generate()
    st.phoneme_list[defs.N_PHONEME_LIST].sourceix = 1;

    new_sentence = false;
    if ((terminator & defs.CLAUSE_TYPE_SENTENCE) != 0) new_sentence = true; // next clause is a new sentence
}


/// Reset the text reader and clause counters before translating a new text (InitText).
pub fn InitText() void {
    count_sentences = 0;
    count_words = 0;
    skip_sentences = 0;
    skip_words = 0;
    skipping_text = false;
    new_sentence = true;
    st.option_sayas = 0;
    readclause.InitText2();
}

// ---------------------------------------------------------------------------
// English translator and "en-us" voice setup

const transpose_map_latin = [_]u8{
    0,  1,  2,  3,  4,  5,  6,  7,  8,  9,  10, 11, 12, 13, 14, 15, // 0x60
    16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 0,  0,  0,  0,  0, // 0x70
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0x80
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0x90
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0xa0
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0xb0
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0xc0
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0xd0
    27, 28, 29, 0,  0,  30, 31, 32, 33, 34, 35, 36, 0,  37, 38, 0, // 0xe0
    0,  0,  0,  39, 0,  0,  40, 0,  41, 0,  42, 0,  43, 0,  0,  0, // 0xf0
    0,  0,  0,  44, 0,  45, 0,  46, 0,  0,  0,  0,  0,  47, 0,  0, // 0x100
    0,  48, 0,  0,  0,  0,  0,  0,  0,  49, 0,  0,  0,  0,  0,  0, // 0x110
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0x120
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0x130
    0,  0,  50, 0,  51, 0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0x140
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  52, 0,  0,  0,  0, // 0x150
    0,  53, 0,  54, 0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0, // 0x160
    0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  55, 0,  56, 0,  57, 0, // 0x170
};

fn setLetterBits(tr: *Translator, group: u3, string: []const u8) void {
    const bits: u8 = @as(u8, 1) << group;
    for (string) |c| tr.letter_bits[c] |= bits;
}

const empty_wstring = [_]u21{};
const punct_in_word = [_]u21{'\''};

/// NewTranslator() followed by the 'en' case of SelectTranslator()
fn newEnglishTranslator(tr: *Translator) void {
    tr.* = .{};
    tr.dictionary_name = @splat(0);
    tr.phonemes_repeat[0] = 0;
    tr.dict_condition = 0;
    tr.dict_min_size = 0;
    tr.data_dictrules = null;
    tr.data_dictlist = null;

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

    tr.langopts.stress_rule = defs.STRESSPOSN_2R;
    tr.langopts.unstressed_wd1 = 1;
    tr.langopts.unstressed_wd2 = 3;
    tr.langopts.param[defs.LOPT_SONORANT_MIN] = 95;
    tr.langopts.param[defs.LOPT_LONG_VOWEL_THRESHOLD] = 190 / 2;
    tr.langopts.param[defs.LOPT_MAXAMP_EOC] = 19;
    tr.langopts.param[defs.LOPT_UNPRONOUNCABLE] = 's'; // don't count this character at start of word
    tr.langopts.param[defs.LOPT_BRACKET_PAUSE] = 4; // pause at bracket
    tr.langopts.param[defs.LOPT_BRACKET_PAUSE_ANNOUNCED] = 2; // pauses when announcing bracket names
    tr.langopts.spelling_stress = false;
    tr.langopts.max_initial_consonants = 3;
    tr.langopts.replace_chars = null;
    tr.langopts.alt_alphabet_lang = defs.L('e', 'n');
    tr.langopts.lowercase_sentence = false;
    tr.langopts.long_stop = 100;
    tr.langopts.max_roman = 49;
    tr.langopts.min_roman = 2;
    tr.langopts.thousands_sep = ',';
    tr.langopts.decimal_sep = '.';
    tr.langopts.numbers = defs.NUM_DEFAULT;
    tr.langopts.break_numbers = defs.BREAK_THOUSANDS;
    tr.langopts.max_digits = 14;

    // index by 0=. 1=, 2=?, 3=! 4=none, 5=emphasized
    const punctuation_to_tone = [defs.INTONATION_TYPES][defs.PUNCT_INTONATIONS]u8{
        .{ 0, 1, 2, 3, 0, 4 },
        .{ 0, 1, 2, 3, 0, 4 },
        .{ 5, 6, 2, 3, 0, 4 },
        .{ 5, 7, 1, 3, 0, 4 },
        .{ 8, 9, 10, 3, 0, 0 },
        .{ 8, 8, 10, 3, 0, 0 },
        .{ 11, 11, 11, 11, 0, 0 }, // 6 test
        .{ 12, 12, 12, 12, 0, 0 },
    };
    tr.punct_to_tone = punctuation_to_tone;
    tr.langopts.tunes = .{ 0, 1, 2, 3, 0, 0 };

    // case L('e', 'n'):
    tr.stress_lengths = .{ 182, 140, 220, 220, 0, 0, 248, 275 };
    tr.langopts.stress_rule = defs.STRESSPOSN_1L;
    tr.langopts.stress_flags = 0x08;
    tr.langopts.numbers = defs.NUM_HUNDRED_AND | defs.NUM_ROMAN | defs.NUM_1900;
    tr.langopts.max_digits = 33;
    tr.langopts.param[defs.LOPT_COMBINE_WORDS] = 2; // allow "mc" to cmbine with the following word
    tr.langopts.suffix_add_e = 'e';
    tr.langopts.param[defs.LOPT_UNPRONOUNCABLE] = 2; // use en_rules for unpronouncable rules
    setLetterBits(tr, 6, "aeiouy"); // Group Y: vowels, including y

    tr.dictionary_name[0] = 'e';
    tr.dictionary_name[1] = 'n';
    tr.translator_name = defs.L('e', 'n');
    // ProcessLanguageOptions(): NUM_DECIMAL_COMMA and NUM_THOUS_SPACE are not set for English
}

const en_dict_bytes: []const u8 = @embedFile("en_dict");

/// Set up the "en-us" voice: the phoneme table, the English translator with
/// its dictionary, and the voice overrides (dictrules 3 6, stressLength,
/// stressAmp, replace 03 I i, replace 03 I2 i).  Returns false on failure.
pub fn Init() bool {
    phonemes.init();
    const tab = phonemes.selectPhonemeTableName("en-us") orelse return false;

    const tr = &st.translator;
    newEnglishTranslator(tr);
    tr.phoneme_tab_ix = @intCast(tab);
    @memset(&st.dictionary_name, 0);
    st.dictionary_name[0] = 'e';
    st.dictionary_name[1] = 'n';

    if (dict.LoadDictionary(tr, "en", en_dict_bytes) != 0) return false;

    // en-us voice file
    tr.dict_condition = (1 << 3) | (1 << 6); // dictrules 3 6
    tr.stress_lengths = .{ 140, 120, 190, 170, 0, 0, 255, 300 }; // stressLength
    tr.stress_amps = .{ 17, 16, 19, 19, 19, 19, 21, 19 }; // stressAmp

    phonemelist.initReplacePhonemes(); // replace 03 I i, replace 03 I2 i
    st.option_wordgap = 0;
    return true;
}
