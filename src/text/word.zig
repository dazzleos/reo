//! Word translation.  This port supports English only: there is no
//! switching to another language's translator, and letters are not named by
//! their alphabet (alphabets only matter for characters >= 0x380).

const std = @import("std");
const types = @import("types.zig");
const translator = @import("translator.zig");
const chars = @import("characters.zig");
const dictionary = @import("dictionary.zig");
const languages = @import("languages.zig");
const numbers = @import("numbers.zig");
const phoneme_table = @import("../phonemes/table.zig");
const Cursor = @import("cursor.zig").Cursor;

/// This module's state, in the translator (`tr.shared.word`).
pub const State = struct {
    replacement: [max_word_bytes]u8 = @splat(0),
};

const Translator = translator.Translator;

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
pub fn towlower2(c: u21, tr: *Translator) u21 {
    if (c == 'I' and tr.langopts.dotless_i != 0) return 0x131;
    return chars.towlower(c);
}

/// Restore a word from its copy (without the copy's terminating 0).
fn restoreWord(word: Cursor, copy: []const u8) void {
    const n = std.mem.indexOfScalar(u8, copy, 0).?;
    @memcpy(word.rest()[0..n], copy[0..n]);
}

fn lookupList(tr: *Translator, wp: *Cursor, ph_out: *types.Phonemes, flags: *types.DictFlags, end_flags: types.LookupFlags, wtab: ?[]const types.Word, wtab_remaining: usize) bool {
    return dictionary.lookupDictList(tr, wp, ph_out, flags, end_flags, wtab, wtab_remaining);
}

// ---------------------------------------------------------------------------

fn lookupEmojiBaseSequence(tr: *Translator, wordptr: *Cursor, flags: *types.DictAttributes, wtab: ?[]const types.Word, wtab_remaining: usize) bool {
    // An emoji sequence carrying skin tone modifiers (U+1F3FB..toUsize+1F3FF) or tag
    // characters (U+E0020..toUsize+E007F) often has no dictionary entry of its own.
    // Retry the lookup with those removed, and speak the modifier names after
    // the base sequence:
    // woman + medium skin tone + ZWJ + microscope -> "woman scientist medium skin tone"
    // Tag characters have no names, so an unlisted subdivision flag falls back
    // to the name of its base emoji ("black flag") rather than to silence.

    var stripped: [max_word_bytes + 2]u8 = @splat(0);
    var skin_mods: [8]u21 = @splat(0);
    var n_modifiers: usize = 0;
    var n_stripped: usize = 0;
    var c: u21 = 0;
    var length: usize = 0;
    var ph_buf: types.Phonemes = .{};
    var flags2: types.DictFlags = .{};

    var p = wordptr.*;
    _ = p.char(&c);
    if (!isEmoji(c)) return false;

    while (p.get() != 0 and p.get() != ' ') {
        const nbytes = p.char(&c);
        if (isEmojiModifier(c)) {
            n_stripped += 1;
            if (n_modifiers < 8) {
                skin_mods[n_modifiers] = c;
                n_modifiers += 1;
            }
        } else if (isEmojiTag(c)) {
            n_stripped += 1; // no spoken name for a tag character
        } else if (length + nbytes < max_word_bytes) {
            @memcpy(stripped[length..][0..nbytes], p.rest()[0..nbytes]);
            length += nbytes;
        }
        p.pos += nbytes;
    }

    if (n_stripped == 0 or length == 0) return false;

    stripped[length] = ' ';
    stripped[length + 1] = 0;

    flags2 = .{};
    var wp: Cursor = .{ .buf = &stripped };
    _ = lookupList(tr, &wp, &ph_buf, &flags2, .{ .allow_textmode = true }, wtab, wtab_remaining);
    if (!flags2.attrs.textmode) {
        if (n_modifiers > 0) return false; // the base sequence has no tr.shared.word.replacement text either

        // Only tag characters were removed, and the base emoji has no entry in
        // this language. Hand the base back as the tr.shared.word.replacement text so that an
        // unlisted subdivision flag is read the way the bare base emoji is read
        // here, rather than falling silent. The retranslation cannot come back
        // through this function, as the base carries no tag characters.
        wp = .{ .buf = &stripped };
    }

    // wp now points into a static buffer which the modifier lookups below
    // will overwrite, so copy the base tr.shared.word.replacement text out immediately
    length = wp.string().len;
    if (length > max_word_bytes - 4) return false;
    tr.shared.word.replacement[0] = 0;
    tr.shared.word.replacement[1] = ' ';
    @memcpy(tr.shared.word.replacement[2..][0 .. length + 1], wp.rest()[0 .. length + 1]);
    length += 2;

    var ix: usize = 0;
    while (ix < n_modifiers) : (ix += 1) {
        var modifier_word: [8]u8 = @splat(0);

        const len2 = chars.utf8Out(skin_mods[ix], &modifier_word);
        modifier_word[len2] = ' ';
        modifier_word[len2 + 1] = 0;

        flags2 = .{};
        wp = .{ .buf = &modifier_word };
        _ = lookupList(tr, &wp, &ph_buf, &flags2, .{ .allow_textmode = true }, wtab, wtab_remaining);
        if (!flags2.attrs.textmode)
            continue; // no tr.shared.word.replacement text for the modifier in this language

        const len3 = wp.string().len;
        if (length + len3 >= max_word_bytes - 1)
            break;
        @memcpy(tr.shared.word.replacement[length..][0 .. len3 + 1], wp.rest()[0 .. len3 + 1]);
        length += len3;
    }

    wordptr.* = .{ .buf = &tr.shared.word.replacement, .pos = 2 };
    flags.*.textmode = true;
    return true;
}

/// word1 is terminated by space (0x20) character
///
/// Returns the dictionary attributes (plus was_unpronouncable etc.) of the word.
/// `any_stressed_words` is only tested for being non-null.
pub fn translateWord3(tr: *Translator, word_start: Cursor, wtab_in: ?[]types.Word, wtab_remaining_in: usize, word_out: ?[]u8, any_stressed_words: ?*const bool, word_phonemes: *types.Phonemes) types.DictAttributes {
    var end_type: types.Suffix = .{};
    var end_type1: types.Suffix = .{};
    var prefix_type: types.Suffix = .{};
    var prefix_stress: u8 = 0;
    var phonemes: types.Phonemes = .{};
    var phonemes2: types.Phonemes = .{};
    var prefix_phonemes: types.Phonemes = .{};
    var unpron_phonemes: types.Phonemes = .{};
    var end_phonemes: types.Phonemes = .{};
    var end_phonemes2: types.Phonemes = .{};
    var word_copy: [max_word_bytes]u8 = @splat(0);
    var word_copy2: [max_word_bytes]u8 = @splat(0);
    var prefix_chars: [0x3f + 2]u8 = @splat(0);
    var found = false;
    var end_flags: types.LookupFlags = .{};
    var c_temp: u8 = 0; // save a character byte while we temporarily replace it with space
    var first_char: u21 = 0;
    var last_char: u21 = 0;
    var prefix_flags = false;
    var spell_word: i32 = 0;
    var emphasize_allcaps: types.WordFlags = .{};
    var was_unpronouncable = false;
    var wtab_null: [8]types.Word = @splat(.{});
    var dictionary_flags: types.DictFlags = .{};
    var dictionary_flags2: types.DictFlags = .{};

    var wtab: []types.Word = undefined;
    var wtab_remaining: usize = wtab_remaining_in;
    if (wtab_in) |w| {
        wtab = w;
    } else {
        wtab = &wtab_null;
        wtab_remaining = 0;
    }
    var wflags: types.WordFlags = wtab[0].flags;

    tr.shared.dictionary_skipwords = 0;

    phonemes.clear();
    unpron_phonemes.clear();
    prefix_phonemes.clear();
    end_phonemes.clear();

    if (tr.data.len == 0) {
        // dictionary is not loaded
        word_phonemes.clear();
        return .{};
    }

    // count the length of the word
    var word1 = word_start;
    if (word1.get() == ' ') word1.pos += 1; // possibly a dot was replaced by space:  $dot
    var wordx = word1;

    _ = wordx.char(&first_char);
    var word_length: usize = 0;
    while (wordx.get() != 0 and wordx.get() != ' ') {
        wordx.pos += wordx.char(&last_char);
        word_length += 1;
    }

    var word_copy_length: usize = wordx.pos - word_start.pos;
    if (word_copy_length >= max_word_bytes)
        word_copy_length = max_word_bytes - 1;
    @memcpy(word_copy2[0..word_copy_length], word_start.rest()[0..word_copy_length]);

    spell_word = 0;

    if (word_length == 1 and wflags.translator2) {
        // retranslating a 1-character word using a different language, say its name
        var c_next: u21 = 0;
        _ = wordx.plus(1).char(&c_next); // the next character
        // (English has no alphabet of its own)
        if (!chars.isAlpha(c_next))
            spell_word = 1;
    }

    if (tr.shared.option_sayas == types.sayas_key) {
        if (word_length == 1) {
            spell_word = 4;
        } else {
            // is there a translation for this keyname ?
            word1.pos -= 1;
            word1.set(0, '_'); // prefix keyname with '_'
            found = lookupList(tr, &word1, &phonemes, &dictionary_flags, .{}, wtab, wtab_remaining);
        }
    }

    // try an initial lookup in the dictionary list, we may find a pronunciation specified, or
    // we may just find some flags
    if ((tr.shared.option_sayas & 0x10) != 0) {
        // SAYAS_CHAR, SAYAS_GYLPH, or SAYAS_SINGLE_CHAR
        spell_word = tr.shared.option_sayas & 0xf; // 2,3,4
    } else {
        if (!found)
            found = lookupList(tr, &word1, &phonemes, &dictionary_flags, .{ .allow_textmode = true }, wtab, wtab_remaining); // the original word

        if (!found and !dictionary_flags.attrs.textmode and isEmoji(first_char))
            _ = lookupEmojiBaseSequence(tr, &word1, &dictionary_flags.attrs, wtab, wtab_remaining);

        if (dictionary_flags.attrs.any(types.DictAttributes{ .allow_dot = true, .needs_dot = true }) and wordx.peek(1) == '.')
            wordx.set(1, ' '); // remove a Dot after this word

        if (dictionary_flags.attrs.textmode) {
            if (word_out) |wo|
            // an abbreviation match (a.b.c) leaves word1 pointing at the
            // whole joined span, so bound the copy to word_out, which is
            // &word_replaced[2] in a word_replaced[max_word_bytes+1] buffer
            {
                const n = @min(word1.string().len, max_word_bytes - 2);
                @memcpy(wo[0..n], word1.rest()[0..n]);
                wo[n] = 0;
            }

            return dictionary_flags.attrs;
        } else if (!found and dictionary_flags.attrs.skipwords and !dictionary_flags.attrs.abbrev) {
            // grouped words, but no translation.  Join the words with hyphens.
            wordx = word1;
            var n: usize = 0;
            while (n < tr.shared.dictionary_skipwords) {
                if (wordx.get() == ' ') {
                    wordx.set(0, '-');
                    n += 1;
                }
                wordx.pos += 1;
            }
        }

        if (word_length == 1 and tr.shared.dictionary_skipwords == 0) {
            // is this a series of single letters separated by dots?
            if (checkDottedAbbrev(tr, word1)) {
                dictionary_flags.attrs = .{};
                dictionary_flags.conds = .{};
                spell_word = 1;
                if (tr.shared.dictionary_skipwords != 0)
                    dictionary_flags.attrs = types.DictAttributes{ .skipwords = true };
            }
        }

        if (phonemes.first() == types.phon_switch) {
            // change to another language in order to translate this word
            word_phonemes.set(phonemes.items());
            return .{};
        }

        if (!found and dictionary_flags.attrs.abbrev) {
            // the word has $abbrev flag, but no pronunciation specified.  Speak as individual letters
            spell_word = 1;
        }

        if (!found and chars.iswdigit(first_char)) {
            _ = dictionary.lookup(tr, "_0lang", word_phonemes);
            if (word_phonemes.first() == types.phon_switch)
                return .{};

            if ((tr.langopts.numbers2 & types.num2_english_numerals) != 0 and !wtab[0].flags.char_replaced) {
                // for this language, speak English numerals (0-9) with the English voice
                word_phonemes.set(&.{types.phon_switch});
                return .{};
            }

            found = numbers.translateNumber(tr, word1, &phonemes, &dictionary_flags, wtab, wtab_remaining, false);
        }

        if (!found and !(wflags.first_upper and !wflags.all_upper)) {
            // either all upper or all lower case

            if ((tr.langopts.numbers & types.num_roman) != 0 or ((tr.langopts.numbers & types.num_roman_capitals) != 0 and wflags.all_upper)) {
                if (wflags.last_word or wtab_remaining <= 1 or !wtab[1].flags.nospace) {
                    // don't use Roman number if this word is not separated from the next word (eg. "XLTest")
                    found = numbers.translateRoman(tr, word1, &phonemes, wtab, wtab_remaining);
                    if (found)
                        dictionary_flags.attrs.abbrev = true; // prevent emphasis if capitals
                }
            }
        }

        if (wflags.all_upper and word_length > 1 and chars.iswalpha(first_char)) {
            if ((tr.shared.option_tone_flags & option_emphasize_allcaps) != 0 and !dictionary_flags.attrs.abbrev) {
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
        phonemes.clear();

        if (speakIndividualLetters(tr, word1, &phonemes, spell_word, word_phonemes) == null) {
            if (word_length > 1)
                return types.DictAttributes{ .spellword = true }; // a mixture of languages, retranslate as individual letters, separated by spaces
            return .{};
        }
        word_phonemes.set(phonemes.items());
        if (wflags.translator2)
            return .{};

        addPluralSuffixes(wflags, tr, last_char, word_phonemes);
        return .{ .skipwords = dictionary_flags.attrs.skipwords }; // for "b.c.d"
    } else if (!found) {
        // word's pronunciation is not given in the dictionary list, although
        // dictionary_flags may have ben set there

        var posn: usize = 0;
        var non_initial = false;
        var length: usize = 999;
        wordx = word1;

        while ((length < 3 and length > 0) or (word_length > 1 and unpronouncable(tr, wordx, posn))) {
            // This word looks "unpronouncable", so speak letters individually until we
            // find a remainder that we can pronounce.
            was_unpronouncable = true;
            emphasize_allcaps = .{};

            if (wordx.get() == '\'')
                break;

            if (posn > 0)
                non_initial = true;

            wordx.pos += translateLetter(tr, wordx, &unpron_phonemes, .{ .non_initial = non_initial });
            posn += 1;
            if (unpron_phonemes.first() == types.phon_switch) {
                // change to another language in order to translate this word
                word_phonemes.set(unpron_phonemes.items());
                if (std.mem.eql(u8, unpron_phonemes.items()[1..], espeakng_default_voice))
                    return types.DictAttributes{ .spellword = true }; // _^_en must have been set in translateLetter(), not *_rules which uses only _^_
                return .{};
            }

            length = 0;
            while (wordx.peek(length) != ' ') length += 1;
        }
        numbers.setSpellingStress(tr, &unpron_phonemes, 0, posn);

        // anything left ?
        if (wordx.get() != ' ') {
            // Exclude spelled letters when looking up the stem with its prefixes.
            var word_with_prefix = wordx;

            if (unpron_phonemes.first() != 0 and wordx.get() != '\'') {
                // letters which have been spoken individually from affecting the pronunciation of the pronuncable part
                wordx.set(-1, ' ');
            }

            // Translate the stem
            end_type = dictionary.translateRules(tr, wordx, &phonemes, &end_phonemes, wflags, &dictionary_flags);

            if (phonemes.first() == types.phon_switch) {
                // change to another language in order to translate this word
                word_phonemes.set(phonemes.items());
                return .{};
            }

            if (phonemes.first() == 0 and end_phonemes.first() == 0) {
                var wc: u21 = 0;
                // characters not recognised, speak them individually
                // ?? should we say super/sub-script numbers and letters here?
                _ = wordx.char(&wc);
                if (word_length == 1 and (chars.isAlpha(wc) or numbers.isSuperscript(wc) != 0)) {
                    if (speakIndividualLetters(tr, wordx, &phonemes, spell_word, word_phonemes) == null)
                        return .{};
                    word_phonemes.set(phonemes.items());
                    return .{};
                }
            }

            c_temp = wordx.at(-1);

            found = false;
            var confirm_prefix = true;
            var loopcount: usize = 0;
            while (loopcount < 50 and end_type.prefix) : (loopcount += 1) {
                // Found a standard prefix, remove it and retranslate
                // loopcount guards against an endless loop
                if (confirm_prefix and !end_type.b) {
                    // remove any standard suffix and confirm that the prefix is still recognised
                    phonemes2.clear();
                    const end2 = dictionary.translateRules(tr, wordx, &phonemes2, &end_phonemes2, wflags.with(.{ .no_prefix = true, .no_trace = true }), &dictionary_flags);
                    if (!end2.isNone()) {
                        _ = dictionary.removeEnding(tr, wordx, @bitCast(end2), &word_copy);
                        end_type = dictionary.translateRules(tr, wordx, &phonemes, &end_phonemes, wflags.with(.{ .no_trace = true }), &dictionary_flags);
                        restoreWord(wordx, &word_copy);
                        if (!end_type.prefix) {
                            // after removing the suffix, the prefix is no longer recognised.
                            // Keep the suffix, but don't use the prefix
                            end_type = end2;
                            phonemes.set(phonemes2.items());
                            end_phonemes.set(end_phonemes2.items());
                        }
                        confirm_prefix = false;
                        continue;
                    }
                }

                prefix_type = end_type;

                if (prefix_type.verb)
                    tr.expect_verb = 1; // use the verb form of the word

                wordx.set(-1, c_temp);

                if (!prefix_type.b) {
                    var n: usize = prefix_type.length & 0xf; // num. of characters to remove
                    while (n > 0) : (n -= 1) {
                        wordx.pos += 1;
                        while ((wordx.get() & 0xc0) == 0x80) wordx.pos += 1; // for multibyte characters
                    }
                } else {
                    var pfix: usize = 1;
                    prefix_chars[0] = 0;
                    const n_chars: usize = prefix_type.length & 0x3f;

                    var k: usize = 0;
                    while (k < n_chars) : (k += 1) { // num. of bytes to remove
                        prefix_chars[pfix] = wordx.get();
                        pfix += 1;
                        wordx.pos += 1;

                        if (prefix_type.b and k == (n_chars - 1))
                            prefix_chars[pfix - 1] = 0; // discard the last character of the prefix, this is the separator character
                    }
                    prefix_chars[pfix] = 0;
                }
                c_temp = wordx.at(-1);
                wordx.set(-1, ' ');
                confirm_prefix = true;
                wflags.prefix_removed = true;

                if (prefix_type.b) {
                    // the b option is used for Turkish, tr_rules contains " ' (Pb"
                    // examine the prefix part
                    var wordpf: Cursor = .{ .buf = &prefix_chars, .pos = 1 };
                    prefix_phonemes.set(phonemes.items());

                    // look for stress marker or $abbrev
                    found = lookupList(tr, &wordpf, &phonemes, &dictionary_flags, .{}, wtab, wtab_remaining);
                    if (found)
                        prefix_phonemes.set(phonemes.items());
                    if (dictionary_flags.attrs.abbrev) {
                        prefix_phonemes.clear();
                        _ = speakIndividualLetters(tr, wordpf, &prefix_phonemes, 1, word_phonemes);
                    }
                } else {
                    // this loop runs up to 50 times, so truncate rather than
                    // overflow prefix_phonemes
                    prefix_phonemes.append(end_phonemes.items());
                }
                end_phonemes.clear();

                end_type = .{};
                found = lookupList(tr, &wordx, &phonemes, &dictionary_flags2, .{ .prefix = true }, wtab, wtab_remaining); // without prefix
                if (dictionary_flags.attrs.bits() == 0) {
                    dictionary_flags.attrs = dictionary_flags2.attrs;
                    dictionary_flags.conds = dictionary_flags2.conds;
                } else prefix_flags = true;
                if (!found) {
                    end_type = dictionary.translateRules(tr, wordx, &phonemes, &end_phonemes, wflags.only(.{ .hyphen_after = true, .prefix_removed = true }), &dictionary_flags);

                    if (phonemes.first() == types.phon_switch) {
                        // change to another language in order to translate this word
                        wordx.set(-1, c_temp);
                        word_phonemes.set(phonemes.items());
                        return .{};
                    }
                }
            }

            if (!end_type.isNone() and !end_type.prefix) {
                end_type1 = end_type;
                phonemes2.set(phonemes.items());

                // The word has a standard ending, re-translate without this ending
                end_flags = dictionary.removeEnding(tr, wordx, end_type, &word_copy);
                var more_suffixes = true;

                while (more_suffixes) {
                    more_suffixes = false;
                    phonemes.clear();

                    if (prefix_phonemes.first() != 0) {
                        // lookup the stem without the prefix removed
                        wordx.set(-1, c_temp);
                        found = lookupList(tr, &word_with_prefix, &phonemes, &dictionary_flags2, end_flags, wtab, wtab_remaining); // include prefix, but not suffix
                        wordx.set(-1, ' ');
                        if (phonemes.first() == types.phon_switch) {
                            // change to another language in order to translate this word
                            restoreWord(wordx, &word_copy);
                            word_phonemes.set(phonemes.items());
                            return .{};
                        }
                        if (dictionary_flags.attrs.bits() == 0) {
                            dictionary_flags.attrs = dictionary_flags2.attrs;
                            dictionary_flags.conds = dictionary_flags2.conds;
                        }
                        if (found)
                            prefix_phonemes.clear(); // matched whole word, don't need prefix now

                        if (!found and dictionary_flags2.attrs.bits() != 0)
                            prefix_flags = true;
                    }
                    if (!found) {
                        found = lookupList(tr, &wordx, &phonemes, &dictionary_flags2, end_flags, wtab, wtab_remaining); // without prefix and suffix
                        if (phonemes.first() == types.phon_switch) {
                            // change to another language in order to translate this word
                            restoreWord(wordx, &word_copy);
                            word_phonemes.set(phonemes.items());
                            return .{};
                        }

                        if (dictionary_flags.attrs.bits() == 0) {
                            dictionary_flags.attrs = dictionary_flags2.attrs;
                            dictionary_flags.conds = dictionary_flags2.conds;
                        }
                    }
                    if (!found) {
                        if (end_type.q) {
                            // don't retranslate, use the original lookup result
                            phonemes.set(phonemes2.items());
                        } else {
                            if (end_flags.suffix_removed)
                                wflags.suffix_removed = true;
                            if (end_type.a)
                                wflags.suffix_vowel = true;

                            if (end_type.m) {
                                // allow more suffixes before this suffix
                                end_phonemes2.set(end_phonemes.items());
                                end_type = dictionary.translateRules(tr, wordx, &phonemes, &end_phonemes, wflags, &dictionary_flags);
                                // add the phonemes for the previous suffixes after this one.
                                // A word can carry any number of suffixes (e.g. "s's's'..."), so
                                // truncate rather than overflow end_phonemes.
                                end_phonemes.append(end_phonemes2.items());

                                if (!end_type.isNone() and !end_type.prefix) {
                                    // there is another suffix
                                    end_flags = dictionary.removeEnding(tr, wordx, end_type, null);
                                    more_suffixes = true;
                                }
                            } else {
                                // don't remove any previous suffix
                                _ = dictionary.translateRules(tr, wordx, &phonemes, null, wflags, &dictionary_flags);
                                end_type = .{};
                            }

                            if (phonemes.first() == types.phon_switch) {
                                // change to another language in order to translate this word
                                word_phonemes.set(phonemes.items());
                                restoreWord(wordx, &word_copy);
                                wordx.set(-1, c_temp);
                                return .{};
                            }
                        }
                    }
                }

                if (!end_type1.t) {
                    // the default is to add the suffix and then determine the word's stress pattern
                    dictionary.appendPhonemes(tr, &phonemes, end_phonemes.items());
                    end_phonemes.clear();
                }
                restoreWord(wordx, &word_copy);
            }

            wordx.set(-1, c_temp);
        }
    }

    addPluralSuffixes(wflags, tr, last_char, word_phonemes);
    wflags = wflags.with(emphasize_allcaps);

    // determine stress pattern for this word

    // suffix phonemes still to be added after the stress pattern is set
    const suffix_to_come = end_phonemes.first() != 0;

    prefix_stress = 0;
    for (prefix_phonemes.items()) |pc| {
        if (pc == types.phon_stress_p or pc == types.phon_stress_p2)
            prefix_stress = pc;
    }
    if (prefix_flags or prefix_stress != 0) {
        if (tr.langopts.param[types.lopt_prefixes] != 0 or prefix_type.t) {
            // German, keep a secondary stress on the stem
            dictionary.setWordStress(tr, &phonemes, &dictionary_flags.attrs, 3, .{});

            // reduce all but the first primary stress
            var seen_primary = false;
            for (prefix_phonemes.buf[0..prefix_phonemes.len]) |*pp| {
                if (pp.* == types.phon_stress_p) {
                    if (!seen_primary)
                        seen_primary = true
                    else
                        pp.* = types.phon_stress_3;
                }
            }
            word_phonemes.join(&.{ unpron_phonemes.items(), prefix_phonemes.items(), phonemes.items() });

            dictionary.setWordStress(tr, word_phonemes, &dictionary_flags.attrs, -1, .{});
        } else {
            // stress position affects the whole word, including prefix
            word_phonemes.join(&.{ unpron_phonemes.items(), prefix_phonemes.items(), phonemes.items() });
            dictionary.setWordStress(tr, word_phonemes, &dictionary_flags.attrs, -1, .{});
        }
    } else {
        dictionary.setWordStress(tr, &phonemes, &dictionary_flags.attrs, -1, .{ .suffix_to_come = suffix_to_come });
        word_phonemes.join(&.{ unpron_phonemes.items(), prefix_phonemes.items(), phonemes.items() });
    }

    if (end_phonemes.first() != 0) {
        // a suffix had the t option set, add the suffix after the stress pattern has been determined
        word_phonemes.append(end_phonemes.items());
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
    } else if (tr.shared.dictionary_skipwords < wtab_remaining and wtab[tr.shared.dictionary_skipwords].flags.last_word) {
        // the word has attribute to stress or unstress when at end of clause
        if (dictionary_flags.attrs.any(types.DictAttributes{ .stress_end = true, .stress_end2 = true })) {
            changeWordStress(tr, word_phonemes, 4);
        } else if (dictionary_flags.attrs.unstress_end and any_stressed_words != null) {
            changeWordStress(tr, word_phonemes, 3);
        }
    }

    // dictionary flags for this word give a clue about which alternative pronunciations of
    // following words to use.
    if (end_type1.f) {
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

    if (wordx.get() != 0 and !dictionary_flags.conds.verb_ext) {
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
    @memcpy(word_start.rest()[0..word_copy_length], word_copy2[0..word_copy_length]);
    return dictionary_flags.attrs;
}

pub fn applySpecialAttribute2(tr: *Translator, phonemes: *types.Phonemes, dict_flags: types.DictAttributes) void {
    // apply after the translation is complete
    const len = phonemes.len;

    if ((tr.langopts.param[types.lopt_alt] & 2) != 0) {
        var ix: usize = 0;
        while (ix + 1 < len) : (ix += 1) {
            if (phonemes.buf[ix] == types.phon_stress_p) {
                const p = &phonemes.buf[ix + 1];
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

pub fn changeWordStress(tr: *Translator, word: *types.Phonemes, new_stress: i32) void {
    var phonetic: types.Phonemes = .{};
    var vowel_stress: [max_word_phonemes / 2]i32 = @splat(0);
    var vowel_count: i32 = 0; // num of vowels + 1
    var stressed_syllable: i32 = 0; // position of stressed syllable

    phonetic.set(word.items());
    const max_stress = dictionary.getVowelStress(tr, &phonetic, &vowel_stress, &vowel_count, &stressed_syllable, false);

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
    word.clear();
    for (phonetic.items()) |phcode| {
        if (dictionary.phtab(phcode)) |ph| {
            if (ph.type == .vowel and !ph.phflags.nonsyllabic) {
                const vs = vowel_stress[ix];
                if (vs == types.stress_is_diminished or vs > types.stress_is_unstressed) {
                    word.appendByte(dictionary.stress_phonemes[@intCast(vs)]);
                }

                ix += 1;
            }
        }
        word.appendByte(phcode);
    }
}

fn speakIndividualLetters(tr: *Translator, word_in: Cursor, phonemes: *types.Phonemes, spell_word: i32, word_phonemes: *types.Phonemes) ?Cursor {
    var word = word_in;
    var posn: usize = 0;
    var opts: LetterOptions = .{
        .say_capital = spell_word > 2,
        .say_code = spell_word > 1, // the character code of unknown letters
    };

    while (word.get() != ' ' and word.get() != 0) {
        word.pos += translateLetter(tr, word, phonemes, opts);
        posn += 1;
        opts.non_initial = true;
        if (phonemes.first() == types.phon_switch) {
            // change to another language in order to translate this word
            word_phonemes.set(phonemes.items());
            return null;
        }
    }
    numbers.setSpellingStress(tr, phonemes, spell_word, posn);
    return word;
}

/// Stand-in for translating a word in a language that is not available
/// (only English is): name each letter as an unknown character of its
/// alphabet.
pub fn spellForeignWord(tr: *Translator, word_in: Cursor, phonemes: *types.Phonemes) void {
    var word = word_in;
    var posn: usize = 0;
    phonemes.clear();
    while (word.get() != ' ' and word.get() != 0) {
        word.pos += translateLetter(tr, word, phonemes, .{ .non_initial = posn > 0, .foreign_is_unknown = true });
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

/// How translateLetter says a letter.
pub const LetterOptions = struct {
    /// not the first letter of a word
    non_initial: bool = false,
    /// say 'capital'
    say_capital: bool = false,
    /// say the character code of an unknown letter
    say_code: bool = false,
    /// treat a letter of another language as an unknown letter
    foreign_is_unknown: bool = false,
};

/// A language code (as types.langCode makes them) as its name, "el".
fn languageName(code_in: i32, buf: *[4]u8) []const u8 {
    const code: u32 = @bitCast(code_in);
    var n: usize = 0;
    var shift: u5 = 24;
    while (true) : (shift -= 8) {
        const b: u8 = @truncate(code >> shift);
        if (b != 0) {
            buf[n] = b;
            n += 1;
        }
        if (shift == 0) break;
    }
    return buf[0..n];
}

/// Append the pronunciation of the letter at `word` (on its own) to
/// `phonemes`; returns the number of bytes of the letter.
pub fn translateLetter(tr: *Translator, word: Cursor, phonemes: *types.Phonemes, opts: LetterOptions) usize {
    var letter: u21 = 0;
    var capital: types.Phonemes = .{};
    var ph_buf: types.Phonemes = .{};
    var ph_buf2: types.Phonemes = .{};
    var hexbuf: [12]u8 = undefined;

    var ph_alphabet: types.Phonemes = .{};
    const main = tr.shared.main;
    var phontab_1: u8 = @intCast(main.phoneme_tab_ix);

    const n_bytes = word.char(&letter);
    // the next byte, signed
    const next_byte: i32 = @as(i8, @bitCast(word.peek(n_bytes)));

    if ((letter & 0xfff00) == 0x0e000)
        letter &= 0xff; // uncode private usage area

    if (opts.say_capital) {
        // include accent_capital information
        if (chars.iswupper(letter))
            _ = dictionary.lookup(tr, "_cap", &capital);
    }
    letter = towlower2(letter, tr);
    numbers.lookupLetter(tr, letter, next_byte, &ph_buf, opts.non_initial);

    if (ph_buf.first() == 0) {
        // is this a subscript or superscript letter ?
        const c = numbers.isSuperscript(letter);
        if (c != 0) {
            letter = c & 0x3fff;

            if (opts.say_code) {
                if (letter_modifiers[@intCast(c >> 14)]) |modifier| {
                    // don't say "superscript" during normal text reading
                    _ = dictionary.lookup(tr, modifier, &capital);
                    if (capital.isEmpty()) {
                        if (languages.alternate(tr.shared, .third, "")) |third| {
                            var name: types.Phonemes = .{};
                            _ = dictionary.lookup(third, modifier, &name);
                            if (!name.isEmpty())
                                capital.join(&.{ &.{ types.phon_pause, types.phon_switch, @intCast(third.phoneme_tab_ix) }, name.items(), &.{ types.phon_switch, phontab_1 } });
                        }
                    }
                }
            }
        }
        numbers.lookupLetter(tr, letter, next_byte, &ph_buf, opts.non_initial);
    }

    if (ph_buf.first() == types.phon_switch) {
        if (!opts.foreign_is_unknown) {
            phonemes.set(ph_buf.items());
            return 0;
        }
        ph_buf.clear(); // that language is not available: an unknown letter
    }

    if (ph_buf.first() == 0) {
        if (nonAsciiNumber(letter)) |number| {
            // convert a non-ascii number to 0-9
            numbers.lookupLetter(tr, number, 0, &ph_buf, opts.non_initial);
        }
    }

    var al_offset: u32 = 0;
    var al_flags: u8 = 0;
    const alphabet = chars.alphabetFromChar(letter);
    if (alphabet) |a| {
        al_offset = a.offset;
        al_flags = a.flags;
    }

    // speak the name of the alphabet
    if (alphabet != null and (al_flags & chars.al_dont_name) == 0 and al_offset != main.letter_bits_offset) {
        if (al_offset == main.langopts.alt_alphabet or al_offset == main.langopts.our_alphabet) {
            // don't say the alphabet name
        } else {
            var other: types.Phonemes = .{}; // the name, in another language
            var other_table: u8 = 0;
            if (dictionary.lookup(main, alphabet.?.name, &ph_alphabet) == null) {
                // no local name for this alphabet, use the English name
                ph_alphabet.clear();
                if (languages.alternate(tr.shared, .third, "")) |third| {
                    other_table = @intCast(third.phoneme_tab_ix);
                    _ = dictionary.lookup(third, alphabet.?.name, &other);
                }
            } else if (main != tr) {
                phontab_1 = @intCast(tr.phoneme_tab_ix);
                other.set(ph_alphabet.items());
                other_table = @intCast(main.phoneme_tab_ix);
            }
            if (!other.isEmpty()) {
                // we used a different language for the alphabet name
                ph_alphabet.join(&.{ &.{ types.phon_pause, types.phon_switch, other_table }, other.items(), &.{ types.phon_switch, phontab_1 } });
            }
        }
    }

    // caution: setWordStress() etc don't expect phon_switch + phoneme table number

    if (ph_buf.first() == 0) {
        // speak in the language for this alphabet (or English)
        const language: i32 = if (al_offset != 0 and al_offset == main.langopts.alt_alphabet)
            main.langopts.alt_alphabet_lang
        else if (alphabet != null and alphabet.?.language != 0 and (al_flags & chars.al_not_letters) == 0)
            @intCast(alphabet.?.language)
        else
            types.langCode('e', 'n');

        if (language != tr.translator_name) {
            var name_buf: [4]u8 = undefined;
            if (languages.alternate(tr.shared, .third, languageName(language, &name_buf))) |third| {
                var letter_phonemes: types.Phonemes = .{};
                numbers.lookupLetter(third, letter, next_byte, &letter_phonemes, opts.non_initial);
                // (another level of language change is not available)
                phoneme_table.selectPhonemeTable(tr.shared.phoneme_tab_ix); // revert to the speaker's phoneme table
                if (!letter_phonemes.isEmpty() and letter_phonemes.first() != types.phon_switch)
                    ph_buf.join(&.{ &.{ types.phon_pause, types.phon_switch, @intCast(third.phoneme_tab_ix) }, letter_phonemes.items(), &.{ types.phon_switch, @intCast(tr.phoneme_tab_ix) } });
            }
        }
    }

    if (ph_buf.first() == 0) {
        // character name not found
        var speak_letter_number = true;
        if ((al_flags & chars.al_no_symbol) == 0) {
            if (chars.iswalpha(letter))
                _ = dictionary.lookup(tr, "_?A", &ph_buf);

            if (ph_buf.first() == 0 and !chars.iswspace(letter))
                _ = dictionary.lookup(tr, "_??", &ph_buf);

            if (ph_buf.first() == 0)
                _ = dictionary.encodePhonemes("l'et@", &ph_buf, null);
        }

        if (!opts.say_code and (al_flags & chars.al_not_code) != 0) {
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
            for (hex) |hc| {
                ph_buf.appendByte(types.phon_pause_vshort);
                var out: types.Phonemes = .{};
                numbers.lookupLetter(tr, hc, 0, &out, true);
                if ((out.first() == 0 or out.first() == types.phon_switch) and hc >= 'a') {
                    // This language has no translation for 'a' to 'f', speak English names using base phonemes
                    out.clear();
                    _ = dictionary.encodePhonemes(hex_letters[hc - 'a'], &out, null);
                }
                ph_buf.append(out.items());
            }
            ph_buf.appendByte(types.phon_pause);
        }
    }

    const len = phonemes.len;

    // the 0xff marker will be removed or replaced in setSpellingStress()
    const marker = [1]u8{0xff};
    if ((tr.langopts.accents & 2) != 0) // 'capital' before or after the word ?
        ph_buf2.join(&.{ &marker, ph_alphabet.items(), ph_buf.items(), capital.items() })
    else
        ph_buf2.join(&.{ &marker, ph_alphabet.items(), capital.items(), ph_buf.items() });
    if (len + ph_buf2.len < max_word_phonemes)
        phonemes.append(ph_buf2.items());
    return n_bytes;
}

/// append plural suffixes depending on preceding letter
fn addPluralSuffixes(flags: types.WordFlags, tr: *Translator, last_char_in: u21, word_phonemes: *types.Phonemes) void {
    // only the low byte of the character code is used
    const last_char: u8 = @truncate(last_char_in);
    var word_zz = [5]u8{ 0, ' ', 'z', 'z', 0 };
    var word_iz = [5]u8{ 0, ' ', 'i', 'z', 0 };
    var word_ss = [5]u8{ 0, ' ', 's', 's', 0 };
    if (flags.has_plural) {
        // s or 's suffix, append [s], [z] or [Iz] depending on previous letter
        if (last_char == 'f') {
            _ = dictionary.translateRules(tr, .{ .buf = &word_ss, .pos = 2 }, word_phonemes, null, .{}, null);
        } else if (last_char == 0 or std.mem.indexOfScalar(u8, "hsx", last_char) == null) {
            _ = dictionary.translateRules(tr, .{ .buf = &word_zz, .pos = 2 }, word_phonemes, null, .{}, null);
        } else {
            _ = dictionary.translateRules(tr, .{ .buf = &word_iz, .pos = 2 }, word_phonemes, null, .{}, null);
        }
    }
}

/// Is this a series of single letters separated by dots ("u.s.a.")?  If
/// so, join the letters into one word.
fn checkDottedAbbrev(tr: *Translator, word1: Cursor) bool {
    var count: usize = 0;
    var word = word1;
    var word_buf: [80]u8 = @splat(0);
    var wbuf: usize = 0;

    while (true) {
        const Next = enum { none, more, last };
        var ok: Next = .none;
        var wc: u21 = 0;
        var nbytes: usize = word.char(&wc);
        if (word.peek(nbytes) == ' ' and chars.isAlpha(wc)) {
            if (word.peek(nbytes + 1) == '.') {
                if (word.peek(nbytes + 2) == ' ') {
                    ok = .more;
                } else if (word.peek(nbytes + 2) == '\'' and word.peek(nbytes + 3) == 's') {
                    nbytes += 2; // delete the final dot (eg. u.s.a.'s)
                    ok = .last;
                }
            } else if (count > 0) {
                ok = .last;
            }
        }

        if (ok == .none)
            break;

        if (nbytes == 0 or nbytes > word_buf.len - wbuf)
            return false;

        var ix: usize = 0;
        while (ix < nbytes) : (ix += 1) {
            word_buf[wbuf] = word.peek(ix);
            wbuf += 1;
        }

        count += 1;

        if (ok == .last) {
            word.pos += nbytes;
            break;
        }

        word.pos += nbytes + 3;
    }

    if (count > 1) {
        var ix = wbuf;
        @memcpy(word1.rest()[0..ix], word_buf[0..ix]);
        while (word1.pos + ix < word.pos) : (ix += 1) word1.set(@intCast(ix), ' ');
        tr.shared.dictionary_skipwords = (count - 1) * 2;
    }
    return count > 0;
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
pub fn unpronouncable(tr: *Translator, word: Cursor, posn: usize) bool {
    var c: u21 = 0;
    var c1: i32 = 0;
    var vowel_posn: usize = 9;
    var index: usize = 0;
    var count: usize = 0;

    _ = word.char(&c);
    if (tr.letter_bits_offset > 0 and c < 0x241) {
        // Latin characters for a language with a non-latin alphabet
        return false; // so we can re-translate the word as English
    }

    if (chars.alphabetFromChar(c)) |alphabet| if (alphabet.offset != tr.letter_bits_offset) {
        // Character is not in our alphabet
        return false;
    };

    if (tr.langopts.param[types.lopt_unpronouncable] == 1)
        return false;

    c = word.get();
    if (c == ' ' or c == 0 or c == '\'')
        return false;

    while (true) {
        index += word.plus(index).char(&c);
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

    if (vowel_posn > tr.langopts.max_initial_consonants + 1)
        return true; // no vowel, or no vowel in first few letters

    return false;
}

fn unpronouncable2(tr: *Translator, word: Cursor) bool {
    var ph_buf: types.Phonemes = .{};

    ph_buf.clear();
    const c = word.at(-1);
    word.set(-1, ' '); // ensure there is a space before the "word"
    const end_flags = dictionary.translateRules(tr, word, &ph_buf, null, .{ .unpron_test = true }, null);
    word.set(-1, c);
    if (end_flags.isNone() or end_flags.unpron)
        return true;
    return false;
}
