//! Clause translation: text clause -> words -> first-stage phoneme list
//! (`ph_list2`) -> `MakePhonemeList`.  English ("en-us") only.
//!
//! Not ported (unreachable for plain English text input):
//!  * SSML / embedded commands (`EmbeddedCommand`, `Word_EmbeddedCmd`), say-as
//!  * emoji handling, alphabet based word splitting (AlphabetFromChar is null
//!    for English text), ideograph splitting
//!  * language switching: translator2/translator3 do not exist, so a word whose
//!    phonemes start with phon_switch is simply re-spelled letter by letter
//!  * language specific character rules of other languages (af, nl, ga)

const std = @import("std");
const types = @import("types.zig");
const translator = @import("translator.zig");
const chars = @import("characters.zig");
const cstr = @import("cstr.zig");
const phoneme_table = @import("../phonemes/table.zig");
const dictionary = @import("dictionary.zig");
const reader = @import("reader.zig");
const translate_word = @import("word.zig");
const phoneme_list = @import("../phonemes/list.zig");

const Translator = translator.Translator;
const Word = types.Word;
const CP = chars.CP;

inline fn toUsize(x: i32) usize {
    return @intCast(x);
}

inline fn isRegionalIndicator(c: u21) bool {
    return c >= 0x1f1e6 and c <= 0x1f1ff;
}

/// towlower2(): lower case, with the dotless-i special case.
fn towlower2(c: u21, tr: *const Translator) u21 {
    return translate_word.towlower2(c, tr);
}

/// wcschr(list, c) != NULL (note that wcschr also "finds" the terminating 0)
fn inWList(list: []const u21, c: u21) bool {
    return c == 0 or std.mem.indexOfScalar(u21, list, c) != null;
}

// ---------------------------------------------------------------------------
// globals (translate.c)

/// This module's state, in the translator (`tr.clause`).
pub const State = struct {
    count_sentences: i32 = 0,
    count_words: i32 = 0,
    skip_sentences: i32 = 0,
    skip_words: i32 = 0,
    skipping_text: bool = false,
    new_sentence: bool = true,
    max_clause_pause: i32 = 0,
    any_stressed_words: bool = false,
    option_phoneme_input: bool = false,
    /// the source text of a single clause (UTF8 bytes); extra space at the end
    source: [types.max_tr_source + 40]u8 = @splat(0),
    sbuf: [types.max_tr_source + 16]u8 = @splat(0),
    charix: [types.max_tr_source + 4]i16 = @splat(0),
    /// words[] has one spare entry in front (wtab[-1] may be read for words[0])
    words_store: [types.max_clause_words + 3]Word = @splat(.{}),
    num_wtab_store: [types.max_clause_words + 3]Word = @splat(.{}),
    ignore_next_n: i32 = 0,
};

// ---------------------------------------------------------------------------
// text/clause helpers

/// Apply the word-splitting rules of the clause tokenizer to dictionary
/// replacement text (SegmentReplacement).
fn segmentReplacement(tr: *Translator, text: CP, out: []u8) void {
    var ix: usize = 0;
    var out_ix: usize = 0;
    var c: u21 = 0;

    while (text[ix] != 0) {
        const prev = c;
        const nbytes = chars.utf8In(&c, text + ix);
        var insert_space = false;

        if (chars.isAlpha(prev)) {
            if (chars.isAlpha(c)) {
                // (ideograph splitting does not apply to English)
            } else if (c == '-') {
                var next: u21 = 0;
                _ = chars.utf8In(&next, text + ix + nbytes);
                if (chars.isAlpha(next)) {
                    // hyphen between two letters: a word break, drop the hyphen
                    if (out_ix + 2 > out.len) break;
                    out[out_ix] = ' ';
                    out_ix += 1;
                    ix += nbytes;
                    c = ' ';
                    continue;
                }
            } else if (!chars.isSpace(c) and c >= 0x80 and !inWList(tr.punct_within_word, c)) {
                insert_space = true;
            }
        } else if (prev >= 0x80 and !chars.isSpace(prev) and chars.isAlpha(c) and !inWList(tr.punct_within_word, prev)) {
            insert_space = true;
        }

        if (out_ix + nbytes + 2 > out.len) break;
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

fn translateWordWithBounds(tr: *Translator, word_start: [*]u8, wtab: ?[*]Word, wtab_remaining: i32, word_out_in: ?[*]u8, depth: i32) types.DictAttributes {
    var words_phonemes: [types.max_word_phonemes]u8 = @splat(0);
    var out = cstr.Builder{ .buf = &words_phonemes }; // snprintf into words_phonemes

    const flags = translate_word.translateWord3(tr, word_start, wtab, wtab_remaining, word_out_in, &tr.clause.any_stressed_words, &translator.word_phonemes);
    if (flags.textmode and word_out_in != null) {
        // Ensure that start of word rules match with the replaced text
        var word: [2 + types.max_word_bytes * 2]u8 = @splat(0);
        word[0] = 0;
        word[1] = ' ';
        segmentReplacement(tr, word_out_in.?, word[2..]);
        var word_out: [*]u8 = word[2..].ptr;

        var first_word = true;
        while (word_out[0] != 0 and out.n + 1 < out.buf.len) {
            var c: u21 = 0;
            const nbytes = chars.utf8In(&c, word_out);
            if (chars.iswupper(c)) {
                var lower_buf: [8]u8 = undefined;
                wtab.?[0].flags.first_upper = true;
                const n_lower = chars.utf8Out(towlower2(c, tr), &lower_buf);
                if (n_lower == nbytes) @memcpy(word_out[0..nbytes], lower_buf[0..nbytes]);
            } else {
                wtab.?[0].flags.first_upper = false;
            }

            // dictionary_skipwords is reset by TranslateWord3, but is needed outside this scope
            const skipwords = translator.dictionary_skipwords;
            if (depth < 3) {
                var word_replacement2: [types.max_word_bytes + 1]u8 = @splat(0);
                _ = translateWordWithBounds(tr, word_out, wtab, wtab_remaining, &word_replacement2, depth + 1);
            } else {
                _ = translate_word.translateWord3(tr, word_out, wtab, wtab_remaining, null, &tr.clause.any_stressed_words, &translator.word_phonemes);
            }

            if (first_word) {
                first_word = false;
            } else {
                out.chr(types.phon_end_word);
            }
            out.str(cstr.span(&translator.word_phonemes));
            out.end();

            // skip to the next word in a multi-word replacement. Always skip at least one word.
            translator.dictionary_skipwords += 1;
            while (translator.dictionary_skipwords > 0) : (translator.dictionary_skipwords -= 1) {
                while (word_out[0] != 0 and !chars.isSpaceAscii(word_out[0])) word_out += 1;
                while (chars.isSpaceAscii(word_out[0])) word_out += 1;
            }
            translator.dictionary_skipwords = skipwords;
        }

        // If no phonemes have been written in this loop, the phonemes have
        // already been calculated by TranslateWord3, so don't override them.
        if (out.n > 0) {
            cstr.copy(&translator.word_phonemes, cstr.span(&words_phonemes));
        }
    }
    return flags;
}

pub fn translateWord(tr: *Translator, word_start: [*]u8, wtab: ?[*]Word, word_out: ?[*]u8) types.DictAttributes {
    return translateWordWithBounds(tr, word_start, wtab, 0, word_out, 0);
}

fn setPlist2(p: *types.Phoneme, phcode: u8) void {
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
        if (phoneme_table.phoneme_tab[p[0]].?.type == .vowel) count += 1;
    }
    return count;
}

/// combine a preposition with the following word
fn combineFlag(tr: *Translator, wtab: [*]Word, wtab_remaining: i32, word: [*]u8, flags: *types.DictAttributes, p: [*]u8, word_phonemes: [*]u8) void {
    const sylimit = tr.langopts.param[types.lopt_combine_words];

    var p2 = word;
    while (p2[0] != ' ') p2 += 1;

    var ok = true;
    var c_word2: u21 = 0;

    if (wtab_remaining <= 1) ok = false;
    _ = chars.utf8In(&c_word2, p2 + 1); // first character of the next word
    if (!chars.iswalpha(c_word2)) ok = false;

    var flags2: types.DictAttributes = .{};

    if (ok) {
        var ph_buf: [types.max_word_phonemes]u8 = undefined;
        cstr.copy(&ph_buf, cstr.span(word_phonemes));

        flags2 = translateWordWithBounds(tr, p2 + 1, wtab + 1, wtab_remaining - 1, null, 0);
        if (flags2.was_unpronouncable or word_phonemes[0] == types.phon_switch) ok = false;

        if ((sylimit & 0x100) != 0 and !flags2.alt1) {
            // only if the second word has $alt attribute
            ok = false;
        }
        if ((sylimit & 0x200) != 0 and wtab_remaining > 1 and (wtab + 1)[0].flags.last_word) {
            // not if the next word is end-of-sentence
            ok = false;
        }
        if (!ok) cstr.copy(word_phonemes[0..types.max_word_phonemes], cstr.span(&ph_buf));
    }

    if (ok) {
        p2[0] = '-'; // replace next space by hyphen
        wtab[0].flags.all_upper = false; // prevent it being considered an abbreviation
        flags.* = translateWordWithBounds(tr, word, wtab, wtab_remaining, null, 0); // translate the combined word
        if (sylimit > 0 and countSyllables(p) > (sylimit & 0x1f)) {
            // revert to separate words
            p2[0] = ' ';
            flags.* = translateWordWithBounds(tr, word, wtab, wtab_remaining, null, 0);
        } else {
            if (flags.bits() == 0) flags.* = flags2; // no flags for the combined word, so use flags from the second word
            flags.*.skipwords = true;
            translator.dictionary_skipwords = 1;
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
    if (phoneme_table.lookupPhonemeTable(lang_name[0..ix])) |n| {
        if (n > 0) {
            phoneme_table.selectPhonemeTable(n);
            word_phonemes[0] = types.phon_switch;
            word_phonemes[1] = @intCast(n);
            word_phonemes[2] = 0;
        }
    }
}

fn translateWord2(tr: *Translator, word: [*]u8, wtab: [*]Word, wtab_remaining: i32, pre_pause_in: i32) types.DictAttributes {
    var pre_pause = pre_pause_in;
    var flags: types.DictAttributes = .{};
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
    var word_copy: [types.max_word_bytes + 1]u8 = @splat(0);
    var word_replaced: [types.max_word_bytes + 32]u8 = @splat(0);

    var len: u32 = wtab[0].length;
    if (len > 31) len = 31;
    const source_ix: u16 = @intCast((@as(u32, wtab[0].sourceix) & 0x7ff) | (len << 11)); // bits 0-10 sourceix, bits 11-15 word length

    const word_flags: types.WordFlags = wtab[0].flags;

    if (translator.n_ph_list2 >= types.max_phoneme_list - 2) {
        // No room, can't translate anything
        return .{};
    }

    if (word[0] == 0 or word_flags.delete_word) {
        // nothing to translate.
        translator.word_phonemes[0] = 0;
        return .{};
    }

    if (translator.n_ph_list2 >= types.max_phoneme_list - 7 - 2) {
        // We may require up to 7 phonemes, plus the 2 phonemes from the caller, can't translate safely
        return .{};
    }

    // after a $pause word attribute, ignore a $pause attribute on the next two words
    if (tr.prepause_timeout > 0) tr.prepause_timeout -= 1;

    if ((translator.option_sayas & 0xf0) == 0x10) {
        if (!word_flags.first_word) {
            // sayas_chars, sayas_glyphs, or SAYAS_SINGLECHARS.  Pause between each word.
            pre_pause += 4;
        }
    }

    var p: [*]u8 = &translator.word_phonemes;
    if (word_flags.phonemes) {
        // The input is in phoneme mnemonics, not language text
        if (word[0] == '_' and word[1] == '^' and word[2] == '_') {
            switchLanguage(word, &translator.word_phonemes);
        } else {
            _ = dictionary.encodePhonemes(word, &translator.word_phonemes, &bad_phoneme);
        }
        flags = types.DictAttributes{ .found = true };
    } else {
        var ix: usize = 0;
        while (true) {
            const c2 = word[ix];
            word_copy[ix] = c2;
            if (!(c2 != ' ' and c2 != 0 and ix < types.max_word_bytes)) break;
            ix += 1;
        }
        const word_copy_len = ix;

        word_replaced[2] = 0;
        flags = translateWordWithBounds(tr, word, wtab, wtab_remaining, word_replaced[2..].ptr, 0);

        if (flags.spellword) {
            // re-translate the word as individual letters, separated by spaces
            @memcpy(word[0..word_copy_len], word_copy[0..word_copy_len]);
            return flags;
        }

        if (flags.combine and wtab_remaining > 1 and !(wtab + 1)[0].flags.phonemes) {
            combineFlag(tr, wtab, wtab_remaining, word, &flags, p, &translator.word_phonemes);
        }

        if (p[0] == types.phon_switch) {
            // This word uses a different language, which is not ported yet
            // (C translates it with translator2): name its letters instead.
            @memcpy(word[0..word_copy_len], word_copy[0..word_copy_len]);
            translate_word.spellForeignWord(tr, word, &translator.word_phonemes);
        }

        if (!word_flags.hyphen) {
            if (flags.pause1) {
                if (pre_pause < 1) pre_pause = 1;
            }
            if (flags.prepause and !word_flags.any(.{ .last_word = true, .first_word = true }) and
                !(wtab - 1)[0].flags.first_word and tr.prepause_timeout == 0)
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
    if (flags.found and !flags.textmode) found_dict_flag = types.sflag_dictionary;

    // Each iteration may require up to 1 phoneme
    // and after this loop we may require up to 7 phonemes
    // and our caller requires 2 phonemes
    while (pre_pause > 0 and translator.n_ph_list2 < types.max_phoneme_list - 7 - 2) {
        // add pause phonemes here. Either because of punctuation (brackets or quotes) in the
        // text, or because the word is marked in the dictionary lookup as a conjunction
        if (pre_pause > 1) {
            setPlist2(&translator.ph_list2[translator.n_ph_list2], types.phon_pause);
            translator.n_ph_list2 += 1;
            pre_pause -= 2;
        } else {
            setPlist2(&translator.ph_list2[translator.n_ph_list2], types.phon_pause_nolink);
            translator.n_ph_list2 += 1;
            pre_pause -= 1;
        }
        tr.end_stressed_vowel = 0; // forget about the previous word
        tr.prev_dict_flags.attrs = .{};
        tr.prev_dict_flags.conds = .{};
    }
    const plist2_ix = translator.n_ph_list2;
    // From here we may require up to 4+1+3 phonemes

    // This may require up to 4 phonemes
    if (translator.option_capitals == 1 and word_flags.first_upper) {
        setPlist2(&translator.ph_list2[translator.n_ph_list2], types.phon_pause_short);
        translator.n_ph_list2 += 1;
        setPlist2(&translator.ph_list2[translator.n_ph_list2], types.phon_capital);
        translator.n_ph_list2 += 1;
        if (word_flags.all_upper and chars.isAlpha(word[1])) {
            // word > 1 letter and all capitals
            setPlist2(&translator.ph_list2[translator.n_ph_list2], types.phon_pause_short);
            translator.n_ph_list2 += 1;
            setPlist2(&translator.ph_list2[translator.n_ph_list2], types.phon_capital);
            translator.n_ph_list2 += 1;
        }
    }

    // remove initial pause from a word if it follows a hyphen
    if (word_flags.hyphen and phoneme_table.phoneme_tab[p[0]].?.type == .pause) p += 1;

    // Each iteration may require up to 1 phoneme
    // and after this loop we may require up to 3 phonemes
    // and our caller requires 2 phonemes
    while (true) {
        const ph_code = p[0];
        p += 1;
        if (ph_code == 0 or translator.n_ph_list2 >= types.max_phoneme_list - 3 - 2) break;

        if (ph_code == 255) continue; // unknown phoneme

        // Add the phonemes to the first stage phoneme list (ph_list2)
        const ph = phoneme_table.phoneme_tab[ph_code] orelse {
            std.debug.print("Invalid phoneme code {d}\n", .{ph_code});
            continue;
        };

        const n = translator.n_ph_list2;
        if (ph_code == types.phon_switch) {
            translator.ph_list2[n].phcode = ph_code;
            translator.ph_list2[n].stresslevel = 0;
            translator.ph_list2[n].sourceix = 0;
            translator.ph_list2[n].synthflags = 0;
            translator.ph_list2[n].tone_ph = p[0];
            translator.n_ph_list2 += 1;
            phoneme_table.selectPhonemeTable(p[0]);
            p += 1;
        } else if (ph.type == .stress) {
            // don't add stress phonemes codes to the list, but give their stress
            // value to the next vowel phoneme
            // std_length is used to hold stress number or (if >10) a tone number for a tone language
            if (ph.program == 0) {
                next_stress = ph.std_length;
            } else {
                // for tone languages, the tone number for a syllable follows the vowel
                if (prev_vowel >= 0) {
                    translator.ph_list2[toUsize(prev_vowel)].tone_ph = ph_code;
                } else {
                    next_tone = ph_code; // no previous vowel, apply to the next vowel
                }
            }
        } else if (ph_code == types.phon_syllabic) {
            // mark the previous phoneme as a syllabic consonant
            prev_vowel = @as(i32, @intCast(n)) - 1;
            translator.ph_list2[toUsize(prev_vowel)].synthflags |= types.sflag_syllable;
            translator.ph_list2[toUsize(prev_vowel)].stresslevel = @intCast(next_stress);
        } else if (ph_code == types.phon_lengthen) {
            translator.ph_list2[n - 1].synthflags |= types.sflag_lengthen;
        } else if (ph_code == types.phon_end_word) {
            // a || symbol in a phoneme string was used to indicate a word boundary
            // Don't add this phoneme to the list, but make sure the next phoneme has
            // a newword indication
            srcix = source_ix + 1;
        } else if (ph_code == types.phon_x1) {
            // a language specific action
            flags.doubling = true;
        } else {
            translator.ph_list2[n].phcode = ph_code;
            translator.ph_list2[n].tone_ph = 0;
            translator.ph_list2[n].synthflags = found_dict_flag;
            translator.ph_list2[n].sourceix = srcix;
            srcix = 0;

            if (ph.type == .vowel) {
                stress = next_stress;
                next_stress = 1; // default is 'unstressed'

                if (stress >= 4) tr.clause.any_stressed_words = true;

                if (prev_vowel >= 0 and (@as(i32, @intCast(n)) - 1) != prev_vowel) {
                    translator.ph_list2[n - 1].stresslevel = @intCast(stress); // set stress for previous consonant
                }

                translator.ph_list2[n].synthflags |= types.sflag_syllable;
                prev_vowel = @intCast(n);

                if (stress > max_stress) {
                    max_stress = stress;
                    max_stress_ix = n;
                }
                if (next_tone != 0) {
                    translator.ph_list2[n].tone_ph = next_tone;
                    next_tone = 0;
                }
            } else {
                if (first_phoneme and tr.prev_dict_flags.attrs.doubling) {
                    // double the initial consonant if the previous word is marked with a flag
                    translator.ph_list2[n].synthflags |= types.sflag_lengthen;
                }
            }

            translator.ph_list2[n].stresslevel = @intCast(stress);
            translator.n_ph_list2 += 1;
            first_phoneme = false;
        }
    }
    // From here, we may require up to 3 phonemes

    // This may require up to 1 phoneme
    if (word_flags.comma_after) {
        setPlist2(&translator.ph_list2[translator.n_ph_list2], types.phon_pause_clause);
        translator.n_ph_list2 += 1;
    }

    // don't set new-word if there is a hyphen before it
    if (!word_flags.hyphen) translator.ph_list2[plist2_ix].sourceix = source_ix;

    tr.end_stressed_vowel = 0;
    if (stress >= 4 and phoneme_table.phoneme_tab[translator.ph_list2[translator.n_ph_list2 - 1].phcode].?.type == .vowel) {
        tr.end_stressed_vowel = 1; // word ends with a stressed vowel
    }

    if (flags.stress_end2) {
        // this's word's stress could be increased later
        translator.ph_list2[max_stress_ix].synthflags |= types.sflag_promote_stress;
    }

    tr.prev_dict_flags.attrs = @bitCast(flags);
    return flags;
}

/// handle .replace rule in xx_rules file
fn isStrTotallyNull(p: [*]const u8, size: usize) bool {
    for (0..size) |i| {
        if (p[i] != 0) return false;
    }
    return true;
}

fn findReplacementChars(tr: *Translator, pfrom: *[*]const u8, c: u21, next: CP, ignore_n: *i32) ?CP {
    _ = tr;
    var from = pfrom.*;
    while (!isStrTotallyNull(from, 4)) {
        var fc: u21 = 0; // from character
        var nc: u21 = c; // next character
        var match_next = next;

        pfrom.* = from;

        from += chars.utf8In(&fc, from);
        if (nc == fc) {
            if (from[0] == 0) return from + 1;

            var matched = true;
            var nmatched: i32 = 0;
            while (from[0] != 0) {
                from += chars.utf8In(&fc, from);

                match_next += chars.utf8In(&nc, match_next);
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

fn towlower2Static(c: u21) u21 {
    return towlower2(c, &translator.current);
}

/// handle .replace rule in xx_rules file
fn substituteChar(tr: *Translator, c: u21, next_in: u21, next: CP, insert: *u21, wordflags: *types.WordFlags) u21 {
    var c2: u21 = ' ';
    var upper_case = false;

    if (tr.clause.ignore_next_n > 0) {
        tr.clause.ignore_next_n -= 1;
        return 8;
    }

    if (c == 0) return 0;

    var from: [*]const u8 = tr.langopts.replace_chars orelse return c;

    // there is a list of character codes to be substituted with alternative codes
    var c_lower = c;
    if (chars.iswupper(c)) {
        c_lower = towlower2(c, tr);
        upper_case = true;
    }

    var to: CP = findReplacementChars(tr, &from, c_lower, next, &tr.clause.ignore_next_n) orelse return c; // no substitution

    var new_c: u21 = 0;
    to += chars.utf8In(&new_c, to);
    if (to[0] != 0) {
        // there is a second character to be inserted
        // don't convert the case of the second character unless the next letter is also upper case
        to += chars.utf8In(&c2, to);
        if (upper_case and chars.iswupper(next_in)) c2 = chars.towupper(c2);
        insert.* = c2;
    }

    if (upper_case) new_c = chars.towupper(new_c);

    wordflags.* = wordflags.*.with(.{ .char_replaced = true });
    return new_c;
}

/// Map a stylized Latin letter or digit to plain ASCII. Returns 0 if c is not one of these.
fn normalizeStyledLatin(c: u21) u21 {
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
fn translateChar(tr: *Translator, ptr: CP, c_in: u21, next_in: u21, insert: *u21, wordflags: *types.WordFlags) u21 {
    var c = c_in;
    const styled = normalizeStyledLatin(c);
    if (styled != 0) return styled;

    // check for Korean Hangul letters
    if (c >= 0xac00 and c <= 0xd7af) {
        // break a syllable hangul into 2 or 3 individual jamo
        const code = c - 0xac00;
        const initial = code / 28 / 21;
        const medial = code / 28 % 21;
        const final = code % 28;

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
    if (c >= 0x3130 and c < 0x3130 + 0x34) {
        // Hangul compatibility jamo
        return @as(u21, hangul_compatibility[c - 0x3130]) + 0x1100;
    }

    // handle .replace rule in xx_rules file
    return substituteChar(tr, c, next_in, ptr, insert, wordflags);
}

fn calcWordLength(tr: *Translator, source_index: i32, charix_top: i32, words: []Word, word_count: usize) u8 {
    var j: i32 = source_index;
    while (j < charix_top and tr.clause.charix[toUsize(j)] <= 0) j += 1; // skip blanks
    words[word_count].sourceix = @bitCast(tr.clause.charix[toUsize(j)]);
    var k: i32 = 0;
    while (tr.clause.charix[toUsize(j)] != 0) {
        // count the number of characters (excluding multibyte continuation bytes)
        if (tr.clause.charix[toUsize(j)] != -1) k += 1;
        j += 1;
    }
    return @truncate(@as(u32, @intCast(k)));
}

// ---------------------------------------------------------------------------
// TranslateClause

/// Translate the next clause of the text set with reader.setText().  The
/// result is in translator.phoneme_list / translator.n_phoneme_list.  Same as TranslateClause
/// except we also get the clause terminator used (full stop, comma, etc.).
pub fn translateClauseWithTerminator(tr: *Translator, tone_out: ?*i32, terminator_out: ?*i32) void {
    var ix: i32 = 0;
    var c: u21 = 0;
    var cc: u21 = 0;
    var source_index: i32 = 0;
    var source_index_word: i32 = 0;
    var prev_in: u21 = 0;
    var prev_out: u21 = ' ';
    var prev_in_save: u21 = 0;
    var next_in: u21 = 0;
    var next_in_nbytes: usize = 0;
    var char_inserted: u21 = 0;
    var clause_pause: i32 = 0;
    var pre_pause_add: i32 = 0;
    var all_upper_case: types.WordFlags = .{ .all_upper = true };
    var alpha_count: i32 = 0;
    var finished = false;
    var single_quoted = false;
    var phoneme_mode = false;
    var dict_flags: types.DictAttributes = .{}; // returned from dictionary lookup
    var word_flags: types.WordFlags = .{}; // set here
    var next_word_flags: types.WordFlags = .{};
    var new_sentence2: bool = false;
    var letter_count: i32 = 0;
    var space_inserted = false;
    var syllable_marked = false;
    var decimal_sep_count = false;
    var charix_top: i32 = 0;

    const words = tr.clause.words_store[1..];
    var word_count: usize = 0; // index into words
    var tone: i32 = 0;

    translator.pre_pause = 0;
    tr.clause.any_stressed_words = false;

    tr.reader.clause_start_char = tr.reader.count_characters;
    if (tr.reader.clause_start_char < 0) tr.reader.clause_start_char = 0;

    @memset(&tr.clause.charix, 0);
    @memset(&tr.clause.words_store, .{});
    @memset(&tr.clause.num_wtab_store, .{});
    const terminator_rc = reader.readClause(tr, tr.clause.source[0..types.max_tr_source], &tr.clause.charix, &charix_top, &tone);
    var terminator: i32 = terminator_rc;

    if (terminator_out) |t| t.* = terminator;

    if (tone_out) |t| {
        if (tone == 0) {
            t.* = (terminator & types.clause_intonation_type) >> 12; // tone type not overridden in ReadClause, use default
        } else {
            t.* = tone; // override tone type
        }
    }

    tr.clause.charix[toUsize(charix_top + 1)] = 0;
    tr.clause.charix[toUsize(charix_top + 2)] = 0x7fff;
    tr.clause.charix[toUsize(charix_top + 3)] = 0;

    clause_pause = (terminator & types.clause_pause_mask) * 10; // mS
    if ((terminator & types.clause_pause_long) != 0) clause_pause = clause_pause * 32; // pause value is *320mS not *10mS

    {
        var pi: usize = 0;
        while (tr.clause.source[pi] != 0) : (pi += 1) {
            if (!chars.isspace2(tr.clause.source[pi])) break;
        }
        if (tr.clause.source[pi] == 0) {
            // No characters except spaces. This is not a sentence.
            // Don't add this pause, just make up the previous pause to this value;
            clause_pause -= tr.clause.max_clause_pause;
            if (clause_pause < 0) clause_pause = 0;

            if (tr.clause.new_sentence) terminator |= types.clause_type_sentence; // carry forward an end-of-sentence indicator
            tr.clause.max_clause_pause += clause_pause;
            new_sentence2 = false;
        } else {
            tr.clause.max_clause_pause = clause_pause;
            new_sentence2 = tr.clause.new_sentence;
        }
    }
    tr.clause_terminator = terminator;

    if (new_sentence2) {
        tr.clause.count_sentences += 1;
        if (tr.clause.skip_sentences > 0) {
            tr.clause.skip_sentences -= 1;
            if (tr.clause.skip_sentences == 0) tr.clause.skipping_text = false;
        }
    }

    translator.ph_list2[0] = .{};
    translator.ph_list2[0].phcode = types.phon_pause_short;

    translator.n_ph_list2 = 1;
    tr.prev_last_stress = 0;
    tr.prepause_timeout = 0;
    tr.expect_verb = 0;
    tr.expect_noun = 0;
    tr.expect_past = 0;
    tr.expect_verb_s = 0;
    tr.phonemes_repeat_count = 0;
    tr.end_stressed_vowel = 0;
    tr.prev_dict_flags.attrs = .{};
    tr.prev_dict_flags.conds = .{};

    word_count = 0;
    word_flags = .{};
    next_word_flags = .{};

    tr.clause.sbuf[0] = 0;
    tr.clause.sbuf[1] = ' ';
    tr.clause.sbuf[2] = ' ';
    ix = 3;
    prev_in = ' ';

    words[0].start = @intCast(ix);
    words[0].flags = .{};

    words[0].length = calcWordLength(tr, source_index, charix_top, words, 0);

    var prev_out2: u21 = 0;
    while (!finished and ix < @as(i32, tr.clause.sbuf.len - 16) - 1) {
        prev_out2 = prev_out;
        _ = chars.utf8In2(&prev_out, tr.clause.sbuf[toUsize(ix - 1)..].ptr, true);

        if (tr.langopts.tone_numbers != 0 and chars.isDigit09(prev_out) and chars.isAlpha(prev_out2)) {
            // tone numbers can be part of a word, consider them as alphabetic
            prev_out = 'a';
        }

        if (prev_in_save != 0) {
            prev_in = prev_in_save;
            prev_in_save = 0;
        } else if (source_index > 0) {
            _ = chars.utf8In2(&prev_in, tr.clause.source[toUsize(source_index - 1)..].ptr, true);
        }

        const prev_source_index = source_index;

        if (char_inserted != 0) {
            c = char_inserted;
            char_inserted = 0;
        } else {
            source_index += @intCast(chars.utf8In(&cc, tr.clause.source[toUsize(source_index)..].ptr));
            c = cc;
        }

        if (c == 0) {
            finished = true;
            c = ' ';
            next_in = ' ';
            next_in_nbytes = 0;
        } else {
            next_in_nbytes = chars.utf8In(&next_in, tr.clause.source[toUsize(source_index)..].ptr);
        }

        // (embedded commands, ctrl_embedded, are not supported)

        if (phoneme_mode) {
            all_upper_case = .{ .phonemes = true };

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

            if ((c == 0x2018 or c == '?') and chars.isAlpha(prev_out) and chars.isAlpha(next_in)) {
                // ? between two letters may be a smart-quote replaced by ?
                c = '\'';
            }

            if (c == types.char_emphasis) {
                // this character is a marker that the previous word is the focus of the clause
                c = ' ';
                word_flags.focus = true;
            }

            if (c == types.char_comma_break) {
                c = ' ';
                word_flags.comma_after = true;
            }
            // language specific character translations
            c = translateChar(tr, tr.clause.source[toUsize(source_index)..].ptr, c, next_in, &char_inserted, &word_flags);
            if (c == 8) continue; // ignore this character

            if (c == 0xfe0e or c == 0xfe0f) continue; // variation selector (text/emoji presentation style), not spoken

            if (char_inserted != 0) next_in = char_inserted;

            // allow certain punctuation within a word (usually only apostrophe)
            if (!chars.isAlpha(c) and !chars.isSpace(c) and !inWList(tr.punct_within_word, c)) {
                if (chars.isAlpha(prev_out)) {
                    if (tr.langopts.tone_numbers != 0 and chars.isDigit09(c) and !chars.isDigit09(next_in)) {
                        // allow a tone number as part of the word
                    } else if (c == 0x200d and chars.isEmoji(prev_out) and chars.isEmoji(next_in)) {
                        // keep U+200D ZERO WIDTH JOINER between two emoji in the word,
                        // so the sequence can match a multi-codepoint emoji dictionary entry
                    } else if (chars.isEmojiTag(c) and chars.isEmoji(prev_out)) {
                        // keep the tag characters of an emoji tag sequence in the word
                        // (black flag + tag letters "gbsct" + cancel tag = flag of Scotland)
                    } else {
                        c = ' '; // ensure we have an end-of-word terminator
                        space_inserted = true;
                    }
                }
            }

            if (chars.iswdigit(prev_out)) {
                if (!chars.iswdigit(c) and c != '.' and c != ',' and c != ' ') {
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
                if (next_in == 2 or (next_in == '[' and tr.clause.option_phoneme_input)) {
                    //  "[\002" is used internally to start phoneme mode
                    phoneme_mode = true;
                    source_index += 1;
                    continue;
                }
            }

            if (chars.isAlpha(c)) {
                var emoji_join = false;
                var emoji_break = false;

                alpha_count += 1;
                if (prev_out == 0x200d and chars.isEmoji(c)) {
                    // ZWJ: continue the emoji sequence only if the current word began with an emoji
                    var wc_first: u21 = 0;
                    _ = chars.utf8In(&wc_first, tr.clause.sbuf[words[word_count].start..].ptr);
                    emoji_join = chars.isEmoji(wc_first);
                } else if (chars.isEmoji(c) and chars.isEmoji(prev_out)) {
                    // Two adjacent emoji only share a token when they form a sequence
                    // that the emoji dictionary has a key for.
                    if (chars.isEmojiModifier(c)) {
                        // skin tone modifier, part of the preceding emoji
                    } else if (isRegionalIndicator(c) and isRegionalIndicator(prev_out)) {
                        // A flag is exactly two regional indicators: an odd count in
                        // the word so far completes a flag, an even one starts the next.
                        var n_ri: u32 = 0;
                        var j: i32 = ix;
                        while (j > words[word_count].start) {
                            var wc_ri: u21 = 0;
                            _ = chars.utf8In2(&wc_ri, tr.clause.sbuf[toUsize(j - 1)..].ptr, true);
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
                const c_foreign = chars.isForeignAlphabet(c);
                const prev_foreign = chars.isForeignAlphabet(prev_out);

                if (emoji_join) {
                    // continuation of a ZWJ emoji sequence: not a word boundary
                } else if (emoji_break or !chars.isAlpha(prev_out) or chars.isEmoji(c) != chars.isEmoji(prev_out) or c_foreign != prev_foreign) {
                    if (!inWList(tr.punct_within_word, prev_out)) letter_count = 0; // don't reset count for an apostrophy within a word

                    if (prev_out != ' ' and !inWList(tr.punct_within_word, prev_out)) {
                        // start of word, insert space if not one there already
                        c = ' ';
                        space_inserted = true;

                        if (!chars.isBracket(prev_out)) next_word_flags.nospace = true; // ?? perhaps only set nospace for . - /  (hyphenated words, URLs, etc)
                    } else {
                        if (chars.iswupper(c)) word_flags.first_upper = true;

                        if (prev_out == ' ' and chars.iswdigit(tr.clause.sbuf[toUsize(ix - 2)]) and !chars.iswdigit(prev_in)) {
                            // word, following a number, but with a space between
                            // Add an extra space, to distinguish "2 a" from "2a"
                            tr.clause.sbuf[toUsize(ix)] = ' ';
                            ix += 1;
                            words[word_count].start += 1;
                        }
                    }
                }

                if (c != ' ') {
                    letter_count += 1;
                    // (letter_bits_offset is 0 for English)
                }

                if (chars.iswupper(c)) {
                    c = towlower2(c, tr);

                    if (tr.langopts.param[types.lopt_caps_in_word] != 0) {
                        if (!syllable_marked) {
                            char_inserted = c;
                            c = 0x2c8; // stress marker
                            syllable_marked = true;
                        }
                    } else {
                        if (chars.iswlower(prev_in)) {
                            // lower case followed by upper case, possibly CamelCase
                            // (UpperCaseInWord() is always false for English)
                            if (prev_out != ' ') { // start a new word
                                c = ' ';
                                space_inserted = true;
                                prev_in_save = c;
                            }
                        } else if (c != ' ' and chars.iswupper(prev_in) and chars.iswlower(next_in)) {
                            var next2_in: u21 = 0;
                            _ = chars.utf8In(&next2_in, tr.clause.source[toUsize(source_index) + next_in_nbytes ..].ptr);

                            if (prev_out != ' ' and chars.isAlpha(next2_in)) {
                                // changing from upper to lower case, start new word at the last uppercase, if 3 or more letters
                                c = ' ';
                                space_inserted = true;
                                prev_in_save = c;
                                next_word_flags.nospace = true;
                            }
                        }
                    }
                } else {
                    if (all_upper_case.bits() != 0 and letter_count > 2) {
                        // Flag as plural only English
                        if (tr.translator_name == types.langCode('e', 'n') and c == 's' and next_in == ' ') {
                            c = ' ';
                            all_upper_case.has_plural = true;

                            if (tr.clause.sbuf[toUsize(ix - 1)] == '\'') tr.clause.sbuf[toUsize(ix - 1)] = ' ';
                        } else {
                            all_upper_case = .{}; // current word contains lower case letters, not "'s"
                        }
                    } else {
                        all_upper_case = .{};
                    }
                }
            } else if (c == '-') {
                if (!chars.isSpace(prev_in) and chars.isAlpha(next_in)) {
                    if (prev_out != ' ') {
                        // previous 'word' not yet ended (not alpha or numeric), start new word now.
                        c = ' ';
                        space_inserted = true;
                    } else {
                        // '-' between two letters is a hyphen, treat as a space
                        word_flags.hyphen = true;
                        if (word_count > 0) words[word_count - 1].flags.hyphen_after = true;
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
                } else if (prev_out == ' ' and chars.isAlpha(prev_out2) and !chars.isAlpha(prev_in)) {
                    // insert extra space between a word + space + hyphen, to distinguish 'a -2' from 'a-2'
                    tr.clause.sbuf[toUsize(ix)] = ' ';
                    ix += 1;
                    words[word_count].start += 1;
                }
            } else if (c == '.') {
                if (prev_out == '.') {
                    // multiple dots, separate by spaces. Note >3 dots has been replaced by elipsis
                    c = ' ';
                    space_inserted = true;
                } else if (word_count > 0 and !words[word_count - 1].flags.nospace and chars.isAlpha(prev_in)) {
                    // dot after a word, with space following, probably an abbreviation
                    words[word_count - 1].flags.has_dot = true;

                    if (chars.isSpace(next_in) or next_in == '-') c = ' '; // remove the dot if it's followed by a space or hyphen, so that it's not pronounced
                }
            } else if (c == '\'') {
                if (((prev_in == '.' and next_in == 's') or reader.iswalnum(prev_in)) and chars.isAlpha(next_in)) {
                    // between two letters, or in an abbreviation (eg. u.s.a.'s). Consider the apostrophe as part of the word
                    single_quoted = false;
                } else if ((tr.langopts.param[types.lopt_apostrophe] & 1) != 0 and chars.isAlpha(next_in)) {
                    single_quoted = false; // apostrophe at start of word is part of the word
                } else if ((tr.langopts.param[types.lopt_apostrophe] & 2) != 0 and chars.isAlpha(prev_in)) {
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
                        single_quoted = chars.isSpace(prev_out);

                        pre_pause_add = 4; // single quote
                        c = ' ';
                    }
                }
            } else if (c == '_') {
                c = ' '; // various characters to treat as space (breaks[])
            } else if (chars.iswdigit(c)) {
                if (tr.langopts.tone_numbers != 0 and chars.isAlpha(prev_out) and !chars.isDigit(next_in)) {
                    //
                } else if (prev_out != ' ' and !chars.iswdigit(prev_out)) {
                    if (prev_out != tr.langopts.decimal_sep or (decimal_sep_count and tr.langopts.decimal_sep == ',')) {
                        c = ' ';
                        space_inserted = true;
                    } else {
                        decimal_sep_count = true;
                    }
                } else if (prev_out == ' ' and chars.isAlpha(prev_out2) and !chars.isAlpha(prev_in)) {
                    // insert extra space between a word and a number, to distinguish 'a 2' from 'a2'
                    tr.clause.sbuf[toUsize(ix)] = ' ';
                    ix += 1;
                    words[word_count].start += 1;
                }
            }
        }

        if (chars.isSpace(c)) {
            if (prev_out == ' ') {
                word_flags.multiple_spaces = true;
                continue; // multiple spaces
            }

            if (cc == 0x09 or cc == 0x0a) next_word_flags.multiple_spaces = true; // tab or newline, not a simple space

            if (space_inserted) {
                // count the number of characters since the start of the word
                var j: i32 = 0;
                var k: i32 = source_index - 1;
                while (k >= source_index_word and tr.clause.charix[toUsize(k)] != 0) {
                    if (tr.clause.charix[toUsize(k)] > 0) j += 1; // don't count initial bytes of multi-byte character
                    k -= 1;
                }
                words[word_count].length = @truncate(@as(u32, @intCast(j)));
            }

            source_index_word = source_index;

            // end of 'word'
            tr.clause.sbuf[toUsize(ix)] = ' ';
            ix += 1;

            if (word_count < types.max_clause_words - 1 and ix > words[word_count].start) {
                if (alpha_count == 0) {
                    all_upper_case.all_upper = false;
                }
                words[word_count].pre_pause = @truncate(@as(u32, @intCast(translator.pre_pause)));
                words[word_count].flags = words[word_count].flags.with(all_upper_case.with(word_flags));

                if (translator.pre_pause > 0) {
                    // insert an extra space before the word, to prevent influence from previous word across the pause
                    var j: i32 = ix;
                    while (j > words[word_count].start) : (j -= 1) tr.clause.sbuf[toUsize(j)] = tr.clause.sbuf[toUsize(j - 1)];
                    tr.clause.sbuf[toUsize(j)] = ' ';
                    words[word_count].start += 1;
                    ix += 1;
                }

                word_count += 1;
                words[word_count].start = @intCast(ix);
                words[word_count].flags = .{};

                words[word_count].length = calcWordLength(tr, source_index, charix_top, words, word_count);

                word_flags = next_word_flags;
                next_word_flags = .{};
                translator.pre_pause = 0;
                all_upper_case = .{ .all_upper = true };
                alpha_count = 0;
                syllable_marked = false;
            }

            if (space_inserted) {
                source_index = prev_source_index; // rewind to the previous character
                char_inserted = 0;
                space_inserted = false;
            }
        } else {
            if (ix < types.max_tr_source - 4) ix += @intCast(chars.utf8Out(c, tr.clause.sbuf[toUsize(ix)..].ptr));
        }
        if (pre_pause_add > translator.pre_pause) translator.pre_pause = pre_pause_add;
        pre_pause_add = 0;
    }

    tr.clause_buf = &tr.clause.sbuf;
    tr.clause_end = toUsize(ix - 1);
    tr.clause.sbuf[toUsize(ix)] = 0;
    words[0].pre_pause = 0; // don't add extra pause at beginning of clause
    words[word_count].pre_pause = 8;
    if (word_count > 0) {
        var wi: usize = word_count - 1;
        while (wi > 0 and chars.isBracket(tr.clause.sbuf[words[wi].start])) wi -= 1; // the last word is a bracket, mark the previous word as last
        words[wi].flags.last_word = true;

        // the nospace check is to avoid recognizing  .mr  -mr
        if ((terminator & types.clause_dot_after_last_word) != 0 and !words[word_count - 1].flags.nospace) {
            words[word_count - 1].flags.has_dot = true;
        }
    }
    words[0].flags.first_word = true;

    // Each TranslateWord2 may require up to 7 phonemes
    // and after this loop we require 2 phonemes
    var wix: usize = 0;
    while (wix < word_count and translator.n_ph_list2 < types.max_phoneme_list - 7 - 2) : (wix += 1) {
        var number_buf: [150]u8 = @splat(0);
        const num_wtab = tr.clause.num_wtab_store[1..];

        // start speaking at a specified word position in the text?
        tr.clause.count_words += 1;
        if (tr.clause.skip_words > 0) {
            tr.clause.skip_words -= 1;
            if (tr.clause.skip_words == 0) tr.clause.skipping_text = false;
        }
        if (tr.clause.skipping_text) continue;

        // digits should have been converted to Latin alphabet ('0' to '9')
        const word: [*]u8 = tr.clause.sbuf[words[wix].start..].ptr;
        var pw: [*]u8 = word;

        // (languages with 100000 numbers, break_numbers != break_thousands, are not English)

        var n_digits: usize = 0;
        while (chars.iswdigit(word[n_digits])) n_digits += 1; // count consecutive digits

        if (n_digits > 4 and n_digits <= 32) {
            // word is entirely digits, insert commas and break into 3 digit "words"
            var nw: usize = 0;

            number_buf[0] = ' ';
            number_buf[1] = ' ';
            number_buf[2] = ' ';
            var pn: [*]u8 = number_buf[3..].ptr;
            var nx: i32 = @intCast(n_digits);

            if (@as(i32, @intCast(n_digits)) > tr.langopts.max_digits or word[0] == '0') {
                words[wix].flags.individual_digits = true;
            }

            const pn_limit = @intFromPtr(&number_buf) + number_buf.len - 20;
            while (@intFromPtr(pn) < pn_limit and nw < types.max_clause_words - 2) {
                const cx: u21 = pw[0];
                pw += 1;
                if (!chars.isDigit09(cx) and cx != tr.langopts.decimal_sep) break;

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

                    if (!words[wix].flags.individual_digits) {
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
                num_wtab[jj].flags = num_wtab[jj].flags.without(.{ .multiple_spaces = true, .embedded = true }); // don't use these flags for subsequent parts when splitting a number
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
            while (@intFromPtr(pw) < @intFromPtr(pn) and nw < types.max_clause_words) {
                // keep wflags for each part, for hyphen_after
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
            translator.pre_pause = 0;

            dict_flags = translateWord2(tr, word, words.ptr + wix, @as(i32, @intCast(word_count - wix)), words[wix].pre_pause);

            if (translator.pre_pause > words[wix + 1].pre_pause) {
                words[wix + 1].pre_pause = @truncate(@as(u32, @intCast(translator.pre_pause)));
                translator.pre_pause = 0;
            }

            if (dict_flags.spellword) {
                // redo the word, speaking single letters
                pw = word;
                while (pw[0] != ' ') {
                    @memset(&number_buf, 0);
                    @memset(number_buf[1..10], ' ');
                    var c_temp: u21 = 0;
                    const nb = chars.utf8In(&c_temp, pw);
                    @memcpy(number_buf[3..][0..nb], pw[0..nb]);
                    _ = translateWord2(tr, number_buf[3..].ptr, words.ptr + wix, @as(i32, @intCast(word_count - wix)), 0);
                    pw += nb;
                }
            }

            if (dict_flags.any(types.DictAttributes{ .allow_dot = true, .needs_dot = true }) and
                @as(i32, @intCast(wix)) == @as(i32, @intCast(word_count)) - 1 - translator.dictionary_skipwords and
                (terminator & types.clause_dot_after_last_word) != 0)
            {
                // probably an abbreviation such as Mr. or B. rather than end of sentence
                clause_pause = 10;
                if (tone_out) |t| t.* = 4;
            }
        }

        if (dict_flags.skipwords) {
            // dictionary indicates skip next word(s)
            while (translator.dictionary_skipwords > 0) {
                // Mark only words that exist in this clause.
                if (@as(i32, @intCast(wix)) + translator.dictionary_skipwords < @as(i32, @intCast(word_count))) {
                    words[wix + toUsize(translator.dictionary_skipwords)].flags.delete_word = true;
                }
                translator.dictionary_skipwords -= 1;
            }
        }
    }

    // (embedded commands not yet processed: not supported)

    for (0..2) |k| {
        // terminate the clause with 2 PAUSE phonemes
        const p2 = &translator.ph_list2[translator.n_ph_list2 + k];
        p2.phcode = types.phon_pause;
        p2.stresslevel = 0;
        p2.sourceix = @bitCast(@as(i16, @truncate(source_index)));
        p2.synthflags = 0;
    }
    translator.n_ph_list2 += 2;

    if (reader.eof(tr) and (word_count == 0 or translator.option_endpause == 0)) clause_pause = 10;

    phoneme_list.makePhonemeList(tr, clause_pause, new_sentence2);
    translator.phoneme_list[types.max_phoneme_list].ph = null; // recognize end of phoneme_list array, in Generate()
    translator.phoneme_list[types.max_phoneme_list].sourceix = 1;

    tr.clause.new_sentence = false;
    if ((terminator & types.clause_type_sentence) != 0) tr.clause.new_sentence = true; // next clause is a new sentence
}

/// Reset the text reader and clause counters before translating a new text (InitText).
pub fn initText(tr: *Translator) void {
    tr.clause.count_sentences = 0;
    tr.clause.count_words = 0;
    tr.clause.skip_sentences = 0;
    tr.clause.skip_words = 0;
    tr.clause.skipping_text = false;
    tr.clause.new_sentence = true;
    translator.option_sayas = 0;
    reader.initText2(tr);
}

// ---------------------------------------------------------------------------
// English translator and "en-us" voice setup

const transpose_map_latin = [_]u8{
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, // 0x60
    16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 0, 0, 0, 0, 0, // 0x70
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x80
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x90
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0xa0
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0xb0
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0xc0
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0xd0
    27, 28, 29, 0, 0, 30, 31, 32, 33, 34, 35, 36, 0, 37, 38, 0, // 0xe0
    0, 0, 0, 39, 0, 0, 40, 0, 41, 0, 42, 0, 43, 0, 0, 0, // 0xf0
    0, 0, 0, 44, 0, 45, 0, 46, 0, 0, 0, 0, 0, 47, 0, 0, // 0x100
    0, 48, 0, 0, 0, 0, 0, 0, 0, 49, 0, 0, 0, 0, 0, 0, // 0x110
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x120
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x130
    0, 0, 50, 0, 51, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x140
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 52, 0, 0, 0, 0, // 0x150
    0, 53, 0, 54, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 0x160
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 55, 0, 56, 0, 57, 0, // 0x170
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

    tr.langopts.stress_rule = types.stressposn_2r;
    tr.langopts.unstressed_wd1 = 1;
    tr.langopts.unstressed_wd2 = 3;
    tr.langopts.param[types.lopt_sonorant_min] = 95;
    tr.langopts.param[types.lopt_long_vowel_threshold] = 190 / 2;
    tr.langopts.param[types.lopt_maxamp_eoc] = 19;
    tr.langopts.param[types.lopt_unpronouncable] = 's'; // don't count this character at start of word
    tr.langopts.param[types.lopt_bracket_pause] = 4; // pause at bracket
    tr.langopts.param[types.lopt_bracket_pause_announced] = 2; // pauses when announcing bracket names
    tr.langopts.spelling_stress = false;
    tr.langopts.max_initial_consonants = 3;
    tr.langopts.replace_chars = null;
    tr.langopts.alt_alphabet_lang = types.langCode('e', 'n');
    tr.langopts.lowercase_sentence = false;
    tr.langopts.long_stop = 100;
    tr.langopts.max_roman = 49;
    tr.langopts.min_roman = 2;
    tr.langopts.thousands_sep = ',';
    tr.langopts.decimal_sep = '.';
    tr.langopts.numbers = types.num_default;
    tr.langopts.break_numbers = types.break_thousands;
    tr.langopts.max_digits = 14;

    // index by 0=. 1=, 2=?, 3=! 4=none, 5=emphasized
    const punctuation_to_tone = [types.intonation_types][types.punct_intonations]u8{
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

    // case langCode('e', 'n'):
    tr.stress_lengths = .{ 182, 140, 220, 220, 0, 0, 248, 275 };
    tr.langopts.stress_rule = types.stressposn_1l;
    tr.langopts.stress_flags = 0x08;
    tr.langopts.numbers = types.num_hundred_and | types.num_roman | types.num_1900;
    tr.langopts.max_digits = 33;
    tr.langopts.param[types.lopt_combine_words] = 2; // allow "mc" to cmbine with the following word
    tr.langopts.suffix_add_e = 'e';
    tr.langopts.param[types.lopt_unpronouncable] = 2; // use en_rules for unpronouncable rules
    setLetterBits(tr, 6, "aeiouy"); // Group Y: vowels, including y

    tr.dictionary_name[0] = 'e';
    tr.dictionary_name[1] = 'n';
    tr.translator_name = types.langCode('e', 'n');
    // ProcessLanguageOptions(): num_decimal_comma and num_thous_space are not set for English
}

const en_dict_bytes: []const u8 = @embedFile("en_dict");

/// Set up the "en-us" voice: the phoneme table, the English translator with
/// its dictionary, and the voice overrides (dictrules 3 6, stressLength,
/// stressAmp, replace 03 I i, replace 03 I2 i).  Returns false on failure.
pub fn init() bool {
    phoneme_table.init();
    const tab = phoneme_table.selectPhonemeTableName("en-us") orelse return false;

    const tr = &translator.current;
    newEnglishTranslator(tr);
    tr.phoneme_tab_ix = @intCast(tab);
    @memset(&translator.dictionary_name, 0);
    translator.dictionary_name[0] = 'e';
    translator.dictionary_name[1] = 'n';

    if (dictionary.loadDictionary(tr, "en", en_dict_bytes) != 0) return false;

    // en-us voice file
    tr.dict_condition = (1 << 3) | (1 << 6); // dictrules 3 6
    tr.stress_lengths = .{ 140, 120, 190, 170, 0, 0, 255, 300 }; // stressLength
    tr.stress_amps = .{ 17, 16, 19, 19, 19, 19, 21, 19 }; // stressAmp

    phoneme_list.initReplacePhonemes(); // replace 03 I i, replace 03 I2 i
    translator.option_wordgap = 0;
    return true;
}
