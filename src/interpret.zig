// Ported from eSpeak NG (synthdata.c: StressCondition, CountVowelPosition,
// InterpretCondition, SwitchOnVowelType, NumInstnWords, InterpretPhoneme,
// InterpretPhoneme2*; synthesize.h: PHONEME_DATA, WORD_PH_DATA, instructions).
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

//! Interpreter for phoneme programs (the compiled phoneme definitions).
//! Only the front-end relevant parts are ported (no formant/sound lookups).
//!
//! A phoneme list pointer `plist` of the C code is represented as
//! `list: []PhonemeList` plus an index `ix`; `plist_start` is always
//! `list[0]`, so the list can be indexed forwards and backwards.

const std = @import("std");
const defs = @import("translate_defs.zig");
const st = @import("translate_state.zig");
const phonemes = @import("phonemes.zig");

const PhonemeList = defs.PhonemeList;
const PhonemeTab = phonemes.PhonemeTab;

pub const pd_FMT = 0;
pub const pd_WAV = 1;
pub const pd_VWLSTART = 2;
pub const pd_VWLEND = 3;
pub const pd_ADDWAV = 4;

pub const N_PHONEME_DATA_PARAM = 16;
pub const pd_INSERTPHONEME = i_INSERT_PHONEME;
pub const pd_APPENDPHONEME = i_APPEND_PHONEME;
pub const pd_CHANGEPHONEME = i_CHANGE_PHONEME;
pub const pd_CHANGE_NEXTPHONEME = i_REPLACE_NEXT_PHONEME;
pub const pd_LENGTHMOD = i_SET_LENGTH;

pub const pd_FORNEXTPH = 0x2;
pub const pd_DONTLENGTHEN = 0x4;

pub const PhonemeData = struct {
    pd_control: i32 = 0,
    pd_param: [N_PHONEME_DATA_PARAM]i32 = @splat(0), // set from group 0 instructions
    sound_addr: [5]i32 = @splat(0),
    sound_param: [5]i32 = @splat(0),
    vowel_transition: [4]i32 = @splat(0),
    pitch_env: i32 = 0,
    amp_env: i32 = 0,
    ipa_string: [18]u8 = @splat(0),
};

pub const WordPhData = struct {
    prev_vowel: PhonemeList = .{},
};

// instructions
pub const INSTN_RETURN = 0x0001;
pub const INSTN_CONTINUE = 0x0002;

// Group 0 instructions with 8 bit operand
pub const i_CHANGE_PHONEME = 0x01;
pub const i_REPLACE_NEXT_PHONEME = 0x02;
pub const i_INSERT_PHONEME = 0x03;
pub const i_APPEND_PHONEME = 0x04;
pub const i_APPEND_IFNEXTVOWEL = 0x05;
pub const i_VOICING_SWITCH = 0x06;
pub const i_PAUSE_BEFORE = 0x07;
pub const i_PAUSE_AFTER = 0x08;
pub const i_LENGTH_MOD = 0x09;
pub const i_SET_LENGTH = 0x0a;
pub const i_LONG_LENGTH = 0x0b;
pub const i_ADD_LENGTH = 0x0c;
pub const i_IPA_NAME = 0x0d;

pub const i_CHANGE_IF = 0x10; // 0x10 to 0x14

// conditions and jumps
pub const i_CONDITION = 0x2000;
pub const i_OR = 0x1000;
pub const i_NOT = 0x0003;

pub const i_JUMP = 0x6000;
pub const i_JUMP_FALSE = 0x6800;
pub const i_SWITCH_NEXTVOWEL = 0x6a00;
pub const i_SWITCH_PREVVOWEL = 0x6c00;
pub const MAX_JUMP = 255;

// multi-word instructions
pub const i_CALLPH = 0x9100;
pub const i_PITCHENV = 0x9200;
pub const i_AMPENV = 0x9300;
pub const i_VOWELIN = 0xa100;
pub const i_VOWELOUT = 0xa200;

pub const CONDITION_IS_PHONEME_TYPE = 0x00;
pub const CONDITION_IS_PLACE_OF_ARTICULATION = 0x20;
pub const CONDITION_IS_PHFLAG_SET = 0x40;
pub const CONDITION_IS_OTHER = 0x80;

pub const isAfterStress = 9;
pub const isNotVowel = 10;
pub const isFinalVowel = 11;
pub const isVoiced = 12; // voiced consonant, or vowel
pub const isFirstVowel = 13;
pub const isSecondVowel = 14;
pub const isTranslationGiven = 16; // phoneme translation given in **_list or as [[...]]
pub const isBreak = 17; // pause phoneme or (stop/vstop/vfric not followed by vowel or (liquid in same word))
pub const isWordStart = 18;
pub const isWordEnd = 19;

const zero_entry: PhonemeList = .{};

/// list[i], or an all-zero entry if i is beyond the end of the list.
fn at(list: []const PhonemeList, i: usize) *const PhonemeList {
    return if (i < list.len) &list[i] else &zero_entry;
}

fn stressCondition(tr: ?*const st.Translator, cur: *const PhonemeList, next: ?*const PhonemeList, condition: u32, control: u32) bool {
    const condition_level = [4]i32{ 1, 2, 4, 15 };
    var pl: *const PhonemeList = undefined;

    const ph0 = phonemes.phoneme_tab[cur.phcode];
    if (ph0 != null and ph0.?.type == defs.phVOWEL) {
        pl = cur;
    } else {
        // consonant (or a phoneme from another table after a phoneme-table
        // switch), get stress from the following vowel
        const n = next orelse return false;
        const ph1 = phonemes.phoneme_tab[n.phcode];
        if (ph1 != null and ph1.?.type == defs.phVOWEL)
            pl = n
        else
            return false; // no stress elevel for this consonant
    }

    var stress_level: i32 = pl.stresslevel & 0xf;

    if (tr) |t| {
        if ((control & 1) != 0 and (cur.synthflags & defs.SFLAG_DICTIONARY) != 0 and (t.langopts.param[defs.LOPT_REDUCE] & 1) == 0) {
            // change phoneme.  Don't change phonemes which are given for the word in the dictionary.
            return false;
        }

        if ((t.langopts.param[defs.LOPT_REDUCE] & 0x2) != 0 and stress_level >= pl.wordstress) {
            // treat the most stressed syllable in an unstressed word as stressed
            stress_level = defs.STRESS_IS_PRIMARY;
        }
    }

    if (condition == defs.STRESS_IS_PRIMARY)
        return stress_level >= pl.wordstress;

    if (condition == defs.STRESS_IS_SECONDARY) {
        if (stress_level > defs.STRESS_IS_SECONDARY)
            return true;
    } else {
        if (condition > 3) return false;
        if (stress_level < condition_level[condition])
            return true;
    }
    return false;
}

fn countVowelPosition(list: []const PhonemeList, ix_in: usize) i32 {
    var count: i32 = 0;
    var ix = ix_in;
    while (true) {
        const p = &list[ix];
        if (p.ph != null and p.ph.?.type == defs.phVOWEL)
            count += 1;
        if (p.sourceix != 0 or ix == 0)
            break;
        ix -= 1;
    }
    return count;
}

fn interpretCondition(tr: ?*const st.Translator, control: u32, list: []PhonemeList, ix_in: usize, p_prog_in: usize, worddata: ?*WordPhData) bool {
    // instruction: 2xxx, 3xxx

    // bits 8-10 = 0 to 5,  which phoneme, =6 the 'which' information is in the next instruction.
    // bit 11 = 0, bits 0-7 are a phoneme code
    // bit 11 = 1, bits 5-7 type of data, bits 0-4 data value

    // bits 8-10 = 7,  other conditions

    var p_prog = p_prog_in;
    const instn: u32 = phonemes.phonindex(p_prog) & 0xfff;
    var data: u32 = instn & 0xff;
    const instn2: u32 = instn >> 8;

    if (instn2 < 14) {
        const this_ix = ix_in;
        var ix = ix_in;
        var pv = false; // plist points at worddata.prev_vowel
        var which: u32 = instn2 % 7;

        if (which == 6) {
            // the 'which' code is in the next instruction
            p_prog += 1;
            which = phonemes.phonindex(p_prog);
        }

        if (which == 4) {
            // nextPhW not word boundary
            if (at(list, ix + 1).sourceix != 0)
                return false;
        }
        if (which == 5) {
            // prevPhW, not word boundary
            if (at(list, ix).sourceix != 0)
                return false;
        }
        if (which == 6) {
            // next2PhW, not word boundary
            if (at(list, ix + 1).sourceix != 0 or at(list, ix + 2).sourceix != 0)
                return false;
        }

        var check_endtype = false;
        switch (which) {
            0, 5 => { // prevPh, prevPhW
                if (ix < 1)
                    return false;
                ix -= 1;
                check_endtype = true;
            },
            1 => {}, // thisPh
            2, 4 => ix += 1, // nextPh, nextPhW
            3, 6 => ix += 2, // next2Ph, next2PhW
            7 => {
                // nextVowel, not word boundary
                var w: usize = 1;
                while (true) : (w += 1) {
                    if (at(list, ix + w).sourceix != 0)
                        return false;
                    const phw = phonemes.phoneme_tab[at(list, ix + w).phcode] orelse
                        // phoneme from another table after a phoneme-table switch;
                        // treat it as a boundary, there is no next vowel in this word
                        return false;
                    if (phw.type == defs.phVOWEL) {
                        ix += w;
                        break;
                    }
                }
            },
            8 => { // prevVowel in this word
                const wd = worddata orelse return false;
                if (wd.prev_vowel.ph == null)
                    return false; // no previous vowel
                pv = true;
                check_endtype = true;
            },
            9 => { // next3PhW
                var k: usize = 1;
                while (k <= 3) : (k += 1) {
                    if (at(list, ix + k).sourceix != 0)
                        return false;
                }
                ix += 3;
            },
            10 => { // prev2PhW
                if (ix < 2)
                    return false;
                if (list[ix].sourceix != 0 or list[ix - 1].sourceix != 0)
                    return false;
                ix -= 2;
                check_endtype = true;
            },
            else => {},
        }

        if (!pv and ix >= list.len)
            return false;

        if (which == 0 or which == 5) {
            if (list[ix].phcode == 1) {
                if (ix == 0)
                    return false;
                // This is a NULL phoneme, a phoneme has been deleted so look at the previous phoneme
                ix -= 1;
            }
        }

        const cur: *PhonemeList = if (pv) &worddata.?.prev_vowel else &list[ix];

        if ((control & 0x100) != 0) {
            // "change phonemes" pass
            cur.ph = phonemes.phoneme_tab[cur.phcode];
        }
        const ph = cur.ph orelse
            // the neighbouring phoneme is not in the current phoneme table
            // (e.g. a phoneme from another table after a mid-clause phoneme-table
            // switch); it cannot satisfy a condition, so treat it as not matching
            return false;

        if (instn2 < 7) {
            // 'data' is a phoneme number
            // it may not be in the current phoneme table either (same reason as
            // above), in which case no exact match is possible, but 'data' is
            // still meaningful as a vowel type below
            const ph_data = phonemes.phoneme_tab[data];

            if (ph_data != null and ph_data.?.mnemonic == ph.mnemonic)
                return true;

            //  not an exact match, check for a vowel type (eg. #i )
            if (check_endtype and ph.type == defs.phVOWEL)
                return data == ph.end_type; // prevPh() match on end_type
            return data == ph.start_type; // thisPh() or nextPh(), match on start_type
        }

        data = instn & 0x1f;

        const next_ptr: ?*const PhonemeList = if (pv) null else at(list, ix + 1);

        switch (instn & 0xe0) {
            CONDITION_IS_PHONEME_TYPE => return ph.type == data,
            CONDITION_IS_PLACE_OF_ARTICULATION => return ((ph.phflags >> 16) & 0xf) == data,
            CONDITION_IS_PHFLAG_SET => return (ph.phflags & (@as(u32, 1) << @intCast(data))) != 0,
            CONDITION_IS_OTHER => switch (data) {
                defs.STRESS_IS_DIMINISHED,
                defs.STRESS_IS_UNSTRESSED,
                defs.STRESS_IS_NOT_STRESSED,
                defs.STRESS_IS_SECONDARY,
                defs.STRESS_IS_PRIMARY,
                => return stressCondition(tr, cur, next_ptr, data, 0),
                isBreak => return ph.type == defs.phPAUSE or (list[this_ix].synthflags & defs.SFLAG_NEXT_PAUSE) != 0,
                isWordStart => return cur.sourceix != 0,
                isWordEnd => {
                    // a phoneme from another table (NULL ph) after a phoneme-table
                    // switch acts as a word boundary
                    const n = next_ptr orelse return true;
                    return n.sourceix != 0 or n.ph == null or n.ph.?.type == defs.phPAUSE;
                },
                isAfterStress => {
                    if (cur.sourceix != 0 or pv)
                        return false;
                    var i = ix;
                    while (true) {
                        if (i == 0)
                            return false;
                        i -= 1;
                        if ((list[i].stresslevel & 0xf) >= 4)
                            return true;
                        if (list[i].sourceix != 0)
                            break;
                    }
                    return false;
                },
                isNotVowel => return ph.type != defs.phVOWEL,
                isFinalVowel => {
                    if (pv) return true;
                    var i = ix;
                    while (true) {
                        i += 1;
                        if (i >= list.len)
                            return true;
                        if (list[i].sourceix != 0)
                            return true; // start of next word, without finding another vowel
                        if (list[i].ph == null)
                            return true; // reached another phoneme table, no more vowels in this word
                        if (list[i].ph.?.type == defs.phVOWEL)
                            return false;
                    }
                },
                isVoiced => return ph.type == defs.phVOWEL or ph.type == defs.phLIQUID or (ph.phflags & defs.phVOICED) != 0,
                isFirstVowel => return !pv and countVowelPosition(list, ix) == 1,
                isSecondVowel => return !pv and countVowelPosition(list, ix) == 2,
                isTranslationGiven => return (cur.synthflags & defs.SFLAG_DICTIONARY) != 0,
                else => {},
            },
            else => {},
        }
        return false;
    } else if (instn2 == 0xf) {
        // Other conditions
        switch (data) {
            1 => return (control & 1) != 0, // PreVoicing
            else => {},
        }
    }
    return false;
}

fn switchOnVowelType(list: []const PhonemeList, ix: usize, phdata: *PhonemeData, p_prog: *usize, instn_type: usize) void {
    var voweltype: i32 = undefined;

    if (instn_type == 2) {
        phdata.pd_control |= pd_FORNEXTPH;
        const ph = at(list, ix + 1).ph orelse return; // next phoneme is from another table (phoneme-table switch)
        voweltype = ph.start_type; // SwitchNextVowelType
    } else {
        if (ix == 0) return;
        const ph = list[ix - 1].ph orelse return; // previous phoneme is from another table (phoneme-table switch)
        voweltype = ph.end_type; // SwitchPrevVowelType
    }

    voweltype -= defs.phonVOWELTYPES;
    if (voweltype >= 0 and voweltype < 6) {
        const prog = p_prog.* + @as(usize, @intCast(voweltype)) * 2;
        const p1: u32 = phonemes.phonindex(prog + 1);
        const p2: u32 = phonemes.phonindex(prog + 2);
        phdata.sound_addr[instn_type] = @intCast((((p1 & 0xf) << 16) + p2) * 4);
        const x: i8 = @bitCast(@as(u8, @truncate(p1 >> 4)));
        phdata.sound_param[instn_type] = x; // sign extend
    }

    p_prog.* += 12;
}

fn numInstnWords(prog: usize) usize {
    const n_words = [16]u8{ 0, 1, 0, 0, 1, 1, 0, 1, 1, 2, 4, 0, 0, 0, 0, 0 };

    const instn: u32 = phonemes.phonindex(prog);
    const instn_type = instn >> 12;
    var n: usize = n_words[instn_type];
    if (n > 0)
        return n;

    switch (instn_type) {
        0 => {
            if (((instn & 0xf00) >> 8) == i_IPA_NAME) {
                n = ((instn & 0xff) + 1) / 2;
                return n + 1;
            }
            return 1;
        },
        6 => {
            const type2 = (instn & 0xf00) >> 9;
            if (type2 == 5 or type2 == 6)
                return 12; // switch on vowel type
            return 1;
        },
        2, 3 => {
            // a condition, check for a 2-word instruction
            const m = instn & 0x0f00;
            if (m == 0x600 or m == 0x0d00)
                return 2;
            return 1;
        },
        else => {
            // instn_type 11 to 15, 2 words
            const instn2: u32 = phonemes.phonindex(prog + 2);
            if ((instn2 >> 12) == 0xf) {
                // This instruction is followed by addWav(), 2 more words
                return 4;
            }
            if (instn2 == INSTN_CONTINUE)
                return 3;
            return 2;
        },
    }
}

/// Interpret the program of the phoneme `list[ix]`; `list[0]` is plist_start.
/// control: bit 0: PreVoicing, bit 8: change phonemes.
/// list[ix].ph must be non-null.
pub fn interpretPhoneme(tr: ?*const st.Translator, control: u32, list: []PhonemeList, ix: usize, phdata: *PhonemeData, worddata: ?*WordPhData) void {
    const N_RETURN = 10;
    var n_return: usize = 0;
    var return_addr: [N_RETURN]usize = undefined; // return address stack

    const plist = &list[ix];
    const ph = plist.ph.?;

    if (worddata) |wd| {
        if (plist.sourceix != 0) {
            // start of a word, reset word data
            wd.prev_vowel.ph = null;
        }
    }

    phdata.* = .{};
    phdata.pd_param[i_SET_LENGTH] = ph.std_length;
    phdata.pd_param[i_LENGTH_MOD] = ph.length_mod;

    if (ph.program == 0)
        return;

    var end_flag: i32 = 0;

    var prog: usize = ph.program;
    while (end_flag != 1) : (prog +%= 1) {
        var instn: u32 = phonemes.phonindex(prog);
        var instn2: u32 = (instn >> 8) & 0xf;

        switch (instn >> 12) {
            0 => { // 0xxx
                var data: i32 = @intCast(instn & 0xff);

                if (instn2 == 0) {
                    // instructions with no operand
                    switch (data) {
                        INSTN_RETURN => end_flag = 1,
                        else => {}, // INSTN_CONTINUE, or an invalid instruction
                    }
                } else if (instn2 == i_APPEND_IFNEXTVOWEL) {
                    // the next phoneme may not be in the current phoneme table (e.g.
                    // a phoneme from another table after a mid-clause phoneme-table
                    // switch); it cannot be shown to be a vowel, so don't append
                    const ph_next = phonemes.phoneme_tab[at(list, ix + 1).phcode];

                    if (ph_next != null and ph_next.?.type == defs.phVOWEL)
                        phdata.pd_param[i_APPEND_PHONEME] = data;
                } else if (instn2 == i_ADD_LENGTH) {
                    if ((data & 0x80) != 0) {
                        // a negative value, do sign extension
                        data = -(0x100 - data);
                    }
                    phdata.pd_param[i_SET_LENGTH] += data;
                } else if (instn2 == i_IPA_NAME) {
                    // followed by utf-8 characters, 2 per instn word
                    var k: usize = 0;
                    while (k < data and k < 16) : (k += 2) {
                        prog += 1;
                        const w = phonemes.phonindex(prog);
                        phdata.ipa_string[k] = @truncate(w >> 8);
                        phdata.ipa_string[k + 1] = @truncate(w & 0xff);
                    }
                    phdata.ipa_string[k] = 0;
                } else if (instn2 < N_PHONEME_DATA_PARAM) {
                    phdata.pd_param[instn2] = data;
                    if (instn2 == i_CHANGE_PHONEME and (control & 0x100) != 0) {
                        // found ChangePhoneme() in PhonemeList mode, exit
                        end_flag = 1;
                    }
                }
            },
            1 => {
                if (tr != null and instn2 < 8) {
                    // ChangeIf
                    if (stressCondition(tr, plist, at(list, ix + 1), instn2 & 7, 1)) {
                        phdata.pd_param[i_CHANGE_PHONEME] = @intCast(instn & 0xff);
                        end_flag = 1; // change phoneme, exit
                    }
                }
            },
            2, 3 => {
                // conditions
                var or_flag: u32 = 0;
                var truth = true;
                while ((instn & 0xe000) == 0x2000) {
                    // process a sequence of conditions, using  boolean accumulator
                    var truth2 = interpretCondition(tr, control, list, ix, prog, worddata);
                    prog += numInstnWords(prog);
                    if (phonemes.phonindex(prog) == i_NOT) {
                        truth2 = !truth2;
                        prog += 1;
                    }

                    if (or_flag != 0)
                        truth = truth or truth2
                    else
                        truth = truth and truth2;
                    or_flag = instn & 0x1000;
                    instn = phonemes.phonindex(prog);
                }

                if (!truth) {
                    if ((instn & 0xf800) == i_JUMP_FALSE) {
                        prog += instn & 0xff;
                    } else {
                        // instruction after a condition is not JUMP_FALSE, so skip the instruction.
                        prog += numInstnWords(prog);
                        if ((phonemes.phonindex(prog) & 0xfe00) == 0x6000)
                            prog += 1; // and skip ELSE jump
                    }
                }
                prog -%= 1;
            },
            6 => {
                // JUMP
                switch (instn2 >> 1) {
                    0 => prog = prog +% (instn & 0xff) -% 1,
                    4 => {}, // conditional jumps should have been processed in the Condition section
                    5 => switchOnVowelType(list, ix, phdata, &prog, 2), // NexttVowelStarts
                    6 => switchOnVowelType(list, ix, phdata, &prog, 3), // PrevVowelTypeEndings
                    else => {},
                }
            },
            9 => {
                const data: usize = ((instn & 0xf) << 16) + phonemes.phonindex(prog + 1);
                prog += 1;
                switch (instn2) {
                    1 => {
                        // call a procedure or another phoneme
                        if (n_return < N_RETURN) {
                            return_addr[n_return] = prog;
                            n_return += 1;
                            prog = data -% 1;
                        }
                    },
                    2 => phdata.pitch_env = @intCast(data), // pitch envelope
                    3 => phdata.amp_env = @intCast(data), // amplitude envelope
                    else => {},
                }
            },
            10 => { //  Vowelin, Vowelout
                const k: usize = if (instn2 == 1) 0 else 2;

                const p0: u32 = phonemes.phonindex(prog);
                const p1: u32 = phonemes.phonindex(prog + 1);
                const p2: u32 = phonemes.phonindex(prog + 2);
                const p3: u32 = phonemes.phonindex(prog + 3);
                phdata.vowel_transition[k] = @bitCast(((p0 & 0xff) << 16) + p1);
                phdata.vowel_transition[k + 1] = @bitCast((p2 << 16) + p3);
                prog += 3;
            },
            11, 12, 13, 14, 15 => { // FMT, WAV, VowelStart, VowelEnd, addWav
                instn2 = (instn >> 12) - 11;
                phdata.sound_addr[instn2] = @intCast(((instn & 0xf) << 18) + (@as(u32, phonemes.phonindex(prog + 1)) << 2));
                const param_u: u32 = (instn >> 4) & 0xff;
                const param_sc: i8 = @bitCast(@as(u8, @intCast(param_u)));
                phdata.sound_param[instn2] = @intCast(param_u);
                prog += 1;

                const nxt: u32 = phonemes.phonindex(prog + 1);
                if (nxt != INSTN_CONTINUE) {
                    if (instn2 < 2) {
                        // FMT() and WAV() imply Return
                        end_flag = 1;
                        if ((nxt >> 12) == 0xf) {
                            // Return after the following addWav()
                            end_flag = 2;
                        }
                    } else if (instn2 == pd_ADDWAV) {
                        // addWav(), return if previous instruction was FMT() or WAV()
                        end_flag -= 1;
                    }

                    if (instn2 == pd_VWLSTART or instn2 == pd_VWLEND) {
                        // VowelStart or VowelEnding.
                        phdata.sound_param[instn2] = param_sc; // sign extend
                    }
                }
            },
            else => {}, // invalid instruction
        }

        if (end_flag == 1 and n_return > 0) {
            // return from called procedure or phoneme
            end_flag = 0;
            n_return -= 1;
            prog = return_addr[n_return];
        }
    }

    if (worddata) |wd| {
        if (plist.type == defs.phVOWEL)
            wd.prev_vowel = plist.*;
    }

    plist.std_length = @truncate(@as(u32, @bitCast(phdata.pd_param[i_SET_LENGTH])));
    if (phdata.sound_addr[0] != 0) {
        plist.phontab_addr = @bitCast(phdata.sound_addr[0]); // FMT address
        plist.sound_param = phdata.sound_param[0];
    } else {
        plist.phontab_addr = @bitCast(phdata.sound_addr[1]); // WAV address
        plist.sound_param = phdata.sound_param[1];
    }
}

/// Examine the program of a single isolated phoneme. The caller may pass
/// a resolved phoneme from an alternate table; the numeric code alone is
/// table-local and is unsafe after the base table has been restored.
pub fn interpretPhoneme2WithData(phcode: u8, ph: ?*const PhonemeTab, phdata: *PhonemeData) void {
    var plist: [6]PhonemeList = @splat(.{});
    const p = ph orelse {
        phdata.* = .{};
        return;
    };

    for (&plist) |*e| {
        e.phcode = defs.phonPAUSE;
        e.ph = phonemes.phoneme_tab[defs.phonPAUSE];
    }

    plist[1].phcode = phcode;
    plist[1].ph = p;
    plist[2].sourceix = 1;

    interpretPhoneme(null, 0, &plist, 1, phdata, null);
}

pub fn interpretPhoneme2(phcode: u8, phdata: *PhonemeData) void {
    interpretPhoneme2WithData(phcode, phonemes.phoneme_tab[phcode], phdata);
}

/// Prefer the phoneme resolved while the word's own table was current.
pub fn tonePhoneme(plist: *const PhonemeList) ?*const PhonemeTab {
    if (plist.tone_ph_data != null)
        return plist.tone_ph_data;
    return phonemes.phoneme_tab[plist.tone_ph];
}
