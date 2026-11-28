// Ported from eSpeak NG (phonemelist.c: MakePhonemeList, SubstitutePhonemes,
// SetRegressiveVoicing, ReInterpretPhoneme).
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

//! Converts the first stage phoneme list (`state.ph_list2`) of a clause into
//! the final phoneme list (`state.phoneme_list`).

const std = @import("std");
const defs = @import("translate_defs.zig");
const st = @import("translate_state.zig");
const phonemes = @import("phonemes.zig");
const interp = @import("interpret.zig");

const PhonemeList = defs.PhonemeList;
const PhonemeTab = phonemes.PhonemeTab;

const PITCHfall = 0; // standard pitch envelope

const pause_phonemes = [8]u8{
    0,
    defs.phonPAUSE_VSHORT,
    defs.phonPAUSE_SHORT,
    defs.phonPAUSE,
    defs.phonPAUSE_LONG,
    defs.phonGLOTTALSTOP,
    defs.phonPAUSE_LONG,
    defs.phonPAUSE_LONG,
};

/// A phoneme replacement specified by a voice (REPLACE_PHONEMES).
pub const ReplacePhoneme = struct {
    old_ph: u8,
    new_ph: u8,
    /// bit 0: only at the end of a word; bit 1: not in stressed syllables;
    /// bit 2: only at the start of a word
    type: u8,
};

pub const N_REPLACE_PHONEMES = 60;
pub var replace_phonemes: [N_REPLACE_PHONEMES]ReplacePhoneme = undefined;
pub var n_replace_phonemes: usize = 0;

/// Set up the en-us voice's `replace 03 I i` and `replace 03 I2 i` lines.
/// Call after the en-us phoneme table has been selected.
pub fn initReplacePhonemes() void {
    n_replace_phonemes = 0;
    const new_ph = phonemes.lookupPhonemeString("i");
    const olds = [2][]const u8{ "I", "I2" };
    for (olds) |name| {
        const old_ph = phonemes.lookupPhonemeString(name);
        if (old_ph == 0 or new_ph == 0) continue;
        replace_phonemes[n_replace_phonemes] = .{ .old_ph = old_ph, .new_ph = new_ph, .type = 3 };
        n_replace_phonemes += 1;
    }
}

/// third stage list (ph_list3 in MakePhonemeList)
var ph_list3: [defs.N_PHONEME_LIST]PhonemeList = @splat(.{});

fn substitutePhonemes(plist_out: []PhonemeList) usize {
    // Copy the phonemes list and perform any substitutions that are required for the
    // current voice
    var n_plist_out: usize = 0;
    var next: ?*const PhonemeTab = null;
    var deleted_sourceix: i32 = -1;
    const n_ph_list2 = st.n_ph_list2;
    const ph_list2 = &st.ph_list2;

    var ix: usize = 0;
    while (ix < n_ph_list2 and n_plist_out < defs.N_PHONEME_LIST) : (ix += 1) {
        const plist2 = &ph_list2[ix];
        if (deleted_sourceix != -1) {
            plist2.sourceix = @intCast(deleted_sourceix);
            deleted_sourceix = -1;
        }

        if (plist2.phcode == defs.phonSWITCH)
            phonemes.selectPhonemeTable(plist2.tone_ph);

        // don't do any substitution if the language has been temporarily changed
        if ((plist2.synthflags & defs.SFLAG_SWITCHED_LANG) == 0) {
            if (ix < n_ph_list2 - 1)
                next = phonemes.phoneme_tab[ph_list2[ix + 1].phcode];

            var word_end = false;
            if (ix == n_ph_list2 - 1 or ph_list2[ix + 1].sourceix != 0 or (next != null and next.?.type == defs.phPAUSE))
                word_end = true; // this phoneme is the end of a word

            // check whether a Voice has specified that we should replace this phoneme
            for (replace_phonemes[0..n_replace_phonemes]) |rp| {
                if (plist2.phcode == rp.old_ph) {
                    const replace_flags = rp.type;

                    if ((replace_flags & 1) != 0 and !word_end)
                        continue; // this replacement only occurs at the end of a word

                    if ((replace_flags & 2) != 0 and (plist2.stresslevel & 0x7) > 3)
                        continue; // this replacement doesn't occur in stressed syllables

                    if ((replace_flags & 4) != 0 and plist2.sourceix == 0)
                        continue; // this replacement only occurs at the start of a word

                    // substitute the replacement phoneme
                    plist2.phcode = rp.new_ph;
                    if (plist2.stresslevel > 1) {
                        if (phonemes.phoneme_tab[plist2.phcode]) |p| {
                            if ((p.phflags & defs.phUNSTRESSED) != 0)
                                plist2.stresslevel = 0; // the replacement must be unstressed
                        }
                    }
                    break;
                }
            }

            if (plist2.phcode == 0) {
                deleted_sourceix = plist2.sourceix;
                continue; // phoneme has been replaced by NULL, so don't copy it
            }
        }

        const ph = phonemes.phoneme_tab[plist2.phcode] orelse {
            // this phoneme is not in the current phoneme table, so nothing
            // downstream can interpret it (everything there works through ph);
            // drop it as above, carrying its sourceix to the next phoneme so
            // that a word which starts here is still marked as a word start
            deleted_sourceix = plist2.sourceix;
            continue;
        };

        // copy phoneme into the output list (the PHONEME_LIST2 part)
        plist_out[n_plist_out] = .{
            .synthflags = plist2.synthflags,
            .phcode = plist2.phcode,
            .stresslevel = plist2.stresslevel,
            .sourceix = plist2.sourceix,
            .wordstress = plist2.wordstress,
            .tone_ph = plist2.tone_ph,
            .ph = ph,
            .type = ph.type,
        };
        n_plist_out += 1;
    }
    return n_plist_out;
}

fn reInterpretPhoneme(ph: *const PhonemeTab, ph2: *const PhonemeTab, ix: usize, tr: *const st.Translator, phdata: *interp.PhonemeData, worddata: *interp.WordPhData) void {
    const plist3 = &ph_list3[ix];
    if (ph.type == defs.phVOWEL) {
        plist3.synthflags |= defs.SFLAG_SYLLABLE;
        if (ph2.type != defs.phVOWEL)
            plist3.stresslevel = 0; // change from non-vowel to vowel, make sure it's unstressed
    } else {
        plist3.synthflags &= ~@as(u16, defs.SFLAG_SYLLABLE);
    }

    // re-interpret the changed phoneme
    // But it doesn't obey a second ChangePhoneme()
    interp.interpretPhoneme(tr, 0x100, &ph_list3, ix, phdata, worddata);
}

fn setRegressiveVoicing(regression: i32, tr: *const st.Translator) void {
    // set consonant clusters to all voiced or all unvoiced
    // Regressive
    var stop_propagation = false;
    var voicing: i32 = 0;
    const plist2 = &st.ph_list2;

    var j: isize = @as(isize, @intCast(st.n_ph_list2)) - 1;
    while (j >= 0) : (j -= 1) {
        const ju: usize = @intCast(j);
        if (plist2[ju].phcode == defs.phonSWITCH) {
            // Find previous phonSWITCH to determine language we're switching back to
            var k: isize = j - 1;
            while (k >= 0) : (k -= 1) {
                if (plist2[@intCast(k)].phcode == defs.phonSWITCH)
                    break;
            }
            if (k >= 0)
                phonemes.selectPhonemeTable(plist2[@intCast(k)].tone_ph)
            else
                phonemes.selectPhonemeTable(@intCast(tr.phoneme_tab_ix));
        }
        const ph = phonemes.phoneme_tab[plist2[ju].phcode] orelse continue;

        if ((plist2[ju].synthflags & defs.SFLAG_SWITCHED_LANG) != 0) {
            stop_propagation = false;
            voicing = 0;
            if ((regression & 0x100) != 0)
                voicing = 1; // word-end devoicing
            continue;
        }

        const ptype = ph.type;

        if ((regression & 0x2) != 0) {
            // [v] amd [v;] don't cause regression, or [R^]
            if ((ph.mnemonic & 0xff) == 'v' or (ph.mnemonic & 0xff) == 'R') {
                stop_propagation = true;
                if ((regression & 0x10) != 0)
                    voicing = 0;
            }
        }

        if (ptype == defs.phSTOP or ptype == defs.phFRICATIVE) {
            if (voicing == 0 and (regression & 0xf) != 0)
                voicing = 1
            else if (voicing == 2 and ph.end_type != 0) // use end_type field for voicing_switch for consonants
                plist2[ju].phcode = ph.end_type; // change to voiced equivalent
        } else if (ptype == defs.phVSTOP or ptype == defs.phVFRICATIVE) {
            if (voicing == 0 and (regression & 0xf) != 0)
                voicing = 2
            else if (voicing == 1 and ph.end_type != 0)
                plist2[ju].phcode = ph.end_type; // change to unvoiced equivalent
        } else {
            if ((regression & 0x8) != 0) {
                // LANG=Polish, propagate through liquids and nasals
                if (ptype == defs.phPAUSE or ptype == defs.phVOWEL)
                    voicing = 0;
            } else voicing = 0;
        }
        if (stop_propagation) {
            voicing = 0;
            stop_propagation = false;
        }

        if (plist2[ju].sourceix != 0) {
            if ((regression & 0x04) != 0) {
                // stop propagation at a word boundary
                voicing = 0;
            }
            if ((regression & 0x100) != 0) {
                // devoice word-final consonants, unless propagating voiced
                if (voicing == 0)
                    voicing = 1;
            }
        }
    }
}

pub fn makePhonemeList(tr: *const st.Translator, post_pause: i32, start_sentence_in: bool) void {
    var start_sentence = start_sentence_in;
    var ix: usize = 0;
    var insert_ph: u8 = 0;
    var unstress_count: i32 = 0;
    var word_stress: u8 = 0;
    var start_of_clause = true;
    var phdata: interp.PhonemeData = .{};
    var worddata: interp.WordPhData = .{};
    var plist3_inserted: ?usize = null;
    var next: ?*const PhonemeTab = null;

    const plist2 = &st.ph_list2;
    const phlist = &st.phoneme_list;
    const end_sourceix: u16 = if (st.n_ph_list2 > 0) plist2[st.n_ph_list2 - 1].sourceix else 0;

    // is the last word of the clause unstressed ?
    var max_stress: u8 = 0;
    var j: isize = @as(isize, @intCast(st.n_ph_list2)) - 3;
    while (j >= 0) : (j -= 1) {
        // start with the last phoneme (before the terminating pauses) and move backwards
        const e = &plist2[@intCast(j)];
        if ((e.stresslevel & 0x7f) > max_stress)
            max_stress = e.stresslevel & 0x7f;
        if (e.sourceix != 0)
            break;
    }
    if (max_stress < 4) {
        // the last word is unstressed, look for a previous word that can be stressed
        while (true) {
            j -= 1;
            if (j < 0) break;
            const e = &plist2[@intCast(j)];
            if ((e.synthflags & defs.SFLAG_PROMOTE_STRESS) != 0) { // dictionary flags indicated that this stress can be promoted
                e.stresslevel = 4; // promote to stressed
                break;
            }
            if (e.stresslevel >= 4) {
                // found a stressed syllable, so stop looking
                break;
            }
        }
    }

    // look for switch of phoneme tables
    var delete_count: usize = 0;
    var current_phoneme_tab: i32 = tr.phoneme_tab_ix;
    var deleted_sourceix: i32 = -1;
    {
        const n2 = st.n_ph_list2;
        var jj: usize = 0;
        while (jj < n2) : (jj += 1) {
            if (current_phoneme_tab != tr.phoneme_tab_ix)
                plist2[jj].synthflags |= defs.SFLAG_SWITCHED_LANG;

            if (delete_count > 0) {
                plist2[jj - delete_count] = plist2[jj];
                if (deleted_sourceix != -1) {
                    plist2[jj - delete_count].sourceix = @intCast(deleted_sourceix);
                    deleted_sourceix = -1;
                }
            }

            if (plist2[jj].phcode == defs.phonSWITCH) {
                const n1 = at2(jj + 1);
                const nn2 = at2(jj + 2);
                if ((plist2[jj].synthflags & defs.SFLAG_EMBEDDED) == 0 and
                    (plist2[jj].tone_ph == current_phoneme_tab or
                        n1.phcode == defs.phonSWITCH or
                        (n1.phcode == defs.phonPAUSE and nn2.phcode == defs.phonSWITCH)))
                {
                    // delete this phonSWITCH if it's switching to the current phoneme table, or
                    // delete this phonSWITCH if its followed by another phonSWITCH
                    if (deleted_sourceix == -1 and plist2[jj].sourceix != 0)
                        deleted_sourceix = plist2[jj].sourceix;
                    delete_count += 1;
                } else current_phoneme_tab = plist2[jj].tone_ph;
            }
        }
        st.n_ph_list2 -= delete_count;
    }

    phonemes.selectPhonemeTable(@intCast(current_phoneme_tab));

    const regression = tr.langopts.param[defs.LOPT_REGRESSIVE_VOICING];
    if (regression != 0) {
        setRegressiveVoicing(regression, tr);
    }

    phonemes.selectPhonemeTable(@intCast(tr.phoneme_tab_ix));
    const n_ph_list3: isize = @as(isize, @intCast(substitutePhonemes(&ph_list3))) - 2;

    {
        var jj: isize = 0;
        while (jj < n_ph_list3 and ix < defs.N_PHONEME_LIST - 3) {
            if (ph_list3[@intCast(jj)].sourceix != 0) {
                // start of a word
                word_stress = 0;

                // find the highest stress level in this word
                var nextw: isize = jj;
                while (nextw < n_ph_list3) {
                    if (ph_list3[@intCast(nextw)].stresslevel > word_stress)
                        word_stress = ph_list3[@intCast(nextw)].stresslevel;

                    nextw += 1;
                    if (ph_list3[@intCast(nextw)].sourceix != 0)
                        break; // start of the next word
                }
                var k = jj;
                while (k < nextw) : (k += 1)
                    ph_list3[@intCast(k)].wordstress = word_stress;
                jj = nextw;
            } else jj += 1;
        }
    }

    // transfer all the phonemes of the clause into phoneme_list
    ph_list3[0].ph = phonemes.phoneme_tab[defs.phonPAUSE];
    var word_start: isize = 1;

    phonemes.selectPhonemeTable(@intCast(tr.phoneme_tab_ix));
    j = 0;
    while (insert_ph != 0 or (j < n_ph_list3 and ix < defs.N_PHONEME_LIST - 3)) : (j += 1) {
        var p3: usize = @intCast(j);
        var ph: ?*const PhonemeTab = null;

        var inserted = false;
        var deleted = false;
        if (insert_ph != 0) {
            // we have a (linking) phoneme which we need to insert here
            next = phonemes.phoneme_tab[ph_list3[p3].phcode]; // this phoneme, i.e. after the insert

            // re-use the previous entry for the inserted phoneme.
            // That's OK because we don't look backwards from plist3   *** but CountVowelPosition() and isAfterStress does !!!
            j -= 1;
            p3 = @intCast(j);
            plist3_inserted = p3;
            if (j > 0) {
                // move all previous phonemes in the word back one place
                var k: isize = undefined;
                if (word_start > 0) {
                    k = word_start;
                    word_start -= 1;
                } else k = 2; // No more space, don't loose the start of word mark at ph_list2[word_start]
                while (k <= j) : (k += 1)
                    ph_list3[@intCast(k - 1)] = ph_list3[@intCast(k)];
            }
            ph_list3[p3] = .{};
            ph_list3[p3].phcode = insert_ph;
            ph = phonemes.phoneme_tab[insert_ph];
            ph_list3[p3].ph = ph;
            insert_ph = 0;
            inserted = true; // don't insert the same phoneme repeatedly
        } else {
            // otherwise get the next phoneme from the list
            if (ph_list3[p3].sourceix != 0)
                word_start = j;

            ph = phonemes.phoneme_tab[ph_list3[p3].phcode];
            ph_list3[p3].ph = ph;

            if (ph_list3[p3].phcode == defs.phonSWITCH) {
                // change phoneme table
                phonemes.selectPhonemeTable(ph_list3[p3].tone_ph);
            }
            next = phonemes.phoneme_tab[ph_list3[p3 + 1].phcode]; // the phoneme after this one
            ph_list3[p3 + 1].ph = next;
        }

        var phv: *const PhonemeTab = ph orelse continue;

        interp.interpretPhoneme(tr, 0x100, &ph_list3, p3, &phdata, &worddata);

        var alternative: i32 = phdata.pd_param[interp.pd_CHANGE_NEXTPHONEME];
        if (alternative > 0) {
            const alt = phonemes.phoneme_tab[@intCast(alternative)];
            ph_list3[p3 + 1].ph = alt;
            ph_list3[p3 + 1].phcode = @intCast(alternative);
            ph_list3[p3 + 1].type = if (alt) |a| a.type else 0;
            next = alt;
        }

        alternative = phdata.pd_param[interp.pd_INSERTPHONEME];
        if (alternative > 0 and !inserted) {
            // PROBLEM: if we insert a phoneme before a vowel then we loose the stress.
            const ph2 = phv;

            insert_ph = ph_list3[p3].phcode;
            phv = phonemes.phoneme_tab[@intCast(alternative)].?;
            ph_list3[p3].ph = phv;
            ph_list3[p3].phcode = @intCast(alternative);

            reInterpretPhoneme(phv, ph2, p3, tr, &phdata, &worddata);
        }

        alternative = phdata.pd_param[interp.pd_CHANGEPHONEME];
        if (alternative > 0) {
            const ph2 = phv;
            phv = phonemes.phoneme_tab[@intCast(alternative)].?;
            ph_list3[p3].ph = phv;
            ph_list3[p3].phcode = @intCast(alternative);

            if (alternative == 1)
                deleted = true // NULL phoneme, discard
            else {
                reInterpretPhoneme(phv, ph2, p3, tr, &phdata, &worddata);
            }
        }

        if (phv.type == defs.phVOWEL and !deleted) {
            // Check for consecutive unstressed syllables, even across word boundaries.
            // Do this after changing phonemes according to stress level.
            if (ph_list3[p3].stresslevel <= 1) {
                // an unstressed vowel
                unstress_count += 1;

                if ((tr.langopts.stress_flags & 0x08) != 0) {
                    // change sequences of consecutive unstressed vowels in unstressed words to diminished stress (TEST)
                    var p = p3 + 1;
                    while (p < ph_list3.len and ph_list3[p].type != defs.phPAUSE) : (p += 1) {
                        if (ph_list3[p].type == defs.phVOWEL) {
                            if (ph_list3[p].stresslevel <= 1) {
                                if (ph_list3[p3].wordstress < 4)
                                    ph_list3[p3].stresslevel = 0;
                                if (ph_list3[p].wordstress < 4)
                                    ph_list3[p].stresslevel = 0;
                            }
                            break;
                        }
                    }
                } else {
                    if (unstress_count > 1 and (unstress_count & 1) == 0) {
                        // in a sequence of unstressed syllables, reduce alternate syllables to 'diminished'
                        // stress.  But not for the last phoneme of a stressed word
                        if ((tr.langopts.stress_flags & defs.S_NO_DIM) != 0 or (word_stress > 3 and ph_list3[p3 + 1].sourceix != 0)) {
                            // An unstressed final vowel of a stressed word
                            unstress_count = 1; // try again for next syllable
                        } else ph_list3[p3].stresslevel = 0; // change stress to 'diminished'
                    }
                }
            } else unstress_count = 0;
        }

        // next phoneme type (the C code dereferences next unconditionally)
        const next_type: u8 = if (next) |n| n.type else 0xff;

        if ((ph_list3[p3 + 1].synthflags & defs.SFLAG_LENGTHEN) != 0) {
            // strchr(types_double, next->type) where types_double = { phFRICATIVE, phVFRICATIVE, phNASAL, phLIQUID, 0 }
            // (also matches type 0, the terminator)
            const is_double = switch (next_type) {
                defs.phFRICATIVE, defs.phVFRICATIVE, defs.phNASAL, defs.phLIQUID, 0 => true,
                else => false,
            };
            if (j > 0 and is_double) {
                // lengthen this consonant by doubling it
                // BUT, can't insert a phoneme at position plist3[0] because it crashes PrevPh()
                insert_ph = next.?.code;
                ph_list3[p3 + 1].synthflags ^= defs.SFLAG_LENGTHEN;
            }
        }

        if (ph_list3[p3 + 1].sourceix != 0) {
            if (tr.langopts.vowel_pause != 0 and phv.type != defs.phPAUSE) {
                if (phv.type != defs.phVOWEL and (tr.langopts.vowel_pause & 0x200) != 0) {
                    // add a pause after a word which ends in a consonant
                    insert_ph = defs.phonPAUSE_NOLINK;
                }

                if (next_type == defs.phVOWEL) {
                    var x = tr.langopts.vowel_pause & 0x0c;
                    if (x != 0) {
                        // break before a word which starts with a vowel
                        if (x == 0xc)
                            insert_ph = defs.phonPAUSE_NOLINK
                        else
                            insert_ph = defs.phonPAUSE_VSHORT;
                    }

                    x = tr.langopts.vowel_pause & 0x03;
                    if (phv.type == defs.phVOWEL and x != 0) {
                        // adjacent vowels over a word boundary
                        if (x == 2)
                            insert_ph = defs.phonPAUSE_SHORT
                        else
                            insert_ph = defs.phonPAUSE_VSHORT;
                    }

                    if (ph_list3[p3 + 1].stresslevel >= 4 and (tr.langopts.vowel_pause & 0x100) != 0) {
                        // pause before a words which starts with a stressed vowel
                        insert_ph = defs.phonPAUSE_SHORT;
                    }
                }
            }

            if ((plist3_inserted == null or plist3_inserted.? != p3) and ix > 0) {
                const x = tr.langopts.word_gap & 0x7;
                if (x != 0) {
                    if (x > 1 or (insert_ph != defs.phonPAUSE_SHORT and insert_ph != defs.phonPAUSE_NOLINK)) {
                        // don't reduce the pause
                        insert_ph = pause_phonemes[@intCast(x)];
                    }
                }
                if (st.option_wordgap > 0)
                    insert_ph = defs.phonPAUSE_LONG;
            }
        }

        ph_list3[p3 + 2].ph = phonemes.phoneme_tab[ph_list3[p3 + 2].phcode];

        if (insert_ph == 0 and phdata.pd_param[interp.pd_APPENDPHONEME] != 0)
            insert_ph = @intCast(phdata.pd_param[interp.pd_APPENDPHONEME]);

        if (!deleted) {
            const plist3 = &ph_list3[p3];
            phlist[ix] = .{};
            phlist[ix].ph = phv;
            phlist[ix].type = phv.type;
            phlist[ix].env = PITCHfall; // default, can be changed in the "intonation" module
            phlist[ix].synthflags = plist3.synthflags;
            phlist[ix].stresslevel = plist3.stresslevel & 0xf;
            phlist[ix].wordstress = plist3.wordstress;
            phlist[ix].tone_ph = plist3.tone_ph;
            phlist[ix].tone_ph_data = if (plist3.tone_ph != 0 and (plist3.synthflags & defs.SFLAG_SWITCHED_LANG) != 0)
                phonemes.phoneme_tab[plist3.tone_ph]
            else
                null;
            phlist[ix].sourceix = 0;
            phlist[ix].phcode = phv.code;

            if (plist3.sourceix != 0) {
                phlist[ix].sourceix = plist3.sourceix;
                phlist[ix].newword = defs.PHLIST_START_OF_WORD;

                if (start_sentence) {
                    phlist[ix].newword |= defs.PHLIST_START_OF_SENTENCE;
                    start_sentence = false;
                }

                if (start_of_clause) {
                    phlist[ix].newword |= defs.PHLIST_START_OF_CLAUSE;
                    start_of_clause = false;
                }
            } else phlist[ix].newword = 0;

            phlist[ix].length = @bitCast(phdata.pd_param[interp.i_SET_LENGTH] *% 2);
            if (phv.code == defs.phonPAUSE_LONG and st.option_wordgap > 0 and ph_list3[p3 + 1].sourceix != 0) {
                phlist[ix].ph = phonemes.phoneme_tab[defs.phonPAUSE_SHORT];
                phlist[ix].length = @bitCast(st.option_wordgap *% 14); // 10mS per unit at the default speed
            }

            if (phv.type == defs.phVOWEL or phv.type == defs.phLIQUID or phv.type == defs.phNASAL or phv.type == defs.phVSTOP or phv.type == defs.phVFRICATIVE or (phv.phflags & defs.phPREVOICE) != 0) {
                phlist[ix].length = 128; // length_mod
                phlist[ix].env = PITCHfall;
            }

            phlist[ix].prepause = 0;
            phlist[ix].amp = 20; // default, will be changed later
            phlist[ix].pitch1 = 255;
            phlist[ix].pitch2 = 255;
            ix += 1;
        }
    }

    phlist[ix] = .{};
    phlist[ix].newword = defs.PHLIST_END_OF_CLAUSE;

    phlist[ix].phcode = defs.phonPAUSE;
    phlist[ix].type = defs.phPAUSE; // terminate with 2 Pause phonemes
    phlist[ix].length = @bitCast(post_pause); // length of the pause, depends on the punctuation
    phlist[ix].sourceix = end_sourceix;
    phlist[ix].synthflags = 0;
    phlist[ix].prepause = 0;
    phlist[ix].ph = phonemes.phoneme_tab[defs.phonPAUSE];
    ix += 1;

    phlist[ix] = .{};
    phlist[ix].newword = 0;

    phlist[ix].phcode = defs.phonPAUSE;
    phlist[ix].type = defs.phPAUSE;
    phlist[ix].length = 0;
    phlist[ix].sourceix = 0;
    phlist[ix].synthflags = 0;
    phlist[ix].prepause = 0;
    phlist[ix].ph = phonemes.phoneme_tab[defs.phonPAUSE_SHORT];
    ix += 1;

    st.n_phoneme_list = ix;

    phonemes.selectPhonemeTable(@intCast(tr.phoneme_tab_ix));
}

fn at2(i: usize) *const PhonemeList {
    return if (i < st.ph_list2.len) &st.ph_list2[i] else &st.ph_list2[st.ph_list2.len - 1];
}
