//! Word translation.  This port supports English only: there is no
//! translator2/translator3 (language switching), alphabetFromChar() is
//! always null (alphabets only matter for characters >= 0x380) and the
//! emoji predicates are stubbed out.  The phoneme tracing output is omitted.

const std = @import("std");
const types = @import("types.zig");
const translator = @import("translator.zig");
const chars = @import("characters.zig");
const cstr = @import("cstr.zig");
const dictionary = @import("dictionary.zig");
const numbers = @import("numbers.zig");
const phoneme_table = @import("../phonemes/table.zig");

/// This module's state, in the translator (`tr.word`).
pub const State = struct {
    replacement: [max_word_bytes]u8 = @splat(0),
};

const Translator = translator.Translator;
const CP = chars.CP;

const max_word_phonemes = types.max_word_phonemes;
const max_word_bytes = types.max_word_bytes;

const option_emphasize_allcaps = 0x100;
const espeakng_default_voice = "en";

pub fn isEmoji(c: u21) bool {
    return chars.isEmoji(c);
}

pub fn isEmojiModifier(c: u21) bool {
    return chars.isEmojiModifier(c);
}

pub fn isEmojiTag(c: u21) bool {
    return chars.isEmojiTag(c);
}

/// Lower case, with the Turkish-style dotless i handling.
pub fn towlower2(c: u21, tr: *const Translator) u21 {
    if (c == 'I' and tr.langopts.dotless_i != 0) return 0x131;
    return chars.towlower(c);
}

// ---------------------------------------------------------------------------
// C string helpers (phoneme strings are NUL terminated byte buffers)

/// snprintf(dst, sizeof(dst), "%s%s...", parts)
fn joinZ(dst: []u8, parts: []const CP) void {
    var b = cstr.Builder{ .buf = dst };
    for (parts) |part| b.str(cstr.span(part));
    b.end();
}

/// restore a word from word_copy: memcpy(word, copy, strlen(copy))
fn restoreWord(word: [*]u8, copy: CP) void {
    const n = chars.strlen(copy);
    @memcpy(word[0..n], copy[0..n]);
}

/// byte before `p` (C: p[-1])
inline fn prevByte(p: [*]u8) *u8 {
    return &(p - 1)[0];
}

fn lookupList(tr: *Translator, wp: *[*]u8, ph_out: []u8, flags: *types.DictFlags, end_flags: u32, wtab: ?[*]const types.Word, wtab_remaining: i32) bool {
    var cp: CP = wp.*;
    const r = dictionary.lookupDictList(tr, &cp, ph_out, flags, end_flags, wtab, wtab_remaining);
    wp.* = @constCast(cp);
    return r != 0;
}

// ---------------------------------------------------------------------------

fn lookupEmojiBaseSequence(tr: *Translator, wordptr: *[*]u8, flags: *types.DictAttributes, wtab: ?[*]const types.Word, wtab_remaining: i32) bool {
    // An emoji sequence carrying skin tone modifiers (U+1F3FB..toUsize+1F3FF) or tag
    // characters (U+E0020..toUsize+E007F) often has no dictionary entry of its own.
    // Retry the lookup with those removed, and speak the modifier names after
    // the base sequence:
    // woman + medium skin tone + ZWJ + microscope -> "woman scientist medium skin tone"
    // Tag characters have no names, so an unlisted subdivision flag falls back
    // to the name of its base emoji ("black flag") rather than to silence.

    var stripped: [max_word_bytes + 2]u8 = @splat(0);
    var skin_mods: [8]i32 = @splat(0);
    var n_modifiers: usize = 0;
    var n_stripped: usize = 0;
    var c: u21 = 0;
    var length: usize = 0;
    var ph_buf: [max_word_phonemes]u8 = @splat(0);
    var flags2: types.DictFlags = .{};

    var p: [*]u8 = wordptr.*;
    _ = chars.utf8In(&c, p);
    if (!isEmoji(c)) return false;

    while (p[0] != 0 and p[0] != ' ') {
        const nbytes = chars.utf8In(&c, p);
        if (isEmojiModifier(c)) {
            n_stripped += 1;
            if (n_modifiers < 8) {
                skin_mods[n_modifiers] = c;
                n_modifiers += 1;
            }
        } else if (isEmojiTag(c)) {
            n_stripped += 1; // no spoken name for a tag character
        } else if (length + nbytes < max_word_bytes) {
            @memcpy(stripped[length..][0..nbytes], p[0..nbytes]);
            length += nbytes;
        }
        p += nbytes;
    }

    if (n_stripped == 0 or length == 0) return false;

    stripped[length] = ' ';
    stripped[length + 1] = 0;

    flags2 = .{};
    var wp: [*]u8 = &stripped;
    _ = lookupList(tr, &wp, &ph_buf, &flags2, types.flag_allow_textmode, wtab, wtab_remaining);
    if (!flags2.attrs.textmode) {
        if (n_modifiers > 0) return false; // the base sequence has no tr.word.replacement text either

        // Only tag characters were removed, and the base emoji has no entry in
        // this language. Hand the base back as the tr.word.replacement text so that an
        // unlisted subdivision flag is read the way the bare base emoji is read
        // here, rather than falling silent. The retranslation cannot come back
        // through this function, as the base carries no tag characters.
        wp = &stripped;
    }

    // wp now points into a static buffer which the modifier lookups below
    // will overwrite, so copy the base tr.word.replacement text out immediately
    length = chars.strlen(wp);
    if (length > max_word_bytes - 4) return false;
    tr.word.replacement[0] = 0;
    tr.word.replacement[1] = ' ';
    @memcpy(tr.word.replacement[2..][0 .. length + 1], wp[0 .. length + 1]);
    length += 2;

    var ix: usize = 0;
    while (ix < n_modifiers) : (ix += 1) {
        var modifier_word: [8]u8 = @splat(0);

        const len2 = chars.utf8Out(@intCast(skin_mods[ix]), &modifier_word);
        modifier_word[len2] = ' ';
        modifier_word[len2 + 1] = 0;

        flags2 = .{};
        wp = &modifier_word;
        _ = lookupList(tr, &wp, &ph_buf, &flags2, types.flag_allow_textmode, wtab, wtab_remaining);
        if (!flags2.attrs.textmode)
            continue; // no tr.word.replacement text for the modifier in this language

        const len3 = chars.strlen(wp);
        if (length + len3 >= max_word_bytes - 1)
            break;
        @memcpy(tr.word.replacement[length..][0 .. len3 + 1], wp[0 .. len3 + 1]);
        length += len3;
    }

    wordptr.* = tr.word.replacement[2..].ptr;
    flags.*.textmode = true;
    return true;
}

/// word1 is terminated by space (0x20) character
///
/// Returns the dictionary attributes (plus was_unpronouncable etc.) of the word.
/// `any_stressed_words` is only tested for being non-null (as in C).
pub fn translateWord3(tr: *Translator, word_start: [*]u8, wtab_in: ?[*]types.Word, wtab_remaining_in: i32, word_out: ?[*]u8, any_stressed_words: ?*const bool, word_phonemes: []u8) types.DictAttributes {
    var ix: usize = 0;
    var end_type: i32 = 0;
    var end_type1: i32 = 0;
    var prefix_type: i32 = 0;
    var prefix_stress: i32 = 0;
    var phonemes: [max_word_phonemes]u8 = @splat(0);
    var phonemes2: [max_word_phonemes]u8 = @splat(0);
    var prefix_phonemes: [max_word_phonemes]u8 = @splat(0);
    var unpron_phonemes: [max_word_phonemes]u8 = @splat(0);
    var end_phonemes: [max_word_phonemes]u8 = @splat(0);
    var end_phonemes2: [max_word_phonemes]u8 = @splat(0);
    var word_copy: [max_word_bytes]u8 = @splat(0);
    var word_copy2: [max_word_bytes]u8 = @splat(0);
    var prefix_chars: [0x3f + 2]u8 = @splat(0);
    var found = false;
    var end_flags: u32 = 0;
    var c_temp: u8 = 0; // save a character byte while we temporarily replace it with space
    var first_char: u21 = 0;
    var last_char: u21 = 0;
    var prefix_flags: i32 = 0;
    var spell_word: i32 = 0;
    var emphasize_allcaps: types.WordFlags = .{};
    var was_unpronouncable = false;
    var add_suffix_phonemes: i32 = 0;
    var wtab_null: [8]types.Word = @splat(.{});
    var dictionary_flags: types.DictFlags = .{};
    var dictionary_flags2: types.DictFlags = .{};

    var wtab: [*]types.Word = undefined;
    var wtab_remaining: i32 = wtab_remaining_in;
    if (wtab_in) |w| {
        wtab = w;
    } else {
        wtab = &wtab_null;
        wtab_remaining = 0;
    }
    var wflags: types.WordFlags = wtab[0].flags;

    translator.dictionary_skipwords = 0;

    phonemes[0] = 0;
    unpron_phonemes[0] = 0;
    prefix_phonemes[0] = 0;
    end_phonemes[0] = 0;

    if (tr.data_dictlist == null) {
        // dictionary is not loaded
        word_phonemes[0] = 0;
        return .{};
    }

    // count the length of the word
    var word1: [*]u8 = word_start;
    if (word1[0] == ' ') word1 += 1; // possibly a dot was replaced by space:  $dot
    var wordx: [*]u8 = word1;

    _ = chars.utf8In(&first_char, wordx);
    var word_length: i32 = 0;
    while (wordx[0] != 0 and wordx[0] != ' ') {
        wordx += chars.utf8In(&last_char, wordx);
        word_length += 1;
    }

    var word_copy_length: usize = @intFromPtr(wordx) - @intFromPtr(word_start);
    if (word_copy_length >= max_word_bytes)
        word_copy_length = max_word_bytes - 1;
    @memcpy(word_copy2[0..word_copy_length], word_start[0..word_copy_length]);

    spell_word = 0;

    if (word_length == 1 and wflags.translator2) {
        // retranslating a 1-character word using a different language, say its name
        var c_next: u21 = 0;
        _ = chars.utf8In(&c_next, wordx + 1); // the next character
        // alphabetFromChar() is always null here
        if (!chars.isAlpha(c_next))
            spell_word = 1;
    }

    if (translator.option_sayas == types.sayas_key) {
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
    if ((translator.option_sayas & 0x10) != 0) {
        // SAYAS_CHAR, SAYAS_GYLPH, or SAYAS_SINGLE_CHAR
        spell_word = translator.option_sayas & 0xf; // 2,3,4
    } else {
        if (!found)
            found = lookupList(tr, &word1, &phonemes, &dictionary_flags, types.flag_allow_textmode, wtab, wtab_remaining); // the original word

        if (!found and !dictionary_flags.attrs.textmode and isEmoji(first_char))
            _ = lookupEmojiBaseSequence(tr, &word1, &dictionary_flags.attrs, wtab, wtab_remaining);

        if (dictionary_flags.attrs.any(types.DictAttributes{ .allow_dot = true, .needs_dot = true }) and wordx[1] == '.')
            wordx[1] = ' '; // remove a Dot after this word

        if (dictionary_flags.attrs.textmode) {
            if (word_out) |wo|
                // an abbreviation match (a.b.c) leaves word1 pointing at the
                // whole joined span, so bound the copy to word_out, which is
                // &word_replaced[2] in a word_replaced[max_word_bytes+1] buffer
                cstr.copy(wo[0 .. max_word_bytes - 1], cstr.span(word1));

            return dictionary_flags.attrs;
        } else if (!found and dictionary_flags.attrs.skipwords and !dictionary_flags.attrs.abbrev) {
            // grouped words, but no translation.  Join the words with hyphens.
            wordx = word1;
            var n: i32 = 0;
            while (n < translator.dictionary_skipwords) {
                if (wordx[0] == ' ') {
                    wordx[0] = '-';
                    n += 1;
                }
                wordx += 1;
            }
        }

        if (word_length == 1 and translator.dictionary_skipwords == 0) {
            // is this a series of single letters separated by dots?
            if (checkDottedAbbrev(word1) != 0) {
                dictionary_flags.attrs = .{};
                dictionary_flags.conds = .{};
                spell_word = 1;
                if (translator.dictionary_skipwords != 0)
                    dictionary_flags.attrs = types.DictAttributes{ .skipwords = true };
            }
        }

        if (phonemes[0] == types.phon_switch) {
            // change to another language in order to translate this word
            cstr.copy(word_phonemes, cstr.span(&phonemes));
            return .{};
        }

        if (!found and dictionary_flags.attrs.abbrev) {
            // the word has $abbrev flag, but no pronunciation specified.  Speak as individual letters
            spell_word = 1;
        }

        if (!found and chars.iswdigit(first_char)) {
            _ = dictionary.lookup(tr, "_0lang", word_phonemes);
            if (word_phonemes[0] == types.phon_switch)
                return .{};

            if ((tr.langopts.numbers2 & types.num2_english_numerals) != 0 and !wtab[0].flags.char_replaced) {
                // for this language, speak English numerals (0-9) with the English voice
                word_phonemes[0] = types.phon_switch;
                word_phonemes[1] = 0;
                return .{};
            }

            found = numbers.translateNumber(tr, word1, &phonemes, &dictionary_flags, wtab, wtab_remaining, 0) != 0;
        }

        if (!found and !(wflags.first_upper and !wflags.all_upper)) {
            // either all upper or all lower case

            if ((tr.langopts.numbers & types.num_roman) != 0 or ((tr.langopts.numbers & types.num_roman_capitals) != 0 and wflags.all_upper)) {
                if (wflags.last_word or wtab_remaining <= 1 or !wtab[1].flags.nospace) {
                    // don't use Roman number if this word is not separated from the next word (eg. "XLTest")
                    found = numbers.translateRoman(tr, word1, &phonemes, wtab, wtab_remaining) != 0;
                    if (found)
                        dictionary_flags.attrs.abbrev = true; // prevent emphasis if capitals
                }
            }
        }

        if (wflags.all_upper and word_length > 1 and chars.iswalpha(first_char)) {
            if ((translator.option_tone_flags & option_emphasize_allcaps) != 0 and !dictionary_flags.attrs.abbrev) {
                // emphasize words which are in capitals
                emphasize_allcaps = .{ .emphasized = true };
            } else if (!found and !dictionary_flags.attrs.skipwords and word_length < 4 and tr.clause_lower_count > 3 and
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

        if (speakIndividualLetters(tr, word1, &phonemes, spell_word, word_phonemes) == null) {
            if (word_length > 1)
                return types.DictAttributes{ .spellword = true }; // a mixture of languages, retranslate as individual letters, separated by spaces
            return .{};
        }
        cstr.copy(word_phonemes, cstr.span(&phonemes));
        if (wflags.translator2)
            return .{};

        addPluralSuffixes(wflags, tr, last_char, word_phonemes);
        return .{ .skipwords = dictionary_flags.attrs.skipwords }; // for "b.c.d"
    } else if (!found) {
        // word's pronunciation is not given in the dictionary list, although
        // dictionary_flags may have ben set there

        var posn: i32 = 0;
        var non_initial = false;
        var length: i32 = 999;
        wordx = word1;

        while ((length < 3 and length > 0) or (word_length > 1 and unpronouncable(tr, wordx, posn))) {
            // This word looks "unpronouncable", so speak letters individually until we
            // find a remainder that we can pronounce.
            was_unpronouncable = true;
            emphasize_allcaps = .{};

            if (wordx[0] == '\'')
                break;

            if (posn > 0)
                non_initial = true;

            wordx += translateLetter(tr, wordx, &unpron_phonemes, @intFromBool(non_initial));
            posn += 1;
            if (unpron_phonemes[0] == types.phon_switch) {
                // change to another language in order to translate this word
                cstr.copy(word_phonemes, cstr.span(&unpron_phonemes));
                if (std.mem.eql(u8, std.mem.sliceTo(unpron_phonemes[1..], 0), espeakng_default_voice))
                    return types.DictAttributes{ .spellword = true }; // _^_en must have been set in translateLetter(), not *_rules which uses only _^_
                return .{};
            }

            length = 0;
            while (wordx[@intCast(length)] != ' ') length += 1;
        }
        numbers.setSpellingStress(tr, &unpron_phonemes, 0, posn);

        // anything left ?
        if (wordx[0] != ' ') {
            // Exclude spelled letters when looking up the stem with its prefixes.
            var word_with_prefix: [*]u8 = wordx;

            if (unpron_phonemes[0] != 0 and wordx[0] != '\'') {
                // letters which have been spoken individually from affecting the pronunciation of the pronuncable part
                prevByte(wordx).* = ' ';
            }

            // Translate the stem
            end_type = dictionary.translateRules(tr, wordx, &phonemes, &end_phonemes, wflags, &dictionary_flags);

            if (phonemes[0] == types.phon_switch) {
                // change to another language in order to translate this word
                cstr.copy(word_phonemes, cstr.span(&phonemes));
                return .{};
            }

            if (phonemes[0] == 0 and end_phonemes[0] == 0) {
                var wc: u21 = 0;
                // characters not recognised, speak them individually
                // ?? should we say super/sub-script numbers and letters here?
                _ = chars.utf8In(&wc, wordx);
                if (word_length == 1 and (chars.isAlpha(wc) or numbers.isSuperscript(wc) != 0)) {
                    if (speakIndividualLetters(tr, wordx, &phonemes, spell_word, word_phonemes) == null)
                        return .{};
                    cstr.copy(word_phonemes, cstr.span(&phonemes));
                    return .{};
                }
            }

            c_temp = prevByte(wordx).*;

            found = false;
            var confirm_prefix = true;
            var loopcount: i32 = 0;
            while (loopcount < 50 and (end_type & types.sufx_p) != 0) : (loopcount += 1) {
                // Found a standard prefix, remove it and retranslate
                // loopcount guards against an endless loop
                if (confirm_prefix and (end_type & types.sufx_b) == 0) {
                    // remove any standard suffix and confirm that the prefix is still recognised
                    phonemes2[0] = 0;
                    const end2 = dictionary.translateRules(tr, wordx, &phonemes2, &end_phonemes2, wflags.with(.{ .no_prefix = true, .no_trace = true }), &dictionary_flags);
                    if (end2 != 0) {
                        _ = dictionary.removeEnding(tr, wordx, @bitCast(end2), &word_copy);
                        end_type = dictionary.translateRules(tr, wordx, &phonemes, &end_phonemes, wflags.with(.{ .no_trace = true }), &dictionary_flags);
                        restoreWord(wordx, &word_copy);
                        if ((end_type & types.sufx_p) == 0) {
                            // after removing the suffix, the prefix is no longer recognised.
                            // Keep the suffix, but don't use the prefix
                            end_type = end2;
                            cstr.copy(&phonemes, cstr.span(&phonemes2));
                            cstr.copy(&end_phonemes, cstr.span(&end_phonemes2));
                        }
                        confirm_prefix = false;
                        continue;
                    }
                }

                prefix_type = end_type;

                if ((prefix_type & types.sufx_v) != 0)
                    tr.expect_verb = 1; // use the verb form of the word

                prevByte(wordx).* = c_temp;

                if ((prefix_type & types.sufx_b) == 0) {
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

                        if ((prefix_type & types.sufx_b) != 0 and k == (n_chars - 1))
                            prefix_chars[pfix - 1] = 0; // discard the last character of the prefix, this is the separator character
                    }
                    prefix_chars[pfix] = 0;
                }
                c_temp = prevByte(wordx).*;
                prevByte(wordx).* = ' ';
                confirm_prefix = true;
                wflags.prefix_removed = true;

                if ((prefix_type & types.sufx_b) != 0) {
                    // sufx_b is used for Turkish, tr_rules contains " ' (Pb"
                    // examine the prefix part
                    var wordpf: [*]u8 = prefix_chars[1..].ptr;
                    cstr.copy(&prefix_phonemes, cstr.span(&phonemes));

                    // look for stress marker or $abbrev
                    found = lookupList(tr, &wordpf, &phonemes, &dictionary_flags, 0, wtab, wtab_remaining);
                    if (found)
                        cstr.copy(&prefix_phonemes, cstr.span(&phonemes));
                    if (dictionary_flags.attrs.abbrev) {
                        prefix_phonemes[0] = 0;
                        _ = speakIndividualLetters(tr, wordpf, &prefix_phonemes, 1, word_phonemes);
                    }
                } else {
                    // this loop runs up to 50 times, so truncate rather than
                    // overflow prefix_phonemes
                    const len = chars.strlen(&prefix_phonemes);
                    cstr.copy(prefix_phonemes[len..], cstr.span(&end_phonemes));
                }
                end_phonemes[0] = 0;

                end_type = 0;
                found = lookupList(tr, &wordx, &phonemes, &dictionary_flags2, types.sufx_p, wtab, wtab_remaining); // without prefix
                if (dictionary_flags.attrs.bits() == 0) {
                    dictionary_flags.attrs = dictionary_flags2.attrs;
                    dictionary_flags.conds = dictionary_flags2.conds;
                } else prefix_flags = 1;
                if (!found) {
                    end_type = dictionary.translateRules(tr, wordx, &phonemes, &end_phonemes, wflags.only(.{ .hyphen_after = true, .prefix_removed = true }), &dictionary_flags);

                    if (phonemes[0] == types.phon_switch) {
                        // change to another language in order to translate this word
                        prevByte(wordx).* = c_temp;
                        cstr.copy(word_phonemes, cstr.span(&phonemes));
                        return .{};
                    }
                }
            }

            if (end_type != 0 and (end_type & types.sufx_p) == 0) {
                end_type1 = end_type;
                cstr.copy(&phonemes2, cstr.span(&phonemes));

                // The word has a standard ending, re-translate without this ending
                end_flags = dictionary.removeEnding(tr, wordx, @bitCast(end_type), &word_copy);
                var more_suffixes = true;

                while (more_suffixes) {
                    more_suffixes = false;
                    phonemes[0] = 0;

                    if (prefix_phonemes[0] != 0) {
                        // lookup the stem without the prefix removed
                        prevByte(wordx).* = c_temp;
                        found = lookupList(tr, &word_with_prefix, &phonemes, &dictionary_flags2, end_flags, wtab, wtab_remaining); // include prefix, but not suffix
                        prevByte(wordx).* = ' ';
                        if (phonemes[0] == types.phon_switch) {
                            // change to another language in order to translate this word
                            restoreWord(wordx, &word_copy);
                            cstr.copy(word_phonemes, cstr.span(&phonemes));
                            return .{};
                        }
                        if (dictionary_flags.attrs.bits() == 0) {
                            dictionary_flags.attrs = dictionary_flags2.attrs;
                            dictionary_flags.conds = dictionary_flags2.conds;
                        }
                        if (found)
                            prefix_phonemes[0] = 0; // matched whole word, don't need prefix now

                        if (!found and dictionary_flags2.attrs.bits() != 0)
                            prefix_flags = 1;
                    }
                    if (!found) {
                        found = lookupList(tr, &wordx, &phonemes, &dictionary_flags2, end_flags, wtab, wtab_remaining); // without prefix and suffix
                        if (phonemes[0] == types.phon_switch) {
                            // change to another language in order to translate this word
                            restoreWord(wordx, &word_copy);
                            cstr.copy(word_phonemes, cstr.span(&phonemes));
                            return .{};
                        }

                        if (dictionary_flags.attrs.bits() == 0) {
                            dictionary_flags.attrs = dictionary_flags2.attrs;
                            dictionary_flags.conds = dictionary_flags2.conds;
                        }
                    }
                    if (!found) {
                        if ((end_type & types.sufx_q) != 0) {
                            // don't retranslate, use the original lookup result
                            cstr.copy(&phonemes, cstr.span(&phonemes2));
                        } else {
                            if ((end_flags & types.flag_sufx) != 0)
                                wflags.suffix_removed = true;
                            if ((end_type & types.sufx_a) != 0)
                                wflags.suffix_vowel = true;

                            if ((end_type & types.sufx_m) != 0) {
                                // allow more suffixes before this suffix
                                cstr.copy(&end_phonemes2, cstr.span(&end_phonemes));
                                end_type = dictionary.translateRules(tr, wordx, &phonemes, &end_phonemes, wflags, &dictionary_flags);
                                // add the phonemes for the previous suffixes after this one.
                                // A word can carry any number of suffixes (e.g. "s's's'..."), so
                                // truncate rather than overflow end_phonemes.
                                cstr.cat(&end_phonemes, cstr.span(&end_phonemes2));

                                if (end_type != 0 and (end_type & types.sufx_p) == 0) {
                                    // there is another suffix
                                    end_flags = dictionary.removeEnding(tr, wordx, @bitCast(end_type), null);
                                    more_suffixes = true;
                                }
                            } else {
                                // don't remove any previous suffix
                                _ = dictionary.translateRules(tr, wordx, &phonemes, null, wflags, &dictionary_flags);
                                end_type = 0;
                            }

                            if (phonemes[0] == types.phon_switch) {
                                // change to another language in order to translate this word
                                cstr.copy(word_phonemes, cstr.span(&phonemes));
                                restoreWord(wordx, &word_copy);
                                prevByte(wordx).* = c_temp;
                                return .{};
                            }
                        }
                    }
                }

                if ((end_type1 & types.sufx_t) == 0) {
                    // the default is to add the suffix and then determine the word's stress pattern
                    dictionary.appendPhonemes(tr, &phonemes, &end_phonemes);
                    end_phonemes[0] = 0;
                }
                restoreWord(wordx, &word_copy);
            }

            prevByte(wordx).* = c_temp;
        }
    }

    addPluralSuffixes(wflags, tr, last_char, word_phonemes);
    wflags = wflags.with(emphasize_allcaps);

    // determine stress pattern for this word

    add_suffix_phonemes = 0;
    if (end_phonemes[0] != 0)
        add_suffix_phonemes = 2;

    prefix_stress = 0;
    for (prefix_phonemes) |pc| {
        if (pc == 0) break;
        if (pc == types.phon_stress_p or pc == types.phon_stress_p2)
            prefix_stress = pc;
    }
    if (prefix_flags != 0 or prefix_stress != 0) {
        if (tr.langopts.param[types.lopt_prefixes] != 0 or (prefix_type & types.sufx_t) != 0) {
            // German, keep a secondary stress on the stem
            dictionary.setWordStress(tr, &phonemes, &dictionary_flags.attrs, 3, 0);

            // reduce all but the first primary stress
            var seen_primary = false;
            for (&prefix_phonemes) |*pp| {
                if (pp.* == 0) break;
                if (pp.* == types.phon_stress_p) {
                    if (!seen_primary)
                        seen_primary = true
                    else
                        pp.* = types.phon_stress_3;
                }
            }
            joinZ(word_phonemes, &[_]CP{ &unpron_phonemes, &prefix_phonemes, &phonemes });

            word_phonemes[max_word_phonemes - 1] = 0;
            dictionary.setWordStress(tr, word_phonemes, &dictionary_flags.attrs, -1, 0);
        } else {
            // stress position affects the whole word, including prefix
            joinZ(word_phonemes, &[_]CP{ &unpron_phonemes, &prefix_phonemes, &phonemes });
            word_phonemes[max_word_phonemes - 1] = 0;
            dictionary.setWordStress(tr, word_phonemes, &dictionary_flags.attrs, -1, 0);
        }
    } else {
        dictionary.setWordStress(tr, &phonemes, &dictionary_flags.attrs, -1, add_suffix_phonemes);
        joinZ(word_phonemes, &[_]CP{ &unpron_phonemes, &prefix_phonemes, &phonemes });
        word_phonemes[max_word_phonemes - 1] = 0;
    }

    if (end_phonemes[0] != 0) {
        // a suffix had the sufx_t option set, add the suffix after the stress pattern has been determined
        ix = cstr.len(word_phonemes);
        end_phonemes[max_word_phonemes - 1 - ix] = 0; // ensure no buffer overflow
        cstr.copy(word_phonemes[ix..], cstr.span(&end_phonemes));
    }

    if (wflags.last_word) {
        // don't use $brk pause before the last word of a sentence
        // (but allow it for emphasis, see below
        dictionary_flags.attrs.pause1 = false;
    }

    if (wflags.hyphen and (tr.langopts.stress_flags & types.s_hypen_unstress) != 0) {
        changeWordStress(tr, word_phonemes, 3);
    } else if (wflags.isEmphasized()) {
        // A word is indicated in the source text as stressed
        // Give it stress level 6 (for the intonation module)
        changeWordStress(tr, word_phonemes, 6);

        if (wflags.emphasized)
            dictionary_flags.attrs.pause1 = true; // precede by short pause
    } else if (translator.dictionary_skipwords < wtab_remaining and wtab[@intCast(translator.dictionary_skipwords)].flags.last_word) {
        // the word has attribute to stress or unstress when at end of clause
        if (dictionary_flags.attrs.any(types.DictAttributes{ .stress_end = true, .stress_end2 = true })) {
            changeWordStress(tr, word_phonemes, 4);
        } else if (dictionary_flags.attrs.unstress_end and any_stressed_words != null) {
            changeWordStress(tr, word_phonemes, 3);
        }
    }

    // dictionary flags for this word give a clue about which alternative pronunciations of
    // following words to use.
    if ((end_type1 & types.sufx_f) != 0) {
        // expect a verb form, with or without -s suffix
        tr.expect_verb = 2;
        tr.expect_verb_s = 2;
    }

    if (dictionary_flags.conds.pastf) {
        // expect perfect tense in next two words
        tr.expect_past = 3;
        tr.expect_verb = 0;
        tr.expect_noun = 0;
    } else if (dictionary_flags.conds.verbf) {
        // expect a verb in the next word
        tr.expect_verb = 2;
        tr.expect_verb_s = 0; // verb won't have -s suffix
        tr.expect_noun = 0;
    } else if (dictionary_flags.conds.verbsf) {
        // expect a verb, must have a -s suffix
        tr.expect_verb = 0;
        tr.expect_verb_s = 2;
        tr.expect_past = 0;
        tr.expect_noun = 0;
    } else if (dictionary_flags.conds.nounf) {
        // not expecting a verb next
        tr.expect_noun = 2;
        tr.expect_verb = 0;
        tr.expect_verb_s = 0;
        tr.expect_past = 0;
    }

    if (wordx[0] != 0 and !dictionary_flags.conds.verb_ext) {
        if (tr.expect_verb > 0)
            tr.expect_verb -= 1;

        if (tr.expect_verb_s > 0)
            tr.expect_verb_s -= 1;

        if (tr.expect_noun > 0)
            tr.expect_noun -= 1;

        if (tr.expect_past > 0)
            tr.expect_past -= 1;
    }

    if (word_length == 1 and tr.translator_name == types.langCode('e', 'n') and chars.iswalpha(first_char) and first_char != 'i') {
        // English Specific !!!!
        // any single letter before a dot is an abbreviation, except 'I'
        dictionary_flags.attrs.allow_dot = true;
    }

    if ((tr.langopts.param[types.lopt_alt] & 2) != 0 and dictionary_flags.attrs.any(types.DictAttributes{ .alt1 = true, .alt2 = true }))
        applySpecialAttribute2(tr, word_phonemes, dictionary_flags.attrs);

    if (was_unpronouncable) dictionary_flags.attrs.was_unpronouncable = true;
    @memcpy(word_start[0..word_copy_length], word_copy2[0..word_copy_length]);
    return dictionary_flags.attrs;
}

pub fn applySpecialAttribute2(tr: *Translator, phonemes: []u8, dict_flags: types.DictAttributes) void {
    // apply after the translation is complete
    const len = cstr.len(phonemes);

    if ((tr.langopts.param[types.lopt_alt] & 2) != 0) {
        var ix: usize = 0;
        while (ix + 1 < len) : (ix += 1) {
            if (phonemes[ix] == types.phon_stress_p) {
                const p = &phonemes[ix + 1];
                if (dict_flags.alt2) {
                    if (p.* == phoneme_table.phonemeCode('E'))
                        p.* = phoneme_table.phonemeCode('e');
                    if (p.* == phoneme_table.phonemeCode('O'))
                        p.* = phoneme_table.phonemeCode('o');
                } else {
                    if (p.* == phoneme_table.phonemeCode('e'))
                        p.* = phoneme_table.phonemeCode('E');
                    if (p.* == phoneme_table.phonemeCode('o'))
                        p.* = phoneme_table.phonemeCode('O');
                }
                break;
            }
        }
    }
}

pub fn changeWordStress(tr: *Translator, word: []u8, new_stress: i32) void {
    var phonetic: [max_word_phonemes]u8 = @splat(0);
    var vowel_stress: [max_word_phonemes / 2]i32 = @splat(0);
    var vowel_count: i32 = 0; // num of vowels + 1
    var stressed_syllable: i32 = 0; // position of stressed syllable

    cstr.copy(&phonetic, word[0..cstr.len(word)]);
    const max_stress = dictionary.getVowelStress(tr, &phonetic, &vowel_stress, &vowel_count, &stressed_syllable, 0);

    const vc: usize = @intCast(vowel_count);
    if (new_stress >= types.stress_is_primary) {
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
    var o: usize = 0;
    for (phonetic[0..cstr.len(&phonetic)]) |phcode| {
        if (dictionary.phtab(phcode)) |ph| {
            if (ph.type == .vowel and (ph.phflags & types.ph_nonsyllabic) == 0) {
                const vs = vowel_stress[ix];
                if (vs == types.stress_is_diminished or vs > types.stress_is_unstressed) {
                    word[o] = dictionary.stress_phonemes[@intCast(vs)];
                    o += 1;
                }

                ix += 1;
            }
        }
        word[o] = phcode;
        o += 1;
    }
    word[o] = 0;
}

fn speakIndividualLetters(tr: *Translator, word_in: CP, phonemes: []u8, spell_word: i32, word_phonemes: []u8) ?CP {
    var word = word_in;
    var posn: i32 = 0;
    var capitals: i32 = 0;
    var non_initial = false;

    if (spell_word > 2)
        capitals = 2; // speak 'capital'
    if (spell_word > 1)
        capitals |= 4; // speak character code for unknown letters

    while (word[0] != ' ' and word[0] != 0) {
        word += translateLetter(tr, word, phonemes, capitals | @as(i32, @intFromBool(non_initial)));
        posn += 1;
        non_initial = true;
        if (phonemes[0] == types.phon_switch) {
            // change to another language in order to translate this word
            cstr.copy(word_phonemes, cstr.span(phonemes.ptr));
            return null;
        }
    }
    numbers.setSpellingStress(tr, phonemes, spell_word, posn);
    return word;
}

/// Stand-in for translating a word in another language (only English is
/// ported): name each letter as an unknown character of its alphabet.
pub fn spellForeignWord(tr: *Translator, word_in: CP, phonemes: []u8) void {
    var word = word_in;
    var posn: i32 = 0;
    phonemes[0] = 0;
    while (word[0] != ' ' and word[0] != 0) {
        word += translateLetter(tr, word, phonemes, 8 | @as(i32, @intFromBool(posn > 0)));
        posn += 1;
    }
    numbers.setSpellingStress(tr, phonemes, 0, posn);
}

const hex_letters = [6][:0]const u8{ "'e:j", "b'i:", "s'i:", "d'i:", "'i:", "'ef" };
const letter_modifiers = [4]?[:0]const u8{ null, "_sub", "_sup", null };
// unicode ranges for non-ascii digits 0-9 (these must be in ascending order)
const number_ranges = [_]u21{
    0x660, 0x6f0, // arabic
    0x966, 0x9e6, 0xa66, 0xae6,  0xb66,  0xbe6, 0xc66, 0xce6, 0xd66, // indic
    0xe50, 0xed0, 0xf20, 0x1040, 0x1090, 0,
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
pub fn translateLetter(tr: *Translator, word: CP, phonemes: []u8, control: i32) usize {
    var letter: u21 = 0;
    var capital: [30]u8 = @splat(0);
    var ph_buf: [80]u8 = @splat(0);
    var ph_buf2: [80]u8 = @splat(0);
    var hexbuf: [12]u8 = @splat(0);
    const pause_string = [2]u8{ types.phon_pause, 0 };

    var ph_alphabet: [80]u8 = @splat(0);

    const n_bytes = chars.utf8In(&letter, word);
    // next byte as a (signed) C char
    const next_byte: i32 = @as(i8, @bitCast(word[n_bytes]));

    if ((letter & 0xfff00) == 0x0e000)
        letter &= 0xff; // uncode private usage area

    if ((control & 2) != 0) {
        // include accent_capital information
        if (chars.iswupper(letter))
            _ = dictionary.lookup(tr, "_cap", &capital);
    }
    letter = towlower2(letter, tr);
    numbers.lookupLetter(tr, letter, next_byte, &ph_buf, control & 1);

    if (ph_buf[0] == 0) {
        // is this a subscript or superscript letter ?
        const c = numbers.isSuperscript(letter);
        if (c != 0) {
            letter = c & 0x3fff;

            if ((control & 4) != 0) {
                if (letter_modifiers[@intCast(c >> 14)]) |modifier| {
                    // don't say "superscript" during normal text reading
                    _ = dictionary.lookup(tr, modifier.ptr, &capital);
                    // (no translator3: no fallback to the English name)
                }
            }
        }
        numbers.lookupLetter(tr, letter, next_byte, &ph_buf, control & 1);
    }

    if (ph_buf[0] == types.phon_switch) {
        if ((control & 8) == 0) {
            cstr.copy(phonemes, cstr.span(&ph_buf));
            return 0;
        }
        ph_buf[0] = 0; // that language is not available: an unknown letter
    }

    if (ph_buf[0] == 0) {
        if (nonAsciiNumber(letter)) |number| {
            // convert a non-ascii number to 0-9
            numbers.lookupLetter(tr, number, 0, &ph_buf, control & 1);
        }
    }

    var al_offset: u32 = 0;
    var al_flags: u8 = 0;
    const alphabet = chars.alphabetFromChar(letter);
    if (alphabet) |a| {
        al_offset = a.offset;
        al_flags = a.flags;
    }

    // speak the name of the alphabet (current_alphabet is always null in C)
    if (alphabet != null and (al_flags & chars.al_dont_name) == 0 and al_offset != 0) {
        // if English has no name for it either, nothing is said
        _ = dictionary.lookup(tr, alphabet.?.name.ptr, &ph_alphabet);
    }

    // caution: setWordStress() etc don't expect phon_switch + phoneme table number

    // (A letter of an alphabet with its own language would be named by that
    // language here; only English is ported, so it is treated as unknown.)

    if (ph_buf[0] == 0) {
        // character name not found
        var speak_letter_number = true;
        if ((al_flags & chars.al_no_symbol) == 0) {
            if (chars.iswalpha(letter))
                _ = dictionary.lookup(tr, "_?A", &ph_buf);

            if (ph_buf[0] == 0 and !chars.iswspace(letter))
                _ = dictionary.lookup(tr, "_??", &ph_buf);

            if (ph_buf[0] == 0)
                _ = dictionary.encodePhonemes("l'et@", &ph_buf, null);
        }

        if ((control & 4) == 0 and (al_flags & chars.al_not_code) != 0) {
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
                hex = std.fmt.bufPrint(&hexbuf, "{x}", .{@as(u32, letter)}) catch unreachable;
            }
            hexbuf[hex.len] = 0;

            var pos: usize = 0;
            for (hex) |hc| {
                pos += cstr.len(ph_buf[pos..]);
                ph_buf[pos] = types.phon_pause_vshort;
                pos += 1;
                const out = ph_buf[pos..];
                numbers.lookupLetter(tr, hc, 0, out, 1);
                if ((out[0] == 0 or out[0] == types.phon_switch) and hc >= 'a') {
                    // This language has no translation for 'a' to 'f', speak English names using base phonemes
                    _ = dictionary.encodePhonemes(hex_letters[hc - 'a'].ptr, out, null);
                }
            }
            cstr.cat(&ph_buf, &pause_string);
        }
    }

    const len = cstr.len(phonemes);

    // the 0xff marker will be removed or replaced in setSpellingStress()
    const marker = [2]u8{ 0xff, 0 };
    if ((tr.langopts.accents & 2) != 0) // 'capital' before or after the word ?
        joinZ(&ph_buf2, &[_]CP{ &marker, &ph_alphabet, &ph_buf, &capital })
    else
        joinZ(&ph_buf2, &[_]CP{ &marker, &ph_alphabet, &capital, &ph_buf });
    if ((len + chars.strlen(&ph_buf2)) < max_word_phonemes)
        cstr.copy(phonemes[len..], cstr.span(&ph_buf2));
    return n_bytes;
}

/// append plural suffixes depending on preceding letter
fn addPluralSuffixes(flags: types.WordFlags, tr: *Translator, last_char_in: u21, word_phonemes: []u8) void {
    // the C parameter is a `char`, so the character code is truncated
    const last_char: u8 = @truncate(last_char_in);
    var word_zz = [5]u8{ 0, ' ', 'z', 'z', 0 };
    var word_iz = [5]u8{ 0, ' ', 'i', 'z', 0 };
    var word_ss = [5]u8{ 0, ' ', 's', 's', 0 };
    if (flags.has_plural) {
        // s or 's suffix, append [s], [z] or [Iz] depending on previous letter
        if (last_char == 'f') {
            _ = dictionary.translateRules(tr, word_ss[2..].ptr, word_phonemes, null, .{}, null);
        } else if (last_char == 0 or std.mem.indexOfScalar(u8, "hsx", last_char) == null) {
            _ = dictionary.translateRules(tr, word_zz[2..].ptr, word_phonemes, null, .{}, null);
        } else {
            _ = dictionary.translateRules(tr, word_iz[2..].ptr, word_phonemes, null, .{}, null);
        }
    }
}

fn checkDottedAbbrev(word1: [*]u8) i32 {
    var count: i32 = 0;
    var word: [*]u8 = word1;
    var word_buf: [80]u8 = @splat(0);
    var wbuf: usize = 0;

    while (true) {
        var ok: i32 = 0;
        var wc: u21 = 0;
        var nbytes: usize = chars.utf8In(&wc, word);
        if (word[nbytes] == ' ' and chars.isAlpha(wc)) {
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
        translator.dictionary_skipwords = (count - 1) * 2;
    }
    return count;
}

/// Change non-ascii digit into ascii digit '0' to '9', (or -1 if not)
/// A digit of another script as '0'..'9', or null.
fn nonAsciiNumber(letter: u21) ?u21 {
    for (number_ranges) |base| {
        if (base == 0) break;
        if (letter < base)
            break; // not found
        if (letter < (base + 10))
            return letter - base + '0';
    }
    return null;
}

/// Determines whether a word in 'unpronouncable', i.e. whether it should
/// be spoken as individual letters.
///
/// This function may be language specific. This is a generic version.
pub fn unpronouncable(tr: *Translator, word: [*]u8, posn: i32) bool {
    var c: u21 = 0;
    var c1: i32 = 0;
    var vowel_posn: i32 = 9;
    var index: usize = 0;
    var count: i32 = 0;

    _ = chars.utf8In(&c, word);
    if (tr.letter_bits_offset > 0 and c < 0x241) {
        // Latin characters for a language with a non-latin alphabet
        return false; // so we can re-translate the word as English
    }

    if (chars.alphabetFromChar(c) != null) {
        // Character is not in our alphabet
        return false;
    }

    if (tr.langopts.param[types.lopt_unpronouncable] == 1)
        return false;

    c = word[0];
    if (c == ' ' or c == 0 or c == '\'')
        return false;

    while (true) {
        index += chars.utf8In(&c, word + index);
        if (c == 0 or c == ' ')
            break;

        if (c == '\'' and (count > 1 or posn > 0))
            break; // "tv'" but not "l'"

        if (count == 0)
            c1 = c;

        if (c == '\'' and tr.langopts.param[types.lopt_unpronouncable] == 3) {
            // don't count apostrophe
        } else {
            count += 1;
        }

        if (dictionary.isVowel(tr, c)) {
            vowel_posn = count; // position of the first vowel
            break;
        }

        if (c != '\'' and !chars.iswalpha(c))
            return false;
    }

    if (vowel_posn > 2 and tr.langopts.param[types.lopt_unpronouncable] == 2) {
        // Lookup unpronounable rules in *_rules
        return unpronouncable2(tr, word);
    }

    if (c1 == tr.langopts.param[types.lopt_unpronouncable])
        vowel_posn -= 1; // disregard this as the initial letter when counting

    if (vowel_posn > (tr.langopts.max_initial_consonants + 1))
        return true; // no vowel, or no vowel in first few letters

    return false;
}

fn unpronouncable2(tr: *Translator, word: [*]u8) bool {
    var ph_buf: [max_word_phonemes]u8 = @splat(0);

    ph_buf[0] = 0;
    const c = prevByte(word).*;
    prevByte(word).* = ' '; // ensure there is a space before the "word"
    const end_flags = dictionary.translateRules(tr, word, &ph_buf, null, .{ .unpron_test = true }, null);
    prevByte(word).* = c;
    if (end_flags == 0 or (end_flags & types.sufx_unpron) != 0)
        return true;
    return false;
}
