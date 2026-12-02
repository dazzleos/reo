//! Interpreter for phoneme programs (the compiled phoneme definitions).
//! Only the front-end relevant parts are ported (no formant/sound lookups).
//!
//! A position in a phoneme list is `list: []Phoneme` plus an index `ix`,
//! so the list can be read forwards and backwards from it.

const std = @import("std");
const types = @import("../text/types.zig");
const translator = @import("../text/translator.zig");
const phoneme_table = @import("table.zig");

const Phoneme = types.Phoneme;
const PhonemeDef = phoneme_table.PhonemeDef;

pub const pd_fmt = 0;
pub const pd_wav = 1;
pub const pd_vwlstart = 2;
pub const pd_vwlend = 3;
pub const pd_addwav = 4;

pub const max_phoneme_data_param = 16;
pub const pd_insertphoneme = i_insert_phoneme;
pub const pd_appendphoneme = i_append_phoneme;
pub const pd_changephoneme = i_change_phoneme;
pub const pd_change_nextphoneme = i_replace_next_phoneme;
pub const pd_lengthmod = i_set_length;

pub const pd_fornextph = 0x2;
pub const pd_dontlengthen = 0x4;

pub const PhonemeData = struct {
    pd_control: i32 = 0,
    pd_param: [max_phoneme_data_param]i32 = @splat(0), // set from group 0 instructions
    sound_addr: [5]i32 = @splat(0),
    sound_param: [5]i32 = @splat(0),
    vowel_transition: [4]i32 = @splat(0),
    pitch_env: i32 = 0,
    amp_env: i32 = 0,
    ipa_string: [18]u8 = @splat(0),
};

pub const WordPhonemeData = struct {
    prev_vowel: Phoneme = .{},
};

// instructions
pub const instn_return = 0x0001;
pub const instn_continue = 0x0002;

// Group 0 instructions with 8 bit operand
pub const i_change_phoneme = 0x01;
pub const i_replace_next_phoneme = 0x02;
pub const i_insert_phoneme = 0x03;
pub const i_append_phoneme = 0x04;
pub const i_append_ifnextvowel = 0x05;
pub const i_voicing_switch = 0x06;
pub const i_pause_before = 0x07;
pub const i_pause_after = 0x08;
pub const i_length_mod = 0x09;
pub const i_set_length = 0x0a;
pub const i_long_length = 0x0b;
pub const i_add_length = 0x0c;
pub const i_ipa_name = 0x0d;

pub const i_change_if = 0x10; // 0x10 to 0x14

// conditions and jumps
pub const i_condition = 0x2000;
pub const i_or = 0x1000;
pub const i_not = 0x0003;

pub const i_jump = 0x6000;
pub const i_jump_false = 0x6800;
pub const i_switch_nextvowel = 0x6a00;
pub const i_switch_prevvowel = 0x6c00;
pub const max_jump = 255;

// multi-word instructions
pub const i_callph = 0x9100;
pub const i_pitchenv = 0x9200;
pub const i_ampenv = 0x9300;
pub const i_vowelin = 0xa100;
pub const i_vowelout = 0xa200;

pub const condition_is_phoneme_type = 0x00;
pub const condition_is_place_of_articulation = 0x20;
pub const condition_is_phflag_set = 0x40;
pub const condition_is_other = 0x80;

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

const zero_entry: Phoneme = .{};

/// list[i], or an all-zero entry if i is beyond the end of the list.
fn at(list: []const Phoneme, i: usize) *const Phoneme {
    return if (i < list.len) &list[i] else &zero_entry;
}

/// `changing`: the condition is for changing the phoneme.
fn stressCondition(tr: ?*translator.Translator, cur: *const Phoneme, next: ?*const Phoneme, condition: u32, changing: bool) bool {
    const condition_level = [4]i32{ 1, 2, 4, 15 };
    var pl: *const Phoneme = undefined;

    const ph0 = phoneme_table.phoneme_tab[cur.phcode];
    if (ph0 != null and ph0.?.type == .vowel) {
        pl = cur;
    } else {
        // consonant (or a phoneme from another table after a phoneme-table
        // switch), get stress from the following vowel
        const n = next orelse return false;
        const ph1 = phoneme_table.phoneme_tab[n.phcode];
        if (ph1 != null and ph1.?.type == .vowel)
            pl = n
        else
            return false; // no stress elevel for this consonant
    }

    var stress_level: i32 = pl.stresslevel & 0xf;

    if (tr) |t| {
        if (changing and cur.synthflags.dictionary and (t.langopts.param[types.lopt_reduce] & 1) == 0) {
            // change phoneme.  Don't change phonemes which are given for the word in the dictionary.
            return false;
        }

        if ((t.langopts.param[types.lopt_reduce] & 0x2) != 0 and stress_level >= pl.wordstress) {
            // treat the most stressed syllable in an unstressed word as stressed
            stress_level = types.stress_is_primary;
        }
    }

    if (condition == types.stress_is_primary)
        return stress_level >= pl.wordstress;

    if (condition == types.stress_is_secondary) {
        if (stress_level > types.stress_is_secondary)
            return true;
    } else {
        if (condition > 3) return false;
        if (stress_level < condition_level[condition])
            return true;
    }
    return false;
}

fn countVowelPosition(list: []const Phoneme, ix_in: usize) i32 {
    var count: i32 = 0;
    var ix = ix_in;
    while (true) {
        const p = &list[ix];
        if (p.ph != null and p.ph.?.type == .vowel)
            count += 1;
        if (p.sourceix != 0 or ix == 0)
            break;
        ix -= 1;
    }
    return count;
}

fn interpretCondition(tr: ?*translator.Translator, opts: InterpretOptions, list: []Phoneme, ix_in: usize, p_prog_in: usize, worddata: ?*WordPhonemeData) bool {
    // instruction: 2xxx, 3xxx

    // bits 8-10 = 0 to 5,  which phoneme, =6 the 'which' information is in the next instruction.
    // bit 11 = 0, bits 0-7 are a phoneme code
    // bit 11 = 1, bits 5-7 type of data, bits 0-4 data value

    // bits 8-10 = 7,  other conditions

    var p_prog = p_prog_in;
    const instn: u32 = phoneme_table.phonindex(p_prog) & 0xfff;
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
            which = phoneme_table.phonindex(p_prog);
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
                    const phw = phoneme_table.phoneme_tab[at(list, ix + w).phcode] orelse
                        // phoneme from another table after a phoneme-table switch;
                        // treat it as a boundary, there is no next vowel in this word
                        return false;
                    if (phw.type == .vowel) {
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

        const cur: *Phoneme = if (pv) &worddata.?.prev_vowel else &list[ix];

        if (opts.phoneme_mode) {
            // "change phonemes" pass
            cur.ph = phoneme_table.phoneme_tab[cur.phcode];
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
            const ph_data = phoneme_table.phoneme_tab[data];

            if (ph_data != null and ph_data.?.mnemonic == ph.mnemonic)
                return true;

            //  not an exact match, check for a vowel type (eg. #i )
            if (check_endtype and ph.type == .vowel)
                return data == ph.end_type; // prevPh() match on end_type
            return data == ph.start_type; // thisPh() or nextPh(), match on start_type
        }

        data = instn & 0x1f;

        const next_ptr: ?*const Phoneme = if (pv) null else at(list, ix + 1);

        switch (instn & 0xe0) {
            condition_is_phoneme_type => return @backingInt(ph.type) == data,
            condition_is_place_of_articulation => return ph.phflags.place == data,
            condition_is_phflag_set => return (ph.phflags.bits() & (@as(u32, 1) << @intCast(data))) != 0,
            condition_is_other => switch (data) {
                types.stress_is_diminished,
                types.stress_is_unstressed,
                types.stress_is_not_stressed,
                types.stress_is_secondary,
                types.stress_is_primary,
                => return stressCondition(tr, cur, next_ptr, data, false),
                isBreak => return ph.type == .pause or list[this_ix].synthflags.next_pause,
                isWordStart => return cur.sourceix != 0,
                isWordEnd => {
                    // a phoneme from another table (NULL ph) after a phoneme-table
                    // switch acts as a word boundary
                    const n = next_ptr orelse return true;
                    return n.sourceix != 0 or n.ph == null or n.ph.?.type == .pause;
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
                isNotVowel => return ph.type != .vowel,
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
                        if (list[i].ph.?.type == .vowel)
                            return false;
                    }
                },
                isVoiced => return ph.type == .vowel or ph.type == .liquid or ph.phflags.voiced,
                isFirstVowel => return !pv and countVowelPosition(list, ix) == 1,
                isSecondVowel => return !pv and countVowelPosition(list, ix) == 2,
                isTranslationGiven => return cur.synthflags.dictionary,
                else => {},
            },
            else => {},
        }
        return false;
    } else if (instn2 == 0xf) {
        // Other conditions
        switch (data) {
            1 => return opts.pre_voicing,
            else => {},
        }
    }
    return false;
}

fn switchOnVowelType(list: []const Phoneme, ix: usize, phdata: *PhonemeData, p_prog: *usize, instn_type: usize) void {
    var voweltype: i32 = undefined;

    if (instn_type == 2) {
        phdata.pd_control |= pd_fornextph;
        const ph = at(list, ix + 1).ph orelse return; // next phoneme is from another table (phoneme-table switch)
        voweltype = ph.start_type; // SwitchNextVowelType
    } else {
        if (ix == 0) return;
        const ph = list[ix - 1].ph orelse return; // previous phoneme is from another table (phoneme-table switch)
        voweltype = ph.end_type; // SwitchPrevVowelType
    }

    voweltype -= types.phon_voweltypes;
    if (voweltype >= 0 and voweltype < 6) {
        const prog = p_prog.* + @as(usize, @intCast(voweltype)) * 2;
        const p1: u32 = phoneme_table.phonindex(prog + 1);
        const p2: u32 = phoneme_table.phonindex(prog + 2);
        phdata.sound_addr[instn_type] = @intCast((((p1 & 0xf) << 16) + p2) * 4);
        const x: i8 = @bitCast(@as(u8, @truncate(p1 >> 4)));
        phdata.sound_param[instn_type] = x; // sign extend
    }

    p_prog.* += 12;
}

fn numInstnWords(prog: usize) usize {
    const n_words = [16]u8{ 0, 1, 0, 0, 1, 1, 0, 1, 1, 2, 4, 0, 0, 0, 0, 0 };

    const instn: u32 = phoneme_table.phonindex(prog);
    const instn_type = instn >> 12;
    var n: usize = n_words[instn_type];
    if (n > 0)
        return n;

    switch (instn_type) {
        0 => {
            if (((instn & 0xf00) >> 8) == i_ipa_name) {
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
            const instn2: u32 = phoneme_table.phonindex(prog + 2);
            if ((instn2 >> 12) == 0xf) {
                // This instruction is followed by addWav(), 2 more words
                return 4;
            }
            if (instn2 == instn_continue)
                return 3;
            return 2;
        },
    }
}

/// How interpretPhoneme runs a phoneme's program.
pub const InterpretOptions = struct {
    /// the condition "pre-voicing" holds
    pre_voicing: bool = false,
    /// phoneme mode (making the phoneme list): neighbouring phonemes are
    /// looked up in the current phoneme table, and a phoneme change ends it
    phoneme_mode: bool = false,
};

/// Interpret the program of the phoneme `list[ix]`.  list[ix].ph must be
/// non-null.
pub fn interpretPhoneme(tr: ?*translator.Translator, opts: InterpretOptions, list: []Phoneme, ix: usize, phdata: *PhonemeData, worddata: ?*WordPhonemeData) void {
    const max_return = 10;
    var n_return: usize = 0;
    var return_addr: [max_return]usize = undefined; // return address stack

    const plist = &list[ix];
    const ph = plist.ph.?;

    if (worddata) |wd| {
        if (plist.sourceix != 0) {
            // start of a word, reset word data
            wd.prev_vowel.ph = null;
        }
    }

    phdata.* = .{};
    phdata.pd_param[i_set_length] = ph.std_length;
    phdata.pd_param[i_length_mod] = ph.length_mod;

    if (ph.program == 0)
        return;

    var end_flag: i32 = 0;

    var prog: usize = ph.program;
    while (end_flag != 1) : (prog +%= 1) {
        var instn: u32 = phoneme_table.phonindex(prog);
        var instn2: u32 = (instn >> 8) & 0xf;

        switch (instn >> 12) {
            0 => { // 0xxx
                var data: i32 = @intCast(instn & 0xff);

                if (instn2 == 0) {
                    // instructions with no operand
                    switch (data) {
                        instn_return => end_flag = 1,
                        else => {}, // instn_continue, or an invalid instruction
                    }
                } else if (instn2 == i_append_ifnextvowel) {
                    // the next phoneme may not be in the current phoneme table (e.g.
                    // a phoneme from another table after a mid-clause phoneme-table
                    // switch); it cannot be shown to be a vowel, so don't append
                    const ph_next = phoneme_table.phoneme_tab[at(list, ix + 1).phcode];

                    if (ph_next != null and ph_next.?.type == .vowel)
                        phdata.pd_param[i_append_phoneme] = data;
                } else if (instn2 == i_add_length) {
                    if ((data & 0x80) != 0) {
                        // a negative value, do sign extension
                        data = -(0x100 - data);
                    }
                    phdata.pd_param[i_set_length] += data;
                } else if (instn2 == i_ipa_name) {
                    // followed by utf-8 characters, 2 per instn word
                    var k: usize = 0;
                    while (k < data and k < 16) : (k += 2) {
                        prog += 1;
                        const w = phoneme_table.phonindex(prog);
                        phdata.ipa_string[k] = @truncate(w >> 8);
                        phdata.ipa_string[k + 1] = @truncate(w & 0xff);
                    }
                    phdata.ipa_string[k] = 0;
                } else if (instn2 < max_phoneme_data_param) {
                    phdata.pd_param[instn2] = data;
                    if (instn2 == i_change_phoneme and opts.phoneme_mode) {
                        // found changePhoneme() in phoneme mode, exit
                        end_flag = 1;
                    }
                }
            },
            1 => {
                if (tr != null and instn2 < 8) {
                    // ChangeIf
                    if (stressCondition(tr, plist, at(list, ix + 1), instn2 & 7, true)) {
                        phdata.pd_param[i_change_phoneme] = @intCast(instn & 0xff);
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
                    var truth2 = interpretCondition(tr, opts, list, ix, prog, worddata);
                    prog += numInstnWords(prog);
                    if (phoneme_table.phonindex(prog) == i_not) {
                        truth2 = !truth2;
                        prog += 1;
                    }

                    if (or_flag != 0)
                        truth = truth or truth2
                    else
                        truth = truth and truth2;
                    or_flag = instn & 0x1000;
                    instn = phoneme_table.phonindex(prog);
                }

                if (!truth) {
                    if ((instn & 0xf800) == i_jump_false) {
                        prog += instn & 0xff;
                    } else {
                        // instruction after a condition is not JUMP_FALSE, so skip the instruction.
                        prog += numInstnWords(prog);
                        if ((phoneme_table.phonindex(prog) & 0xfe00) == 0x6000)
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
                const data: usize = ((instn & 0xf) << 16) + phoneme_table.phonindex(prog + 1);
                prog += 1;
                switch (instn2) {
                    1 => {
                        // call a procedure or another phoneme
                        if (n_return < max_return) {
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

                const p0: u32 = phoneme_table.phonindex(prog);
                const p1: u32 = phoneme_table.phonindex(prog + 1);
                const p2: u32 = phoneme_table.phonindex(prog + 2);
                const p3: u32 = phoneme_table.phonindex(prog + 3);
                phdata.vowel_transition[k] = @bitCast(((p0 & 0xff) << 16) + p1);
                phdata.vowel_transition[k + 1] = @bitCast((p2 << 16) + p3);
                prog += 3;
            },
            11, 12, 13, 14, 15 => { // FMT, WAV, VowelStart, VowelEnd, addWav
                instn2 = (instn >> 12) - 11;
                phdata.sound_addr[instn2] = @intCast(((instn & 0xf) << 18) + (@as(u32, phoneme_table.phonindex(prog + 1)) << 2));
                const param_u: u32 = (instn >> 4) & 0xff;
                const param_sc: i8 = @bitCast(@as(u8, @intCast(param_u)));
                phdata.sound_param[instn2] = @intCast(param_u);
                prog += 1;

                const nxt: u32 = phoneme_table.phonindex(prog + 1);
                if (nxt != instn_continue) {
                    if (instn2 < 2) {
                        // FMT() and WAV() imply Return
                        end_flag = 1;
                        if ((nxt >> 12) == 0xf) {
                            // Return after the following addWav()
                            end_flag = 2;
                        }
                    } else if (instn2 == pd_addwav) {
                        // addWav(), return if previous instruction was FMT() or WAV()
                        end_flag -= 1;
                    }

                    if (instn2 == pd_vwlstart or instn2 == pd_vwlend) {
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
        if (plist.type == .vowel)
            wd.prev_vowel = plist.*;
    }

    plist.std_length = @truncate(@as(u32, @bitCast(phdata.pd_param[i_set_length])));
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
pub fn interpretPhoneme2WithData(phcode: u8, ph: ?*const PhonemeDef, phdata: *PhonemeData) void {
    var plist: [6]Phoneme = @splat(.{});
    const p = ph orelse {
        phdata.* = .{};
        return;
    };

    for (&plist) |*e| {
        e.phcode = types.phon_pause;
        e.ph = phoneme_table.phoneme_tab[types.phon_pause];
    }

    plist[1].phcode = phcode;
    plist[1].ph = p;
    plist[2].sourceix = 1;

    interpretPhoneme(null, .{}, &plist, 1, phdata, null);
}

/// Prefer the phoneme resolved while the word's own table was current.
pub fn tonePhoneme(plist: *const Phoneme) ?*const PhonemeDef {
    if (plist.tone_ph_data != null)
        return plist.tone_ph_data;
    return phoneme_table.phoneme_tab[plist.tone_ph];
}
