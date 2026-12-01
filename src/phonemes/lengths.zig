//! Phoneme lengths and speech speed: SetSpeed(), CalcLengths(), SetLengthMods().
//!
//! CalcLengths() works on the front end's phoneme list (translate_state) and
//! sets length/amp/prepause/pitch of the entries; the back end then copies the
//! list.  The SetSpeed() state lives in synth_types (`speed`, `embedded_value`).
const std = @import("std");
const types = @import("../text/types.zig");
const translator = @import("../text/translator.zig");
const Translator = translator.Translator;
const phoneme_table = @import("table.zig");
const intonation = @import("intonation.zig");
const program = @import("program.zig");
const commands = @import("../synth/commands.zig");
const generator = @import("../synth/generator.zig");
const synth_types = @import("../synth/types.zig");
const Synth = synth_types.Synth;

const espeakRATE_MINIMUM = 80;
const espeakRATE_MAXIMUM = 450;

// convert from words-per-minute to internal speed factor
const speed_lookup = [_]u8{
    255, 255, 255, 255, 255, //  80
    253, 249, 245, 242, 238, //  85
    235, 232, 228, 225, 222, //  90
    218, 216, 213, 210, 207, //  95
    204, 201, 198, 196, 193, // 100
    191, 188, 186, 183, 181, // 105
    179, 176, 174, 172, 169, // 110
    168, 165, 163, 161, 159, // 115
    158, 155, 153, 152, 150, // 120
    148, 146, 145, 143, 141, // 125
    139, 137, 136, 135, 133, // 130
    131, 130, 129, 127, 126, // 135
    124, 123, 122, 120, 119, // 140
    118, 117, 115, 114, 113, // 145
    112, 111, 110, 109, 107, // 150
    106, 105, 104, 103, 102, // 155
    101, 100, 99, 98, 97, // 160
    96, 95, 94, 93, 92, // 165
    91, 90, 89, 89, 88, // 170
    87, 86, 85, 84, 83, // 175
    82, 82, 81, 80, 80, // 180
    79, 78, 77, 76, 76, // 185
    75, 75, 74, 73, 72, // 190
    71, 71, 70, 69, 69, // 195
    68, 67, 67, 66, 66, // 200
    65, 64, 64, 63, 62, // 205
    62, 61, 61, 60, 59, // 210
    59, 58, 58, 57, 57, // 215
    56, 56, 55, 54, 54, // 220
    53, 53, 52, 52, 52, // 225
    51, 50, 50, 49, 49, // 230
    48, 48, 47, 47, 46, // 235
    46, 46, 45, 45, 44, // 240
    44, 44, 43, 43, 42, // 245
    41, 40, 40, 40, 39, // 250
    39, 39, 38, 38, 38, // 255
    37, 37, 37, 36, 36, // 260
    35, 35, 35, 35, 34, // 265
    34, 34, 33, 33, 33, // 270
    32, 32, 31, 31, 31, // 275
    30, 30, 30, 29, 29, // 280
    29, 29, 28, 28, 27, // 285
    27, 27, 27, 26, 26, // 290
    26, 26, 25, 25, 25, // 295
    24, 24, 24, 24, 23, // 300
    23, 23, 23, 22, 22, // 305
    22, 21, 21, 21, 21, // 310
    20, 20, 20, 20, 19, // 315
    19, 19, 18, 18, 17, // 320
    17, 17, 16, 16, 16, // 325
    16, 16, 16, 15, 15, // 330
    15, 15, 14, 14, 14, // 335
    13, 13, 13, 12, 12, // 340
    12, 12, 11, 11, 11, // 345
    11, 10, 10, 10, 9, // 350
    9, 9, 8, 8, 8, // 355
};

// speed_factor1 adjustments for speeds 350 to 374: pauses
const pause_factor_350 = [_]u8{
    22, 22, 22, 22, 22, 22, 22, 21, 21, 21, // 350
    21, 20, 20, 19, 19, 18, 17, 16, 15, 15, // 360
    15, 15, 15, 15, 15, // 370
};

// wav_factor adjustments for speeds 350 to 450
const wav_factor_350 = [_]u8{
    120, 121, 120, 119, 119, // 350
    118, 118, 117, 116, 116, // 355
    115, 114, 113, 112, 112, // 360
    111, 111, 110, 109, 108, // 365
    107, 106, 106, 104, 103, // 370
    103, 102, 102, 102, 101, // 375
    101, 99, 98, 98, 97, // 380
    96, 96, 95, 94, 93, // 385
    91, 90, 91, 90, 89, // 390
    88, 86, 85, 86, 85, // 395
    85, 84, 82, 81, 80, // 400
    79, 77, 78, 78, 76, // 405
    77, 75, 75, 74, 73, // 410
    71, 72, 70, 69, 69, // 415
    69, 67, 65, 64, 63, // 420
    63, 63, 61, 61, 59, // 425
    59, 59, 58, 56, 57, // 430
    58, 56, 54, 53, 52, // 435
    52, 53, 52, 52, 50, // 440
    48, 47, 47, 45, 46, // 445
    45, // 450
};

/// This module's state, in the translator (`tr.lengths`).
pub const State = struct {
    len_speeds: [3]i32 = .{ 130, 121, 118 },
    more_syllables: i32 = 0,
    /// tr->langopts.length_mods / length_mods0 (SetLengthMods(tr, 201) for en).
    length_mods: *const [100]u8 = &length_mods_en,
    length_mods0: *const [100]u8 = &length_mods_en,
};

/// SetSpeed(control): control & 1 sets len_speeds, control & 2 the speed
/// factors used by synthesis.
pub fn setSpeed(synth: *Synth, tr: *Translator, control: i32) void {
    const speed = &synth.speed;
    const voice = &synth.voice;
    speed.min_sample_len = espeakRATE_MAXIMUM;
    speed.lenmod_factor = 110; // controls the effect of frflag_len_mod reduce length change
    speed.lenmod2_factor = 100;

    var wpm: i32 = synth.embedded_value[synth_types.embed_s];
    if (control == 2) wpm = synth.embedded_value[synth_types.embed_s2];

    speed.min_pause = 5;

    if (voice.speed_percent > 0) wpm = @divTrunc(wpm * @as(i32, voice.speed_percent), 100);

    var x: i32 = 0;
    setSpeedMultiplier(&x, &wpm);

    if ((control & 1) != 0) setSpeedFactors(synth, tr, x);
    if ((control & 2) != 0) setSpeedMods(synth, @as(i32, voice.speedf1), wpm, x);
}

fn setSpeedMultiplier(x: *i32, wpm: *i32) void {
    if (wpm.* > espeakRATE_MAXIMUM) wpm.* = espeakRATE_MAXIMUM;

    var wpm2 = wpm.*;
    if (wpm.* > 359) wpm2 = 359;
    if (wpm.* < espeakRATE_MINIMUM) wpm2 = espeakRATE_MINIMUM;

    x.* = speed_lookup[@intCast(wpm2 - espeakRATE_MINIMUM)];

    if (wpm.* >= 380) x.* = 7;
    if (wpm.* >= 400) x.* = 6;
}

fn setSpeedFactors(synth: *Synth, tr: *Translator, x: i32) void {
    // set speed factors for different syllable positions within a word
    // these are used in CalcLengths()
    const voice = &synth.voice;
    tr.lengths.len_speeds[0] = @divTrunc(x * @as(i32, voice.speedf1), 256);
    tr.lengths.len_speeds[1] = @divTrunc(x * @as(i32, voice.speedf2), 256);
    tr.lengths.len_speeds[2] = @divTrunc(x * @as(i32, voice.speedf3), 256);

    if (x <= 7) {
        tr.lengths.len_speeds[0] = x;
        tr.lengths.len_speeds[1] = x - 1;
        tr.lengths.len_speeds[2] = x - 1;
    }
}

fn setSpeedMods(synth: *Synth, voiceSpeedF1: i32, wpm: i32, x: i32) void {
    // these are used in synthesis file
    const speed = &synth.speed;

    if (wpm > 350) {
        speed.lenmod_factor = 85 - @divTrunc(wpm - 350, 3);
        speed.lenmod2_factor = 60 - @divTrunc(wpm - 350, 8);
    } else if (wpm > 250) {
        speed.lenmod_factor = 110 - @divTrunc(wpm - 250, 4);
        speed.lenmod2_factor = 110 - @divTrunc(wpm - 250, 2);
    }

    const s1 = @divTrunc(x * voiceSpeedF1, 256);

    if (wpm >= 170) {
        speed.wav_factor = 110 + @divTrunc(150 * s1, 128); // reduced speed adjustment, used for playing recorded sounds
    } else {
        speed.wav_factor = 128 + @divTrunc(128 * s1, 130); // = 215 at 170 wpm
    }

    if (wpm >= 350) speed.wav_factor = wav_factor_350[@intCast(wpm - 350)];

    if (wpm >= 390) {
        speed.min_sample_len = espeakRATE_MAXIMUM - @divTrunc(wpm - 400, 2);
        if (wpm > 440) speed.min_sample_len = 420 - (wpm - 440);
    }

    speed.pause_factor = @divTrunc(256 * s1, 115); // full speed adjustment, used for pause length
    speed.clause_pause_factor = 0;

    if (wpm > 430) {
        speed.pause_factor = 12;
    } else if (wpm > 400) {
        speed.pause_factor = 13;
    } else if (wpm > 374) {
        speed.pause_factor = 14;
    } else if (wpm > 350) {
        speed.pause_factor = pause_factor_350[@intCast(wpm - 350)];
    }

    if (speed.clause_pause_factor == 0) {
        // restrict the reduction of pauses between clauses
        speed.clause_pause_factor = speed.pause_factor;
        if (speed.clause_pause_factor < 16) speed.clause_pause_factor = 16;
    }
}

/// Initial state after espeak_Initialize() (SetParameter(espeakRATE, 175)
/// etc.).  The voice (synth.voice) must already be loaded.
pub fn initSpeed(synth: *Synth, tr: *Translator) void {
    synth.embedded_value[synth_types.embed_p] = 50;
    synth.embedded_value[synth_types.embed_s] = 175;
    synth.embedded_value[synth_types.embed_a] = 100;
    synth.embedded_value[synth_types.embed_r] = 50;
    synth.embedded_value[synth_types.embed_s2] = 175;
    synth.speed.fast_settings = espeakRATE_MAXIMUM;
    setLengthMods(tr, 201); // en: length_mods_en / length_mods_en0
    setSpeed(synth, tr, 3);
}

fn doEmbedded2(synth: *Synth, tr: *Translator, embix: *usize) void {
    // There were embedded commands in the text at this point
    while (true) {
        const word = synth.embedded_list[embix.*];
        embix.* += 1;

        if ((word & 0x1f) == synth_types.embed_s) {
            // speed
            generator.setEmbedded(synth, @intCast(word & 0x7f), @intCast(word >> 8)); // adjusts embedded_value[embed_s]
            setSpeed(synth, tr, 1);
        }
        if ((word & 0x80) != 0) break;
    }
}

fn u8of(x: i32) u8 {
    return @truncate(@as(u32, @bitCast(x)));
}

fn lengthOf(x: i32) u32 {
    return @bitCast(x);
}

fn phflags(p: *const types.Phoneme) u32 {
    return p.ph.?.phflags;
}

/// CalcLengths(): `list` is the front end's phoneme list, `n` the number of
/// phonemes (entries n.. n+3 must be readable).
pub fn calcLengths(synth: *Synth, tr: *translator.Translator, list: []types.Phoneme, n: usize) void {
    const lo = &tr.langopts;
    var pre_sonorant = false;
    var pre_voiced = false;
    var last_pitch: i32 = 0;
    var embedded_ix: usize = 0;

    var ix: usize = 1;
    while (ix < n) : (ix += 1) {
        const prev = &list[ix - 1];
        const p = &list[ix];
        var stress: i32 = p.stresslevel & 0x7;
        const emphasized = (p.stresslevel & 0x8) != 0;

        var next = &list[ix + 1];

        if ((p.synthflags & types.sflag_embedded) != 0) doEmbedded2(synth, tr, &embedded_ix);

        var typ: types.PhonemeType = p.type;
        if ((p.synthflags & types.sflag_syllable) != 0) typ = .vowel;

        switch (typ) {
            .pause => last_pitch = 0,
            .stop => {
                last_pitch = 0;
                if (prev.type == .fricative) {
                    p.prepause = 25;
                } else if (tr.lengths.more_syllables > 0 or stress < 4) {
                    p.prepause = 48;
                } else {
                    p.prepause = 60;
                }

                if (prev.type == .stop) p.prepause = 60;

                if ((lo.word_gap & 0x10) != 0 and p.newword != 0) p.prepause = 60;

                if ((phflags(p) & types.ph_lengthenstop) != 0) p.prepause +%= 30;

                if ((p.synthflags & types.sflag_lengthen) != 0) p.prepause = u8of(@as(i32, p.prepause) + lo.long_stop);
            },
            .vfricative, .fricative => {
                if (p.newword != 0) {
                    if (prev.type == .vowel and (phflags(p) & types.ph_nopause) != 0) {} else p.prepause = 15;
                }

                if (next.type == .pause and prev.type == .nasal and (phflags(p) & types.ph_voiceless) == 0)
                    p.prepause = 25;

                if ((phflags(prev) & types.ph_brkafter) != 0) p.prepause = 30;

                if ((lo.word_gap & 0x10) != 0 and p.newword != 0) p.prepause = 30;

                if ((phflags(p) & types.ph_sibilant) != 0 and next.type == .stop and next.newword == 0) {
                    if (prev.type == .vowel) {
                        p.length = 200; // ?? should do this if it's from a prefix
                    } else {
                        p.length = 150;
                    }
                } else p.length = 256;

                if (typ == .vfricative) {
                    if (next.type == .vowel) pre_voiced = true;
                    if (prev.type == .vowel or prev.type == .liquid)
                        p.length = (255 + prev.length) / 2;
                }
            },
            .vstop => {
                if (prev.type == .vfricative or prev.type == .fricative or (phflags(prev) & types.ph_sibilant) != 0 or prev.type == .liquid)
                    p.prepause = 30;

                if (next.type == .vowel or next.type == .liquid) {
                    if (next.type == .vowel or next.newword == 0) pre_voiced = true;

                    p.prepause = 40;

                    if (prev.type == .vowel) {
                        p.prepause = 0; // use murmur instead to link from the preceding vowel
                    } else if (prev.type == .pause) {
                        // reduce by the length of the preceding pause
                        if (prev.length < p.prepause) {
                            p.prepause -= @intCast(prev.length);
                        } else {
                            p.prepause = 0;
                        }
                    } else if (p.newword == 0) {
                        if (prev.type == .liquid) p.prepause = 20;
                        if (prev.type == .nasal) p.prepause = 12;

                        if (prev.type == .stop and (phflags(prev) & types.ph_voiceless) == 0)
                            p.prepause = 0;
                    }
                }
                if ((lo.word_gap & 0x10) != 0 and p.newword != 0 and p.prepause < 20)
                    p.prepause = 20;
            },
            .liquid, .nasal => {
                p.amp = tr.stress_amps[0]; // unless changed later
                p.length = 256; //  TEMPORARY

                if (p.newword != 0) {
                    if (prev.type == .liquid) p.prepause = 25;
                    if (prev.type == .vowel) {
                        if ((phflags(p) & types.ph_nopause) == 0) p.prepause = 12;
                    }
                }

                if (next.type == .vowel) {
                    pre_sonorant = true;
                } else {
                    p.pitch2 = u8of(last_pitch);

                    if (prev.type == .vowel or prev.type == .liquid) {
                        p.length = prev.length;

                        if (p.type == .liquid) p.length = lengthOf(tr.lengths.len_speeds[0]);

                        if (next.type == .vstop) p.length = (p.length * 160) / 100;
                        if (next.type == .vfricative) p.length = (p.length * 120) / 100;
                    } else {
                        var ix2 = ix;
                        while (ix2 < n) : (ix2 += 1) {
                            if (list[ix2].type == .vowel) {
                                p.pitch2 = list[ix2].pitch2;
                                break;
                            }
                        }
                    }

                    p.pitch1 = u8of(@as(i32, p.pitch2) - 16);
                    if (p.pitch2 < 16) p.pitch1 = 0;
                    p.env = intonation.PITCHfall;
                    pre_voiced = false;
                }
            },
            .vowel => {
                var min_drop: i32 = 0;
                var next2 = &list[ix + 2];
                var next3 = &list[ix + 3];

                if (stress > 7) stress = 7;

                if (stress <= 1) stress = stress ^ 1; // swap diminished and unstressed (until we swap stress_amps,stress_lengths in tr_languages)
                if (pre_sonorant) {
                    p.amp = tr.stress_amps[@intCast(stress)] -% 1;
                } else {
                    p.amp = tr.stress_amps[@intCast(stress)];
                }

                if (emphasized) p.amp = 25;

                if (ix >= (n - 3)) {
                    // last phoneme of a clause, limit its amplitude
                    if (p.amp > lo.param[types.lopt_maxamp_eoc]) p.amp = u8of(lo.param[types.lopt_maxamp_eoc]);
                }

                // is the last syllable of a word ?
                tr.lengths.more_syllables = 0;
                var end_of_clause: i32 = 0;
                var j = ix + 1;
                while (list[j].newword == 0) : (j += 1) {
                    if (list[j].type == .vowel and (phflags(&list[j]) & types.ph_nonsyllabic) == 0)
                        tr.lengths.more_syllables += 1;

                    if (list[j].ph.?.code == types.phon_pause_clause) end_of_clause = 2;
                }
                const p2 = &list[j];
                if (p2.ph.?.code == types.phon_pause_clause) end_of_clause = 2;

                if ((p2.newword & types.phlist_end_of_clause) != 0 and tr.lengths.more_syllables == 0)
                    end_of_clause = 2;

                // calc length modifier
                if (next.ph.?.code == types.phon_pause_vshort and next2.type == .pause) {
                    // if PAUSE_VSHORT is followed by a pause, then use that
                    next = next2;
                    next2 = next3;
                    next3 = &list[ix + 4];
                }

                var next2type: usize = next2.ph.?.length_mod;
                var length_mod: i32 = undefined;
                if (tr.lengths.more_syllables == 0) {
                    if (next.newword != 0 or next2.newword != 0) {
                        // don't use 2nd phoneme over a word boundary, unless it's a pause
                        if (next2type != 1) next2type = 0;
                    }

                    const len: i32 = tr.lengths.length_mods0[next2type * 10 + next.ph.?.length_mod];

                    if (next.newword != 0 and (lo.word_gap & 0x20) != 0) {
                        // consider as a pause + first phoneme of the next word
                        length_mod = @divTrunc(len + tr.lengths.length_mods0[@as(usize, next.ph.?.length_mod) * 10 + 1], 2);
                    } else length_mod = len;
                } else {
                    length_mod = tr.lengths.length_mods[next2type * 10 + next.ph.?.length_mod];

                    if (next.type == .nasal and (next2.type == .stop or next2.type == .vstop) and (phflags(next3) & types.ph_voiceless) != 0)
                        length_mod -= 15;
                }

                if (tr.lengths.more_syllables == 0) {
                    length_mod *= tr.lengths.len_speeds[0];
                } else if (tr.lengths.more_syllables == 1) {
                    length_mod *= tr.lengths.len_speeds[1];
                } else length_mod *= tr.lengths.len_speeds[2];

                length_mod = @divTrunc(length_mod, 128);

                if (length_mod < 8) length_mod = 8; // restrict how much lengths can be reduced

                if (stress >= 7) {
                    // tonic syllable, include a constant component so it doesn't decrease directly with speed
                    length_mod += lo.lengthen_tonic;
                    if (emphasized) length_mod += @divTrunc(lo.lengthen_tonic, 2);
                } else if (emphasized) length_mod += lo.lengthen_tonic;

                var len: i32 = tr.stress_lengths[@intCast(stress)];
                if (len == 0) len = tr.stress_lengths[6];

                length_mod = length_mod * len;

                if (p.tone_ph != 0) {
                    const tone_ph = program.tonePhoneme(p);
                    if (tone_ph) |tp| {
                        const tone_mod: i32 = tp.std_length;
                        if (tone_mod > 0) {
                            // a tone phoneme specifies a percentage change to the length
                            length_mod = @divTrunc(length_mod * tone_mod, 100);
                        }
                    }
                }

                if (end_of_clause == 2 and (lo.stress_flags & types.s_no_eoc_lengthen) == 0) {
                    // this is the last syllable in the clause, lengthen it - more for short vowels
                    len = @as(i32, p.ph.?.std_length) * 2;
                    if ((lo.stress_flags & types.s_eo_clause1) != 0)
                        len = 200; // don't lengthen short vowels more than long vowels at end-of-clause
                    length_mod = @divTrunc(length_mod * (256 + @divTrunc(280 - len, 3)), 256);
                }

                if (length_mod > lo.max_lengthmod * tr.lengths.len_speeds[0]) {
                    // limit the vowel length adjustment for some languages
                    length_mod = lo.max_lengthmod * tr.lengths.len_speeds[0];
                }

                length_mod = @divTrunc(length_mod, 128);

                if (p.type != .vowel) {
                    length_mod = 256; // syllabic consonant
                    min_drop = 16;
                }
                p.length = lengthOf(length_mod);

                if (p.env >= intonation.max_envelope_data - 1) {
                    p.env = 0;
                }

                // pre-vocalic part
                // set last-pitch
                const env2: usize = @as(usize, p.env) + 1; // version for use with preceding semi-vowel

                var pitch_env0: i32 = undefined;
                if (p.tone_ph != 0) {
                    var phdata_tone: program.PhonemeData = .{};
                    program.interpretPhoneme2WithData(p.tone_ph, program.tonePhoneme(p), &phdata_tone);
                    pitch_env0 = commands.getEnvelope(phdata_tone.pitch_env)[0];
                } else pitch_env0 = intonation.envelope_data[env2][0];

                const pitch_start: i32 = @as(i32, p.pitch1) + @divTrunc((@as(i32, p.pitch2) - @as(i32, p.pitch1)) * pitch_env0, 256);

                if (pre_sonorant or pre_voiced) {
                    // set pitch for pre-vocalic part
                    if (pitch_start == 255) last_pitch = pitch_start; // pitch is not set

                    if (pitch_start - last_pitch > 16) last_pitch = pitch_start - 16;

                    prev.pitch1 = u8of(last_pitch);
                    prev.pitch2 = u8of(pitch_start);
                    if (last_pitch < pitch_start) {
                        prev.env = intonation.PITCHrise;
                        p.env = @intCast(env2);
                    } else prev.env = intonation.PITCHfall;

                    prev.length = lengthOf(length_mod);

                    prev.amp = p.amp;
                    if (prev.type != .liquid and prev.amp > 18) prev.amp = 18;
                }

                // vowel & post-vocalic part
                next.synthflags &= ~@as(u16, types.sflag_seqcontinue);
                if (next.type == .nasal and next2.type != .vowel)
                    next.synthflags |= types.sflag_seqcontinue;

                if (next.type == .liquid) {
                    next.synthflags |= types.sflag_seqcontinue;

                    if (next2.type == .vowel) next.synthflags &= ~@as(u16, types.sflag_seqcontinue);

                    if (next2.type != .vowel) {
                        if (next.ph.?.mnemonic == ('/' * 256 + 'r'))
                            next.synthflags &= ~@as(u16, types.sflag_seqcontinue);
                    }
                }

                if (min_drop > 0 and (@as(i32, p.pitch2) - @as(i32, p.pitch1)) < min_drop) {
                    var pitch1: i32 = @as(i32, p.pitch2) - min_drop;
                    if (pitch1 < 0) pitch1 = 0;
                    p.pitch1 = u8of(pitch1);
                }

                last_pitch = @as(i32, p.pitch1) + @divTrunc((@as(i32, p.pitch2) - @as(i32, p.pitch1)) * @as(i32, intonation.envelope_data[p.env][127]), 256);
                pre_sonorant = false;
                pre_voiced = false;
            },
            else => {},
        }
    }
}

// Tables of the relative lengths of vowels, depending on the
// type of the two phonemes that follow
// indexes are the "length_mod" value for the following phonemes

// use this table if vowel is not the last in the word
const length_mods_en = [100]u8{
    //a    ,    t    s    n    d    z    r    N    <- next
    100, 120, 100, 105, 100, 110, 110, 100, 95, 100, // a  <- next2
    105, 120, 105, 110, 125, 130, 135, 115, 125, 100, // ,
    105, 120, 75, 100, 75, 105, 120, 85, 75, 100, // t
    105, 120, 85, 105, 95, 115, 120, 100, 95, 100, // s
    110, 120, 95, 105, 100, 115, 120, 100, 100, 100, // n
    105, 120, 100, 105, 95, 115, 120, 110, 95, 100, // d
    105, 120, 100, 105, 105, 122, 125, 110, 105, 100, // z
    105, 120, 100, 105, 105, 122, 125, 110, 105, 100, // r
    105, 120, 95,  105, 100, 115, 120, 110, 100, 100, // N
    100, 120, 100, 100, 100, 100, 100, 100, 100, 100,
};

// as above, but for the last syllable in a word
const length_mods_en0 = [100]u8{
    //a    ,    t    s    n    d    z    r    N    <- next
    100, 150, 100, 105, 110, 115, 110, 110, 110, 100, // a  <- next2
    105, 150, 105, 110, 125, 135, 140, 115, 135, 100, // ,
    105, 150, 90, 105, 90, 122, 135, 100, 90, 100, // t
    105, 150, 100, 105, 100, 122, 135, 100, 100, 100, // s
    105, 150, 100, 105, 105, 115, 135, 110, 105, 100, // n
    105, 150, 100, 105, 105, 122, 130, 120, 125, 100, // d
    105, 150, 100, 105, 110, 122, 125, 115, 110, 100, // z
    105, 150, 100, 105, 105, 122, 135, 120, 105, 100, // r
    105, 150, 100, 105, 105, 115, 135, 110, 105, 100, // N
    100, 100, 100, 100, 100, 100, 100, 100, 100, 100,
};

const length_mods_equal = [100]u8{
    //a    ,    t    s    n    d    z    r    N    <- next
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110, // a  <- next2
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110, // ,
    110, 120, 100, 110, 100, 110, 110, 110, 100, 110, // t
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110, // s
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110, // n
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110, // d
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110, // z
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110, // r
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110, // N
    110, 120, 100, 110, 110, 110, 110, 110, 110, 110,
};

const length_mod_tabs = [6]*const [100]u8{
    &length_mods_en,
    &length_mods_en, // 1
    &length_mods_en0, // 2
    &length_mods_equal, // 3
    &length_mods_equal, // 4
    &length_mods_equal, // 5
};

pub fn setLengthMods(tr: *Translator, value: i32) void {
    tr.lengths.length_mods = length_mod_tabs[@intCast(@mod(value, 100))];
    tr.lengths.length_mods0 = tr.lengths.length_mods;
    const value2 = @divTrunc(value, 100);
    if (value2 != 0) tr.lengths.length_mods0 = length_mod_tabs[@intCast(value2)];
}
