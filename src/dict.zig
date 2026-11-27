// Ported from eSpeak NG (dictionary.c: dictionary loading, phoneme string
// encode/decode, letter groups, word stress, rule matching and lookup).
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

//! Runtime part of dictionary.c.  Pointers into the compiled dictionary are
//! many-item pointers into the embedded `en_dict` bytes (`Translator.data`).

const std = @import("std");
const defs = @import("translate_defs.zig");
const st = @import("translate_state.zig");
const util = @import("translate_util.zig");
const phon = @import("phonemes.zig");

const Translator = st.Translator;
const PhonemeTab = phon.PhonemeTab;
const CP = util.CP;
const L = defs.L;


// accented characters which indicate (in some languages) the start of a separate syllable
pub const diereses_list = [7]u16{ 0xe4, 0xeb, 0xef, 0xf6, 0xfc, 0xff, 0 };

// convert characters to an approximate 7 bit ascii equivalent
// used for checking for vowels (up to 0x259=schwa)
pub const N_REMOVE_ACCENT = 0x25e;
const remove_accent = [N_REMOVE_ACCENT - 0xc0]u8{
    'a', 'a', 'a', 'a', 'a', 'a', 'a', 'c', 'e', 'e', 'e', 'e', 'i', 'i', 'i', 'i', // 0c0
    'd', 'n', 'o', 'o', 'o', 'o', 'o', 0,   'o', 'u', 'u', 'u', 'u', 'y', 't', 's', // 0d0
    'a', 'a', 'a', 'a', 'a', 'a', 'a', 'c', 'e', 'e', 'e', 'e', 'i', 'i', 'i', 'i', // 0e0
    'd', 'n', 'o', 'o', 'o', 'o', 'o', 0,   'o', 'u', 'u', 'u', 'u', 'y', 't', 'y', // 0f0
    'a', 'a', 'a', 'a', 'a', 'a', 'c', 'c', 'c', 'c', 'c', 'c', 'c', 'c', 'd', 'd', // 100
    'd', 'd', 'e', 'e', 'e', 'e', 'e', 'e', 'e', 'e', 'e', 'e', 'g', 'g', 'g', 'g', // 110
    'g', 'g', 'g', 'g', 'h', 'h', 'h', 'h', 'i', 'i', 'i', 'i', 'i', 'i', 'i', 'i', // 120
    'i', 'i', 'i', 'i', 'j', 'j', 'k', 'k', 'k', 'l', 'l', 'l', 'l', 'l', 'l', 'l', // 130
    'l', 'l', 'l', 'n', 'n', 'n', 'n', 'n', 'n', 'n', 'n', 'n', 'o', 'o', 'o', 'o', // 140
    'o', 'o', 'o', 'o', 'r', 'r', 'r', 'r', 'r', 'r', 's', 's', 's', 's', 's', 's', // 150
    's', 's', 't', 't', 't', 't', 't', 't', 'u', 'u', 'u', 'u', 'u', 'u', 'u', 'u', // 160
    'u', 'u', 'u', 'u', 'w', 'w', 'y', 'y', 'y', 'z', 'z', 'z', 'z', 'z', 'z', 's', // 170
    'b', 'b', 'b', 'b', 0,   0,   'o', 'c', 'c', 'd', 'd', 'd', 'd', 'd', 'e', 'e', // 180
    'e', 'f', 'f', 'g', 'g', 'h', 'i', 'i', 'k', 'k', 'l', 'l', 'm', 'n', 'n', 'o', // 190
    'o', 'o', 'o', 'o', 'p', 'p', 'y', 0,   0,   's', 's', 't', 't', 't', 't', 'u', // 1a0
    'u', 'u', 'v', 'y', 'y', 'z', 'z', 'z', 'z', 'z', 'z', 'z', 0,   0,   0,   'w', // 1b0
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

pub fn phtab(code: usize) ?*const PhonemeTab {
    if (code >= phon.N_PHONEME_TAB) return null;
    return phon.phoneme_tab[code];
}

/// phoneme table entry which must exist
fn pt(code: usize) *const PhonemeTab {
    return phon.phoneme_tab[code].?;
}

fn n_phoneme_tab() usize {
    return phon.n_phoneme_tab;
}

// ---------------------------------------------------------------------------
// loading

fn rd32(b: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, b[off..][0..4], .little);
}

/// Called after dictionary 1 is loaded, to set up table of entry points for translation rule chains
/// for single-letters and two-letter combinations.
fn InitGroups(tr: *Translator, data: []const u8, rules_off: usize) bool {
    const end = data.len;
    tr.n_groups2 = 0;
    for (0..256) |ix| {
        tr.groups1[ix] = null;
        tr.groups2_count[ix] = 0;
        tr.groups2_start[ix] = 255; // indicates "not set"
    }
    @memset(&tr.letterGroups, null);
    @memset(&tr.groups3, null);

    var p: usize = rules_off;
    // If there are no rules in the dictionary, compile_dictrules will not
    // write a RULE_GROUP_START (written in the for loop), but will write
    // a RULE_GROUP_END.
    if (p < end and data[p] != defs.RULE_GROUP_END) {
        while (p < end and data[p] != 0) {
            if (data[p] != defs.RULE_GROUP_START) {
                std.debug.print("Bad rules data in 'en_dict' at 0x{x}\n", .{p - rules_off});
                return false;
            }
            p += 1;
            if (p + 2 > end) return false;

            if (data[p] == defs.RULE_REPLACEMENTS) {
                p = (p + 4) & ~@as(usize, 3); // advance to next word boundary
                if (p + 4 > end) return false;
                tr.langopts.replace_chars = data.ptr + p;
                while (p + 4 <= end and !(data[p] == 0 and data[p + 1] == 0 and data[p + 2] == 0 and data[p + 3] == 0)) {
                    p += 1;
                }
                while (p < end and data[p] != defs.RULE_GROUP_END) p += 1;
                p += 1;
                continue;
            }

            if (data[p] == defs.RULE_LETTERGP2) {
                var ix: i32 = @as(i32, data[p + 1]) - 'A';
                if (ix < 0) ix += 256;
                p += 2;
                if (ix >= 0 and ix < defs.N_LETTER_GROUPS) tr.letterGroups[@intCast(ix)] = data.ptr + p;
            } else {
                const p_end = std.mem.indexOfScalarPos(u8, data, p, 0) orelse return false;
                const len = p_end - p;
                const p_name = p;
                const c = data[p_name];
                const c2: u8 = if (len > 0) data[p_name + 1] else 0;

                p += len + 1;
                if (len == 1) {
                    tr.groups1[c] = data.ptr + p;
                } else if (len == 0) {
                    tr.groups1[0] = data.ptr + p;
                } else if (c == 1) {
                    // index by offset from letter base
                    if (c2 < 1 or c2 > tr.groups3.len) return false;
                    tr.groups3[c2 - 1] = data.ptr + p;
                } else {
                    if (tr.n_groups2 >= defs.N_RULE_GROUP2) return false;
                    if (tr.groups2_start[c] == 255) tr.groups2_start[c] = @intCast(tr.n_groups2);
                    tr.groups2_count[c] += 1;
                    const n: usize = @intCast(tr.n_groups2);
                    tr.groups2[n] = data.ptr + p;
                    tr.groups2_name[n] = @as(u32, c) + (@as(u32, c2) << 8);
                    tr.n_groups2 += 1;
                }
            }

            // skip over all the rules in this group
            while (p < end and data[p] != defs.RULE_GROUP_END) {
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

/// Load the compiled dictionary (embedded `en_dict`) into the translator.
/// Returns 0 on success.
pub fn LoadDictionary(tr: *Translator, name: []const u8, data: []const u8) i32 {
    @memset(&tr.dictionary_name, 0);
    @memcpy(tr.dictionary_name[0..name.len], name);
    tr.data = data;
    @memset(&tr.dict_hashtab, null);
    tr.langopts.replace_chars = null;

    // bytes 0-3:  number of hash table entries
    // bytes 4-7:  offset to rules data
    if (data.len <= defs.N_HASH_DICT + 8) return 2;
    const length = rd32(data, 4);
    if (rd32(data, 0) != defs.N_HASH_DICT or length == 0 or length > 0x8000000 or length >= data.len) return 2;
    tr.data_dictlist = data.ptr;
    tr.data_dictrules = data.ptr + length;

    // set up indices into data_dictrules
    if (!InitGroups(tr, data, length)) return 2;

    // set up hash table for data_dictlist
    var p: usize = 8;
    for (0..defs.N_HASH_DICT) |hash| {
        tr.dict_hashtab[hash] = data.ptr + p;
        while (p < data.len and data[p] != 0) p += data[p];
        if (p >= data.len) return 2;
        p += 1; // skip over the zero which terminates the list for this hash value
    }
    return 0;
}

/// Generate a hash code from the specified string
/// This is used to access the dictionary_2 word-lookup dictionary
pub fn HashDictionary(string: CP) i32 {
    var chars: i32 = 0;
    var hash: i32 = 0;
    var i: usize = 0;
    while (string[i] != 0) : (i += 1) {
        hash = hash * 8 + @as(i32, string[i]);
        hash = (hash & 0x3ff) ^ (hash >> 8); // exclusive or
        chars += 1;
    }
    return (hash + chars) & 0x3ff; // a 10 bit hash code
}

// ---------------------------------------------------------------------------
// phoneme strings

/// Translate a phoneme string from ascii mnemonics to internal phoneme numbers,
/// from 'p' up to next blank.  Returns advanced 'p'.
/// outptr contains encoded phonemes, unrecognized phoneme stops the encoding.
pub fn EncodePhonemes(p_in: CP, outptr_in: [*]u8, bad_phoneme: ?*i32) CP {
    var p = p_in;
    var outptr = outptr_in;
    if (bad_phoneme) |b| b.* = 0;

    // skip initial blanks
    while (p[0] < 0x80 and util.isSpaceAscii(p[0])) p += 1;

    while (p[0] != 0 and !util.isSpaceAscii(p[0])) {
        var c = p[0];
        if (c == '|' and p[1] != '|') {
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
        while (ix < n_phoneme_tab()) : (ix += 1) {
            const ph = phtab(ix) orelse continue;
            if (ph.type == defs.phINVALID) continue; // this phoneme is not defined for this language

            var count: u5 = 0;
            const mnemonic_word = ph.mnemonic;
            while (p[count] > ' ' and count < 4 and p[count] == ((mnemonic_word >> (count * 8)) & 0xff)) count += 1;

            if (count > max and (count == 4 or ((mnemonic_word >> (count * 8)) & 0xff) == 0)) {
                max = count;
                max_ph = ph.code;
            }
        }

        if (max_ph == 0) {
            // not recognised: skip this character (which may be a
            // multi-byte UTF-8 sequence) and keep encoding the rest
            var bad_c: i32 = 0;
            p += util.utf8_in(&bad_c, p);
            if (bad_phoneme) |b| b.* = bad_c;
            continue;
        }

        if (max <= 0) max = 1;
        p += @as(usize, @intCast(max));
        outptr[0] = max_ph;
        outptr += 1;

        if (max_ph == defs.phonSWITCH) {
            // Switch Language: this phoneme is followed by a text string
            const p_lang = outptr;
            while (!util.isSpaceAscii(p[0]) and p[0] != 0) {
                outptr[0] = std.ascii.toLower(p[0]);
                outptr += 1;
                p += 1;
            }
            outptr[0] = 0;
            if (p[0] == 0) {
                if (std.mem.eql(u8, std.mem.sliceTo(p_lang[0..64], 0), "en")) {
                    p_lang[0] = 0; // don't need the default voice, it's assumed by default
                    return p;
                }
            } else {
                outptr[0] = '|'; // more phonemes follow, terminate language string with separator
                outptr += 1;
            }
        }
    }
    // terminate the encoded string
    outptr[0] = 0;
    return p;
}

/// Translate from internal phoneme codes into phoneme mnemonics
pub fn DecodePhonemes(inptr_in: CP, out: []u8) void {
    var inptr = inptr_in;
    if (out.len == 0) return;
    var pos: usize = 0;
    const stress_chars = "==,,'*  ";
    while (inptr[0] != 0) {
        const phcode = inptr[0];
        inptr += 1;
        if (phcode == 255) continue; // indicates unrecognised phoneme
        const ph = phtab(phcode) orelse continue;

        if (ph.type == defs.phSTRESS and ph.std_length <= 4 and ph.program == 0) {
            if (ph.std_length > 1) DecodePut(out, &pos, stress_chars[ph.std_length]);
        } else {
            var mnem = ph.mnemonic;
            while ((mnem & 0xff) != 0) {
                DecodePut(out, &pos, @intCast(mnem & 0xff));
                mnem >>= 8;
            }
            if (phcode == defs.phonSWITCH) {
                while (util.isAlphaAscii(inptr[0])) {
                    DecodePut(out, &pos, inptr[0]);
                    inptr += 1;
                }
            }
        }
    }
    out[pos] = 0;
}

fn DecodePut(out: []u8, pos: *usize, c: u8) void {
    if (pos.* + 1 < out.len) {
        out[pos.*] = c;
        pos.* += 1;
    }
}

/// Write the mnemonic of a phoneme (non-IPA) to `out` at `*pos`.
/// (WritePhMnemonic with use_ipa = 0.)
pub fn WritePhMnemonic(out: []u8, pos: *usize, ph: *const PhonemeTab, plist: ?*const defs.PhonemeList) void {
    if (ph.code == defs.phonEND_WORD) return; // ignore
    if (ph.code == defs.phonSWITCH) {
        // the tone_ph field contains a phoneme table number
        const name = std.mem.sliceTo(&phon.phoneme_tab_list[plist.?.tone_ph].name, 0);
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
pub fn GetTranslatedPhonemeString(list: []const defs.PhonemeList, out: []u8) usize {
    const stress_chars = "==,,''";
    var phon_out_ix: usize = 0;
    if (list.len < 3) return 0;
    var ix: usize = 1;
    while (ix < list.len - 2) : (ix += 1) {
        const plist = &list[ix];
        const ph = plist.ph.?;
        var buf: [64]u8 = undefined;
        var n: usize = 0;

        if ((plist.newword & defs.PHLIST_START_OF_WORD) != 0 and (plist.newword & (defs.PHLIST_START_OF_SENTENCE | defs.PHLIST_START_OF_CLAUSE)) == 0) {
            buf[n] = ' ';
            n += 1;
        }

        if ((plist.synthflags & defs.SFLAG_SYLLABLE) != 0) {
            var stress = plist.stresslevel;
            if (stress > 1) {
                if (stress > defs.STRESS_IS_PRIORITY) stress = defs.STRESS_IS_PRIORITY;
                buf[n] = stress_chars[stress];
                n += 1;
            }
        }

        WritePhMnemonic(&buf, &n, ph, plist);

        if (ph.code != defs.phonSWITCH) {
            if ((plist.synthflags & defs.SFLAG_LENGTHEN) != 0) WritePhMnemonic(&buf, &n, phtab(defs.phonLENGTHEN).?, plist);
            if ((plist.synthflags & defs.SFLAG_SYLLABLE) != 0 and plist.type != defs.phVOWEL) {
                // syllablic consonant
                WritePhMnemonic(&buf, &n, phtab(defs.phonSYLLABIC).?, plist);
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

fn LetterGroupNo(rule: CP) i32 {
    var groupNo: i32 = @as(i32, @as(i8, @bitCast(rule[0]))) - 'A';
    if (groupNo < 0) groupNo += 256;
    return groupNo;
}

/// Match the word against a list of utf-8 strings.
/// returns length of matching letter group or -1
/// pre==1 — pre-rule, pre==0 — post-rule
fn IsLetterGroup(tr: *Translator, word: CP, group: i32, pre: bool) i32 {
    var p: CP = tr.letterGroups[@intCast(group)] orelse return -1;
    var len: i32 = 0;

    while (p[0] != defs.RULE_GROUP_END) {
        // If '~' (no character) is allowed in group, return 0.
        if (p[0] == '~') return 0;

        var w: CP = word;
        var skip = false;
        if (pre) {
            len = @intCast(util.strlen(p));
            w = word;
            if (w[0] == 0) {
                skip = true;
            } else {
                var i: i32 = 0;
                while (i < len - 1) : (i += 1) {
                    w -= 1;
                    if (w[0] == 0) {
                        // Not found, skip the rest of this group.
                        skip = true;
                        break;
                    }
                }
            }
        }

        if (!skip) {
            //  Check current group
            while (p[0] == w[0] and w[0] != 0) {
                w += 1;
                p += 1;
            }
            if (p[0] == 0) { // Matched the current group.
                if (pre) return len;
                return @intCast(@intFromPtr(w) - @intFromPtr(word));
            }
        }

        // No match, so skip the rest of this group.
        while (true) {
            const c = p[0];
            p += 1;
            if (c == 0) break;
        }
    }
    // Not found
    return -1;
}

fn IsLetter(tr: *Translator, letter_in: i32, group: i32) bool {
    var letter = letter_in;
    if (group > 7) return false;

    if (tr.letter_bits_offset > 0) {
        const letter2 = letter - tr.letter_bits_offset;
        if (letter2 > 0 and letter2 < 0x100) letter = letter2 else return false;
    } else if (letter >= 0xc0 and letter < N_REMOVE_ACCENT) {
        return (tr.letter_bits[remove_accent[@intCast(letter - 0xc0)]] & (@as(u32, 1) << @intCast(group))) != 0;
    }

    if (letter >= 0 and letter < 0x100) return (tr.letter_bits[@intCast(letter)] & (@as(u32, 1) << @intCast(group))) != 0;
    return false;
}

pub fn IsVowel(tr: *Translator, letter: i32) bool {
    return IsLetter(tr, letter, defs.LETTERGP_VOWEL2);
}

// ---------------------------------------------------------------------------
// stress

const NV = defs.N_WORD_PHONEMES / 2;

/// control = 1, set stress to 1 for forced unstressed vowels
pub fn GetVowelStress(tr: *Translator, phonemes_in: [*]u8, vowel_stress: *[NV]i32, vowel_count: *i32, stressed_syllable: *i32, control: i32) i32 {
    var phonemes = phonemes_in;
    var ph_out = phonemes_in;
    var count: i32 = 1;
    var max_stress: i32 = -1;
    var stress: i32 = -1;
    var primary_posn: i32 = 0;

    vowel_stress[0] = defs.STRESS_IS_UNSTRESSED;
    while (phonemes[0] != 0 and count < (defs.N_WORD_PHONEMES / 2) - 1) {
        const phcode = phonemes[0];
        phonemes += 1;
        const ph = phtab(phcode) orelse continue;

        if (ph.type == defs.phSTRESS and ph.program == 0) {
            // stress marker, use this for the following vowel
            if (phcode == defs.phonSTRESS_PREV) {
                // primary stress on preceding vowel
                var j: i32 = count - 1;
                while (j > 0 and stressed_syllable.* == 0 and vowel_stress[@intCast(j)] < defs.STRESS_IS_PRIMARY) {
                    const vs = vowel_stress[@intCast(j)];
                    if (vs != defs.STRESS_IS_DIMINISHED and vs != defs.STRESS_IS_UNSTRESSED) {
                        // don't promote a phoneme which must be unstressed
                        vowel_stress[@intCast(j)] = defs.STRESS_IS_PRIMARY;

                        if (max_stress < defs.STRESS_IS_PRIMARY) {
                            max_stress = defs.STRESS_IS_PRIMARY;
                            primary_posn = j;
                        }

                        // reduce any preceding primary stress markers
                        var ix: usize = 1;
                        while (ix < j) : (ix += 1) {
                            if (vowel_stress[ix] == defs.STRESS_IS_PRIMARY) vowel_stress[ix] = defs.STRESS_IS_SECONDARY;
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

        if (ph.type == defs.phVOWEL and (ph.phflags & defs.phNONSYLLABIC) == 0) {
            vowel_stress[@intCast(count)] = stress;
            if (stress >= defs.STRESS_IS_PRIMARY and stress >= max_stress) {
                primary_posn = count;
                max_stress = stress;
            }

            if (stress < 0 and (control & 1) != 0 and (ph.phflags & defs.phUNSTRESSED) != 0)
                vowel_stress[@intCast(count)] = defs.STRESS_IS_UNSTRESSED; // weak vowel, must be unstressed

            count += 1;
            stress = -1;
        } else if (phcode == defs.phonSYLLABIC) {
            // previous consonant phoneme is syllablic
            vowel_stress[@intCast(count)] = stress;
            if (stress < 0 and (control & 1) != 0)
                vowel_stress[@intCast(count)] = defs.STRESS_IS_UNSTRESSED; // syllabic consonant, usually unstressed
            count += 1;
        }

        ph_out[0] = phcode;
        ph_out += 1;
    }
    vowel_stress[@intCast(count)] = defs.STRESS_IS_UNSTRESSED;
    ph_out[0] = 0;

    // has the position of the primary stress been specified by $1, $2, etc?
    if (stressed_syllable.* > 0) {
        if (stressed_syllable.* >= count) stressed_syllable.* = count - 1; // the final syllable

        vowel_stress[@intCast(stressed_syllable.*)] = defs.STRESS_IS_PRIMARY;
        max_stress = defs.STRESS_IS_PRIMARY;
        primary_posn = stressed_syllable.*;
    }

    if (max_stress == defs.STRESS_IS_PRIORITY) {
        // priority stress, replaces any other primary stress marker
        var ix: usize = 1;
        while (ix < count) : (ix += 1) {
            if (vowel_stress[ix] == defs.STRESS_IS_PRIMARY) {
                if ((tr.langopts.stress_flags & defs.S_PRIORITY_STRESS) != 0)
                    vowel_stress[ix] = defs.STRESS_IS_UNSTRESSED
                else
                    vowel_stress[ix] = defs.STRESS_IS_SECONDARY;
            }

            if (vowel_stress[ix] == defs.STRESS_IS_PRIORITY) {
                vowel_stress[ix] = defs.STRESS_IS_PRIMARY;
                primary_posn = @intCast(ix);
            }
        }
        max_stress = defs.STRESS_IS_PRIMARY;
    }

    stressed_syllable.* = primary_posn;
    vowel_count.* = count;
    return max_stress;
}

pub const stress_phonemes = [7]u8{
    defs.phonSTRESS_D, defs.phonSTRESS_U, defs.phonSTRESS_2, defs.phonSTRESS_3,
    defs.phonSTRESS_P, defs.phonSTRESS_P2, defs.phonSTRESS_TONIC,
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
/// control:  bit 0   This is an individual symbol, not a word
///           bit 1   Suffix phonemes are still to be added
pub fn SetWordStress(tr: *Translator, output_in: [*]u8, dictionary_flags: ?*const u32, tonic_in: i32, control: i32) void {
    var output = output_in;
    var tonic = tonic_in;
    var dflags: u32 = 0;
    var vowel_stress: [NV]i32 = @splat(0);
    var syllable_weight: [NV]i32 = @splat(0);
    var vowel_length: [NV]i32 = @splat(0);
    var phonetic: [defs.N_WORD_PHONEMES + 4]u8 = @splat(0);

    const consonant_types = [16]u8{ 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0 };

    const stressflags = tr.langopts.stress_flags;

    if (dictionary_flags) |f| dflags = f.*;

    // copy input string into internal buffer
    var ix: usize = 0;
    while (ix < defs.N_WORD_PHONEMES) : (ix += 1) {
        phonetic[ix] = output[ix];
        if (phonetic[ix] == 0) break;
        // check for unknown phoneme codes. A code may be out of range, or it may
        // fall in a gap of the current table, in which case phoneme_tab holds NULL
        if (phonetic[ix] >= n_phoneme_tab() or phtab(phonetic[ix]) == null) phonetic[ix] = defs.phonSCHWA;
    }
    if (ix == 0) return;
    const final_ph = phonetic[ix - 1];
    const final_ph2 = phonetic[if (ix > 1) ix - 2 else ix - 1];

    const max_output = output + (defs.N_WORD_PHONEMES - 3); // check for overrun

    // any stress position marked in the xx_list dictionary ?
    var unstressed_word = false;
    var stressed_syllable: i32 = @intCast(dflags & 0x7);
    if ((dflags & 0x8) != 0) {
        // this indicates a word without a primary stress
        stressed_syllable = @intCast(dflags & 0x3);
        unstressed_word = true;
    }

    var vowel_count: i32 = 0;
    var max_stress = GetVowelStress(tr, &phonetic, &vowel_stress, &vowel_count, &stressed_syllable, 1);
    const max_stress_input = max_stress;
    if (max_stress < 0 and dictionary_flags != null) max_stress = defs.STRESS_IS_DIMINISHED;

    // heavy or light syllables
    var wix: usize = 1;
    {
        var pi: usize = 0;
        while (phonetic[pi] != 0) : (pi += 1) {
            if (pt(phonetic[pi]).type == defs.phVOWEL and (pt(phonetic[pi]).phflags & defs.phNONSYLLABIC) == 0) {
                var weight: i32 = 0;
                var lengthened = false;

                if (pt(phonetic[pi + 1]).code == defs.phonLENGTHEN) lengthened = true;

                if (lengthened or (pt(phonetic[pi]).phflags & defs.phLONG) != 0) {
                    // long vowel, increase syllable weight
                    weight += 1;
                }
                vowel_length[wix] = weight;

                if (lengthened) pi += 1; // advance over phonLENGTHEN

                if (consonant_types[pt(phonetic[pi + 1]).type] != 0 and
                    (pt(phonetic[pi + 2]).type != defs.phVOWEL or (pt(phonetic[pi + 1]).phflags & defs.phLONG) != 0))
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
        defs.STRESSPOSN_2LLH, defs.STRESSPOSN_2L => blk: {
            if (tr.langopts.stress_rule == defs.STRESSPOSN_2LLH) {
                // stress on first syllable, unless it is a light syllable followed by a heavy syllable
                if (syllable_weight[1] > 0 or syllable_weight[2] == 0) break :blk;
            }
            // stress on second syllable
            if (stressed_syllable == 0 and vowel_count > 2) {
                stressed_syllable = 2;
                if (max_stress == defs.STRESS_IS_DIMINISHED) vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
                max_stress = defs.STRESS_IS_PRIMARY;
            }
        },
        defs.STRESSPOSN_2R => {
            // a language with stress on penultimate vowel
            if (stressed_syllable == 0) {
                // no explicit stress - stress the penultimate vowel
                max_stress = defs.STRESS_IS_PRIMARY;

                if (vowel_count > 2) {
                    stressed_syllable = vowel_count - 2;

                    if ((stressflags & defs.S_FINAL_SPANISH) != 0) {
                        // LANG=Spanish, stress on last vowel if the word ends in a consonant other than 'n' or 's'
                        if (pt(final_ph).type != defs.phVOWEL) {
                            const mnem = pt(final_ph).mnemonic;

                            if (tr.translator_name == L('a', 'n') or tr.translator_name == L('c', 'a')) {
                                if ((mnem != 's' and mnem != 'n') or pt(final_ph2).type != defs.phVOWEL)
                                    stressed_syllable = vowel_count - 1; // stress on last syllable
                            } else if (tr.translator_name == L('i', 'a')) {
                                if (mnem != 's' or pt(final_ph2).type != defs.phVOWEL)
                                    stressed_syllable = vowel_count - 1; // stress on last syllable
                            } else {
                                if (mnem == 's' and pt(final_ph2).type == defs.phNASAL) {
                                    // -ns  stress remains on penultimate syllable
                                } else if ((pt(final_ph).type != defs.phNASAL and mnem != 's') or pt(final_ph2).type != defs.phVOWEL)
                                    stressed_syllable = vowel_count - 1;
                            }
                        }
                    }

                    if ((stressflags & defs.S_FINAL_LONG) != 0) {
                        // stress on last syllable if it has a long vowel, but previous syllable has a short vowel
                        if (vowel_length[vc - 1] > vowel_length[vc - 2]) stressed_syllable = vowel_count - 1;
                    }

                    const sv = vowel_stress[@intCast(stressed_syllable)];
                    if (sv == defs.STRESS_IS_DIMINISHED or sv == defs.STRESS_IS_UNSTRESSED) {
                        // but this vowel is explicitly marked as unstressed
                        if (stressed_syllable > 1) stressed_syllable -= 1 else stressed_syllable += 1;
                    }
                } else stressed_syllable = 1;

                // only set the stress if it's not already marked explicitly
                const ss: usize = @intCast(stressed_syllable);
                if (vowel_stress[ss] < 0) {
                    // don't stress if next and prev syllables are stressed
                    if (vowel_stress[ss - 1] < defs.STRESS_IS_PRIMARY or vowel_stress[ss + 1] < defs.STRESS_IS_PRIMARY)
                        vowel_stress[ss] = max_stress;
                }
            }
        },
        defs.STRESSPOSN_1R => {
            // stress on last vowel
            if (stressed_syllable == 0) {
                // no explicit stress - stress the final vowel
                stressed_syllable = vowel_count - 1;

                while (stressed_syllable > 0) {
                    // find the last vowel which is not unstressed
                    if (vowel_stress[@intCast(stressed_syllable)] < defs.STRESS_IS_DIMINISHED) {
                        vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
                        break;
                    } else stressed_syllable -= 1;
                }
                max_stress = defs.STRESS_IS_PRIMARY;
            }
        },
        defs.STRESSPOSN_3R => { // stress on antipenultimate vowel
            if (stressed_syllable == 0) {
                stressed_syllable = vowel_count - 3;
                if (stressed_syllable < 1) stressed_syllable = 1;

                if (max_stress == defs.STRESS_IS_DIMINISHED) vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
                max_stress = defs.STRESS_IS_PRIMARY;
            }
        },
        defs.STRESSPOSN_SYLCOUNT => {
            // LANG=Russian
            if (stressed_syllable == 0) {
                // no explicit stress - guess the stress from the number of syllables
                const guess_ru = [16]u8{ 0, 0, 1, 1, 2, 3, 3, 4, 5, 6, 7, 7, 8, 9, 10, 11 };
                const guess_ru_v = [16]u8{ 0, 0, 1, 1, 2, 2, 3, 3, 4, 5, 6, 7, 7, 8, 9, 10 }; // for final phoneme is a vowel
                const guess_ru_t = [16]u8{ 0, 0, 1, 2, 3, 3, 3, 4, 5, 6, 7, 7, 7, 8, 9, 10 }; // for final phoneme is an unvoiced stop

                stressed_syllable = vowel_count - 3;
                if (vowel_count < 16) {
                    if (pt(final_ph).type == defs.phVOWEL)
                        stressed_syllable = guess_ru_v[vc]
                    else if (pt(final_ph).type == defs.phSTOP)
                        stressed_syllable = guess_ru_t[vc]
                    else
                        stressed_syllable = guess_ru[vc];
                }
                vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
                max_stress = defs.STRESS_IS_PRIMARY;
            }
        },
        defs.STRESSPOSN_1RH => { // LANG=hi stress on the last heaviest syllable
            if (stressed_syllable == 0) {
                var max_weight: i32 = -1;

                // find the heaviest syllable, excluding the final syllable
                var i: usize = 1;
                while (i < vc - 1) : (i += 1) {
                    if (vowel_stress[i] < defs.STRESS_IS_DIMINISHED) {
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

                vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
                max_stress = defs.STRESS_IS_PRIMARY;
            }
        },
        defs.STRESSPOSN_1RU => { // LANG=tr, the last syllable for any vowel marked explicitly as unstressed
            if (stressed_syllable == 0) {
                stressed_syllable = vowel_count - 1;
                var i: usize = 1;
                while (i < vc) : (i += 1) {
                    if (vowel_stress[i] == defs.STRESS_IS_UNSTRESSED) {
                        stressed_syllable = @as(i32, @intCast(i)) - 1;
                        break;
                    }
                }
                vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
                max_stress = defs.STRESS_IS_PRIMARY;
            }
        },
        defs.STRESSPOSN_ALL => { // mark all as stressed
            var i: usize = 1;
            while (i < vc) : (i += 1) {
                if (vowel_stress[i] < defs.STRESS_IS_DIMINISHED) vowel_stress[i] = defs.STRESS_IS_PRIMARY;
            }
        },
        defs.STRESSPOSN_GREENLANDIC => { // LANG=kl (Greenlandic)
            var long_vowel: i32 = 0;
            var i: usize = 1;
            while (i < vc) : (i += 1) {
                if (vowel_stress[i] == defs.STRESS_IS_PRIMARY)
                    vowel_stress[i] = defs.STRESS_IS_SECONDARY; // change marked stress (consonant clusters) to secondary (except the last)

                if (vowel_length[i] > 0) {
                    long_vowel = @intCast(i);
                    vowel_stress[i] = defs.STRESS_IS_SECONDARY; // give secondary stress to all long vowels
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
            vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
            max_stress = defs.STRESS_IS_PRIMARY;
        },
        defs.STRESSPOSN_1SL => { // LANG=ml, 1st unless 1st vowel is short and 2nd is long
            if (stressed_syllable == 0) {
                stressed_syllable = 1;
                if (vowel_length[1] == 0 and vowel_count > 2 and vowel_length[2] > 0) stressed_syllable = 2;
                vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
                max_stress = defs.STRESS_IS_PRIMARY;
            }
        },
        defs.STRESSPOSN_EU => { // LANG=eu. If more than 2 syllables: primary stress in second syllable and secondary on last.
            if (stressed_syllable == 0 and vowel_count > 2) {
                var i: usize = 1;
                while (i < vc) : (i += 1) vowel_stress[i] = defs.STRESS_IS_DIMINISHED;
                stressed_syllable = 2;
                if (max_stress == defs.STRESS_IS_DIMINISHED) vowel_stress[@intCast(stressed_syllable)] = defs.STRESS_IS_PRIMARY;
                max_stress = defs.STRESS_IS_PRIMARY;
                if (vowel_count > 3) vowel_stress[vc - 1] = defs.STRESS_IS_SECONDARY;
            }
        },
        else => {},
    }

    if ((stressflags & defs.S_FINAL_VOWEL_UNSTRESSED) != 0 and (control & 2) == 0 and vowel_count > 2 and
        max_stress_input < defs.STRESS_IS_SECONDARY and vowel_stress[vc - 1] == defs.STRESS_IS_PRIMARY)
    {
        // Don't allow stress on a word-final vowel
        // Only do this if there is no suffix phonemes to be added, and if a stress position was not given explicitly
        if (pt(final_ph).type == defs.phVOWEL) {
            vowel_stress[vc - 1] = defs.STRESS_IS_UNSTRESSED;
            vowel_stress[vc - 2] = defs.STRESS_IS_PRIMARY;
        }
    }

    // now guess the complete stress pattern
    var stress: i32 = if (max_stress < defs.STRESS_IS_PRIMARY)
        defs.STRESS_IS_PRIMARY // no primary stress marked, use for 1st syllable
    else
        defs.STRESS_IS_SECONDARY;

    if (!unstressed_word) {
        if ((stressflags & defs.S_2_SYL_2) != 0 and vowel_count == 3) {
            // Two syllable word, if one syllable has primary stress, then give the other secondary stress
            if (vowel_stress[1] == defs.STRESS_IS_PRIMARY) vowel_stress[2] = defs.STRESS_IS_SECONDARY;
            if (vowel_stress[2] == defs.STRESS_IS_PRIMARY) vowel_stress[1] = defs.STRESS_IS_SECONDARY;
        }

        if ((stressflags & defs.S_INITIAL_2) != 0 and vowel_stress[1] < defs.STRESS_IS_DIMINISHED) {
            // If there is only one syllable before the primary stress, give it a secondary stress
            if (vowel_count > 3 and vowel_stress[2] >= defs.STRESS_IS_PRIMARY) vowel_stress[1] = defs.STRESS_IS_SECONDARY;
        }
    }

    var done = false;
    var first_primary: usize = 0;
    var v: usize = 1;
    while (v < vc) : (v += 1) {
        if (vowel_stress[v] < defs.STRESS_IS_DIMINISHED) {
            if ((stressflags & defs.S_FINAL_NO_2) != 0 and stress < defs.STRESS_IS_PRIMARY and v == vc - 1) {
                // flag: don't give secondary stress to final vowel
            } else if ((stressflags & 0x8000) != 0 and !done) {
                vowel_stress[v] = stress;
                done = true;
                stress = defs.STRESS_IS_SECONDARY; // use secondary stress for remaining syllables
            } else if (vowel_stress[v - 1] <= defs.STRESS_IS_UNSTRESSED and
                (vowel_stress[v + 1] <= defs.STRESS_IS_UNSTRESSED or
                (stress == defs.STRESS_IS_PRIMARY and vowel_stress[v + 1] <= defs.STRESS_IS_NOT_STRESSED)))
            {
                // trochaic: give stress to vowel surrounded by unstressed vowels

                if (stress == defs.STRESS_IS_SECONDARY and (stressflags & defs.S_NO_AUTO_2) != 0)
                    continue; // don't use secondary stress

                // don't put secondary stress on a light syllable if the rest of the word (excluding last syllable) contains a heavy syllable
                if (v > 1 and (stressflags & defs.S_2_TO_HEAVY) != 0 and syllable_weight[v] == 0) {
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

                if (v > 1 and (stressflags & defs.S_2_TO_HEAVY) != 0 and syllable_weight[v] == 0 and syllable_weight[v + 1] > 0) {
                    // don't put secondary stress on a light syllable which is followed by a heavy syllable
                    continue;
                }

                // should start with secondary stress on the first syllable, or should it count back from
                // the primary stress and put secondary stress on alternate syllables?
                vowel_stress[v] = stress;
                done = true;
                stress = defs.STRESS_IS_SECONDARY; // use secondary stress for remaining syllables
            }
        }

        if (vowel_stress[v] >= defs.STRESS_IS_PRIMARY) {
            if (first_primary == 0)
                first_primary = v
            else if ((stressflags & defs.S_FIRST_PRIMARY) != 0) {
                // reduce primary stresses after the first to secondary
                vowel_stress[v] = defs.STRESS_IS_SECONDARY;
            }
        }
    }

    if (unstressed_word and tonic < 0) {
        if (vowel_count <= 2)
            tonic = tr.langopts.unstressed_wd1 // monosyllable - unstressed
        else
            tonic = tr.langopts.unstressed_wd2; // more than one syllable, used secondary stress as the main stress
    }

    max_stress = defs.STRESS_IS_DIMINISHED;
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
        if (tonic > max_stress or max_stress <= defs.STRESS_IS_PRIMARY) vowel_stress[max_stress_posn] = tonic;
        max_stress = tonic;
    }

    // produce output phoneme string
    var p: usize = 0;
    v = 1;

    if ((control & 1) == 0) {
        if (phtab(phonetic[p])) |ph0| {
            var ph = ph0;
            while (ph.type == defs.phSTRESS or phonetic[p] == defs.phonEND_WORD) {
                p += 1;
                ph = pt(phonetic[p]);
            }

            if ((tr.langopts.vowel_pause & 0x30) != 0 and ph.type == defs.phVOWEL) {
                // word starts with a vowel

                if ((tr.langopts.vowel_pause & 0x20) != 0 and vowel_stress[1] >= defs.STRESS_IS_PRIMARY)
                    output[0] = defs.phonPAUSE_NOLINK // not to be replaced by link
                else
                    output[0] = defs.phonPAUSE_VSHORT; // break, but no pause
                output += 1;
            }
        }
    }

    p = 0;
    // Note: v progression has to strictly follow the vowel_stress production in GetVowelStress
    while (phonetic[p] != 0 and @intFromPtr(output) < @intFromPtr(max_output)) {
        const phcode = phonetic[p];
        p += 1;
        const ph = phtab(phcode) orelse continue;

        if (ph.type == defs.phPAUSE)
            tr.prev_last_stress = 0
        else if ((ph.type == defs.phVOWEL and (ph.phflags & defs.phNONSYLLABIC) == 0) or phonetic[p] == defs.phonSYLLABIC) {
            // a vowel, or a consonant followed by a syllabic consonant marker

            var v_stress = vowel_stress[v];
            tr.prev_last_stress = v_stress;

            if (v_stress <= defs.STRESS_IS_UNSTRESSED) {
                if (v > 1 and max_stress >= 2 and (stressflags & defs.S_FINAL_DIM) != 0 and v == vc - 1) {
                    // option: mark unstressed final syllable as diminished
                    v_stress = defs.STRESS_IS_DIMINISHED;
                } else if ((stressflags & defs.S_NO_DIM) != 0 or v == 1 or v == vc - 1) {
                    // first or last syllable, or option 'don't set diminished stress'
                    v_stress = defs.STRESS_IS_UNSTRESSED;
                } else if (v == vc - 2 and vowel_stress[vc - 1] <= defs.STRESS_IS_UNSTRESSED) {
                    // penultimate syllable, followed by an unstressed final syllable
                    v_stress = defs.STRESS_IS_UNSTRESSED;
                } else {
                    // unstressed syllable within a word
                    if (vowel_stress[v - 1] < defs.STRESS_IS_DIMINISHED or (stressflags & defs.S_MID_DIM) == 0) {
                        v_stress = defs.STRESS_IS_DIMINISHED;
                        vowel_stress[v] = v_stress;
                    }
                }
            }

            if (v_stress == defs.STRESS_IS_DIMINISHED or v_stress > defs.STRESS_IS_UNSTRESSED) {
                output[0] = stress_phonemes[@intCast(v_stress)]; // mark stress of all vowels except 1 (unstressed)
                output += 1;
            }

            if (vowel_stress[v] > max_stress) max_stress = vowel_stress[v];

            const opt_length = tr.langopts.param[defs.LOPT_IT_LENGTHEN];
            if (phonetic[p] == defs.phonLENGTHEN and (opt_length & 1) != 0) {
                // remove lengthen indicator from non-stressed syllables
                var shorten = false;

                if ((opt_length & 0x10) != 0) {
                    // only allow lengthen indicator on the highest stress syllable in the word
                    if (v != max_stress_posn) shorten = true;
                } else if (v_stress < defs.STRESS_IS_PRIMARY) {
                    // only allow lengthen indicator if stress >= STRESS_IS_PRIMARY.
                    shorten = true;
                }

                if (shorten) p += 1;
            }
            v += 1;
        }

        if (phcode != 1) {
            output[0] = phcode;
            output += 1;
        }
    }
    output[0] = 0;
}

/// Add new phoneme string "ph" to "string"
/// Keeps count of the number of vowel phonemes in the word, and whether these
/// can be stressed syllables.  These values can be used in translation rules
pub fn AppendPhonemes(tr: *Translator, string: [*]u8, size: usize, ph: CP) void {
    const length = util.strlen(ph) + util.strlen(string);
    if (length >= size) return;

    // any stressable vowel ?
    var unstress_mark = false;
    var i: usize = 0;
    while (ph[i] != 0) : (i += 1) {
        const c = ph[i];
        if (c >= n_phoneme_tab()) continue;
        const t = phtab(c) orelse continue;

        if (t.type == defs.phSTRESS) {
            if (t.std_length < 4) unstress_mark = true;
        } else {
            if (t.type == defs.phVOWEL) {
                if ((t.phflags & defs.phUNSTRESSED) == 0 and !unstress_mark) {
                    tr.word_stressed_count += 1;
                }
                unstress_mark = false;
                tr.word_vowel_count += 1;
            }
        }
    }

    const sl = util.strlen(string);
    @memcpy(string[sl..][0 .. i + 1], ph[0 .. i + 1]);
}

// @@CONTINUE

