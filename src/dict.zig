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
const numbers = @import("numbers.zig");
const translate = @import("translate.zig");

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

// ---------------------------------------------------------------------------
// rule matching

const empty_str = [1]u8{0};
const empty_cp: CP = &empty_str;

pub const MatchRecord = struct {
    points: i32 = 0,
    phonemes: CP = empty_cp,
    end_type: i32 = 0,
    del_fwd: ?[*]u8 = null,
};

inline fn pa(p: CP, n: isize) CP {
    return if (n >= 0) p + @as(usize, @intCast(n)) else p - @as(usize, @intCast(-n));
}

inline fn uw(x: i32) u32 {
    return @bitCast(x);
}

fn isLetterI(tr: *Translator, letter: i32, group: i32) bool {
    return IsLetter(tr, letter, group);
}

/// $list or $p_alt
fn DollarRule(word: [*]u8, word_start: [*]u8, consumed: usize, group_length: usize, tr: *Translator, command: u8, failed: *i32, add_points: *i32) void {
    // make a copy of the word up to the post-match characters
    const ix: usize = (@intFromPtr(word) - @intFromPtr(word_start)) + consumed + group_length + 1;
    if (ix + 2 > defs.N_WORD_BYTES) {
        failed.* = 1;
        return;
    }
    var word_buf: [defs.N_WORD_BYTES]u8 = @splat(0);
    @memcpy(word_buf[0..ix], (word_start - 1)[0..ix]);
    word_buf[ix] = ' ';
    word_buf[ix + 1] = 0;
    var flags: [2]u32 = undefined;
    _ = LookupFlags(tr, @as(CP, &word_buf) + 1, &flags);

    if (command == defs.DOLLAR_LIST and (flags[0] & defs.FLAG_FOUND) != 0 and (flags[1] & defs.FLAG_ONLY) == 0) {
        add_points.* = 23;
    } else if ((flags[0] & (@as(u32, 1) << @intCast(defs.BITNUM_FLAG_ALT + (command & 0xf)))) != 0) {
        add_points.* = 23;
    } else {
        failed.* = 1;
    }
}

/// Checks a specified word against dictionary rules.
/// `word` points to the current character group within the input word; it is
/// advanced as characters are consumed.  `match_out` returns the best match.
fn MatchRule(tr: *Translator, word: *[*]u8, word_start: [*]u8, group_length: usize, rule_in: ?CP, match_out: *MatchRecord, word_flags: u32, dict_flags: u32) void {
    var rule: CP = rule_in orelse {
        match_out.points = 0;
        word.* += 1;
        return;
    };

    var total_consumed: usize = 0;
    var common_phonemes: ?CP = null;
    var best = MatchRecord{};

    // search through dictionary rules
    while (rule[0] != defs.RULE_GROUP_END) {
        var check_atstart = false;
        var consumed: usize = 0; // number of letters consumed from input
        var distance_left: i32 = -2;
        var distance_right: i32 = -6; // used to reduce points for matches further away the current letter
        var failed: i32 = 0;
        var unpron_ignore: u32 = word_flags & defs.FLAG_UNPRON_TEST;
        var match_type: u8 = 0;
        var letter_w: i32 = 0;
        var last_letter_w: i32 = 0;
        var letter_xbytes: isize = 0;
        var letter: u8 = 0;

        var match = MatchRecord{ .points = 1 };

        var pre_ptr: CP = word.*;
        var post_ptr: CP = @as(CP, word.*) + group_length;

        // work through next rule until end, or until no-match proved
        while (failed == 0) {
            var rb = rule[0];
            rule += 1;
            var add_points: i32 = 0;

            if (rb <= defs.RULE_LINENUM) {
                switch (rb) {
                    0 => { // no phoneme string for this rule, use previous common rule
                        if (common_phonemes) |cp| {
                            var mp = cp;
                            while (true) {
                                rb = mp[0];
                                mp += 1;
                                if (rb == 0 or rb == defs.RULE_PHONEMES) break;
                                if (rb == defs.RULE_CONDITION) mp += 1; // skip over condition number
                                if (rb == defs.RULE_LINENUM) mp += 2; // skip over line number
                            }
                            match.phonemes = mp;
                        } else match.phonemes = empty_cp;
                        rule -= 1; // so we are still pointing at the 0
                        failed = 2; // matched OK
                    },
                    defs.RULE_PRE_ATSTART => { // pre rule with implied 'start of word'
                        check_atstart = true;
                        unpron_ignore = 0;
                        match_type = defs.RULE_PRE;
                    },
                    defs.RULE_PRE => {
                        match_type = defs.RULE_PRE;
                        if ((word_flags & defs.FLAG_UNPRON_TEST) != 0) {
                            // checking the start of the word for unpronouncable character sequences, only
                            // consider rules which explicitly match the start of a word
                            failed = 1;
                        }
                    },
                    defs.RULE_POST => match_type = defs.RULE_POST,
                    defs.RULE_PHONEMES => {
                        match.phonemes = rule;
                        failed = 2; // matched OK
                    },
                    defs.RULE_PH_COMMON => common_phonemes = rule,
                    defs.RULE_CONDITION => {
                        // conditional rule, next byte gives condition number
                        const condition_num = rule[0];
                        rule += 1;
                        const dc: u32 = @bitCast(tr.dict_condition);
                        if (condition_num >= 32) {
                            // allow the rule only if the condition number is NOT set
                            if ((dc & (@as(u32, 1) << @intCast(condition_num - 32))) != 0) failed = 1;
                        } else {
                            // allow the rule only if the condition number is set
                            if ((dc & (@as(u32, 1) << @intCast(condition_num))) == 0) failed = 1;
                        }
                        if (failed == 0) match.points += 1; // add one point for a matched conditional rule
                    },
                    defs.RULE_LINENUM => rule += 2,
                    else => {},
                }
                continue;
            }

            switch (match_type) {
                0 => {
                    // match and consume this letter
                    letter = post_ptr[0];
                    post_ptr += 1;

                    if (letter == rb or (letter == defs.REPLACED_E and rb == 'e')) {
                        if ((letter & 0xc0) != 0x80) add_points = 21; // don't add point for non-initial UTF-8 bytes
                        consumed += 1;
                    } else failed = 1;
                },
                defs.RULE_POST => {
                    // continue moving forwards
                    distance_right += 6;
                    if (distance_right > 18) distance_right = 19;
                    last_letter_w = letter_w;
                    if ((post_ptr - 1)[0] == 0) {
                        // we had already reached the end of text!
                        // reading after that does not make sense, that cannot match
                        failed = 1;
                        continue;
                    }
                    letter_xbytes = @as(isize, @intCast(util.utf8_in(&letter_w, post_ptr))) - 1;
                    letter = post_ptr[0];
                    post_ptr += 1;

                    switch (rb) {
                        defs.RULE_LETTERGP => {
                            const letter_group = LetterGroupNo(rule);
                            rule += 1;
                            if (IsLetter(tr, letter_w, letter_group)) {
                                var lg_pts: i32 = 20;
                                if (letter_group == 2) lg_pts = 19; // fewer points for C, general consonant
                                add_points = lg_pts - distance_right;
                                post_ptr = pa(post_ptr, letter_xbytes);
                            } else failed = 1;
                        },
                        defs.RULE_LETTERGP2 => { // match against a list of utf-8 strings
                            const letter_group = LetterGroupNo(rule);
                            rule += 1;
                            const n_bytes = IsLetterGroup(tr, post_ptr - 1, letter_group, false);
                            if (n_bytes >= 0) {
                                add_points = 20 - distance_right;
                                // move pointer, if group was found
                                post_ptr = pa(post_ptr, n_bytes - 1);
                            } else failed = 1;
                        },
                        defs.RULE_NOTVOWEL => {
                            if (IsLetter(tr, letter_w, 0) or (letter_w == ' ' and (word_flags & defs.FLAG_SUFFIX_VOWEL) != 0)) {
                                failed = 1;
                            } else {
                                add_points = 20 - distance_right;
                                post_ptr = pa(post_ptr, letter_xbytes);
                            }
                        },
                        defs.RULE_DIGIT => {
                            if (util.IsDigit(uw(letter_w))) {
                                add_points = 20 - distance_right;
                                post_ptr = pa(post_ptr, letter_xbytes);
                            } else if (tr.langopts.tone_numbers != 0) {
                                // also match if there is no digit
                                add_points = 20 - distance_right;
                                post_ptr -= 1;
                            } else failed = 1;
                        },
                        defs.RULE_NONALPHA => {
                            if (!util.iswalpha(uw(letter_w))) {
                                add_points = 21 - distance_right;
                                post_ptr = pa(post_ptr, letter_xbytes);
                            } else failed = 1;
                        },
                        defs.RULE_DOUBLE => {
                            if (letter_w == last_letter_w) {
                                add_points = 21 - distance_right;
                                post_ptr = pa(post_ptr, letter_xbytes);
                            } else failed = 1;
                        },
                        defs.RULE_DOLLAR => {
                            post_ptr -= 1;
                            const command = rule[0];
                            rule += 1;
                            if (command == defs.DOLLAR_UNPR) {
                                match.end_type = defs.SUFX_UNPRON; // $unpron
                            } else if (command == defs.DOLLAR_NOPREFIX) { // $noprefix
                                if ((word_flags & defs.FLAG_PREFIX_REMOVED) != 0) failed = 1 // a prefix has been removed
                                else add_points = 1;
                            } else if ((command & 0xf0) == 0x10) {
                                // $w_alt
                                if ((dict_flags & (@as(u32, 1) << @intCast(defs.BITNUM_FLAG_ALT + (command & 0xf)))) != 0)
                                    add_points = 23
                                else
                                    failed = 1;
                            } else if ((command & 0xf0) == 0x20 or command == defs.DOLLAR_LIST) {
                                DollarRule(word.*, word_start, consumed, group_length, tr, command, &failed, &add_points);
                            }
                        },
                        '-' => {
                            if (letter == '-' or (letter == ' ' and (word_flags & defs.FLAG_HYPHEN_AFTER) != 0))
                                add_points = 22 - distance_right // one point more than match against space
                            else
                                failed = 1;
                        },
                        defs.RULE_SYLLABLE => {
                            // more than specified number of vowel letters to the right
                            var p: CP = pa(post_ptr, letter_xbytes);
                            var vowel_count: i32 = 0;

                            var syllable_count: i32 = 1;
                            while (rule[0] == defs.RULE_SYLLABLE) {
                                rule += 1;
                                syllable_count += 1; // number of syllables to match
                            }
                            var vowel = false;
                            while (letter_w != defs.RULE_SPACE and letter_w != 0) {
                                if (!vowel and IsLetter(tr, letter_w, defs.LETTERGP_VOWEL2)) {
                                    // this is counting vowels which are separated by non-vowel letters
                                    vowel_count += 1;
                                }
                                vowel = IsLetter(tr, letter_w, defs.LETTERGP_VOWEL2);
                                p += util.utf8_in(&letter_w, p);
                            }
                            if (syllable_count <= vowel_count)
                                add_points = 18 + syllable_count - distance_right
                            else
                                failed = 1;
                        },
                        defs.RULE_NOVOWELS => {
                            var p: CP = pa(post_ptr, letter_xbytes);
                            while (letter_w != defs.RULE_SPACE and letter_w != 0) {
                                if (IsLetter(tr, letter_w, defs.LETTERGP_VOWEL2)) {
                                    failed = 1;
                                    break;
                                }
                                p += util.utf8_in(&letter_w, p);
                            }
                            if (failed == 0) add_points = 19 - distance_right;
                        },
                        defs.RULE_SKIPCHARS => {
                            // '(Jxy'  means 'skip characters until xy'
                            var p: CP = post_ptr - 1; // to allow empty jump (without letter between), go one back
                            var p2: CP = p; // pointer to the previous character in the word
                            var rule_w: i32 = 0; // first wide character of skip rule
                            _ = util.utf8_in(&rule_w, rule);
                            var g_bytes: i32 = -1; // bytes of successfully found character group
                            while (letter_w != rule_w and letter_w != defs.RULE_SPACE and letter_w != 0 and g_bytes == -1) {
                                if (rule_w == defs.RULE_LETTERGP2)
                                    g_bytes = IsLetterGroup(tr, p, LetterGroupNo(rule + 1), false);
                                p2 = p;
                                p += util.utf8_in(&letter_w, p);
                            }
                            if (letter_w == rule_w or g_bytes >= 0) post_ptr = p2;
                        },
                        defs.RULE_INC_SCORE => {
                            post_ptr -= 1;
                            add_points = 20; // force an increase in points
                        },
                        defs.RULE_DEC_SCORE => {
                            post_ptr -= 1;
                            add_points = -20; // force an decrease in points
                        },
                        defs.RULE_DEL_FWD => {
                            // find the next 'e' in the word and replace by 'E'
                            var p: [*]u8 = word.* + group_length;
                            while (@intFromPtr(p) < @intFromPtr(post_ptr)) : (p += 1) {
                                if (p[0] == 'e') {
                                    match.del_fwd = p;
                                    break;
                                }
                            }
                        },
                        defs.RULE_ENDING => {
                            // next 3 bytes are a (non-zero) ending type. 2 bytes of flags + suffix length
                            const end_type: i32 = (@as(i32, rule[0]) << 16) + (@as(i32, rule[1] & 0x7f) << 8) + @as(i32, rule[2] & 0x7f);

                            if (tr.word_vowel_count == 0 and (end_type & defs.SUFX_P) == 0 and (tr.langopts.param[defs.LOPT_SUFFIX] & 1) != 0) {
                                failed = 1; // don't match a suffix rule if there are no previous syllables (needed for lang=tr).
                            } else {
                                match.end_type = end_type;
                                rule += 3;
                            }
                        },
                        defs.RULE_NO_SUFFIX => {
                            if ((word_flags & defs.FLAG_SUFFIX_REMOVED) != 0) {
                                failed = 1; // a suffix has been removed
                            } else {
                                post_ptr -= 1;
                                add_points = 1;
                            }
                        },
                        else => {
                            if (letter == rb) {
                                if ((letter & 0xc0) != 0x80) {
                                    // not for non-initial UTF-8 bytes
                                    add_points = 21 - distance_right;
                                }
                            } else failed = 1;
                        },
                    }
                },
                defs.RULE_PRE => {
                    // match backwards from start of current group
                    distance_left += 2;
                    if (distance_left > 18) distance_left = 19;

                    if (pre_ptr[0] == 0) {
                        // we had already reached the beginning of text!
                        // reading before this does not make sense, that cannot match
                        failed = 1;
                        continue;
                    }
                    _ = util.utf8_in(&last_letter_w, pre_ptr);
                    pre_ptr -= 1;
                    letter_xbytes = @as(isize, @intCast(util.utf8_in2(&letter_w, pre_ptr, true))) - 1;
                    letter = pre_ptr[0];

                    switch (rb) {
                        defs.RULE_LETTERGP => {
                            const letter_group = LetterGroupNo(rule);
                            rule += 1;
                            if (IsLetter(tr, letter_w, letter_group)) {
                                var lg_pts: i32 = 20;
                                if (letter_group == 2) lg_pts = 19; // fewer points for C, general consonant
                                add_points = lg_pts - distance_left;
                                pre_ptr = pa(pre_ptr, -letter_xbytes);
                            } else failed = 1;
                        },
                        defs.RULE_LETTERGP2 => { // match against a list of utf-8 strings
                            const letter_group = LetterGroupNo(rule);
                            rule += 1;
                            const n_bytes = IsLetterGroup(tr, pre_ptr, letter_group, true);
                            if (n_bytes >= 0) {
                                add_points = 20 - distance_right;
                                // move pointer, if group was found
                                pre_ptr = pa(pre_ptr, -(n_bytes - 1));
                            } else failed = 1;
                        },
                        defs.RULE_NOTVOWEL => {
                            if (!IsLetter(tr, letter_w, 0)) {
                                add_points = 20 - distance_left;
                                pre_ptr = pa(pre_ptr, -letter_xbytes);
                            } else failed = 1;
                        },
                        defs.RULE_DOUBLE => {
                            if (letter_w == last_letter_w) {
                                add_points = 21 - distance_left;
                                pre_ptr = pa(pre_ptr, -letter_xbytes);
                            } else failed = 1;
                        },
                        defs.RULE_DIGIT => {
                            if (util.IsDigit(uw(letter_w))) {
                                add_points = 21 - distance_left;
                                pre_ptr = pa(pre_ptr, -letter_xbytes);
                            } else failed = 1;
                        },
                        defs.RULE_NONALPHA => {
                            if (!util.iswalpha(uw(letter_w))) {
                                add_points = 21 - distance_right;
                                pre_ptr = pa(pre_ptr, -letter_xbytes);
                            } else failed = 1;
                        },
                        defs.RULE_DOLLAR => {
                            pre_ptr += 1;
                            const command = rule[0];
                            rule += 1;
                            if (command == defs.DOLLAR_LIST or (command & 0xf0) == 0x20) {
                                DollarRule(word.*, word_start, consumed, group_length, tr, command, &failed, &add_points);
                            }
                        },
                        defs.RULE_SYLLABLE => {
                            // more than specified number of vowels to the left
                            var syllable_count: i32 = 1;
                            while (rule[0] == defs.RULE_SYLLABLE) {
                                rule += 1;
                                syllable_count += 1; // number of syllables to match
                            }
                            if (syllable_count <= tr.word_vowel_count)
                                add_points = 18 + syllable_count - distance_left
                            else
                                failed = 1;
                        },
                        defs.RULE_STRESSED => {
                            pre_ptr += 1;
                            if (tr.word_stressed_count > 0) add_points = 19 else failed = 1;
                        },
                        defs.RULE_NOVOWELS => {
                            var p: CP = pa(pre_ptr, -letter_xbytes);
                            while (letter_w != defs.RULE_SPACE) {
                                if (IsLetter(tr, letter_w, defs.LETTERGP_VOWEL2)) {
                                    failed = 1;
                                    break;
                                }
                                p -= util.utf8_in2(&letter_w, p - 1, true);
                            }
                            if (failed == 0) add_points = 3;
                        },
                        defs.RULE_IFVERB => {
                            pre_ptr += 1;
                            if (tr.expect_verb != 0) add_points = 1 else failed = 1;
                        },
                        defs.RULE_CAPITAL => {
                            pre_ptr += 1;
                            if ((word_flags & defs.FLAG_FIRST_UPPER) != 0) add_points = 1 else failed = 1;
                        },
                        '.' => {
                            // dot in pre- section, match on any dot before this point in the word
                            var p: CP = pre_ptr;
                            while (p[0] != 0 and p[0] != ' ') : (p -= 1) {
                                if (p[0] == '.') {
                                    add_points = 50;
                                    break;
                                }
                            }
                            if (p[0] == 0 or p[0] == ' ') failed = 1;
                        },
                        '-' => {
                            if (letter == '-' or (letter == ' ' and (word_flags & defs.FLAG_HYPHEN) != 0))
                                add_points = 22 - distance_right // one point more than match against space
                            else
                                failed = 1;
                        },
                        defs.RULE_SKIPCHARS => {
                            // 'xyJ)'  means 'skip characters backwards until xy'
                            var p: CP = pre_ptr + 1; // to allow empty jump (without letter between), go one forward
                            var p2: CP = p; // pointer to previous character in word
                            var g_bytes: i32 = -1; // bytes of successfully found character group

                            while (p[0] != rule[0] and p[0] != defs.RULE_SPACE and p[0] != 0 and g_bytes == -1) {
                                p2 = p;
                                p -= 1;
                                if (rule[0] == defs.RULE_LETTERGP2)
                                    g_bytes = IsLetterGroup(tr, p2, LetterGroupNo(rule + 1), true);
                            }

                            // if succeed, set pre_ptr to next character after 'xy' and remaining
                            // 'xy' part is checked as usual in following cycles of PRE rule characters
                            if (p[0] == rule[0]) pre_ptr = p2;
                            if (g_bytes >= 0) pre_ptr = p2 + 1;
                        },
                        else => {
                            if (letter == rb) {
                                if (letter == defs.RULE_SPACE) {
                                    add_points = 4;
                                } else if ((letter & 0xc0) != 0x80) {
                                    // not for non-initial UTF-8 bytes
                                    add_points = 21 - distance_left;
                                }
                            } else failed = 1;
                        },
                    }
                },
                else => {},
            }

            if (failed == 0) match.points += add_points;
        }

        if (failed == 2 and unpron_ignore == 0) {
            // do we also need to check for 'start of word' ?
            if (!check_atstart or (pre_ptr - 1)[0] == ' ') {
                if (check_atstart) match.points += 4;

                // matched OK, is this better than the last best match ?
                if (match.points >= best.points) {
                    best = match;
                    total_consumed = consumed;
                }
            }
        }

        // skip phoneme string to reach start of next template
        while (true) {
            const c = rule[0];
            rule += 1;
            if (c == 0) break;
        }
    }

    // advance input data pointer
    total_consumed += group_length;
    if (total_consumed == 0) total_consumed = 1; // always advance over 1st letter

    word.* += total_consumed;

    if (best.points == 0) best.phonemes = empty_cp;
    match_out.* = best;
}

fn lookupwchar(list: []const u16, c: i32) i32 {
    // Is the character c in the list ?
    var ix: usize = 0;
    while (ix < list.len and list[ix] != 0) : (ix += 1) {
        if (list[ix] == c) return @intCast(ix + 1);
    }
    return 0;
}

fn appendByte(buf: [*]u8, b: u8) void {
    const n = util.strlen(buf);
    buf[n] = b;
    buf[n + 1] = 0;
}

/// Translate a word bounded by space characters.
/// Append the result to 'phonemes' and any standard prefix/suffix in 'end_phonemes'
pub fn TranslateRules(tr: *Translator, p_start: [*]u8, phonemes: [*]u8, ph_size: usize, end_phonemes: ?[*]u8, word_flags: u32, dict_flags: ?*[2]u32) i32 {
    var any_alpha: i32 = 0;
    var digit_count: u32 = 0;
    var match1 = MatchRecord{};
    var match2 = MatchRecord{};
    var ph_buf: [defs.N_PHONEME_BYTES]u8 = @splat(0);
    var word_copy: [defs.N_WORD_BYTES]u8 = @splat(0);
    const str_pause = [2]u8{ defs.phonPAUSE_NOLINK, 0 };

    if (tr.data_dictrules == null) return 0;

    const dict_flags0: u32 = if (dict_flags) |d| d[0] else 0;

    {
        var ix: usize = 0;
        while (ix < defs.N_WORD_BYTES - 1) {
            const c = p_start[ix];
            word_copy[ix] = c;
            ix += 1;
            if (c == 0) break;
        }
        word_copy[ix] = 0;
    }
    const wc_len = util.strlen(&word_copy);

    var p: [*]u8 = p_start;
    tr.word_vowel_count = 0;
    tr.word_stressed_count = 0;

    if (end_phonemes) |e| e[0] = 0;

    while (p[0] != ' ' and p[0] != 0) {
        const c = p[0];
        var wc: i32 = 0;
        const wc_bytes = util.utf8_in(&wc, p);
        if (util.IsAlpha(uw(wc))) any_alpha += 1;

        var n: i32 = tr.groups2_count[c];
        if (util.IsDigit(uw(wc)) and (tr.langopts.tone_numbers == 0 or any_alpha == 0)) {
            // lookup the number in *_list not *_rules
            var string: [8]u8 = @splat(0);
            var buf: [40]u8 = @splat(0);
            string[0] = '_';
            @memcpy(string[1..][0..wc_bytes], p[0..wc_bytes]);
            string[1 + wc_bytes] = 0;
            _ = Lookup(tr, &string, &buf, buf.len);
            digit_count += 1;
            if (digit_count >= 2) {
                appendByte(&buf, str_pause[0]);
                digit_count = 0;
            }
            AppendPhonemes(tr, phonemes, ph_size, &buf);
            p += wc_bytes;
            continue;
        } else {
            digit_count = 0;
            var found = false;

            const gix = wc - tr.letter_bits_offset;
            if (gix >= 0 and gix < 128) {
                if (tr.groups3[@intCast(gix)]) |g3| {
                    MatchRule(tr, &p, p_start, wc_bytes, g3, &match1, word_flags, dict_flags0);
                    found = true;
                }
            }

            if (!found and n > 0) {
                // there are some 2 byte chains for this initial letter
                const c2 = p[1];
                const c12: u32 = @as(u32, c) + (@as(u32, c2) << 8); // 2 characters

                const g1: usize = tr.groups2_start[c];
                var g: usize = g1;
                while (g < g1 + @as(usize, @intCast(n))) : (g += 1) {
                    if (tr.groups2_name[g] == c12) {
                        found = true;

                        var p2: [*]u8 = p;
                        MatchRule(tr, &p2, p_start, 2, tr.groups2[g], &match2, word_flags, dict_flags0);
                        if (match2.points > 0) match2.points += 35; // to acount for 2 letters matching

                        // now see whether single letter chain gives a better match ?
                        MatchRule(tr, &p, p_start, 1, tr.groups1[c], &match1, word_flags, dict_flags0);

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
                    MatchRule(tr, &p, p_start, 1, tr.groups1[c], &match1, word_flags, dict_flags0);
                } else {
                    // no group for this letter, use default group
                    MatchRule(tr, &p, p_start, 0, tr.groups1[0], &match1, word_flags, dict_flags0);

                    if (match1.points == 0 and (st.option_sayas & 0x10) == 0) {
                        var letter: i32 = 0;
                        var nx: usize = util.utf8_in(&letter, p - 1) - 1;

                        // is it a bracket ?
                        if (letter == 0xe000 + '(') {
                            if (st.pre_pause < tr.langopts.param[defs.LOPT_BRACKET_PAUSE_ANNOUNCED])
                                st.pre_pause = tr.langopts.param[defs.LOPT_BRACKET_PAUSE_ANNOUNCED]; // a bracket, already spoken by AnnouncePunctuation()
                        }
                        if (util.IsBracket(letter)) {
                            if (st.pre_pause < tr.langopts.param[defs.LOPT_BRACKET_PAUSE])
                                st.pre_pause = tr.langopts.param[defs.LOPT_BRACKET_PAUSE];
                        }

                        // no match, try removing the accent and re-translating the word
                        if (letter >= 0xc0 and letter < N_REMOVE_ACCENT and remove_accent[@intCast(letter - 0xc0)] != 0) {
                            const rix = remove_accent[@intCast(letter - 0xc0)];
                            // within range of the remove_accent table
                            if ((p - 2)[0] != ' ' or p[nx] != ' ') {
                                // not the only letter in the word
                                const p2: [*]u8 = p - 1;
                                (p - 1)[0] = rix;
                                while (true) {
                                    p[0] = p[nx];
                                    if (p[0] == ' ') break;
                                    p += 1;
                                }
                                while (nx > 0) {
                                    nx -= 1;
                                    p[0] = ' '; // replacement character must be no longer than original
                                    p += 1;
                                }

                                if (tr.langopts.param[defs.LOPT_DIERESES] != 0 and lookupwchar(&diereses_list, letter) > 0) {
                                    // vowel with dieresis, replace and continue from this point
                                    p = p2;
                                    continue;
                                }

                                phonemes[0] = 0; // delete any phonemes which have been produced so far
                                p = p_start;
                                tr.word_vowel_count = 0;
                                tr.word_stressed_count = 0;
                                continue; // start again at the beginning of the word
                            }
                        }
                        if (util.AlphabetFromChar(@bitCast(letter))) |alphabet| {
                            if ((alphabet.flags & util.AL_WORDS) != 0) {
                                // switch to the nominated language for this alphabet
                                // (only English is ported: the caller spells the word)
                                phonemes[0] = defs.phonSWITCH;
                                var ix: usize = 1;
                                var shift: u5 = 24;
                                while (true) : (shift -= 8) {
                                    const b: u8 = @truncate(alphabet.language >> shift);
                                    if (b != 0) {
                                        phonemes[ix] = b;
                                        ix += 1;
                                    }
                                    if (shift == 0) break;
                                }
                                phonemes[ix] = 0;
                                return 0;
                            }
                        }
                    }
                }

                if (match1.points == 0) {
                    if (wc >= 0x300 and wc <= 0x36f) {
                        // combining accent inside a word, ignore
                    } else if (util.IsAlpha(uw(wc))) {
                        if (any_alpha > 1 or p[wc_bytes - 1] > ' ') {
                            // an unrecognised character in a word, abort and then spell the word
                            phonemes[0] = 0;
                            if (dict_flags) |d| d[0] |= defs.FLAG_SPELLWORD;
                            break;
                        }
                    } else {
                        numbers.LookupLetter(tr, uw(wc), -1, &ph_buf, ph_buf.len, 0);
                        if (ph_buf[0] != 0) {
                            match1.phonemes = &ph_buf;
                            match1.points = 1;
                        }
                    }
                    p += wc_bytes - 1;
                } else tr.phonemes_repeat_count = 0;
            }
        }

        if (match1.points > 0) {
            if ((word_flags & defs.FLAG_UNPRON_TEST) != 0) return match1.end_type | 1;

            if (match1.phonemes[0] == defs.phonSWITCH and (word_flags & defs.FLAG_DONT_SWITCH_TRANSLATOR) == 0) {
                // an instruction to switch language, return immediately so we can re-translate
                copyZ(phonemes, match1.phonemes);
                return 0;
            }

            match1.end_type &= ~@as(i32, defs.SUFX_UNPRON);

            if (match1.end_type != 0 and end_phonemes != null) {
                // a standard ending has been found, re-translate the word without it
                if ((match1.end_type & defs.SUFX_P) != 0 and (word_flags & defs.FLAG_NO_PREFIX) != 0) {
                    // ignore the match on a prefix
                } else {
                    if ((match1.end_type & defs.SUFX_P) != 0 and (match1.end_type & 0x7f) == 0) {
                        // no prefix length specified
                        match1.end_type |= @as(i32, @intCast(@intFromPtr(p) - @intFromPtr(p_start)));
                    }
                    copyZ(end_phonemes.?, match1.phonemes);
                    @memcpy(p_start[0..wc_len], word_copy[0..wc_len]);
                    return match1.end_type;
                }
            }
            if (match1.del_fwd) |d| d[0] = defs.REPLACED_E;
            AppendPhonemes(tr, phonemes, ph_size, match1.phonemes);
        }
        n = 0;
    }

    @memcpy(p_start[0..wc_len], word_copy[0..wc_len]);
    return 0;
}

fn copyZ(dst: [*]u8, src: CP) void {
    var i: usize = 0;
    while (true) : (i += 1) {
        dst[i] = src[i];
        if (src[i] == 0) break;
    }
}

// ---------------------------------------------------------------------------
// dictionary lookup

/// Returns the number of bytes for the first UTF-8 character in buf
fn utf8_nbytes(buf: CP) usize {
    const c = buf[0];
    if (c < 0x80) return 1;
    if (c < 0xe0) return 2;
    if (c < 0xf0) return 3;
    return 4;
}

/// copies at most dest_size-1 bytes, returns the full length of src
fn CopyBoundedPhoneticString(dest: [*]u8, dest_size: usize, src: CP) usize {
    const src_len = util.strlen(src);
    var copy_len = src_len;
    if (copy_len >= dest_size) copy_len = dest_size - 1;
    @memcpy(dest[0..copy_len], src[0..copy_len]);
    dest[copy_len] = 0;
    return src_len;
}

inline fn bit(n: anytype) u32 {
    return @as(u32, 1) << @intCast(n);
}

/// Find an entry in the word_dict file for a specified word.
/// Returns null if no match, else returns 'word_end'
///
///  word   zero terminated word to match
///  word2  pointer to next word(s) in the input text (terminated by space)
///  flags  returns dictionary flags which are associated with a matched word
///  end_flags  indicates whether this is a retranslation after removing a suffix
/// Transpose the alphabet (e.g. Latin letters into 1..N codes) and compress to
/// 6 bits per character, as used by the compiled *_list.  `text` is modified
/// in place when every character could be transposed.
/// Returns number of bytes, bit 6: 1=used compression.
pub fn TransposeAlphabet(tr: *Translator, text: [*]u8) usize {
    const offset: i32 = tr.transpose_min - 1;
    const min = tr.transpose_min;
    const max = tr.transpose_max;
    var p: CP = text;
    var all_alpha = true;
    var buf: [defs.N_WORD_BYTES + 1]u8 = @splat(0);
    var bufix: usize = 0;
    var c: i32 = 0;
    while (true) {
        p += util.utf8_in(&c, p);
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
        if (!(c != 0 and bufix < defs.N_WORD_BYTES)) break;
    }
    buf[bufix] = 0;

    if (all_alpha) {
        // compress to 6 bits per character
        var acc: u32 = 0;
        var bits: u5 = 0;
        var i: usize = 0;
        var o: usize = 0;
        while (buf[i] != 0) : (i += 1) {
            acc = (acc << 6) +% (buf[i] & 0x3f);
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
        // NB: like the C code (memcpy without a NUL), the bytes of the original
        // word after the packed ones are left in place; HashDictionary hashes them.
        return o | 0x40;
    }
    return util.strlen(text);
}

fn LookupDict2(tr: *Translator, word: CP, word2: CP, phonetic: [*]u8, flags: *[2]u32, end_flags: u32, wtab: ?[*]const defs.WordTab, wtab_remaining: i32) ?CP {
    var condition_failed = false;
    var wflags: u32 = 0;

    if (wtab) |w| wflags = w[0].flags;

    const lookup_symbol = flags[1] & defs.FLAG_LOOKUP_SYMBOL;
    const word1 = word;
    var word_buf: [defs.N_WORD_BYTES + 1]u8 = @splat(0);
    var wlen: usize = undefined;
    var word_t: CP = word;
    if (tr.transpose_min > 0) {
        const sl = std.mem.sliceTo(word[0..defs.N_WORD_BYTES], 0);
        @memcpy(word_buf[0..sl.len], sl);
        word_buf[sl.len] = 0;
        wlen = TransposeAlphabet(tr, &word_buf);
        word_t = &word_buf;
    } else wlen = util.strlen(word);
    const word_orig = word;
    _ = word_orig;

    const hash: usize = @intCast(HashDictionary(word_t));
    var p: CP = tr.dict_hashtab[hash] orelse {
        flags[0] = 0;
        return null;
    };

    // Find the first entry in the list for this hash value which matches.
    // This corresponds to the last matching entry in the *_list file.
    while (p[0] != 0) {
        var next: CP = p + p[0];

        if ((p[1] & 0x7f) != wlen or !std.mem.eql(u8, word_t[0 .. wlen & 0x3f], (p + 2)[0 .. wlen & 0x3f])) {
            // bit 6 of wlen indicates whether the word has been compressed; so we need to match on this also.
            p = next;
            continue;
        }

        // found matching entry. Decode the phonetic string
        var word_end: CP = word2;

        var dictionary_flags: u32 = 0;
        var dictionary_flags2: u32 = 0;
        const no_phonemes = (p[1] & 0x80) != 0;

        p += (p[1] & 0x3f) + 2;

        var phoneme_len: usize = 0;
        if (no_phonemes) {
            phonetic[0] = 0;
        } else {
            phoneme_len = CopyBoundedPhoneticString(phonetic, defs.N_PHONEME_BYTES, p);
            p += phoneme_len + 1;
        }

        while (@intFromPtr(p) < @intFromPtr(next)) {
            // examine the flags which follow the phoneme string
            const flag = p[0];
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
                const n_chars: usize = @intFromPtr(next) - @intFromPtr(p);
                const skipwords: i32 = @as(i32, flag) - 80;

                // don't use the contraction if any of the words are emphasized
                //  or has an embedded command, such as MARK
                if (wtab) |w| {
                    if (wtab_remaining > skipwords) {
                        var ix: usize = 0;
                        while (ix <= @as(usize, @intCast(skipwords)) and w[ix].length != 0) : (ix += 1) {
                            if ((w[ix].flags & defs.FLAG_EMPHASIZED2) != 0) condition_failed = true;
                        }
                    }
                }

                if (!std.mem.eql(u8, word2[0..n_chars], p[0..n_chars])) condition_failed = true;

                if (condition_failed) {
                    p = next;
                    break;
                }

                dictionary_flags |= defs.FLAG_SKIPWORDS;
                st.dictionary_skipwords = skipwords;
                p = next;
                word_end = word2 + n_chars;
            } else if (flag > 64) {
                // stressed syllable information, put in bits 0-3
                dictionary_flags = (dictionary_flags & ~@as(u32, 0xf)) | (flag & 0xf);
                if ((flag & 0xc) == 0xc) dictionary_flags |= defs.FLAG_STRESS_END;
            } else if (flag >= 32) {
                dictionary_flags2 |= bit(flag - 32);
            } else {
                dictionary_flags |= bit(flag);
            }
        }
        next = p; // (unused after this point)

        if (condition_failed) {
            condition_failed = false;
            continue;
        }

        if ((end_flags & defs.FLAG_SUFX) == 0) {
            // no suffix has been removed
            if ((dictionary_flags2 & defs.FLAG_STEM) != 0) continue; // this word must have a suffix
        }

        if ((end_flags & defs.SUFX_P) != 0 and (dictionary_flags2 & (defs.FLAG_ONLY | defs.FLAG_ONLY_S)) != 0)
            continue; // $only or $onlys, don't match if a prefix has been removed

        if ((end_flags & defs.FLAG_SUFX) != 0) {
            // a suffix was removed from the word
            if ((dictionary_flags2 & defs.FLAG_ONLY) != 0) continue; // no match if any suffix

            if ((dictionary_flags2 & defs.FLAG_ONLY_S) != 0 and (end_flags & defs.FLAG_SUFX_S) == 0) {
                // only a 's' suffix allowed, but the suffix wasn't 's'
                continue;
            }
        }

        if ((dictionary_flags2 & defs.FLAG_CAPITAL) != 0) {
            if ((wflags & defs.FLAG_FIRST_UPPER) == 0) continue;
        }
        if ((dictionary_flags2 & defs.FLAG_ALLCAPS) != 0) {
            if ((wflags & defs.FLAG_ALL_UPPER) == 0) continue;
        }
        if ((dictionary_flags & defs.FLAG_NEEDS_DOT) != 0) {
            if ((wflags & defs.FLAG_HAS_DOT) == 0) continue;
        }

        if ((dictionary_flags2 & defs.FLAG_ATEND) != 0 and lookup_symbol == 0) {
            if (tr.beforeClauseEnd(word_end)) {
                // only use this pronunciation if it's the last word of the clause, or called from Lookup()
                continue;
            }
        }

        if ((dictionary_flags2 & defs.FLAG_ATSTART) != 0 and (wflags & defs.FLAG_FIRST_WORD) == 0) {
            // only use this pronunciation if it's the first word of a clause
            continue;
        }

        if ((dictionary_flags2 & defs.FLAG_SENTENCE) != 0 and (tr.clause_terminator & defs.CLAUSE_TYPE_SENTENCE) == 0) {
            // only if this clause is a sentence , i.e. terminator is {. ? !} not {, : :}
            continue;
        }

        if ((dictionary_flags2 & defs.FLAG_VERB) != 0) {
            // this is a verb-form pronunciation
            if (tr.expect_verb != 0 or (tr.expect_verb_s != 0 and (end_flags & defs.FLAG_SUFX_S) != 0)) {
                // OK, we are expecting a verb
                if (tr.translator_name == L('e', 'n') and (tr.prev_dict_flags[0] & defs.FLAG_ALT7_TRANS) != 0 and (end_flags & defs.FLAG_SUFX_S) != 0) {
                    // lang=en, don't use verb form after 'to' if the word has 's' suffix
                    continue;
                }
            } else {
                // don't use the 'verb' pronunciation unless we are expecting a verb
                continue;
            }
        }
        if ((dictionary_flags2 & defs.FLAG_PAST) != 0) {
            if (tr.expect_past == 0) {
                // don't use the 'past' pronunciation unless we are expecting past tense
                continue;
            }
        }
        if ((dictionary_flags2 & defs.FLAG_NOUN) != 0) {
            if (tr.expect_noun == 0 or (end_flags & defs.SUFX_V) != 0) {
                // don't use the 'noun' pronunciation unless we are expecting a noun
                continue;
            }
        }
        // FLAG_NATIVE: only one translator, so it always matches
        if ((dictionary_flags & defs.FLAG_ALT2_TRANS) != 0) {
            // language specific
            if (tr.translator_name == L('h', 'u') and (tr.prev_dict_flags[0] & defs.FLAG_ALT_TRANS) == 0) continue;
        }

        flags[0] = dictionary_flags | defs.FLAG_FOUND_ATTRIBUTES;
        flags[1] = dictionary_flags2;

        if (phoneme_len == 0) {
            return null; // no phoneme translation found here, only flags. So use rules
        }

        flags[0] |= defs.FLAG_FOUND; // this flag indicates word was found in dictionary

        var c: i32 = 0;
        const ix = util.utf8_in(&c, word1);
        if (word1[ix] == 0 and !util.IsAlpha(uw(c))) flags[0] |= defs.FLAG_MAX3;
        return word_end;
    }
    return null;
}

var word_replacement: [defs.N_WORD_BYTES]u8 = @splat(0);

/// Lookup a specified word in the word dictionary.
/// Returns phonetic data in 'phonetic' and bits in 'flags'
///
/// end_flags:  indicates if a suffix has been removed
pub fn LookupDictList(tr: *Translator, wordptr: *CP, ph_out: [*]u8, flags: *[2]u32, end_flags: u32, wtab: ?[*]const defs.WordTab, wtab_remaining: i32) i32 {
    var length: usize = 0;
    var word: [defs.N_WORD_BYTES]u8 = @splat(0);
    var word1: CP = wordptr.*;
    var word2: CP = word1;

    while (word2[0] != 0 and word2[utf8_nbytes(word2)] == ' ' and word2[utf8_nbytes(word2) + 1] == '.') {
        // look for an abbreviation of the form a.b.c
        // try removing the spaces between the dots and looking for a match
        const nbytes = utf8_nbytes(word2);
        if (nbytes + 1 > word.len - length) {
            // Too long abbreviation, leave as it is
            length = 0;
            break;
        }
        @memcpy(word[length..][0..nbytes], word2[0..nbytes]);
        length += nbytes;
        word[length] = '.';
        length += 1;
        word2 += nbytes + 3;
    }
    if (length > 0) {
        // found an abbreviation containing dots
        var nbytes: usize = 0;
        while (word2[nbytes] != 0 and word2[nbytes] != ' ') nbytes += 1;
        if (length + nbytes + 1 <= word.len) {
            @memcpy(word[length..][0..nbytes], word2[0..nbytes]);
            word[length + nbytes] = 0;
            const found = LookupDict2(tr, &word, word2, ph_out, flags, end_flags, wtab, wtab_remaining);
            if (found != null) {
                // set the skip words flag
                flags[0] |= defs.FLAG_SKIPWORDS;
                st.dictionary_skipwords = @intCast(length);
                return 1;
            }
        }
    }

    length = 0;
    while (length < defs.N_WORD_BYTES - 1) : (length += 1) {
        const c = word1[0];
        word1 += 1;
        if (c == 0 or c == ' ') break;

        if (c == '.' and length > 0 and util.IsDigit09(word[length - 1])) break; // needed for lang=hu, eg. "december 2.-ig"

        word[length] = c;
    }
    word[length] = 0;

    var found = LookupDict2(tr, &word, word1, ph_out, flags, end_flags, wtab, wtab_remaining);

    if ((flags[0] & defs.FLAG_MAX3) != 0) {
        const repeat = std.mem.sliceTo(&tr.phonemes_repeat, 0);
        if (std.mem.eql(u8, std.mem.sliceTo(ph_out[0..defs.N_PHONEME_BYTES], 0), repeat)) {
            tr.phonemes_repeat_count += 1;
            if (tr.phonemes_repeat_count > 3) ph_out[0] = 0;
        } else {
            const s = std.mem.sliceTo(ph_out[0..defs.N_PHONEME_BYTES], 0);
            const n = @min(s.len, tr.phonemes_repeat.len - 1);
            @memcpy(tr.phonemes_repeat[0..n], s[0..n]);
            tr.phonemes_repeat[n] = 0;
            tr.phonemes_repeat_count = 1;
        }
    } else tr.phonemes_repeat_count = 0;

    if (found == null and (flags[1] & defs.FLAG_ACCENT) != 0) {
        var letter: i32 = 0;
        var w2: CP = &word;
        if (w2[0] == '_') w2 += 1;
        const len = util.utf8_in(&letter, w2);
        numbers.LookupAccentedLetter(tr, uw(letter), ph_out, defs.N_PHONEME_BYTES);
        found = w2 + len;
    }

    if (found == null and length >= 2) {
        ph_out[0] = 0;

        // try modifications to find a recognised word
        if ((end_flags & defs.FLAG_SUFX_E_ADDED) != 0 and word[length - 1] == 'e') {
            // try removing an 'e' which has been added by RemoveEnding
            word[length - 1] = 0;
            found = LookupDict2(tr, &word, word1, ph_out, flags, end_flags, wtab, wtab_remaining);
        } else if ((end_flags & defs.SUFX_D) != 0 and word[length - 1] == word[length - 2]) {
            // try removing a double letter
            word[length - 1] = 0;
            found = LookupDict2(tr, &word, word1, ph_out, flags, end_flags, wtab, wtab_remaining);
        }
    }

    if (found) |fnd| {
        // if textmode is the default, then words which have phonemes are marked.
        if (tr.langopts.textmode) flags[0] ^= defs.FLAG_TEXTMODE;

        if ((flags[0] & defs.FLAG_TEXTMODE) != 0) {
            // the word translates to replacement text, not to phonemes

            if ((end_flags & defs.FLAG_ALLOW_TEXTMODE) != 0) {
                // only use replacement text if this is the original word, not if a prefix or suffix has been removed
                word_replacement[0] = 0;
                word_replacement[1] = ' ';
                const s = std.mem.sliceTo(ph_out[0 .. defs.N_PHONEME_BYTES], 0);
                const n = @min(s.len, word_replacement.len - 4);
                @memcpy(word_replacement[2..][0..n], s[0..n]);
                word_replacement[2 + n] = ' ';
                word_replacement[3 + n] = 0; // replacement word, preceded by zerochar and space

                wordptr.* = @as(CP, &word_replacement) + 2;
            }

            ph_out[0] = 0;
            return 0;
        }
        _ = fnd;
        return 1;
    }

    ph_out[0] = 0;
    return 0;
}

/// Look up in *_list, returns dictionary flags[0] and phonemes
pub fn Lookup(tr: *Translator, word: CP, ph_out: [*]u8, ph_out_size: usize) i32 {
    var flags0: i32 = 0;
    var flags: [2]u32 = .{ 0, defs.FLAG_LOOKUP_SYMBOL };
    var word1: CP = word;
    var ph_buf: [defs.N_WORD_PHONEMES]u8 = @splat(0);

    flags0 = LookupDictList(tr, &word1, &ph_buf, &flags, defs.FLAG_ALLOW_TEXTMODE, null, 0);
    if (flags0 != 0) flags0 = @bitCast(flags[0]);
    if (ph_out_size > 0) _ = CopyBoundedPhoneticString(ph_out, ph_out_size, &ph_buf);

    if ((flags[0] & defs.FLAG_TEXTMODE) != 0) {
        const say_as = st.option_sayas;
        st.option_sayas = 0; // don't speak replacement word as letter names
        // NOTE: TranslateRoman checks text[-2] and IsLetterGroup looks
        // for a heading \0, so pad the start of text to prevent
        // it reading data on the stack.
        var text: [80]u8 = @splat(0);
        text[1] = ' ';
        text[2] = ' ';
        const s = std.mem.sliceTo(word1[0..text.len - 3], 0);
        @memcpy(text[3..][0..s.len], s);
        text[3 + s.len] = 0;
        flags0 = @as(i32, @bitCast(translate.TranslateWord(tr, @as([*]u8, &text) + 3, null, null)));
        if (ph_out_size > 0) _ = CopyBoundedPhoneticString(ph_out, ph_out_size, &st.word_phonemes);
        st.option_sayas = say_as;
    }
    return flags0;
}

fn LookupFlags(tr: *Translator, word: CP, flags_out: *[2]u32) u32 {
    var buf: [100]u8 = @splat(0);
    var flags: [2]u32 = .{ 0, 0 };
    var word1: CP = word;

    _ = LookupDictList(tr, &word1, &buf, &flags, 0, null, 0);
    flags_out.* = flags;
    return flags[0];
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
pub fn RemoveEnding(tr: *Translator, word: [*]u8, end_type: u32, word_copy: ?[*]u8) u32 {
    var word_end: [*]u8 = word;
    var ending: [50]u8 = @splat(0);

    while (word_end[0] != ' ') : (word_end += 1) {
        // replace discarded 'e's
        if (word_end[0] == defs.REPLACED_E) word_end[0] = 'e';
    }
    var i: usize = @intFromPtr(word_end) - @intFromPtr(word);
    if (i >= defs.N_WORD_BYTES) i = defs.N_WORD_BYTES - 1;

    if (word_copy) |wc| {
        @memcpy(wc[0..i], word[0..i]);
        wc[i] = 0;
    }

    // look for multibyte characters to increase the number of bytes to remove
    var len_ending: usize = end_type & 0x3f; // num.of characters of the suffix
    {
        var k: usize = len_ending;
        while (k > 0) : (k -= 1) {
            word_end -= 1;
            while (@intFromPtr(word_end) >= @intFromPtr(word) and (word_end[0] & 0xc0) == 0x80) {
                word_end -= 1; // for multibyte characters
                len_ending += 1;
            }
        }
    }

    // remove bytes from the end of the word and replace them by spaces
    i = 0;
    while (i < len_ending and i < ending.len - 1) : (i += 1) {
        ending[i] = word_end[i];
        word_end[i] = ' ';
    }
    ending[i] = 0;
    word_end -= 1; // now pointing at last character of stem

    var end_flags: u32 = (end_type & 0xfff0) | defs.FLAG_SUFX;

    // add an 'e' to the stem if appropriate,
    // if  stem ends in vowel+consonant
    // or  stem ends in 'c'  (add 'e' to soften it)

    if ((end_type & defs.SUFX_I) != 0) {
        if (word_end[0] == 'i') word_end[0] = 'y';
    }

    if ((end_type & defs.SUFX_E) != 0) {
        if (tr.translator_name == L('e', 'n')) {
            // add 'e' to end of stem
            if (IsLetter(tr, (word_end - 1)[0], defs.LETTERGP_VOWEL2) and IsLetter(tr, word_end[0], 1)) {
                // vowel(incl.'y') + hard.consonant
                var excepted = false;
                for (add_e_exceptions) |p| {
                    const len = p.len;
                    if (@intFromPtr(word_end) + 1 >= @intFromPtr(word) + len and std.mem.eql(u8, p, (word_end + 1 - len)[0..len])) {
                        excepted = true;
                        break;
                    }
                }
                if (!excepted) end_flags |= defs.FLAG_SUFX_E_ADDED; // no exception found
            } else {
                for (add_e_additions) |p| {
                    const len = p.len;
                    if (@intFromPtr(word_end) + 1 >= @intFromPtr(word) + len and std.mem.eql(u8, p, (word_end + 1 - len)[0..len])) {
                        end_flags |= defs.FLAG_SUFX_E_ADDED;
                        break;
                    }
                }
            }
        } else if (tr.langopts.suffix_add_e != 0) end_flags |= defs.FLAG_SUFX_E_ADDED;

        if ((end_flags & defs.FLAG_SUFX_E_ADDED) != 0) {
            _ = util.utf8_out(@intCast(tr.langopts.suffix_add_e), word_end + 1);
        }
    }

    if ((end_type & defs.SUFX_V) != 0 and tr.expect_verb == 0) {
        tr.expect_verb = 1; // this suffix indicates the verb pronunciation
    }

    const ending_s = std.mem.sliceTo(&ending, 0);
    if (std.mem.eql(u8, ending_s, "s") or std.mem.eql(u8, ending_s, "es")) end_flags |= defs.FLAG_SUFX_S;

    if (ending[0] == '\'') end_flags &= ~@as(u32, defs.FLAG_SUFX); // don't consider 's as an added suffix

    return end_flags;
}


