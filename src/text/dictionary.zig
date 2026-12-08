//! The pronunciation dictionary: word lookup, spelling rules, phoneme
//! strings and word stress.  Positions in the compiled dictionary are
//! offsets into the dictionary bytes (`Translator.data`).

const std = @import("std");
const types = @import("types.zig");
const translator = @import("translator.zig");
const chars = @import("characters.zig");
const phoneme_table = @import("../phonemes/table.zig");
const program = @import("../phonemes/program.zig");
const numbers = @import("numbers.zig");
const clause = @import("clause.zig");
const Cursor = @import("cursor.zig").Cursor;

/// This module's state, in the translator (`tr.shared.dictionary`).
pub const State = struct {
    word_replacement: [types.max_word_bytes]u8 = @splat(0),
};

const Translator = translator.Translator;
const PhonemeDef = phoneme_table.PhonemeDef;
const langCode = types.langCode;

// accented characters which indicate (in some languages) the start of a separate syllable
pub const diereses_list = [7]u16{ 0xe4, 0xeb, 0xef, 0xf6, 0xfc, 0xff, 0 };

// convert characters to an approximate 7 bit ascii equivalent
// used for checking for vowels (up to 0x259=schwa)
pub const max_remove_accent = 0x25e;
const remove_accent = [max_remove_accent - 0xc0]u8{
    'a', 'a', 'a', 'a', 'a', 'a', 'a', 'c', 'e', 'e', 'e', 'e', 'i', 'i', 'i', 'i', // 0c0
    'd', 'n', 'o', 'o', 'o', 'o', 'o', 0, 'o', 'u', 'u', 'u', 'u', 'y', 't', 's', // 0d0
    'a', 'a', 'a', 'a', 'a', 'a', 'a', 'c', 'e', 'e', 'e', 'e', 'i', 'i', 'i', 'i', // 0e0
    'd', 'n', 'o', 'o', 'o', 'o', 'o', 0, 'o', 'u', 'u', 'u', 'u', 'y', 't', 'y', // 0f0
    'a', 'a', 'a', 'a', 'a', 'a', 'c', 'c', 'c', 'c', 'c', 'c', 'c', 'c', 'd', 'd', // 100
    'd', 'd', 'e', 'e', 'e', 'e', 'e', 'e', 'e', 'e', 'e', 'e', 'g', 'g', 'g', 'g', // 110
    'g', 'g', 'g', 'g', 'h', 'h', 'h', 'h', 'i', 'i', 'i', 'i', 'i', 'i', 'i', 'i', // 120
    'i', 'i', 'i', 'i', 'j', 'j', 'k', 'k', 'k', 'l', 'l', 'l', 'l', 'l', 'l', 'l', // 130
    'l', 'l', 'l', 'n', 'n', 'n', 'n', 'n', 'n', 'n', 'n', 'n', 'o', 'o', 'o', 'o', // 140
    'o', 'o', 'o', 'o', 'r', 'r', 'r', 'r', 'r', 'r', 's', 's', 's', 's', 's', 's', // 150
    's', 's', 't', 't', 't', 't', 't', 't', 'u', 'u', 'u', 'u', 'u', 'u', 'u', 'u', // 160
    'u', 'u', 'u', 'u', 'w', 'w', 'y', 'y', 'y', 'z', 'z', 'z', 'z', 'z', 'z', 's', // 170
    'b', 'b', 'b', 'b', 0, 0, 'o', 'c', 'c', 'd', 'd', 'd', 'd', 'd', 'e', 'e', // 180
    'e', 'f', 'f', 'g', 'g', 'h', 'i', 'i', 'k', 'k', 'l', 'l', 'm', 'n', 'n', 'o', // 190
    'o', 'o', 'o', 'o', 'p', 'p', 'y', 0, 0, 's', 's', 't', 't', 't', 't', 'u', // 1a0
    'u', 'u', 'v', 'y', 'y', 'z', 'z', 'z', 'z', 'z', 'z', 'z', 0, 0, 0, 'w', // 1b0
    't', 't', 't', 'k', 'd', 'd', 'd', 'l', 'l', 'l', 'n', 'n', 'n', 'a', 'a', 'i', // 1c0
    'i', 'o', 'o', 'u', 'u', 'u', 'u', 'u', 'u', 'u', 'u', 'u', 'u', 'e', 'a', 'a', // 1d0
    'a', 'a', 'a', 'a', 'g', 'g', 'g', 'g', 'k', 'k', 'o', 'o', 'o', 'o', 'z', 'z', // 1e0
    'j', 'd', 'd', 'd', 'g', 'g', 'w', 'w', 'n', 'n', 'a', 'a', 'a', 'a', 'o', 'o', // 1f0
    'a', 'a', 'a', 'a', 'e', 'e', 'e', 'e', 'i', 'i', 'i', 'i', 'o', 'o', 'o', 'o', // 200
    'r', 'r', 'r', 'r', 'u', 'u', 'u', 'u', 's', 's', 't', 't', 'y', 'y', 'h', 'h', // 210
    'n', 'd', 'o', 'o', 'z', 'z', 'a', 'a', 'e', 'e', 'o', 'o', 'o', 'o', 'o', 'o', // 220
    'o', 'o', 'y', 'y', 'l', 'n', 't', 'j', 'd', 'q', 'a', 'c', 'c', 'l', 't', 's', // 230
    'z', 0,   0,   'b', 'u', 'v', 'e', 'e', 'j', 'j', 'q', 'q', 'r', 'r', 'y', 'y', // 240
    'a', 'a', 'a', 'b', 'o', 'c', 'd', 'd', 'e', 'e', 'e', 'e', 'e', 'e',
};

pub fn phtab(code: usize) ?*const PhonemeDef {
    if (code >= phoneme_table.max_phoneme_tab) return null;
    return phoneme_table.tab()[code];
}

/// phoneme table entry which must exist
fn pt(code: usize) *const PhonemeDef {
    return phoneme_table.tab()[code].?;
}

fn nPhonemeTab() usize {
    return phoneme_table.count();
}

// ---------------------------------------------------------------------------
// loading

/// Find where the rule groups (for single letters and pairs of letters) and
/// the letter groups start in the rules data.
fn initGroups(tr: *Translator, data: []const u8, rules_off: usize) bool {
    const end = data.len;
    tr.n_groups2 = 0;
    for (0..256) |ix| {
        tr.groups1[ix] = null;
        tr.groups2_count[ix] = 0;
        tr.groups2_start[ix] = 255; // indicates "not set"
    }
    @memset(&tr.letter_groups, null);
    @memset(&tr.groups3, null);

    var p: usize = rules_off;
    // If there are no rules in the dictionary, compile_dictrules will not
    // write a rule_group_start (written in the for loop), but will write
    // a rule_group_end.
    if (p < end and data[p] != types.rule_group_end) {
        while (p < end and data[p] != 0) {
            if (data[p] != types.rule_group_start) {
                return false;
            }
            p += 1;
            if (p + 2 > end) return false;

            if (data[p] == types.rule_replacements) {
                p = (p + 4) & ~@as(usize, 3); // advance to next word boundary
                if (p + 4 > end) return false;
                tr.langopts.replace_chars = data[p..];
                while (p + 4 <= end and !(data[p] == 0 and data[p + 1] == 0 and data[p + 2] == 0 and data[p + 3] == 0)) {
                    p += 1;
                }
                while (p < end and data[p] != types.rule_group_end) p += 1;
                p += 1;
                continue;
            }

            if (data[p] == types.rule_lettergp2) {
                var ix: i32 = @as(i32, data[p + 1]) - 'A';
                if (ix < 0) ix += 256;
                p += 2;
                if (ix >= 0 and ix < types.max_letter_groups) tr.letter_groups[@intCast(ix)] = p;
            } else {
                const p_end = std.mem.indexOfScalarPos(u8, data, p, 0) orelse return false;
                const len = p_end - p;
                const p_name = p;
                const c = data[p_name];
                const c2: u8 = if (len > 0) data[p_name + 1] else 0;

                p += len + 1;
                if (len == 1) {
                    tr.groups1[c] = p;
                } else if (len == 0) {
                    tr.groups1[0] = p;
                } else if (c == 1) {
                    // index by offset from letter base
                    if (c2 < 1 or c2 > tr.groups3.len) return false;
                    tr.groups3[c2 - 1] = p;
                } else {
                    if (tr.n_groups2 >= types.max_rule_group2) return false;
                    if (tr.groups2_start[c] == 255) tr.groups2_start[c] = @intCast(tr.n_groups2);
                    tr.groups2_count[c] += 1;
                    const n = tr.n_groups2;
                    tr.groups2[n] = p;
                    tr.groups2_name[n] = @as(u32, c) + (@as(u32, c2) << 8);
                    tr.n_groups2 += 1;
                }
            }

            // skip over all the rules in this group
            while (p < end and data[p] != types.rule_group_end) {
                const p_end = std.mem.indexOfScalarPos(u8, data, p, 0) orelse {
                    p = end;
                    break;
                };
                p = p_end + 1;
            }
            p += 1;
        }
    }
    return true;
}

/// Load a compiled dictionary (such as en_dict) into the translator.
pub fn loadDictionary(tr: *Translator, name: []const u8, data: []const u8) error{BadDictionary}!void {
    @memset(&tr.dictionary_name, 0);
    @memcpy(tr.dictionary_name[0..name.len], name);
    tr.data = data;
    tr.langopts.replace_chars = null;

    // bytes 0-3:  number of hash table entries
    // bytes 4-7:  offset to rules data
    if (data.len <= types.max_hash_dict + 8) return error.BadDictionary;
    const length = phoneme_table.rd32(data, 4);
    if (phoneme_table.rd32(data, 0) != types.max_hash_dict or length == 0 or length > 0x8000000 or length >= data.len) return error.BadDictionary;
    // set up indices into the rules
    if (!initGroups(tr, data, length)) return error.BadDictionary;

    // set up the hash table for the word list
    var p: usize = 8;
    for (0..types.max_hash_dict) |hash| {
        tr.dict_hashtab[hash] = p;
        while (p < data.len and data[p] != 0) p += data[p];
        if (p >= data.len) return error.BadDictionary;
        p += 1; // skip over the zero which terminates the list for this hash value
    }
}

/// Generate a hash code from the specified string
/// This is used to access the dictionary_2 word-lookup dictionary
pub fn hashDictionary(word: []const u8) usize {
    var n_chars: usize = 0;
    var hash: usize = 0;
    for (word) |c| {
        hash = hash * 8 + c;
        hash = (hash & 0x3ff) ^ (hash >> 8); // exclusive or
        n_chars += 1;
    }
    return (hash + n_chars) & 0x3ff; // a 10 bit hash code
}

// ---------------------------------------------------------------------------
// phoneme strings

/// Encode the phoneme mnemonics at the start of `text` (up to a space),
/// appending them to `out`; returns how many bytes were read.
pub fn encodePhonemes(text: []const u8, out: *types.Phonemes, bad_phoneme: ?*u21) usize {
    const at = struct {
        fn at(t: []const u8, i: usize) u8 {
            return if (i < t.len) t[i] else 0;
        }
    }.at;
    var p: usize = 0;
    if (bad_phoneme) |b| b.* = 0;

    // skip initial blanks
    while (at(text, p) < 0x80 and chars.isSpaceAscii(at(text, p))) p += 1;

    while (at(text, p) != 0 and !chars.isSpaceAscii(at(text, p))) {
        var c = at(text, p);
        if (c == '|' and at(text, p + 1) != '|') {
            // used to separate phoneme mnemonics if needed, to prevent characters being treated
            // as a multi-letter mnemonic
            p += 1;
            continue;
        }
        if (c == '|') c = '|'; // treat double || as a word-break symbol
        // lookup the phoneme mnemonic, find the phoneme with the highest number of
        // matching characters
        var max: i32 = -1;
        var max_ph: u8 = 0;

        var ix: usize = 1;
        while (ix < nPhonemeTab()) : (ix += 1) {
            const ph = phtab(ix) orelse continue;
            if (ph.type == .invalid) continue; // this phoneme is not defined for this language

            var count: u5 = 0;
            const mnemonic_word = ph.mnemonic;
            while (at(text, p + count) > ' ' and count < 4 and at(text, p + count) == ((mnemonic_word >> (count * 8)) & 0xff)) count += 1;

            if (count > max and (count == 4 or ((mnemonic_word >> (count * 8)) & 0xff) == 0)) {
                max = count;
                max_ph = ph.code;
            }
        }

        if (max_ph == 0) {
            // not recognised: skip this character (which may be a
            // multi-byte UTF-8 sequence) and keep encoding the rest
            var bad_c: u21 = 0;
            p += if (p < text.len) chars.utf8In(&bad_c, text[p..]) else 1;
            if (bad_phoneme) |b| b.* = bad_c;
            continue;
        }

        if (max <= 0) max = 1;
        p += @as(usize, @intCast(max));
        out.appendByte(max_ph);

        if (max_ph == types.phon_switch) {
            // Switch Language: this phoneme is followed by a text string
            const lang_start = out.len;
            while (!chars.isSpaceAscii(at(text, p)) and at(text, p) != 0) {
                out.appendByte(std.ascii.toLower(at(text, p)));
                p += 1;
            }
            if (at(text, p) == 0) {
                if (std.mem.eql(u8, out.items()[lang_start..], "en")) {
                    out.len = lang_start; // don't need the default voice, it's assumed by default
                    return p;
                }
            } else {
                out.appendByte('|'); // more phonemes follow, terminate language string with separator
            }
        }
    }
    return p;
}

/// Translate from internal phoneme codes into phoneme mnemonics
/// (mnemonics in `out`, as much as fits; returns them)
pub fn decodePhonemes(phonemes: []const u8, out: []u8) []const u8 {
    var i: usize = 0;
    var pos: usize = 0;
    const stress_chars = "==,,'*  ";
    while (i < phonemes.len) {
        const phcode = phonemes[i];
        i += 1;
        if (phcode == 255) continue; // indicates unrecognised phoneme
        const ph = phtab(phcode) orelse continue;

        if (ph.type == .stress and ph.std_length <= 4 and ph.program == 0) {
            if (ph.std_length > 1) decodePut(out, &pos, stress_chars[ph.std_length]);
        } else {
            var mnem = ph.mnemonic;
            while ((mnem & 0xff) != 0) {
                decodePut(out, &pos, @intCast(mnem & 0xff));
                mnem >>= 8;
            }
            if (phcode == types.phon_switch) {
                while (i < phonemes.len and chars.isAlphaAscii(phonemes[i])) {
                    decodePut(out, &pos, phonemes[i]);
                    i += 1;
                }
            }
        }
    }
    return out[0..pos];
}

fn decodePut(out: []u8, pos: *usize, c: u8) void {
    if (pos.* + 1 < out.len) {
        out[pos.*] = c;
        pos.* += 1;
    }
}

/// Write the mnemonic of a phoneme (non-IPA) to `out` at `*pos`.
pub fn writePhMnemonic(out: []u8, pos: *usize, ph: *const PhonemeDef, plist: ?*const types.Phoneme) void {
    if (ph.code == types.phon_end_word) return; // ignore
    if (ph.code == types.phon_switch) {
        // the tone_ph field contains a phoneme table number
        const name = std.mem.sliceTo(&phoneme_table.phoneme_tab_list[plist.?.tone_ph].name, 0);
        out[pos.*] = '(';
        pos.* += 1;
        for (name) |ch| {
            out[pos.*] = ch;
            pos.* += 1;
        }
        out[pos.*] = ')';
        pos.* += 1;
        return;
    }
    var mnem = ph.mnemonic;
    while ((mnem & 0xff) != 0) : (mnem >>= 8) {
        const c: u8 = @intCast(mnem & 0xff);
        if (c == '/') break; // discard phoneme variant indicator
        out[pos.*] = c;
        pos.* += 1;
    }
}

/// Called after a clause has been translated into phonemes, in order
/// to display the clause in phoneme mnemonic form (phoneme_mode 0).
/// `list` is phoneme_list[0..n_phoneme_list]. Returns the string length in `out`.
pub fn getTranslatedPhonemeString(list: []const types.Phoneme, out: []u8) usize {
    const stress_chars = "==,,''";
    var phon_out_ix: usize = 0;
    if (list.len < 3) return 0;
    var ix: usize = 1;
    while (ix < list.len - 2) : (ix += 1) {
        const plist = &list[ix];
        const ph = plist.ph.?;
        var buf: [64]u8 = undefined;
        var n: usize = 0;

        if ((plist.newword & types.phlist_start_of_word) != 0 and (plist.newword & (types.phlist_start_of_sentence | types.phlist_start_of_clause)) == 0) {
            buf[n] = ' ';
            n += 1;
        }

        if (plist.synthflags.syllable) {
            var stress = plist.stresslevel;
            if (stress > 1) {
                if (stress > types.stress_is_priority) stress = types.stress_is_priority;
                buf[n] = stress_chars[stress];
                n += 1;
            }
        }

        writePhMnemonic(&buf, &n, ph, plist);

        if (ph.code != types.phon_switch) {
            if (plist.synthflags.lengthen) writePhMnemonic(&buf, &n, phtab(types.phon_lengthen).?, plist);
            if (plist.synthflags.syllable and plist.type != .vowel) {
                // syllablic consonant
                writePhMnemonic(&buf, &n, phtab(types.phon_syllabic).?, plist);
            }
            if (plist.tone_ph > 0) {
                if (program.tonePhoneme(plist)) |tone| writePhMnemonic(&buf, &n, tone, plist);
            }
        }
        if (phon_out_ix + n >= out.len) break;
        @memcpy(out[phon_out_ix..][0..n], buf[0..n]);
        phon_out_ix += n;
    }
    if (phon_out_ix < out.len) out[phon_out_ix] = 0;
    return phon_out_ix;
}

// ---------------------------------------------------------------------------
// letters

fn letterGroupNo(code: u8) u8 {
    return code -% 'A';
}

/// Match the word against a letter group's list of UTF-8 strings, before the
/// word (`pre`) or from it; returns the length of the match, or null.
fn isLetterGroup(tr: *Translator, word: Cursor, group: u8, pre: bool) ?usize {
    const data = tr.data;
    if (group >= tr.letter_groups.len) return null;
    var p = tr.letter_groups[group] orelse return null;
    var len: usize = 0;

    while (data[p] != types.rule_group_end) {
        // If '~' (no character) is allowed in group, return 0.
        if (data[p] == '~') return 0;

        var w = word;
        var skip = false;
        if (pre) {
            len = std.mem.indexOfScalarPos(u8, data, p, 0).? - p;
            w = word;
            if (w.get() == 0) {
                skip = true;
            } else {
                var i: usize = 1;
                while (i < len) : (i += 1) {
                    w.pos -= 1;
                    if (w.get() == 0) {
                        // Not found, skip the rest of this group.
                        skip = true;
                        break;
                    }
                }
            }
        }

        if (!skip) {
            //  Check current group
            while (data[p] == w.get() and w.get() != 0) {
                w.pos += 1;
                p += 1;
            }
            if (data[p] == 0) { // Matched the current group.
                if (pre) return len;
                return w.pos - word.pos;
            }
        }

        // No match, so skip the rest of this group.
        p = std.mem.indexOfScalarPos(u8, data, p, 0).? + 1;
    }
    return null;
}

/// Is `letter` in letter group `group` (0-7) of the rules?
fn isLetter(tr: *Translator, letter_in: u21, group: u8) bool {
    if (group > 7) return false;
    if (tr.letter_lists[group]) |list| return std.mem.indexOfScalar(u21, list, letter_in) != null;
    const mask = @as(u32, 1) << @intCast(group);
    var letter = letter_in;

    if (tr.letter_bits_offset > 0) {
        const letter2 = @as(i32, letter) - tr.letter_bits_offset;
        if (letter2 > 0 and letter2 < 0x100) letter = @intCast(letter2) else return false;
    } else if (letter >= 0xc0 and letter < max_remove_accent) {
        return (tr.letter_bits[remove_accent[letter - 0xc0]] & mask) != 0;
    }

    if (letter < 0x100) return (tr.letter_bits[letter] & mask) != 0;
    return false;
}

pub fn isVowel(tr: *Translator, letter: u21) bool {
    return isLetter(tr, letter, types.lettergp_vowel2);
}

// ---------------------------------------------------------------------------
// stress

const nv = types.max_word_phonemes / 2;

/// `unstress_weak`: give the vowels which must be unstressed (and syllabic
/// consonants) stress 1.
pub fn getVowelStress(tr: *Translator, phonemes: *types.Phonemes, vowel_stress: *[nv]i32, vowel_count: *i32, stressed_syllable: *i32, unstress_weak: bool) i32 {
    var i: usize = 0; // read position
    var o: usize = 0; // write position (phonemes are removed in place)
    var count: i32 = 1;
    var max_stress: i32 = -1;
    var stress: i32 = -1;
    var primary_posn: i32 = 0;

    vowel_stress[0] = types.stress_is_unstressed;
    while (i < phonemes.len and count < (types.max_word_phonemes / 2) - 1) {
        const phcode = phonemes.buf[i];
        i += 1;
        const ph = phtab(phcode) orelse continue;

        if (ph.type == .stress and ph.program == 0) {
            // stress marker, use this for the following vowel
            if (phcode == types.phon_stress_prev) {
                // primary stress on preceding vowel
                var j: i32 = count - 1;
                while (j > 0 and stressed_syllable.* == 0 and vowel_stress[@intCast(j)] < types.stress_is_primary) {
                    const vs = vowel_stress[@intCast(j)];
                    if (vs != types.stress_is_diminished and vs != types.stress_is_unstressed) {
                        // don't promote a phoneme which must be unstressed
                        vowel_stress[@intCast(j)] = types.stress_is_primary;

                        if (max_stress < types.stress_is_primary) {
                            max_stress = types.stress_is_primary;
                            primary_posn = j;
                        }

                        // reduce any preceding primary stress markers
                        var ix: usize = 1;
                        while (ix < j) : (ix += 1) {
                            if (vowel_stress[ix] == types.stress_is_primary) vowel_stress[ix] = types.stress_is_secondary;
                        }
                        break;
                    }
                    j -= 1;
                }
            } else {
                if (ph.std_length < 4 or stressed_syllable.* == 0) {
                    stress = ph.std_length;
                    if (stress > max_stress) max_stress = stress;
                }
            }
            continue;
        }

        if (ph.type == .vowel and !ph.phflags.nonsyllabic) {
            vowel_stress[@intCast(count)] = stress;
            if (stress >= types.stress_is_primary and stress >= max_stress) {
                primary_posn = count;
                max_stress = stress;
            }

            if (stress < 0 and unstress_weak and ph.phflags.unstressed)
                vowel_stress[@intCast(count)] = types.stress_is_unstressed; // weak vowel, must be unstressed

            count += 1;
            stress = -1;
        } else if (phcode == types.phon_syllabic) {
            // previous consonant phoneme is syllablic
            vowel_stress[@intCast(count)] = stress;
            if (stress < 0 and unstress_weak)
                vowel_stress[@intCast(count)] = types.stress_is_unstressed; // syllabic consonant, usually unstressed
            count += 1;
        }

        phonemes.buf[o] = phcode;
        o += 1;
    }
    vowel_stress[@intCast(count)] = types.stress_is_unstressed;
    phonemes.len = o;

    // has the position of the primary stress been specified by $1, $2, etc?
    if (stressed_syllable.* > 0) {
        if (stressed_syllable.* >= count) stressed_syllable.* = count - 1; // the final syllable

        vowel_stress[@intCast(stressed_syllable.*)] = types.stress_is_primary;
        max_stress = types.stress_is_primary;
        primary_posn = stressed_syllable.*;
    }

    if (max_stress == types.stress_is_priority) {
        // priority stress, replaces any other primary stress marker
        var ix: usize = 1;
        while (ix < count) : (ix += 1) {
            if (vowel_stress[ix] == types.stress_is_primary) {
                if ((tr.langopts.stress_flags & types.s_priority_stress) != 0)
                    vowel_stress[ix] = types.stress_is_unstressed
                else
                    vowel_stress[ix] = types.stress_is_secondary;
            }

            if (vowel_stress[ix] == types.stress_is_priority) {
                vowel_stress[ix] = types.stress_is_primary;
                primary_posn = @intCast(ix);
            }
        }
        max_stress = types.stress_is_primary;
    }

    stressed_syllable.* = primary_posn;
    vowel_count.* = count;
    return max_stress;
}

pub const stress_phonemes = [7]u8{
    types.phon_stress_d, types.phon_stress_u,  types.phon_stress_2,     types.phon_stress_3,
    types.phon_stress_p, types.phon_stress_p2, types.phon_stress_tonic,
};

/// Guess stress pattern of word.  This is language specific
///
/// 'output' is used for input and output
///
/// 'dictionary_flags' has bits 0-3   position of stressed vowel (if > 0)
///                                   or unstressed (if == 7) or syllables 1 and 2 (if == 6)
///                        bits 8...  dictionary flags
///
/// If 'tonic' is set (>= 0), replace highest stress by this value.
///
/// How setWordStress treats the phonemes.
pub const StressOptions = struct {
    /// an individual symbol, not a word
    symbol: bool = false,
    /// suffix phonemes are still to be added
    suffix_to_come: bool = false,
};

pub fn setWordStress(tr: *Translator, output: *types.Phonemes, dictionary_flags: ?*const types.DictAttributes, tonic_in: i32, opts: StressOptions) void {
    var tonic = tonic_in;
    var dflags: u32 = 0;
    var vowel_stress: [nv]i32 = @splat(0);
    var syllable_weight: [nv]i32 = @splat(0);
    var vowel_length: [nv]i32 = @splat(0);
    var phonetic: types.Phonemes = .{};

    const consonant_types = [16]u8{ 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0 };

    const stressflags = tr.langopts.stress_flags;

    if (dictionary_flags) |f| dflags = f.bits();

    // copy input string into internal buffer
    for (output.items()) |c| {
        // check for unknown phoneme codes. A code may be out of range, or it may
        // fall in a gap of the current table, in which case phoneme_tab holds NULL
        phonetic.appendByte(if (c >= nPhonemeTab() or phtab(c) == null) types.phon_schwa else c);
    }
    const ix = phonetic.len;
    if (ix == 0) return;
    const final_ph = phonetic.buf[ix - 1];
    const final_ph2 = phonetic.buf[if (ix > 1) ix - 2 else ix - 1];

    const max_o = types.max_word_phonemes - 3; // check for overrun

    // any stress position marked in the xx_list dictionary ?
    var unstressed_word = false;
    var stressed_syllable: i32 = @intCast(dflags & 0x7);
    if ((dflags & 0x8) != 0) {
        // this indicates a word without a primary stress
        stressed_syllable = @intCast(dflags & 0x3);
        unstressed_word = true;
    }

    var vowel_count: i32 = 0;
    var max_stress = getVowelStress(tr, &phonetic, &vowel_stress, &vowel_count, &stressed_syllable, true);
    const max_stress_input = max_stress;
    if (max_stress < 0 and dictionary_flags != null) max_stress = types.stress_is_diminished;

    // heavy or light syllables
    var wix: usize = 1;
    {
        var pi: usize = 0;
        while (phonetic.get(pi) != 0) : (pi += 1) {
            if (pt(phonetic.get(pi)).type == .vowel and !pt(phonetic.get(pi)).phflags.nonsyllabic) {
                var weight: i32 = 0;
                var lengthened = false;

                if (pt(phonetic.get(pi + 1)).code == types.phon_lengthen) lengthened = true;

                if (lengthened or pt(phonetic.get(pi)).phflags.long) {
                    // long vowel, increase syllable weight
                    weight += 1;
                }
                vowel_length[wix] = weight;

                if (lengthened) pi += 1; // advance over phon_lengthen

                if (consonant_types[@backingInt(pt(phonetic.get(pi + 1)).type)] != 0 and
                    (pt(phonetic.get(pi + 2)).type != .vowel or pt(phonetic.get(pi + 1)).phflags.long))
                {
                    // followed by two consonants, a long consonant, or consonant and end-of-word
                    weight += 1;
                }
                syllable_weight[wix] = weight;
                wix += 1;
            }
        }
    }

    const vc: usize = @intCast(vowel_count);
    switch (tr.langopts.stress_rule) {
        .second_unless_light, .second_from_left => blk: {
            if (tr.langopts.stress_rule == .second_unless_light) {
                // stress on first syllable, unless it is a light syllable followed by a heavy syllable
                if (syllable_weight[1] > 0 or syllable_weight[2] == 0) break :blk;
            }
            // stress on second syllable
            if (stressed_syllable == 0 and vowel_count > 2) {
                stressed_syllable = 2;
                if (max_stress == types.stress_is_diminished) vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
                max_stress = types.stress_is_primary;
            }
        },
        .penultimate => {
            // a language with stress on penultimate vowel
            if (stressed_syllable == 0) {
                // no explicit stress - stress the penultimate vowel
                max_stress = types.stress_is_primary;

                if (vowel_count > 2) {
                    stressed_syllable = vowel_count - 2;

                    if ((stressflags & types.s_final_spanish) != 0) {
                        // LANG=Spanish, stress on last vowel if the word ends in a consonant other than 'n' or 's'
                        if (pt(final_ph).type != .vowel) {
                            const mnem = pt(final_ph).mnemonic;

                            if (tr.translator_name == langCode('a', 'n') or tr.translator_name == langCode('c', 'a')) {
                                if ((mnem != 's' and mnem != 'n') or pt(final_ph2).type != .vowel)
                                    stressed_syllable = vowel_count - 1; // stress on last syllable
                            } else if (tr.translator_name == langCode('i', 'a')) {
                                if (mnem != 's' or pt(final_ph2).type != .vowel)
                                    stressed_syllable = vowel_count - 1; // stress on last syllable
                            } else {
                                if (mnem == 's' and pt(final_ph2).type == .nasal) {
                                    // -ns  stress remains on penultimate syllable
                                } else if ((pt(final_ph).type != .nasal and mnem != 's') or pt(final_ph2).type != .vowel)
                                    stressed_syllable = vowel_count - 1;
                            }
                        }
                    }

                    if ((stressflags & types.s_final_long) != 0) {
                        // stress on last syllable if it has a long vowel, but previous syllable has a short vowel
                        if (vowel_length[vc - 1] > vowel_length[vc - 2]) stressed_syllable = vowel_count - 1;
                    }

                    const sv = vowel_stress[@intCast(stressed_syllable)];
                    if (sv == types.stress_is_diminished or sv == types.stress_is_unstressed) {
                        // but this vowel is explicitly marked as unstressed
                        if (stressed_syllable > 1) stressed_syllable -= 1 else stressed_syllable += 1;
                    }
                } else stressed_syllable = 1;

                // only set the stress if it's not already marked explicitly
                const ss: usize = @intCast(stressed_syllable);
                if (vowel_stress[ss] < 0) {
                    // don't stress if next and prev syllables are stressed
                    if (vowel_stress[ss - 1] < types.stress_is_primary or vowel_stress[ss + 1] < types.stress_is_primary)
                        vowel_stress[ss] = max_stress;
                }
            }
        },
        .last => {
            // stress on last vowel
            if (stressed_syllable == 0) {
                // no explicit stress - stress the final vowel
                stressed_syllable = vowel_count - 1;

                while (stressed_syllable > 0) {
                    // find the last vowel which is not unstressed
                    if (vowel_stress[@intCast(stressed_syllable)] < types.stress_is_diminished) {
                        vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
                        break;
                    } else stressed_syllable -= 1;
                }
                max_stress = types.stress_is_primary;
            }
        },
        .antepenultimate => { // stress on antipenultimate vowel
            if (stressed_syllable == 0) {
                stressed_syllable = vowel_count - 3;
                if (stressed_syllable < 1) stressed_syllable = 1;

                if (max_stress == types.stress_is_diminished) vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
                max_stress = types.stress_is_primary;
            }
        },
        .by_syllable_count => {
            // LANG=Russian
            if (stressed_syllable == 0) {
                // no explicit stress - guess the stress from the number of syllables
                const guess_ru = [16]u8{ 0, 0, 1, 1, 2, 3, 3, 4, 5, 6, 7, 7, 8, 9, 10, 11 };
                const guess_ru_v = [16]u8{ 0, 0, 1, 1, 2, 2, 3, 3, 4, 5, 6, 7, 7, 8, 9, 10 }; // for final phoneme is a vowel
                const guess_ru_t = [16]u8{ 0, 0, 1, 2, 3, 3, 3, 4, 5, 6, 7, 7, 7, 8, 9, 10 }; // for final phoneme is an unvoiced stop

                stressed_syllable = vowel_count - 3;
                if (vowel_count < 16) {
                    if (pt(final_ph).type == .vowel)
                        stressed_syllable = guess_ru_v[vc]
                    else if (pt(final_ph).type == .stop)
                        stressed_syllable = guess_ru_t[vc]
                    else
                        stressed_syllable = guess_ru[vc];
                }
                vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
                max_stress = types.stress_is_primary;
            }
        },
        .last_heaviest => { // LANG=hi stress on the last heaviest syllable
            if (stressed_syllable == 0) {
                var max_weight: i32 = -1;

                // find the heaviest syllable, excluding the final syllable
                var i: usize = 1;
                while (i < vc - 1) : (i += 1) {
                    if (vowel_stress[i] < types.stress_is_diminished) {
                        const wt = syllable_weight[i];
                        if (wt >= max_weight) {
                            max_weight = wt;
                            stressed_syllable = @intCast(i);
                        }
                    }
                }

                if (syllable_weight[vc - 1] == 2 and max_weight < 2) {
                    // the only double=heavy syllable is the final syllable, so stress this
                    stressed_syllable = vowel_count - 1;
                } else if (max_weight <= 0) {
                    // all syllables, exclusing the last, are light. Stress the first syllable
                    stressed_syllable = 1;
                }

                vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
                max_stress = types.stress_is_primary;
            }
        },
        .last_unless_unstressed => { // LANG=tr, the last syllable for any vowel marked explicitly as unstressed
            if (stressed_syllable == 0) {
                stressed_syllable = vowel_count - 1;
                var i: usize = 1;
                while (i < vc) : (i += 1) {
                    if (vowel_stress[i] == types.stress_is_unstressed) {
                        stressed_syllable = @as(i32, @intCast(i)) - 1;
                        break;
                    }
                }
                vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
                max_stress = types.stress_is_primary;
            }
        },
        .all => { // mark all as stressed
            var i: usize = 1;
            while (i < vc) : (i += 1) {
                if (vowel_stress[i] < types.stress_is_diminished) vowel_stress[i] = types.stress_is_primary;
            }
        },
        .greenlandic => { // LANG=kl (Greenlandic)
            var long_vowel: i32 = 0;
            var i: usize = 1;
            while (i < vc) : (i += 1) {
                if (vowel_stress[i] == types.stress_is_primary)
                    vowel_stress[i] = types.stress_is_secondary; // change marked stress (consonant clusters) to secondary (except the last)

                if (vowel_length[i] > 0) {
                    long_vowel = @intCast(i);
                    vowel_stress[i] = types.stress_is_secondary; // give secondary stress to all long vowels
                }
            }

            // 'stressed_syllable' gives the last marked stress
            if (stressed_syllable == 0) {
                // no marked stress, choose the last long vowel
                if (long_vowel > 0)
                    stressed_syllable = long_vowel
                else {
                    // no long vowels or consonant clusters
                    if (vowel_count > 5)
                        stressed_syllable = vowel_count - 3 // more than 4 syllables
                    else
                        stressed_syllable = vowel_count - 1;
                }
            }
            vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
            max_stress = types.stress_is_primary;
        },
        .first_unless_short => { // LANG=ml, 1st unless 1st vowel is short and 2nd is long
            if (stressed_syllable == 0) {
                stressed_syllable = 1;
                if (vowel_length[1] == 0 and vowel_count > 2 and vowel_length[2] > 0) stressed_syllable = 2;
                vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
                max_stress = types.stress_is_primary;
            }
        },
        .basque => { // LANG=eu. If more than 2 syllables: primary stress in second syllable and secondary on last.
            if (stressed_syllable == 0 and vowel_count > 2) {
                var i: usize = 1;
                while (i < vc) : (i += 1) vowel_stress[i] = types.stress_is_diminished;
                stressed_syllable = 2;
                if (max_stress == types.stress_is_diminished) vowel_stress[@intCast(stressed_syllable)] = types.stress_is_primary;
                max_stress = types.stress_is_primary;
                if (vowel_count > 3) vowel_stress[vc - 1] = types.stress_is_secondary;
            }
        },
        else => {},
    }

    if ((stressflags & types.s_final_vowel_unstressed) != 0 and !opts.suffix_to_come and vowel_count > 2 and
        max_stress_input < types.stress_is_secondary and vowel_stress[vc - 1] == types.stress_is_primary)
    {
        // Don't allow stress on a word-final vowel
        // Only do this if there is no suffix phonemes to be added, and if a stress position was not given explicitly
        if (pt(final_ph).type == .vowel) {
            vowel_stress[vc - 1] = types.stress_is_unstressed;
            vowel_stress[vc - 2] = types.stress_is_primary;
        }
    }

    // now guess the complete stress pattern
    var stress: i32 = if (max_stress < types.stress_is_primary)
        types.stress_is_primary // no primary stress marked, use for 1st syllable
    else
        types.stress_is_secondary;

    if (!unstressed_word) {
        if ((stressflags & types.s_2_syl_2) != 0 and vowel_count == 3) {
            // Two syllable word, if one syllable has primary stress, then give the other secondary stress
            if (vowel_stress[1] == types.stress_is_primary) vowel_stress[2] = types.stress_is_secondary;
            if (vowel_stress[2] == types.stress_is_primary) vowel_stress[1] = types.stress_is_secondary;
        }

        if ((stressflags & types.s_initial_2) != 0 and vowel_stress[1] < types.stress_is_diminished) {
            // If there is only one syllable before the primary stress, give it a secondary stress
            if (vowel_count > 3 and vowel_stress[2] >= types.stress_is_primary) vowel_stress[1] = types.stress_is_secondary;
        }
    }

    var done = false;
    var first_primary: usize = 0;
    var v: usize = 1;
    while (v < vc) : (v += 1) {
        if (vowel_stress[v] < types.stress_is_diminished) {
            if ((stressflags & types.s_final_no_2) != 0 and stress < types.stress_is_primary and v == vc - 1) {
                // flag: don't give secondary stress to final vowel
            } else if ((stressflags & 0x8000) != 0 and !done) {
                vowel_stress[v] = stress;
                done = true;
                stress = types.stress_is_secondary; // use secondary stress for remaining syllables
            } else if (vowel_stress[v - 1] <= types.stress_is_unstressed and
                (vowel_stress[v + 1] <= types.stress_is_unstressed or
                    (stress == types.stress_is_primary and vowel_stress[v + 1] <= types.stress_is_not_stressed)))
            {
                // trochaic: give stress to vowel surrounded by unstressed vowels

                if (stress == types.stress_is_secondary and (stressflags & types.s_no_auto_2) != 0)
                    continue; // don't use secondary stress

                // don't put secondary stress on a light syllable if the rest of the word (excluding last syllable) contains a heavy syllable
                if (v > 1 and (stressflags & types.s_2_to_heavy) != 0 and syllable_weight[v] == 0) {
                    var skip = false;
                    var i: usize = v;
                    while (i < vc - 1) : (i += 1) {
                        if (syllable_weight[i] > 0) {
                            skip = true;
                            break;
                        }
                    }
                    if (skip) continue;
                }

                if (v > 1 and (stressflags & types.s_2_to_heavy) != 0 and syllable_weight[v] == 0 and syllable_weight[v + 1] > 0) {
                    // don't put secondary stress on a light syllable which is followed by a heavy syllable
                    continue;
                }

                // should start with secondary stress on the first syllable, or should it count back from
                // the primary stress and put secondary stress on alternate syllables?
                vowel_stress[v] = stress;
                done = true;
                stress = types.stress_is_secondary; // use secondary stress for remaining syllables
            }
        }

        if (vowel_stress[v] >= types.stress_is_primary) {
            if (first_primary == 0)
                first_primary = v
            else if ((stressflags & types.s_first_primary) != 0) {
                // reduce primary stresses after the first to secondary
                vowel_stress[v] = types.stress_is_secondary;
            }
        }
    }

    if (unstressed_word and tonic < 0) {
        if (vowel_count <= 2)
            tonic = tr.langopts.unstressed_wd1 // monosyllable - unstressed
        else
            tonic = tr.langopts.unstressed_wd2; // more than one syllable, used secondary stress as the main stress
    }

    max_stress = types.stress_is_diminished;
    var max_stress_posn: usize = 0;
    v = 1;
    while (v < vc) : (v += 1) {
        if (vowel_stress[v] >= max_stress) {
            max_stress = vowel_stress[v];
            max_stress_posn = v;
        }
    }

    if (tonic >= 0) {
        // find position of highest stress, and replace it by 'tonic'

        // don't disturb an explicitly set stress by 'unstress-at-end' flag
        if (tonic > max_stress or max_stress <= types.stress_is_primary) vowel_stress[max_stress_posn] = tonic;
        max_stress = tonic;
    }

    // produce output phoneme string
    var o: usize = 0;
    var p: usize = 0;
    v = 1;

    if (!opts.symbol) {
        if (phtab(phonetic.get(p))) |ph0| {
            var ph = ph0;
            while (ph.type == .stress or phonetic.get(p) == types.phon_end_word) {
                p += 1;
                ph = pt(phonetic.get(p));
            }

            if ((tr.langopts.vowel_pause & 0x30) != 0 and ph.type == .vowel) {
                // word starts with a vowel

                if ((tr.langopts.vowel_pause & 0x20) != 0 and vowel_stress[1] >= types.stress_is_primary)
                    output.buf[o] = types.phon_pause_nolink // not to be replaced by link
                else
                    output.buf[o] = types.phon_pause_vshort; // break, but no pause
                o += 1;
            }
        }
    }

    p = 0;
    // Note: v progression has to strictly follow the vowel_stress production in getVowelStress
    while (phonetic.get(p) != 0 and o < max_o) {
        const phcode = phonetic.get(p);
        p += 1;
        const ph = phtab(phcode) orelse continue;

        if (ph.type == .pause)
            tr.prev_last_stress = 0
        else if ((ph.type == .vowel and !ph.phflags.nonsyllabic) or phonetic.get(p) == types.phon_syllabic) {
            // a vowel, or a consonant followed by a syllabic consonant marker

            var v_stress = vowel_stress[v];
            tr.prev_last_stress = v_stress;

            if (v_stress <= types.stress_is_unstressed) {
                if (v > 1 and max_stress >= 2 and (stressflags & types.s_final_dim) != 0 and v == vc - 1) {
                    // option: mark unstressed final syllable as diminished
                    v_stress = types.stress_is_diminished;
                } else if ((stressflags & types.s_no_dim) != 0 or v == 1 or v == vc - 1) {
                    // first or last syllable, or option 'don't set diminished stress'
                    v_stress = types.stress_is_unstressed;
                } else if (v == vc - 2 and vowel_stress[vc - 1] <= types.stress_is_unstressed) {
                    // penultimate syllable, followed by an unstressed final syllable
                    v_stress = types.stress_is_unstressed;
                } else {
                    // unstressed syllable within a word
                    if (vowel_stress[v - 1] < types.stress_is_diminished or (stressflags & types.s_mid_dim) == 0) {
                        v_stress = types.stress_is_diminished;
                        vowel_stress[v] = v_stress;
                    }
                }
            }

            if (v_stress == types.stress_is_diminished or v_stress > types.stress_is_unstressed) {
                output.buf[o] = stress_phonemes[@intCast(v_stress)]; // mark stress of all vowels except 1 (unstressed)
                o += 1;
            }

            if (vowel_stress[v] > max_stress) max_stress = vowel_stress[v];

            const opt_length = tr.langopts.param[types.lopt_it_lengthen];
            if (phonetic.get(p) == types.phon_lengthen and (opt_length & 1) != 0) {
                // remove lengthen indicator from non-stressed syllables
                var shorten = false;

                if ((opt_length & 0x10) != 0) {
                    // only allow lengthen indicator on the highest stress syllable in the word
                    if (v != max_stress_posn) shorten = true;
                } else if (v_stress < types.stress_is_primary) {
                    // only allow lengthen indicator if stress >= stress_is_primary.
                    shorten = true;
                }

                if (shorten) p += 1;
            }
            v += 1;
        }

        if (phcode != 1) {
            output.buf[o] = phcode;
            o += 1;
        }
    }
    output.len = o;
}

/// Add new phoneme string "ph" to "string"
/// Keeps count of the number of vowel phonemes in the word, and whether these
/// can be stressed syllables.  These values can be used in translation rules
pub fn appendPhonemes(tr: *Translator, string: *types.Phonemes, ph: []const u8) void {
    if (string.len + ph.len >= string.capacity) return;

    // any stressable vowel ?
    var unstress_mark = false;
    for (ph) |c| {
        if (c >= nPhonemeTab()) continue;
        const t = phtab(c) orelse continue;

        if (t.type == .stress) {
            if (t.std_length < 4) unstress_mark = true;
        } else {
            if (t.type == .vowel) {
                if (!t.phflags.unstressed and !unstress_mark) {
                    tr.word_stressed_count += 1;
                }
                unstress_mark = false;
                tr.word_vowel_count += 1;
            }
        }
    }

    string.append(ph);
}

// ---------------------------------------------------------------------------
// rule matching

/// How far a rule has been matched.
const RuleState = enum { matching, failed, matched };

pub const RuleMatch = struct {
    points: i32 = 0,
    phonemes: []const u8 = "",
    end_type: types.Suffix = .{},
    /// where the rule turns the next 'e' into replaced_e
    del_fwd: ?usize = null,
};

/// $list or $p_alt
fn dollarRule(word: Cursor, word_start: Cursor, consumed: usize, group_length: usize, tr: *Translator, command: u8, state: *RuleState, add_points: *i32) void {
    // make a copy of the word up to the post-match characters
    const ix: usize = (word.pos - word_start.pos) + consumed + group_length + 1;
    if (ix + 2 > types.max_word_bytes) {
        state.* = .failed;
        return;
    }
    var word_buf: [types.max_word_bytes]u8 = @splat(0);
    for (word_buf[0..ix], 0..) |*b, i| b.* = word_start.at(@as(isize, @intCast(i)) - 1);
    word_buf[ix] = ' ';
    word_buf[ix + 1] = 0;
    var flags: types.DictFlags = undefined;
    _ = lookupFlags(tr, .{ .buf = &word_buf, .pos = 1 }, &flags);

    if (command == types.dollar_list and flags.attrs.found and !flags.conds.only) {
        add_points.* = 23;
    } else if (flags.attrs.hasAlt(@intCast(command & 0xf))) {
        add_points.* = 23;
    } else {
        state.* = .failed;
    }
}

/// Checks a specified word against dictionary rules.
/// `word` points to the current character group within the input word; it is
/// advanced as characters are consumed.  `match_out` returns the best match.
fn matchRule(tr: *Translator, word: *Cursor, word_start: Cursor, group_length: usize, rule_in: ?usize, match_out: *RuleMatch, word_flags: types.WordFlags, dict_flags: types.DictAttributes) void {
    const d = tr.data;
    var rule = rule_in orelse {
        match_out.points = 0;
        word.pos += 1;
        return;
    };

    var total_consumed: usize = 0;
    var common_phonemes: ?usize = null;
    var best = RuleMatch{};

    // search through dictionary rules
    while (d[rule] != types.rule_group_end) {
        var check_atstart = false;
        var consumed: usize = 0; // number of letters consumed from input
        var distance_left: i32 = -2;
        var distance_right: i32 = -6; // used to reduce points for matches further away the current letter
        var state: RuleState = .matching;
        var unpron_ignore = word_flags.unpron_test;
        var match_type: u8 = 0;
        var letter_w: u21 = 0;
        var last_letter_w: u21 = 0;
        var letter_xbytes: isize = 0;
        var letter: u8 = 0;

        var match = RuleMatch{ .points = 1 };

        var pre_ptr = word.*;
        var post_ptr = word.plus(group_length);

        // work through next rule until end, or until no-match proved
        while (state == .matching) {
            var rb = d[rule];
            rule += 1;
            var add_points: i32 = 0;

            if (rb <= types.rule_linenum) {
                switch (rb) {
                    0 => { // no phoneme string for this rule, use previous common rule
                        if (common_phonemes) |cp| {
                            var mp = cp;
                            while (true) {
                                rb = d[mp];
                                mp += 1;
                                if (rb == 0 or rb == types.rule_phonemes) break;
                                if (rb == types.rule_condition) mp += 1; // skip over condition number
                                if (rb == types.rule_linenum) mp += 2; // skip over line number
                            }
                            match.phonemes = std.mem.sliceTo(d[mp..], 0);
                        } else match.phonemes = "";
                        rule -= 1; // so we are still pointing at the 0
                        state = .matched;
                    },
                    types.rule_pre_atstart => { // pre rule with implied 'start of word'
                        check_atstart = true;
                        unpron_ignore = false;
                        match_type = types.rule_pre;
                    },
                    types.rule_pre => {
                        match_type = types.rule_pre;
                        if (word_flags.unpron_test) {
                            // checking the start of the word for unpronouncable character sequences, only
                            // consider rules which explicitly match the start of a word
                            state = .failed;
                        }
                    },
                    types.rule_post => match_type = types.rule_post,
                    types.rule_phonemes => {
                        match.phonemes = std.mem.sliceTo(d[rule..], 0);
                        state = .matched;
                    },
                    types.rule_ph_common => common_phonemes = rule,
                    types.rule_condition => {
                        // conditional rule, next byte gives condition number
                        const condition_num = d[rule];
                        rule += 1;
                        const dc: u32 = @bitCast(tr.dict_condition);
                        if (condition_num >= 32) {
                            // allow the rule only if the condition number is NOT set
                            if ((dc & (@as(u32, 1) << @intCast(condition_num - 32))) != 0) state = .failed;
                        } else {
                            // allow the rule only if the condition number is set
                            if ((dc & (@as(u32, 1) << @intCast(condition_num))) == 0) state = .failed;
                        }
                        if (state == .matching) match.points += 1; // add one point for a matched conditional rule
                    },
                    types.rule_linenum => rule += 2,
                    else => {},
                }
                continue;
            }

            switch (match_type) {
                0 => {
                    // match and consume this letter
                    letter = post_ptr.get();
                    post_ptr.pos += 1;

                    if (letter == rb or (letter == types.replaced_e and rb == 'e')) {
                        if ((letter & 0xc0) != 0x80) add_points = 21; // don't add point for non-initial UTF-8 bytes
                        consumed += 1;
                    } else state = .failed;
                },
                types.rule_post => {
                    // continue moving forwards
                    distance_right += 6;
                    if (distance_right > 18) distance_right = 19;
                    last_letter_w = letter_w;
                    if (post_ptr.at(-1) == 0) {
                        // we had already reached the end of text!
                        // reading after that does not make sense, that cannot match
                        state = .failed;
                        continue;
                    }
                    letter_xbytes = @as(isize, @intCast(post_ptr.char(&letter_w))) - 1;
                    letter = post_ptr.get();
                    post_ptr.pos += 1;

                    switch (rb) {
                        types.rule_lettergp => {
                            const letter_group = letterGroupNo(d[rule]);
                            rule += 1;
                            if (isLetter(tr, letter_w, letter_group)) {
                                var lg_pts: i32 = 20;
                                if (letter_group == 2) lg_pts = 19; // fewer points for C, general consonant
                                add_points = lg_pts - distance_right;
                                post_ptr = post_ptr.offset(letter_xbytes);
                            } else state = .failed;
                        },
                        types.rule_lettergp2 => { // match against a list of utf-8 strings
                            const letter_group = letterGroupNo(d[rule]);
                            rule += 1;
                            if (isLetterGroup(tr, post_ptr.minus(1), letter_group, false)) |n_bytes| {
                                add_points = 20 - distance_right;
                                // move on, past the group
                                post_ptr = post_ptr.offset(@as(isize, @intCast(n_bytes)) - 1);
                            } else state = .failed;
                        },
                        types.rule_notvowel => {
                            if (isLetter(tr, letter_w, 0) or (letter_w == ' ' and word_flags.suffix_vowel)) {
                                state = .failed;
                            } else {
                                add_points = 20 - distance_right;
                                post_ptr = post_ptr.offset(letter_xbytes);
                            }
                        },
                        types.rule_digit => {
                            if (chars.isDigit(letter_w)) {
                                add_points = 20 - distance_right;
                                post_ptr = post_ptr.offset(letter_xbytes);
                            } else if (tr.langopts.tone_numbers != 0) {
                                // also match if there is no digit
                                add_points = 20 - distance_right;
                                post_ptr.pos -= 1;
                            } else state = .failed;
                        },
                        types.rule_nonalpha => {
                            if (!chars.iswalpha(letter_w)) {
                                add_points = 21 - distance_right;
                                post_ptr = post_ptr.offset(letter_xbytes);
                            } else state = .failed;
                        },
                        types.rule_double => {
                            if (letter_w == last_letter_w) {
                                add_points = 21 - distance_right;
                                post_ptr = post_ptr.offset(letter_xbytes);
                            } else state = .failed;
                        },
                        types.rule_dollar => {
                            post_ptr.pos -= 1;
                            const command = d[rule];
                            rule += 1;
                            if (command == types.dollar_unpr) {
                                match.end_type = .{ .unpron = true }; // $unpron
                            } else if (command == types.dollar_noprefix) { // $noprefix
                                if (word_flags.prefix_removed) state = .failed // a prefix has been removed
                                else add_points = 1;
                            } else if ((command & 0xf0) == 0x10) {
                                // $w_alt
                                if (dict_flags.hasAlt(@intCast(command & 0xf)))
                                    add_points = 23
                                else
                                    state = .failed;
                            } else if ((command & 0xf0) == 0x20 or command == types.dollar_list) {
                                dollarRule(word.*, word_start, consumed, group_length, tr, command, &state, &add_points);
                            }
                        },
                        '-' => {
                            if (letter == '-' or (letter == ' ' and word_flags.hyphen_after))
                                add_points = 22 - distance_right // one point more than match against space
                            else
                                state = .failed;
                        },
                        types.rule_syllable => {
                            // more than specified number of vowel letters to the right
                            var p = post_ptr.offset(letter_xbytes);
                            var vowel_count: i32 = 0;

                            var syllable_count: i32 = 1;
                            while (d[rule] == types.rule_syllable) {
                                rule += 1;
                                syllable_count += 1; // number of syllables to match
                            }
                            var vowel = false;
                            while (letter_w != types.rule_space and letter_w != 0) {
                                if (!vowel and isLetter(tr, letter_w, types.lettergp_vowel2)) {
                                    // this is counting vowels which are separated by non-vowel letters
                                    vowel_count += 1;
                                }
                                vowel = isLetter(tr, letter_w, types.lettergp_vowel2);
                                p.pos += p.char(&letter_w);
                            }
                            if (syllable_count <= vowel_count)
                                add_points = 18 + syllable_count - distance_right
                            else
                                state = .failed;
                        },
                        types.rule_novowels => {
                            var p = post_ptr.offset(letter_xbytes);
                            while (letter_w != types.rule_space and letter_w != 0) {
                                if (isLetter(tr, letter_w, types.lettergp_vowel2)) {
                                    state = .failed;
                                    break;
                                }
                                p.pos += p.char(&letter_w);
                            }
                            if (state == .matching) add_points = 19 - distance_right;
                        },
                        types.rule_skipchars => {
                            // '(Jxy'  means 'skip characters until xy'
                            var p = post_ptr.minus(1); // to allow empty jump (without letter between), go one back
                            var p2 = p; // the previous character in the word
                            var rule_w: u21 = 0; // first wide character of skip rule
                            _ = chars.utf8In(&rule_w, d[rule..]);
                            var g_bytes: ?usize = null; // bytes of the letter group found
                            while (letter_w != rule_w and letter_w != types.rule_space and letter_w != 0 and g_bytes == null) {
                                if (rule_w == types.rule_lettergp2)
                                    g_bytes = isLetterGroup(tr, p, letterGroupNo(d[rule + 1]), false);
                                p2 = p;
                                p.pos += p.char(&letter_w);
                            }
                            if (letter_w == rule_w or g_bytes != null) post_ptr = p2;
                        },
                        types.rule_inc_score => {
                            post_ptr.pos -= 1;
                            add_points = 20; // force an increase in points
                        },
                        types.rule_dec_score => {
                            post_ptr.pos -= 1;
                            add_points = -20; // force an decrease in points
                        },
                        types.rule_del_fwd => {
                            // find the next 'e' in the word and replace by 'E'
                            var p = word.plus(group_length);
                            while (p.pos < post_ptr.pos) : (p.pos += 1) {
                                if (p.get() == 'e') {
                                    match.del_fwd = p.pos;
                                    break;
                                }
                            }
                        },
                        types.rule_ending => {
                            // next 3 bytes are a (non-zero) ending type. 2 bytes of flags + suffix length
                            const end_type: types.Suffix = @bitCast((@as(u32, d[rule]) << 16) + (@as(u32, d[rule + 1] & 0x7f) << 8) + @as(u32, d[rule + 2] & 0x7f));

                            if (tr.word_vowel_count == 0 and !end_type.prefix and (tr.langopts.param[types.lopt_suffix] & 1) != 0) {
                                state = .failed; // don't match a suffix rule if there are no previous syllables (needed for lang=tr).
                            } else {
                                match.end_type = end_type;
                                rule += 3;
                            }
                        },
                        types.rule_no_suffix => {
                            if (word_flags.suffix_removed) {
                                state = .failed; // a suffix has been removed
                            } else {
                                post_ptr.pos -= 1;
                                add_points = 1;
                            }
                        },
                        else => {
                            if (letter == rb) {
                                if ((letter & 0xc0) != 0x80) {
                                    // not for non-initial UTF-8 bytes
                                    add_points = 21 - distance_right;
                                }
                            } else state = .failed;
                        },
                    }
                },
                types.rule_pre => {
                    // match backwards from start of current group
                    distance_left += 2;
                    if (distance_left > 18) distance_left = 19;

                    if (pre_ptr.get() == 0) {
                        // we had already reached the beginning of text!
                        // reading before this does not make sense, that cannot match
                        state = .failed;
                        continue;
                    }
                    _ = pre_ptr.char(&last_letter_w);
                    pre_ptr.pos -= 1;
                    letter_xbytes = @as(isize, @intCast(pre_ptr.charBack(&letter_w))) - 1;
                    letter = pre_ptr.get();

                    switch (rb) {
                        types.rule_lettergp => {
                            const letter_group = letterGroupNo(d[rule]);
                            rule += 1;
                            if (isLetter(tr, letter_w, letter_group)) {
                                var lg_pts: i32 = 20;
                                if (letter_group == 2) lg_pts = 19; // fewer points for C, general consonant
                                add_points = lg_pts - distance_left;
                                pre_ptr = pre_ptr.offset(-letter_xbytes);
                            } else state = .failed;
                        },
                        types.rule_lettergp2 => { // match against a list of utf-8 strings
                            const letter_group = letterGroupNo(d[rule]);
                            rule += 1;
                            if (isLetterGroup(tr, pre_ptr, letter_group, true)) |n_bytes| {
                                add_points = 20 - distance_right;
                                // move back, past the group
                                pre_ptr = pre_ptr.offset(1 - @as(isize, @intCast(n_bytes)));
                            } else state = .failed;
                        },
                        types.rule_notvowel => {
                            if (!isLetter(tr, letter_w, 0)) {
                                add_points = 20 - distance_left;
                                pre_ptr = pre_ptr.offset(-letter_xbytes);
                            } else state = .failed;
                        },
                        types.rule_double => {
                            if (letter_w == last_letter_w) {
                                add_points = 21 - distance_left;
                                pre_ptr = pre_ptr.offset(-letter_xbytes);
                            } else state = .failed;
                        },
                        types.rule_digit => {
                            if (chars.isDigit(letter_w)) {
                                add_points = 21 - distance_left;
                                pre_ptr = pre_ptr.offset(-letter_xbytes);
                            } else state = .failed;
                        },
                        types.rule_nonalpha => {
                            if (!chars.iswalpha(letter_w)) {
                                add_points = 21 - distance_right;
                                pre_ptr = pre_ptr.offset(-letter_xbytes);
                            } else state = .failed;
                        },
                        types.rule_dollar => {
                            pre_ptr.pos += 1;
                            const command = d[rule];
                            rule += 1;
                            if (command == types.dollar_list or (command & 0xf0) == 0x20) {
                                dollarRule(word.*, word_start, consumed, group_length, tr, command, &state, &add_points);
                            }
                        },
                        types.rule_syllable => {
                            // more than specified number of vowels to the left
                            var syllable_count: i32 = 1;
                            while (d[rule] == types.rule_syllable) {
                                rule += 1;
                                syllable_count += 1; // number of syllables to match
                            }
                            if (syllable_count <= tr.word_vowel_count)
                                add_points = 18 + syllable_count - distance_left
                            else
                                state = .failed;
                        },
                        types.rule_stressed => {
                            pre_ptr.pos += 1;
                            if (tr.word_stressed_count > 0) add_points = 19 else state = .failed;
                        },
                        types.rule_novowels => {
                            var p = pre_ptr.offset(-letter_xbytes);
                            while (letter_w != types.rule_space) {
                                if (isLetter(tr, letter_w, types.lettergp_vowel2)) {
                                    state = .failed;
                                    break;
                                }
                                p.pos -= p.minus(1).charBack(&letter_w);
                            }
                            if (state == .matching) add_points = 3;
                        },
                        types.rule_ifverb => {
                            pre_ptr.pos += 1;
                            if (tr.expect_verb != 0) add_points = 1 else state = .failed;
                        },
                        types.rule_capital => {
                            pre_ptr.pos += 1;
                            if (word_flags.first_upper) add_points = 1 else state = .failed;
                        },
                        '.' => {
                            // dot in pre- section, match on any dot before this point in the word
                            var p = pre_ptr;
                            while (p.get() != 0 and p.get() != ' ') : (p.pos -= 1) {
                                if (p.get() == '.') {
                                    add_points = 50;
                                    break;
                                }
                            }
                            if (p.get() == 0 or p.get() == ' ') state = .failed;
                        },
                        '-' => {
                            if (letter == '-' or (letter == ' ' and word_flags.hyphen))
                                add_points = 22 - distance_right // one point more than match against space
                            else
                                state = .failed;
                        },
                        types.rule_skipchars => {
                            // 'xyJ)'  means 'skip characters backwards until xy'
                            var p = pre_ptr.plus(1); // to allow empty jump (without letter between), go one forward
                            var p2 = p; // the previous character in the word
                            var g_bytes: ?usize = null; // bytes of the letter group found

                            while (p.get() != d[rule] and p.get() != types.rule_space and p.get() != 0 and g_bytes == null) {
                                p2 = p;
                                p.pos -= 1;
                                if (d[rule] == types.rule_lettergp2)
                                    g_bytes = isLetterGroup(tr, p2, letterGroupNo(d[rule + 1]), true);
                            }

                            // if succeed, set pre_ptr to next character after 'xy' and remaining
                            // 'xy' part is checked as usual in following cycles of PRE rule characters
                            if (p.get() == d[rule]) pre_ptr = p2;
                            if (g_bytes != null) pre_ptr = p2.plus(1);
                        },
                        else => {
                            if (letter == rb) {
                                if (letter == types.rule_space) {
                                    add_points = 4;
                                } else if ((letter & 0xc0) != 0x80) {
                                    // not for non-initial UTF-8 bytes
                                    add_points = 21 - distance_left;
                                }
                            } else state = .failed;
                        },
                    }
                },
                else => {},
            }

            if (state == .matching) match.points += add_points;
        }

        if (state == .matched and !unpron_ignore) {
            // do we also need to check for 'start of word' ?
            if (!check_atstart or pre_ptr.at(-1) == ' ') {
                if (check_atstart) match.points += 4;

                // matched OK, is this better than the last best match ?
                if (match.points >= best.points) {
                    best = match;
                    total_consumed = consumed;
                }
            }
        }

        // skip phoneme string to reach start of next template
        rule = std.mem.indexOfScalarPos(u8, d, rule, 0).? + 1;
    }

    // move on past what was matched
    total_consumed += group_length;
    if (total_consumed == 0) total_consumed = 1; // always advance over 1st letter

    word.pos += total_consumed;

    if (best.points == 0) best.phonemes = "";
    match_out.* = best;
}

/// Is `c` in the 0-terminated `list`?
fn inList(list: []const u16, c: u21) bool {
    for (list) |x| {
        if (x == 0) break;
        if (x == c) return true;
    }
    return false;
}

/// Translate a word bounded by space characters.
/// Append the result to 'phonemes' and any standard prefix/suffix in 'end_phonemes'
pub fn translateRules(tr: *Translator, p_start: Cursor, phonemes: *types.Phonemes, end_phonemes: ?*types.Phonemes, word_flags: types.WordFlags, dict_flags: ?*types.DictFlags) types.Suffix {
    var any_alpha: i32 = 0;
    var digit_count: u32 = 0;
    var match1 = RuleMatch{};
    var match2 = RuleMatch{};
    var ph_buf: types.Phonemes = .{};
    var word_copy: [types.max_word_bytes]u8 = @splat(0);
    const str_pause = [2]u8{ types.phon_pause_nolink, 0 };

    if (tr.data.len == 0) return .{};

    const dict_flags0: types.DictAttributes = if (dict_flags) |d| d.attrs else .{};

    {
        var ix: usize = 0;
        while (ix < types.max_word_bytes - 1) {
            const c = p_start.at(@intCast(ix));
            word_copy[ix] = c;
            ix += 1;
            if (c == 0) break;
        }
        word_copy[ix] = 0;
    }
    const wc_len = std.mem.indexOfScalar(u8, &word_copy, 0).?;

    var p = p_start;
    tr.word_vowel_count = 0;
    tr.word_stressed_count = 0;

    if (end_phonemes) |e| e.clear();

    while (p.get() != ' ' and p.get() != 0) {
        const c = p.get();
        var wc: u21 = 0;
        const wc_bytes = p.char(&wc);
        if (chars.isAlpha(wc)) any_alpha += 1;

        var n: i32 = tr.groups2_count[c];
        if (chars.isDigit(wc) and (tr.langopts.tone_numbers == 0 or any_alpha == 0)) {
            // lookup the number in *_list not *_rules
            var string: [8]u8 = @splat(0);
            var buf: types.Phonemes = .{};
            string[0] = '_';
            @memcpy(string[1..][0..wc_bytes], p.rest()[0..wc_bytes]);
            _ = lookup(tr, string[0 .. 1 + wc_bytes], &buf);
            digit_count += 1;
            if (digit_count >= 2) {
                buf.append(str_pause[0..1]);
                digit_count = 0;
            }
            appendPhonemes(tr, phonemes, buf.items());
            p.pos += wc_bytes;
            continue;
        } else {
            digit_count = 0;
            var found = false;

            const gix = wc - tr.letter_bits_offset;
            if (gix >= 0 and gix < 128) {
                if (tr.groups3[@intCast(gix)]) |g3| {
                    matchRule(tr, &p, p_start, wc_bytes, g3, &match1, word_flags, dict_flags0);
                    found = true;
                }
            }

            if (!found and n > 0) {
                // there are some 2 byte chains for this initial letter
                const c2 = p.at(1);
                const c12: u32 = @as(u32, c) + (@as(u32, c2) << 8); // 2 characters

                const g1: usize = tr.groups2_start[c];
                var g: usize = g1;
                while (g < g1 + @as(usize, @intCast(n))) : (g += 1) {
                    if (tr.groups2_name[g] == c12) {
                        found = true;

                        var p2 = p;
                        matchRule(tr, &p2, p_start, 2, tr.groups2[g], &match2, word_flags, dict_flags0);
                        if (match2.points > 0) match2.points += 35; // to acount for 2 letters matching

                        // now see whether single letter chain gives a better match ?
                        matchRule(tr, &p, p_start, 1, tr.groups1[c], &match1, word_flags, dict_flags0);

                        if (match2.points >= match1.points) {
                            // use match from the 2-letter group
                            match1 = match2;
                            p = p2;
                        }
                    }
                }
            }

            if (!found) {
                // alphabetic, single letter chain
                if (tr.groups1[c] != null) {
                    matchRule(tr, &p, p_start, 1, tr.groups1[c], &match1, word_flags, dict_flags0);
                } else {
                    // no group for this letter, use default group
                    matchRule(tr, &p, p_start, 0, tr.groups1[0], &match1, word_flags, dict_flags0);

                    if (match1.points == 0 and (tr.shared.option_sayas & 0x10) == 0) {
                        var letter: u21 = 0;
                        var nx: usize = p.minus(1).char(&letter) - 1;

                        if (tr.letter_bits_offset > 0) {
                            // not a Latin alphabet, switch to the default Latin alphabet language
                            if (letter <= 0x241 and chars.iswalpha(letter)) {
                                switchTo(phonemes, @bitCast(types.langCode('e', 'n')));
                                return .{};
                            }
                        }

                        // is it a bracket ?
                        if (letter == 0xe000 + '(') {
                            if (tr.shared.pre_pause < tr.langopts.param[types.lopt_bracket_pause_announced])
                                tr.shared.pre_pause = tr.langopts.param[types.lopt_bracket_pause_announced]; // a bracket, already spoken by announcePunctuation()
                        }
                        if (chars.isBracket(letter)) {
                            if (tr.shared.pre_pause < tr.langopts.param[types.lopt_bracket_pause])
                                tr.shared.pre_pause = tr.langopts.param[types.lopt_bracket_pause];
                        }

                        // no match, try removing the accent and re-translating the word
                        if (letter >= 0xc0 and letter < max_remove_accent and remove_accent[@intCast(letter - 0xc0)] != 0) {
                            const rix = remove_accent[@intCast(letter - 0xc0)];
                            // within range of the remove_accent table
                            if (p.at(-2) != ' ' or p.at(@intCast(nx)) != ' ') {
                                // not the only letter in the word
                                const p2 = p.minus(1);
                                p.set(-1, rix);
                                while (true) {
                                    p.set(0, p.at(@intCast(nx)));
                                    if (p.get() == ' ') break;
                                    p.pos += 1;
                                }
                                while (nx > 0) {
                                    nx -= 1;
                                    p.set(0, ' '); // replacement character must be no longer than original
                                    p.pos += 1;
                                }

                                if (tr.langopts.param[types.lopt_diereses] != 0 and inList(&diereses_list, letter)) {
                                    // vowel with dieresis, replace and continue from this point
                                    p = p2;
                                    continue;
                                }

                                phonemes.clear(); // delete any phonemes which have been produced so far
                                p = p_start;
                                tr.word_vowel_count = 0;
                                tr.word_stressed_count = 0;
                                continue; // start again at the beginning of the word
                            }
                        }
                        if (chars.alphabetFromChar(@bitCast(letter))) |alphabet| {
                            if (alphabet.offset != tr.letter_bits_offset) {
                                // switch to the alternate language for this alphabet, or
                                // the one it nominates (only English is available: for
                                // the others, the caller spells the word)
                                var language: u32 = 0;
                                if (tr.langopts.alt_alphabet == alphabet.offset) {
                                    language = @bitCast(tr.langopts.alt_alphabet_lang);
                                } else if ((alphabet.flags & chars.al_words) != 0) {
                                    language = alphabet.language;
                                }
                                if (language != 0) {
                                    switchTo(phonemes, language);
                                    return .{};
                                }
                            }
                        }
                    }
                }

                if (match1.points == 0) {
                    if (wc >= 0x300 and wc <= 0x36f) {
                        // combining accent inside a word, ignore
                    } else if (chars.isAlpha(wc)) {
                        if (any_alpha > 1 or p.at(@intCast(wc_bytes - 1)) > ' ') {
                            // an unrecognised character in a word, abort and then spell the word
                            phonemes.clear();
                            if (dict_flags) |d| d.attrs.spellword = true;
                            break;
                        }
                    } else {
                        numbers.lookupLetter(tr, wc, -1, &ph_buf, false);
                        if (!ph_buf.isEmpty()) {
                            match1.phonemes = ph_buf.items();
                            match1.points = 1;
                        }
                    }
                    p.pos += wc_bytes - 1;
                } else tr.phonemes_repeat_count = 0;
            }
        }

        if (match1.points > 0) {
            if (word_flags.unpron_test) {
                var e = match1.end_type;
                e.length |= 1;
                return e;
            }

            if (match1.phonemes.len > 0 and match1.phonemes[0] == types.phon_switch and !word_flags.dont_switch_translator) {
                // an instruction to switch language, return immediately so we can re-translate
                phonemes.set(match1.phonemes);
                return .{};
            }

            match1.end_type.unpron = false;

            if (!match1.end_type.isNone() and end_phonemes != null) {
                // a standard ending has been found, re-translate the word without it
                if (match1.end_type.prefix and word_flags.no_prefix) {
                    // ignore the match on a prefix
                } else {
                    if (match1.end_type.prefix and match1.end_type.length == 0) {
                        // no prefix length specified
                        match1.end_type.length = @intCast(p.pos - p_start.pos);
                    }
                    end_phonemes.?.set(match1.phonemes);
                    @memcpy(p_start.rest()[0..wc_len], word_copy[0..wc_len]);
                    return match1.end_type;
                }
            }
            if (match1.del_fwd) |d| p_start.buf[d] = types.replaced_e;
            appendPhonemes(tr, phonemes, match1.phonemes);
        }
        n = 0;
    }

    @memcpy(p_start.rest()[0..wc_len], word_copy[0..wc_len]);
    return .{};
}

// ---------------------------------------------------------------------------
// dictionary lookup

/// Returns the number of bytes for the first UTF-8 character in buf
/// Phonemes which switch to `language` (a language code, "en").
fn switchTo(phonemes: *types.Phonemes, language: u32) void {
    phonemes.set(&.{types.phon_switch});
    var shift: u5 = 24;
    while (true) : (shift -= 8) {
        const b: u8 = @truncate(language >> shift);
        if (b != 0) phonemes.appendByte(b);
        if (shift == 0) break;
    }
}

/// The length of the UTF-8 character which starts with byte `c`.
fn utf8Nbytes(c: u8) usize {
    if (c < 0x80) return 1;
    if (c < 0xe0) return 2;
    if (c < 0xf0) return 3;
    return 4;
}

inline fn bit(n: anytype) u32 {
    return @as(u32, 1) << @intCast(n);
}

/// Transpose the alphabet (e.g. Latin letters into 1..N codes) and compress to
/// 6 bits per character, as used by the compiled *_list.  `text` is modified
/// in place when every character could be transposed.
/// Returns number of bytes, bit 6: 1=used compression.
pub fn transposeAlphabet(tr: *Translator, text: []u8) usize {
    const offset: i32 = tr.transpose_min - 1;
    const min = tr.transpose_min;
    const max = tr.transpose_max;
    // the pairs' codes start after the single letters'
    const pairs_start: usize = @intCast(max - min + 2);
    var p: usize = 0;
    var all_alpha = true;
    var buf: [types.max_word_bytes + 1]u8 = @splat(0);
    var bufix: usize = 0;
    var c: u21 = 0;
    while (true) {
        p += chars.utf8In(&c, text[p..]);
        if (c != 0) {
            if (c >= min and c <= max) {
                if (tr.transpose_map) |map| {
                    const m = map[@intCast(c - min)];
                    if (m > 0) {
                        buf[bufix] = m;
                        bufix += 1;
                    } else {
                        all_alpha = false;
                        break;
                    }
                } else {
                    buf[bufix] = @intCast(c - offset);
                    bufix += 1;
                }
            } else {
                all_alpha = false;
                break;
            }
        }
        if (!(c != 0 and bufix < types.max_word_bytes)) break;
    }
    buf[bufix] = 0;

    if (all_alpha) {
        // compress to 6 bits per character
        var acc: u32 = 0;
        var bits: u5 = 0;
        var i: usize = 0;
        var o: usize = 0;
        while (buf[i] != 0) : (i += 1) {
            var code: u8 = buf[i];
            if (tr.frequent_pairs) |pairs| {
                // a pair of letters with a code of its own (after the single
                // letters' codes)
                const pair = @as(u16, code) + (@as(u16, buf[i + 1]) << 8);
                for (pairs, 0..) |entry, ix| {
                    if (pair < entry) break;
                    if (pair == entry) {
                        code = @intCast(ix + pairs_start);
                        i += 1;
                        break;
                    }
                }
            }
            acc = (acc << 6) +% (code & 0x3f);
            bits += 6;
            if (bits >= 8) {
                bits -= 8;
                text[o] = @truncate(acc >> bits);
                o += 1;
            }
        }
        if (bits > 0) {
            text[o] = @truncate(acc << (8 - bits));
            o += 1;
        }
        // the bytes of the original word after the packed ones are left in
        // place, and the hash includes them
        return o | 0x40;
    }
    return std.mem.indexOfScalar(u8, text, 0).?;
}

/// Find `word_in` in the word list: its phonemes in `phonetic` and its
/// flags in `flags`.  `word2` is the text after the word, for entries of
/// several words, and `end_flags` say whether a suffix or prefix has been
/// removed.  Returns the end of the matched text, or null.
fn lookupDict2(tr: *Translator, word_in: []const u8, word2: Cursor, phonetic: *types.Phonemes, flags: *types.DictFlags, end_flags: types.LookupFlags, wtab: ?[]const types.Word, wtab_remaining: usize) ?Cursor {
    var condition_failed = false;
    var wflags: types.WordFlags = .{};

    if (wtab) |w| wflags = w[0].flags;

    const lookup_symbol = flags.conds.lookup_symbol;
    const word = word_in[0..@min(word_in.len, types.max_word_bytes)];
    var word_buf: [types.max_word_bytes + 1]u8 = @splat(0);
    var wlen = word.len;
    var key: []const u8 = word;
    if (tr.transpose_min > 0) {
        @memcpy(word_buf[0..word.len], word);
        wlen = transposeAlphabet(tr, &word_buf);
        key = &word_buf;
    }

    // (the hash includes any bytes left after packed ones, up to a 0)
    const hash = hashDictionary(std.mem.sliceTo(key, 0));
    const d = tr.data;
    var p = tr.dict_hashtab[hash];

    // Find the first entry in the list for this hash value which matches.
    // This corresponds to the last matching entry in the *_list file.
    while (d[p] != 0) {
        const next = p + d[p];

        if ((d[p + 1] & 0x7f) != wlen or !std.mem.eql(u8, key[0 .. wlen & 0x3f], d[p + 2 ..][0 .. wlen & 0x3f])) {
            // bit 6 of wlen indicates whether the word has been compressed; so we need to match on this also.
            p = next;
            continue;
        }

        // found matching entry. Decode the phonetic string
        var word_end = word2;

        var dictionary_flags: types.DictAttributes = .{};
        var dictionary_flags2: types.DictConditions = .{};
        const no_phonemes = (d[p + 1] & 0x80) != 0;

        p += (d[p + 1] & 0x3f) + 2;

        var phoneme_len: usize = 0;
        if (no_phonemes) {
            phonetic.clear();
        } else {
            const ph = std.mem.sliceTo(d[p..], 0);
            phonetic.set(ph[0..@min(ph.len, types.max_phoneme_bytes - 1)]);
            phoneme_len = ph.len;
            p += phoneme_len + 1;
        }

        while (p < next) {
            // examine the flags which follow the phoneme string
            const flag = d[p];
            p += 1;
            const dc: u32 = @bitCast(tr.dict_condition);
            if (flag >= 100) {
                // conditional rule
                if (flag >= 132) {
                    // fail if this condition is set
                    if ((dc & bit(flag - 132)) != 0) condition_failed = true;
                } else {
                    // allow only if this condition is set
                    if ((dc & bit(flag - 100)) == 0) condition_failed = true;
                }
            } else if (flag > 80) {
                // flags 81 to 90  match more than one word
                // This comes after the other flags
                const n_chars = next - p;
                const skipwords: usize = flag - 80;

                // don't use the contraction if any of the words are emphasized
                //  or has an embedded command, such as MARK
                if (wtab) |w| {
                    if (wtab_remaining > skipwords) {
                        var ix: usize = 0;
                        while (ix <= skipwords and w[ix].length != 0) : (ix += 1) {
                            if (w[ix].flags.isEmphasized()) condition_failed = true;
                        }
                    }
                }

                if (!std.mem.eql(u8, word2.rest()[0..@min(n_chars, word2.rest().len)], d[p..next])) condition_failed = true;

                if (condition_failed) {
                    p = next;
                    break;
                }

                dictionary_flags.skipwords = true;
                tr.shared.dictionary_skipwords = skipwords;
                p = next;
                word_end = word2.plus(n_chars);
            } else if (flag > 64) {
                // stressed syllable information, put in bits 0-3
                dictionary_flags.stress = @truncate(flag);
                if ((flag & 0xc) == 0xc) dictionary_flags.stress_end = true;
            } else if (flag >= 32) {
                dictionary_flags2 = @bitCast(dictionary_flags2.bits() | bit(flag - 32));
            } else {
                dictionary_flags = @bitCast(dictionary_flags.bits() | bit(flag));
            }
        }

        if (condition_failed) {
            condition_failed = false;
            continue;
        }

        if (!end_flags.suffix_removed) {
            // no suffix has been removed
            if (dictionary_flags2.stem) continue; // this word must have a suffix
        }

        if (end_flags.prefix and dictionary_flags2.any(types.DictConditions{ .only = true, .only_s = true }))
            continue; // $only or $onlys, don't match if a prefix has been removed

        if (end_flags.suffix_removed) {
            // a suffix was removed from the word
            if (dictionary_flags2.only) continue; // no match if any suffix

            if (dictionary_flags2.only_s and !end_flags.suffix_s) {
                // only a 's' suffix allowed, but the suffix wasn't 's'
                continue;
            }
        }

        if (dictionary_flags2.capital) {
            if (!wflags.first_upper) continue;
        }
        if (dictionary_flags2.allcaps) {
            if (!wflags.all_upper) continue;
        }
        if (dictionary_flags.needs_dot) {
            if (!wflags.has_dot) continue;
        }

        if (dictionary_flags2.atend and !lookup_symbol) {
            if (tr.beforeClauseEnd(word_end)) {
                // only use this pronunciation if it's the last word of the clause, or called from lookup()
                continue;
            }
        }

        if (dictionary_flags2.atstart and !wflags.first_word) {
            // only use this pronunciation if it's the first word of a clause
            continue;
        }

        if (dictionary_flags2.sentence and !tr.clause_terminator.sentence) {
            // only if this clause is a sentence , i.e. terminator is {. ? !} not {, : :}
            continue;
        }

        if (dictionary_flags2.verb) {
            // this is a verb-form pronunciation
            if (tr.expect_verb != 0 or (tr.expect_verb_s != 0 and end_flags.suffix_s)) {
                // OK, we are expecting a verb
                if (tr.translator_name == langCode('e', 'n') and tr.prev_dict_flags.attrs.alt7 and end_flags.suffix_s) {
                    // lang=en, don't use verb form after 'to' if the word has 's' suffix
                    continue;
                }
            } else {
                // don't use the 'verb' pronunciation unless we are expecting a verb
                continue;
            }
        }
        if (dictionary_flags2.past) {
            if (tr.expect_past == 0) {
                // don't use the 'past' pronunciation unless we are expecting past tense
                continue;
            }
        }
        if (dictionary_flags2.noun) {
            if (tr.expect_noun == 0 or end_flags.verb) {
                // don't use the 'noun' pronunciation unless we are expecting a noun
                continue;
            }
        }
        if (dictionary_flags2.native and tr != tr.shared.main) {
            continue; // don't use if we've switched translators
        }
        if (dictionary_flags.alt2) {
            // language specific
            if (tr.translator_name == langCode('h', 'u') and !tr.prev_dict_flags.attrs.alt1) continue;
        }

        flags.attrs = dictionary_flags.with(.{ .found_attributes = true });
        flags.conds = dictionary_flags2;

        if (phoneme_len == 0) {
            return null; // no phoneme translation found here, only flags. So use rules
        }

        flags.attrs.found = true; // this flag indicates word was found in dictionary

        var c: u21 = 0;
        const ix = chars.utf8In(&c, word);
        if (ix >= word.len and !chars.isAlpha(c)) flags.attrs.max3 = true;
        return word_end;
    }
    return null;
}

/// Lookup a specified word in the word dictionary.
/// Returns phonetic data in 'phonetic' and bits in 'flags'
///
/// end_flags:  indicates if a suffix has been removed
pub fn lookupDictList(tr: *Translator, wordptr: *Cursor, ph_out: *types.Phonemes, flags: *types.DictFlags, end_flags: types.LookupFlags, wtab: ?[]const types.Word, wtab_remaining: usize) bool {
    var length: usize = 0;
    var word: [types.max_word_bytes]u8 = @splat(0);
    var word1 = wordptr.*;
    var word2 = word1;

    while (word2.get() != 0 and word2.peek(utf8Nbytes(word2.get())) == ' ' and word2.peek(utf8Nbytes(word2.get()) + 1) == '.') {
        // look for an abbreviation of the form a.b.c
        // try removing the spaces between the dots and looking for a match
        const nbytes = utf8Nbytes(word2.get());
        if (nbytes + 1 > word.len - length) {
            // Too long abbreviation, leave as it is
            length = 0;
            break;
        }
        @memcpy(word[length..][0..nbytes], word2.rest()[0..nbytes]);
        length += nbytes;
        word[length] = '.';
        length += 1;
        word2.pos += nbytes + 3;
    }
    if (length > 0) {
        // found an abbreviation containing dots
        var nbytes: usize = 0;
        while (word2.peek(nbytes) != 0 and word2.peek(nbytes) != ' ') nbytes += 1;
        if (length + nbytes + 1 <= word.len) {
            @memcpy(word[length..][0..nbytes], word2.rest()[0..nbytes]);
            const found = lookupDict2(tr, word[0 .. length + nbytes], word2, ph_out, flags, end_flags, wtab, wtab_remaining);
            if (found != null) {
                // set the skip words flag
                flags.attrs.skipwords = true;
                tr.shared.dictionary_skipwords = length;
                return true;
            }
        }
    }

    length = 0;
    while (length < types.max_word_bytes - 1) : (length += 1) {
        const c = word1.get();
        word1.pos += 1;
        if (c == 0 or c == ' ') break;

        if (c == '.' and length > 0 and chars.isDigit09(word[length - 1])) break; // needed for lang=hu, eg. "december 2.-ig"

        word[length] = c;
    }
    var found = lookupDict2(tr, word[0..length], word1, ph_out, flags, end_flags, wtab, wtab_remaining);

    if (flags.attrs.max3) {
        const repeat = std.mem.sliceTo(&tr.phonemes_repeat, 0);
        if (std.mem.eql(u8, ph_out.items(), repeat)) {
            tr.phonemes_repeat_count += 1;
            if (tr.phonemes_repeat_count > 3) ph_out.clear();
        } else {
            const s = ph_out.items();
            const n = @min(s.len, tr.phonemes_repeat.len - 1);
            @memcpy(tr.phonemes_repeat[0..n], s[0..n]);
            tr.phonemes_repeat[n] = 0;
            tr.phonemes_repeat_count = 1;
        }
    } else tr.phonemes_repeat_count = 0;

    if (found == null and flags.conds.accent) {
        var letter: u21 = 0;
        const w2: usize = if (word[0] == '_') 1 else 0;
        const len = chars.utf8In(&letter, word[w2..]);
        numbers.lookupAccentedLetter(tr, letter, ph_out);
        found = .{ .buf = &word, .pos = w2 + len };
    }

    if (found == null and length >= 2) {
        ph_out.clear();

        // try modifications to find a recognised word
        if (end_flags.e_added and word[length - 1] == 'e') {
            // try removing an 'e' which has been added by removeEnding
            found = lookupDict2(tr, word[0 .. length - 1], word1, ph_out, flags, end_flags, wtab, wtab_remaining);
        } else if (end_flags.doubled and word[length - 1] == word[length - 2]) {
            // try removing a double letter
            found = lookupDict2(tr, word[0 .. length - 1], word1, ph_out, flags, end_flags, wtab, wtab_remaining);
        }
    }

    if (found) |fnd| {
        // if textmode is the default, then words which have phonemes are marked.
        if (tr.langopts.textmode) flags.attrs.textmode = !flags.attrs.textmode;

        if (flags.attrs.textmode) {
            // the word translates to replacement text, not to phonemes

            if (end_flags.allow_textmode) {
                // only use replacement text if this is the original word, not if a prefix or suffix has been removed
                tr.shared.dictionary.word_replacement[0] = 0;
                tr.shared.dictionary.word_replacement[1] = ' ';
                const s = ph_out.items();
                const n = @min(s.len, tr.shared.dictionary.word_replacement.len - 4);
                @memcpy(tr.shared.dictionary.word_replacement[2..][0..n], s[0..n]);
                tr.shared.dictionary.word_replacement[2 + n] = ' ';
                tr.shared.dictionary.word_replacement[3 + n] = 0; // replacement word, preceded by zerochar and space

                wordptr.* = .{ .buf = &tr.shared.dictionary.word_replacement, .pos = 2 };
            }

            ph_out.clear();
            return false;
        }
        _ = fnd;
        return true;
    }

    ph_out.clear();
    return false;
}

/// Look up `key` (such as "_cap") in the dictionary: its phonemes in
/// `ph_out` and its attributes, or null if it is not there.
pub fn lookup(tr: *Translator, key: []const u8, ph_out: *types.Phonemes) ?types.DictAttributes {
    // the word, terminated as lookupDictList expects
    var word_buf: [types.max_word_bytes + 2]u8 = @splat(0);
    const n = @min(key.len, word_buf.len - 2);
    @memcpy(word_buf[0..n], key[0..n]);
    var attrs: types.DictAttributes = .{};
    var flags: types.DictFlags = .{ .conds = .{ .lookup_symbol = true } };
    var word1: Cursor = .{ .buf = &word_buf };

    if (lookupDictList(tr, &word1, ph_out, &flags, .{ .allow_textmode = true }, null, 0)) attrs = flags.attrs;

    if (flags.attrs.textmode) {
        const say_as = tr.shared.option_sayas;
        tr.shared.option_sayas = 0; // don't speak replacement word as letter names
        // translateRoman looks two bytes before the text and the letter
        // groups look for a 0 before it, so pad the start of the text
        var text: [80]u8 = @splat(0);
        text[1] = ' ';
        text[2] = ' ';
        const s = word1.string();
        const n_text = @min(s.len, text.len - 4);
        @memcpy(text[3..][0..n_text], s[0..n_text]);
        attrs = clause.translateWord(tr, .{ .buf = &text, .pos = 3 }, null, null);
        ph_out.set(tr.shared.word_phonemes.items());
        tr.shared.option_sayas = say_as;
    }
    return if (attrs.bits() != 0) attrs else null;
}

fn lookupFlags(tr: *Translator, word: Cursor, flags_out: *types.DictFlags) types.DictAttributes {
    var buf: types.Phonemes = .{};
    var flags: types.DictFlags = .{};
    var word1 = word;

    _ = lookupDictList(tr, &word1, &buf, &flags, .{}, null, 0);
    flags_out.* = flags;
    return flags.attrs;
}

const add_e_exceptions = [_][]const u8{"ion"};
const add_e_additions = [_][]const u8{ "c", "rs", "ir", "ur", "ath", "ns", "u", "spong", "rang", "larg" };

/// Removes a standard suffix from a word, once it has been indicated by the dictionary rules.
/// end_type: bits 0-6  number of letters
///           bits 8-14  suffix flags
///
/// word_copy: make a copy of the original word
/// This routine is language specific.  In English it deals with reversing y->i and e-dropping
/// that were done when the suffix was added to the original word.
pub fn removeEnding(tr: *Translator, word: Cursor, end_type: types.Suffix, word_copy: ?[]u8) types.LookupFlags {
    var word_end = word;
    var ending: [50]u8 = @splat(0);

    while (word_end.get() != ' ') : (word_end.pos += 1) {
        // replace discarded 'e's
        if (word_end.get() == types.replaced_e) word_end.set(0, 'e');
    }
    var i: usize = word_end.pos - word.pos;
    if (i >= types.max_word_bytes) i = types.max_word_bytes - 1;

    if (word_copy) |wc| {
        @memcpy(wc[0..i], word.rest()[0..i]);
        wc[i] = 0;
    }

    // look for multibyte characters to increase the number of bytes to remove
    var len_ending: usize = end_type.length & 0x3f; // num.of characters of the suffix
    {
        var k: usize = len_ending;
        while (k > 0) : (k -= 1) {
            word_end.pos -= 1;
            while (word_end.pos >= word.pos and (word_end.get() & 0xc0) == 0x80) {
                word_end.pos -= 1; // for multibyte characters
                len_ending += 1;
            }
        }
    }

    // remove bytes from the end of the word and replace them by spaces
    i = 0;
    while (i < len_ending and i < ending.len - 1) : (i += 1) {
        ending[i] = word_end.peek(i);
        word_end.set(@intCast(i), ' ');
    }
    ending[i] = 0;
    word_end.pos -= 1; // now at the last character of the stem

    var end_flags = types.LookupFlags.afterSuffix(end_type);

    // add an 'e' to the stem if appropriate,
    // if  stem ends in vowel+consonant
    // or  stem ends in 'c'  (add 'e' to soften it)

    if (end_type.i) {
        if (word_end.get() == 'i') word_end.set(0, 'y');
    }

    if (end_type.e) {
        if (tr.translator_name == langCode('n', 'l')) {
            const last = word_end.get();
            const before = word_end.at(-1);
            if (last < 0x80 and before < 0x80 and isVowel(tr, before) and isLetter(tr, last, types.lettergp_c) and !isVowel(tr, word_end.at(-2))) {
                // double the vowel before the (ASCII) final consonant
                word_end.set(1, last);
                word_end.set(0, before);
                word_end.set(2, ' ');
            }
        } else if (tr.translator_name == langCode('e', 'n')) {
            // add 'e' to end of stem
            if (isLetter(tr, word_end.at(-1), types.lettergp_vowel2) and isLetter(tr, word_end.get(), 1)) {
                // vowel(incl.'y') + hard.consonant
                var excepted = false;
                for (add_e_exceptions) |p| {
                    const len = p.len;
                    if (word_end.pos + 1 >= word.pos + len and std.mem.eql(u8, p, word_end.buf[word_end.pos + 1 - len ..][0..len])) {
                        excepted = true;
                        break;
                    }
                }
                if (!excepted) end_flags.e_added = true; // no exception found
            } else {
                for (add_e_additions) |p| {
                    const len = p.len;
                    if (word_end.pos + 1 >= word.pos + len and std.mem.eql(u8, p, word_end.buf[word_end.pos + 1 - len ..][0..len])) {
                        end_flags.e_added = true;
                        break;
                    }
                }
            }
        } else if (tr.langopts.suffix_add_e != 0) end_flags.e_added = true;

        if (end_flags.e_added) {
            _ = chars.utf8Out(@intCast(tr.langopts.suffix_add_e), word_end.rest()[1..]);
        }
    }

    if (end_type.verb and tr.expect_verb == 0) {
        tr.expect_verb = 1; // this suffix indicates the verb pronunciation
    }

    const ending_s = std.mem.sliceTo(&ending, 0);
    if (std.mem.eql(u8, ending_s, "s") or std.mem.eql(u8, ending_s, "es")) end_flags.suffix_s = true;

    if (ending[0] == '\'') end_flags.suffix_removed = false; // don't consider 's as an added suffix

    return end_flags;
}
