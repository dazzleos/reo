//! Phoneme list -> wavegen command queue (`types.Command`).  Wave data is
//! referenced by its byte offset in phondata.

const std = @import("std");
const phoneme_table = @import("../phonemes/table.zig");
const types = @import("types.zig");
const Synth = types.Synth;
const generator = @import("generator.zig");
const program = @import("../phonemes/program.zig");
const intonation = @import("../phonemes/intonation.zig");

const defs = types.text_types;
const Frame = types.Frame;
const FrameRef = types.FrameRef;
const SoundParams = types.SoundParams;
const Phoneme = types.Phoneme;
const PhonemeDef = types.PhonemeDef;
const PhonemeData = program.PhonemeData;

const rms_glottal1 = 35; // vowel before glottal stop
const rms_start = 28;
const vowel_front_length = 50;

/// This module's state, in the Synth (`synth.commands`).
pub const State = struct {
    last_pitch_cmd: i32 = 0,
    last_amp_cmd: i32 = 0,
    last_frame: ?*Frame = null,
    last_wcmdq: i32 = 0,
    pitch_length: i32 = 0,
    amp_length: i32 = 0,
    modn_flags: i32 = 0,
    fmt_amplitude: i32 = 0,
    syllable_start: i32 = 0,
    syllable_end: i32 = 0,
    syllable_centre: i32 = 0,
    /// temporary fix to advance the start point for playing the wav sample
    seq_len_adjust: i32 = 0,
    wave_flag: i32 = 0, // static in DoSpect2
    // Generate() statics
    ix: usize = 0,
    embedded_ix: usize = 0,
    word_count: i32 = 0,
    worddata: program.WordPhonemeData = .{},
    frame_pool: [types.max_wcmdq]Frame = @splat(.{}),
    frame_pool_ix: usize = 0,
    frames_buf: [64]FrameRef = @splat(.{}),
};

/// Start the synthesiser with the voice in `synth.voice` and the phoneme
/// table named `phonemes` (espeak_Initialize() + espeak_SetVoiceByName()).
pub fn init(synth: *Synth, phonemes: []const u8) error{NoPhonemeTable}!void {
    phoneme_table.init();
    _ = phoneme_table.selectPhonemeTableName(phonemes) orelse return error.NoPhonemeTable;
    generator.wavegenInit(synth, 22050, 0);
    synthesizeInit(synth);
    // the voice change queued by SetVoiceByName(), consumed by the first fill
    synth.generator.wcmdq[0] = .voice;
    synth.generator.wcmdq_head = 0;
    synth.generator.wcmdq_tail = 1;
}

pub fn synthesizeInit(synth: *Synth) void {
    synth.commands.last_pitch_cmd = 0;
    synth.commands.last_amp_cmd = 0;
    synth.commands.last_frame = null;
    synth.commands.syllable_centre = -1;
}

fn at(synth: *Synth, ix: i32) *types.Command {
    return &synth.generator.wcmdq[@intCast(ix)];
}

fn push(synth: *Synth, cmd: types.Command) void {
    synth.generator.wcmdq[@intCast(synth.generator.wcmdq_tail)] = cmd;
    generator.wcmdqInc(synth);
}

/// The last spect command ends at `frame` instead.
fn setLastFrame(synth: *Synth, frame: *Frame) void {
    switch (at(synth, synth.commands.last_wcmdq).*) {
        .spectrum => |*s| s.fr2 = frame,
        else => {}, // a wave command followed the last frame
    }
}

fn endAmplitude(synth: *Synth) void {
    if (synth.commands.amp_length > 0) {
        switch (at(synth, synth.commands.last_amp_cmd).*) {
            .amplitude => |*a| if (a.length == 0) {
                a.length = synth.commands.amp_length;
            },
            else => {}, // the slot has been reused
        }
        synth.commands.amp_length = 0;
    }
}

fn endPitch(synth: *Synth, voice_break: bool) void {
    // possible end of pitch envelope, fill in the length
    if (synth.commands.pitch_length > 0 and synth.commands.last_pitch_cmd >= 0) {
        switch (at(synth, synth.commands.last_pitch_cmd).*) {
            .pitch => |*p| if (p.length == 0) {
                p.length = synth.commands.pitch_length;
            },
            else => {}, // the slot has been reused
        }
        synth.commands.pitch_length = 0;
    }

    if (voice_break) {
        synth.commands.last_wcmdq = -1;
        synth.commands.last_frame = null;
        synth.commands.syllable_end = synth.generator.wcmdq_tail;
        smoothSpect(synth);
        synth.commands.syllable_centre = -1;
    }
}

fn doAmplitude(synth: *Synth, amp: i32, amp_env: ?[*]const u8) void {
    synth.commands.last_amp_cmd = synth.generator.wcmdq_tail;
    synth.commands.amp_length = 0; // total length of vowel with this amplitude envelope

    push(synth, .{ .amplitude = .{ .length = 0, .env = amp_env, .value = amp } }); // length filled in later from amp_length
}

fn doPitch(synth: *Synth, env: [*]const u8, pitch1_in: i32, pitch2_in: i32) void {
    var pitch1 = pitch1_in;
    var pitch2 = pitch2_in;
    var e = env;

    endPitch(synth, false);

    if (pitch1 == 255) {
        // pitch was not set
        pitch1 = 55;
        pitch2 = 76;
        e = intonation.envelope_data[0];
    }
    synth.commands.last_pitch_cmd = synth.generator.wcmdq_tail;
    synth.commands.pitch_length = 0; // total length of spect with this pitch envelope

    if (pitch2 < 0) pitch2 = 0;

    const pitches = (pitch1 << 16) + pitch2;
    push(synth, .{ .pitch = .{ .length = 0, .env = e, .pitch1 = pitches >> 16, .pitch2 = pitches & 0xffff } }); // length filled in later from pitch_length
}

pub fn pauseLength(synth: *Synth, pause: i32, control: i32) i32 {
    var len: u32 = undefined;

    if (control == 0) {
        if (pause >= 200) {
            len = @intCast(@divTrunc(pause * synth.speed.clause_pause_factor, 256));
        } else {
            len = @intCast(@divTrunc(pause * synth.speed.pause_factor, 256));
        }
    } else {
        len = @intCast(@divTrunc(pause * synth.speed.wav_factor, 256));
    }

    if (len < synth.speed.min_pause) len = synth.speed.min_pause; // mS, limit the amount to which pauses can be shortened
    return @intCast(len);
}

pub fn doPause(synth: *Synth, length: i32, control: i32) void {
    // length in nominal mS
    // control = 1, less shortening at fast speeds
    var len: u32 = undefined;
    const sr: u32 = @intCast(synth.samplerate);

    if (length == 0) {
        len = 0;
    } else {
        len = @intCast(pauseLength(synth, length, control));

        if (len < 90000) {
            len = (len *% sr) / 1000; // convert from mS to number of samples
        } else {
            const srate2: u32 = sr / 25; // avoid overflow
            len = (len *% srate2) / 40;
        }
    }

    endPitch(synth, true);
    push(synth, .{ .pause = @bitCast(len) });
    synth.commands.last_frame = null;

    if (synth.commands.fmt_amplitude != 0) {
        synth.commands.fmt_amplitude = 0;
        push(synth, .{ .fmt_amplitude = 0 });
    }
}

fn doSample2(synth: *Synth, index_in: i32, which: i32, std_length_in: i32, control: i32, length_mod: i32, amp: i32) i32 {
    var index: usize = @intCast(index_in & 0x7fffff);
    var std_length = std_length_in;
    const p = phoneme_table.phondata[index..];
    const wav_scale: i32 = p[2];
    var wav_length: i32 = @as(i32, p[1]) * 256;
    wav_length += p[0]; // length in bytes

    if (wav_length == 0) return 0;

    var min_length = synth.speed.min_sample_len;

    if (wav_scale == 0) min_length *= 2; // 16 bit samples

    if (std_length > 0) {
        std_length = @divTrunc(std_length * synth.samplerate, 1000);
        if (wav_scale == 0) std_length *= 2;

        const x = @divTrunc(min_length * std_length, wav_length);
        if (x > min_length) min_length = x;
    } else {
        // no length specified, use the length of the stored sound
        std_length = wav_length;
    }

    if (length_mod > 0) std_length = @divTrunc(std_length * length_mod, 256);

    var length = @divTrunc(std_length * synth.speed.wav_factor, 256);

    if ((control & program.pd_dontlengthen) != 0) {
        // this option is used for Stops, with short noise bursts.
        // Don't change their length much.
        if (length > std_length) {
            // don't let length exceed std_length
            length = std_length;
        }
    }

    if (length < min_length) length = min_length;

    if (wav_scale == 0) {
        // 16 bit samples
        length = @divTrunc(length, 2);
        wav_length = @divTrunc(wav_length, 2);
    }

    if (amp < 0) return length;

    const len4 = @divTrunc(wav_length, 4);
    const scale_amp = wav_scale + (amp << 8);
    const wave = .{ .scale = scale_amp & 0xff, .amp = scale_amp >> 8 };

    index += 4;

    if ((which & 0x100) != 0) {
        // mix this with synthesised wave
        synth.commands.last_wcmdq = synth.generator.wcmdq_tail;
        const lengths: i32 = @truncate(@as(isize, length) | (@as(isize, wav_length) << 16)); // in samples
        push(synth, .{ .mixed_wave = .{
            .n_samples = lengths & 0xffff,
            .max_samples = (lengths >> 16) & 0xffff,
            .index = index,
            .scale = wave.scale,
            .amp = wave.amp,
        } });
        return length;
    }

    var x: i32 = undefined;
    if (length > wav_length) {
        x = len4 * 3;
        length -= x;
    } else {
        x = length;
        length = 0;
    }

    synth.commands.last_wcmdq = synth.generator.wcmdq_tail;
    push(synth, .{ .wave = .{ .length = x, .index = index, .scale = wave.scale, .amp = wave.amp } });

    while (length > len4 * 3) {
        x = len4;
        if (wav_scale == 0) x *= 2;

        synth.commands.last_wcmdq = synth.generator.wcmdq_tail;
        push(synth, .{ .wave = .{ .length = len4 * 2, .index = index + @as(usize, @intCast(x)), .scale = wave.scale, .amp = wave.amp } });

        length -= len4 * 2;
    }

    if (length > 0) {
        x = wav_length - length;
        if (wav_scale == 0) x *= 2;
        synth.commands.last_wcmdq = synth.generator.wcmdq_tail;
        push(synth, .{ .wave = .{ .length = length, .index = index + @as(usize, @intCast(x)), .scale = wave.scale, .amp = wave.amp } });
    }

    return length;
}

pub fn doSample3(synth: *Synth, phdata: *const PhonemeData, length_mod: i32, amp: i32) i32 {
    var amp2: i32 = undefined;
    var len: i32 = undefined;
    endPitch(synth, true);

    if (amp == -1) {
        // just get the length, don't produce sound
        amp2 = amp;
    } else {
        amp2 = phdata.sound_param[program.pd_wav];
        if (amp2 == 0) amp2 = 100;
        amp2 = @divTrunc(amp2 * 32, 100);
    }

    synth.commands.seq_len_adjust = 0;

    if (phdata.sound_addr[program.pd_wav] == 0) {
        len = 0;
    } else {
        len = doSample2(synth, phdata.sound_addr[program.pd_wav], 2, phdata.pd_param[program.pd_lengthmod] * 2, phdata.pd_control, length_mod, amp2);
    }
    synth.commands.last_frame = null;
    return len;
}

// ---- spectrum frame helpers ----

fn allocFrame(synth: *Synth) *Frame {
    // Allocate a temporary spectrum frame for the wavegen queue. Use a pool which is big
    // enough to use a round-robin without checks.
    synth.commands.frame_pool_ix += 1;
    if (synth.commands.frame_pool_ix >= types.max_wcmdq) synth.commands.frame_pool_ix = 0;
    return &synth.commands.frame_pool[synth.commands.frame_pool_ix];
}

const sqrt_tab = [200]i32{
    0,   64,  90,  110, 128, 143, 156, 169, 181, 192, 202, 212, 221, 230, 239, 247,
    256, 263, 271, 278, 286, 293, 300, 306, 313, 320, 326, 332, 338, 344, 350, 356,
    362, 367, 373, 378, 384, 389, 394, 399, 404, 409, 414, 419, 424, 429, 434, 438,
    443, 448, 452, 457, 461, 465, 470, 474, 478, 483, 487, 491, 495, 499, 503, 507,
    512, 515, 519, 523, 527, 531, 535, 539, 543, 546, 550, 554, 557, 561, 565, 568,
    572, 576, 579, 583, 586, 590, 593, 596, 600, 603, 607, 610, 613, 617, 620, 623,
    627, 630, 633, 636, 640, 643, 646, 649, 652, 655, 658, 662, 665, 668, 671, 674,
    677, 680, 683, 686, 689, 692, 695, 698, 701, 704, 706, 709, 712, 715, 718, 721,
    724, 726, 729, 732, 735, 738, 740, 743, 746, 749, 751, 754, 757, 759, 762, 765,
    768, 770, 773, 775, 778, 781, 783, 786, 789, 791, 794, 796, 799, 801, 804, 807,
    809, 812, 814, 817, 819, 822, 824, 827, 829, 832, 834, 836, 839, 841, 844, 846,
    849, 851, 853, 856, 858, 861, 863, 865, 868, 870, 872, 875, 877, 879, 882, 884,
    886, 889, 891, 893, 896, 898, 900, 902,
};

fn setFrameRms(synth: *Synth, fr: *Frame, new_rms: i32) void {
    // Each frame includes its RMS amplitude value, so to set a new
    // RMS just adjust the formant amplitudes by the appropriate ratio
    if (synth.voice.klattv[0] != 0) {
        if (new_rms == -1) fr.klattp[0] = 50;
        return;
    }

    if (fr.rms == 0) return; // check for divide by zero
    var x: i32 = @divTrunc(new_rms * 64, @as(i32, fr.rms));
    if (x >= 200) x = 199;

    x = sqrt_tab[@intCast(x)]; // sqrt(new_rms/fr->rms)*0x200;

    for (0..8) |ix| {
        const h: i32 = @as(i32, fr.fheight[ix]) * x;
        fr.fheight[ix] = types.u8t(@divTrunc(h, 0x200));
    }
}

fn formantsReduceHf(synth: *Synth, fr: *Frame, level: i32) void {
    // change height of peaks 2 to 8, percentage
    if (synth.voice.klattv[0] != 0) return;

    for (2..8) |ix| {
        const x: i32 = @as(i32, fr.fheight[ix]) * level;
        fr.fheight[ix] = types.u8t(@divTrunc(x, 100));
    }
}

fn copyFrame(synth: *Synth, frame1: *Frame, copy: bool) *Frame {
    // create a copy of the specified frame in temporary buffer
    if (!copy and (frame1.frflags & types.frflag_copied) != 0) {
        // this frame has already been copied in temporary rw memory
        return frame1;
    }

    const frame2 = allocFrame(synth);
    frame2.* = frame1.*;
    frame2.length = 0;
    frame2.frflags |= types.frflag_copied;
    return frame2;
}

fn duplicateLastFrame(synth: *Synth, seq: [*]FrameRef, n_frames: i32, length: i32) *Frame {
    const n: usize = @intCast(n_frames);
    seq[n - 1].length = types.s16(length);
    const fr = copyFrame(synth, seq[n - 1].frame.?, true);
    seq[n].frame = fr;
    seq[n].length = 0;
    return fr;
}

fn adjustFormants(synth: *Synth, fr: *Frame, target_in: i32, min: i32, max: i32, f1_adj: i32, f3_adj_in: i32, hf_reduce: i32, flags: i32) void {
    var f3_adj = f3_adj_in;
    const target = @divTrunc(target_in * synth.voice.formant_factor, 256);

    var x = @divTrunc(target - @as(i32, fr.ffreq[2]), 2);
    if (x > max) x = max;
    if (x < min) x = min;
    fr.ffreq[2] = types.s16(@as(i32, fr.ffreq[2]) + x);
    fr.ffreq[3] = types.s16(@as(i32, fr.ffreq[3]) + f3_adj);

    if ((flags & 0x20) != 0) f3_adj = -f3_adj; // reverse direction for f4,f5 change
    fr.ffreq[4] = types.s16(@as(i32, fr.ffreq[4]) + f3_adj);
    fr.ffreq[5] = types.s16(@as(i32, fr.ffreq[5]) + f3_adj);

    if (f1_adj == 1) {
        x = 235 - @as(i32, fr.ffreq[1]);
        if (x < -100) x = -100;
        if (x > -60) x = -60;
        fr.ffreq[1] = types.s16(@as(i32, fr.ffreq[1]) + x);
    }
    if (f1_adj == 2) {
        x = 235 - @as(i32, fr.ffreq[1]);
        if (x < -300) x = -300;
        if (x > -150) x = -150;
        fr.ffreq[1] = types.s16(@as(i32, fr.ffreq[1]) + x);
        fr.ffreq[0] = types.s16(@as(i32, fr.ffreq[0]) + x);
    }
    if (f1_adj == 3) {
        x = 100 - @as(i32, fr.ffreq[1]);
        if (x < -400) x = -400;
        if (x > -300) x = -400;
        fr.ffreq[1] = types.s16(@as(i32, fr.ffreq[1]) + x);
        fr.ffreq[0] = types.s16(@as(i32, fr.ffreq[0]) + x);
    }
    formantsReduceHf(synth, fr, hf_reduce);
}

fn vowelCloseness(fr: *Frame) i32 {
    // return a value 0-3 depending on the vowel's f1
    const f1 = fr.ffreq[1];
    if (f1 < 300) return 3;
    if (f1 < 400) return 2;
    if (f1 < 500) return 1;
    return 0;
}

const vcolouring = [2][5]i32{
    .{ 243, 272, 256, 256, 256 }, // palatal consonant follows
    .{ 256, 256, 240, 240, 240 }, // retroflex
};

pub fn formantTransition2(synth: *Synth, seq: [*]FrameRef, n_frames: *i32, data1: u32, data2: u32, other_ph: ?*const PhonemeDef, which: i32) i32 {
    const max_vcolour = 2;
    var fr: ?*Frame = null;

    if (n_frames.* < 2) return 0;

    const len: i32 = @intCast((data1 & 0x3f) * 2);
    var rms: i32 = @intCast((data1 >> 6) & 0x3f);
    var flags: i32 = @intCast(data1 >> 12);

    const f2: i32 = @as(i32, @intCast(data2 & 0x3f)) * 50;
    const f2_min: i32 = (@as(i32, @intCast((data2 >> 6) & 0x1f)) - 15) * 50;
    const f2_max: i32 = (@as(i32, @intCast((data2 >> 11) & 0x1f)) - 15) * 50;
    const f3_adj: i32 = (@as(i32, @intCast((data2 >> 16) & 0x1f)) - 15) * 50;
    const f3_amp: i32 = @as(i32, @intCast((data2 >> 21) & 0x1f)) * 8;
    const f1: i32 = @intCast((data2 >> 26) & 0x7);
    const vcolour: i32 = @intCast(data2 >> 29);

    if (other_ph) |o| {
        if (o.mnemonic == '?') flags |= 8;
    }

    if (which == 1) {
        // entry to vowel
        fr = copyFrame(synth, seq[0].frame.?, false);
        seq[0].frame = fr;
        seq[0].length = vowel_front_length;
        if (len > 0) seq[0].length = types.s16(len);
        seq[0].frflags |= types.frflag_len_mod2; // reduce length modification
        fr.?.frflags |= types.frflag_len_mod2;

        const next_rms: i32 = seq[1].frame.?.rms;

        if (synth.voice.klattv[0] != 0)
            fr.?.klattp[0] = seq[1].frame.?.klattp[0] -% 4;
        if (f2 != 0) {
            if ((rms & 0x20) != 0)
                setFrameRms(synth, fr.?, @divTrunc(next_rms * (rms & 0x1f), 30));
            adjustFormants(synth, fr.?, f2, f2_min, f2_max, f1, f3_adj, f3_amp, flags);

            if ((rms & 0x20) == 0)
                setFrameRms(synth, fr.?, rms * 2);
        } else {
            if ((flags & 8) != 0) {
                setFrameRms(synth, fr.?, @divTrunc(next_rms * 24, 32));
            } else {
                setFrameRms(synth, fr.?, rms_start);
            }
        }

        if ((flags & 8) != 0)
            synth.commands.modn_flags = 0x800 + (vowelCloseness(fr.?) << 8);
    } else {
        // exit from vowel
        rms = rms * 2;
        if (f2 != 0 or flags != 0) {
            if ((flags & 8) != 0) {
                const ix: usize = @intCast(n_frames.* - 1);
                fr = copyFrame(synth, seq[ix].frame.?, false);
                seq[ix].frame = fr;
                rms = rms_glottal1;

                // degree of glottal-stop effect depends on closeness of vowel (indicated by f1 freq)
                synth.commands.modn_flags = 0x400 + (vowelCloseness(fr.?) << 8);
            } else {
                const n0 = n_frames.*;
                n_frames.* += 1;
                fr = duplicateLastFrame(synth, seq, n0, len);
                if (len > 36) synth.commands.seq_len_adjust += (len - 36);

                if (f2 != 0)
                    adjustFormants(synth, fr.?, f2, f2_min, f2_max, f1, f3_adj, f3_amp, flags);
            }

            setFrameRms(synth, fr.?, rms);

            if (vcolour > 0 and vcolour <= max_vcolour) {
                for (0..@as(usize, @intCast(n_frames.*))) |ix| {
                    fr = copyFrame(synth, seq[ix].frame.?, false);
                    seq[ix].frame = fr;

                    for (1..6) |formant| {
                        const x: i32 = @as(i32, fr.?.ffreq[formant]) * vcolouring[@intCast(vcolour - 1)][formant - 1];
                        fr.?.ffreq[formant] = types.s16(@divTrunc(x, 256));
                    }
                }
            }
        }
    }

    if (fr) |f| {
        if ((flags & 4) != 0) f.frflags |= types.frflag_formant_rate;
        if ((flags & 2) != 0) f.frflags |= types.frflag_break; // don't merge with next frame
    }

    if ((flags & 0x40) != 0) doPause(synth, 20, 0); // add a short pause after the consonant

    if ((flags & 16) != 0) return len;
    return 0;
}

fn smoothSpect(synth: *Synth) void {
    // Limit the rate of frequence change of formants, to reduce chirping
    if (synth.commands.syllable_start == synth.commands.syllable_end) return;

    if (synth.commands.syllable_centre < 0 or synth.commands.syllable_centre == synth.commands.syllable_start) {
        synth.commands.syllable_start = synth.commands.syllable_end;
        return;
    }

    const frame_centre = at(synth, synth.commands.syllable_centre).spectrum.fr1;

    var frame2: *Frame = frame_centre;
    var modified: bool = false;

    // backwards
    var ix: i32 = synth.commands.syllable_centre - 1;
    var frame: *Frame = frame_centre;
    frame2 = frame_centre;
    while (true) {
        if (ix < 0) ix = types.max_wcmdq - 1;
        const cmd = at(synth, ix);
        if (cmd.* == .pause or cmd.* == .wave) break;

        if (cmd.* == .spectrum) {
            const cq = &cmd.spectrum;
            var len: i32 = cq.length;

            var frame1 = cq.fr2;
            if (frame1 == frame) {
                cq.fr2 = frame2;
                frame1 = frame2;
            } else break; // doesn't follow on from previous frame

            frame = cq.fr1;
            frame2 = frame;
            modified = false;

            if ((frame.frflags & types.frflag_break) != 0) break;

            if ((frame.frflags & types.frflag_formant_rate) != 0)
                len = @divTrunc(len * 12, 10); // allow slightly greater rate of change for this frame (was 12/10)

            for (0..6) |pk| {
                if ((frame.frflags & types.frflag_break_lf) != 0 and pk < 3) continue;

                const f1: i32 = frame1.ffreq[pk];
                const f2: i32 = frame.ffreq[pk];

                // backwards
                const diff = f2 - f1;
                var allowed: i32 = undefined;
                if (diff > 0) {
                    allowed = f1 * 2 + f2;
                } else {
                    allowed = f1 + f2 * 2;
                }

                // the allowed change is specified as percentage (%*10) of the frequency
                // take "frequency" as 1/3 from the lower freq
                allowed = @divTrunc(allowed * synth.formant_rate[pk], 3000);
                allowed = @divTrunc(allowed * len, 256);

                if (diff > allowed) {
                    if (!modified) {
                        frame2 = copyFrame(synth, frame, false);
                        modified = true;
                    }
                    frame2.ffreq[pk] = types.s16(@as(i32, frame1.ffreq[pk]) + allowed);
                    cq.fr1 = frame2;
                } else if (diff < -allowed) {
                    if (!modified) {
                        frame2 = copyFrame(synth, frame, false);
                        modified = true;
                    }
                    frame2.ffreq[pk] = types.s16(@as(i32, frame1.ffreq[pk]) - allowed);
                    cq.fr1 = frame2;
                }
            }
        }

        if (ix == synth.commands.syllable_start) break;
        ix -= 1;
    }

    // forwards
    ix = synth.commands.syllable_centre;

    var fwd: ?*Frame = null;
    while (true) {
        const cmd = at(synth, ix);
        if (cmd.* == .pause or cmd.* == .wave) break;

        if (cmd.* == .spectrum) {
            const cq = &cmd.spectrum;
            var len: i32 = cq.length;

            var frame1 = cq.fr1;
            if (fwd != null) {
                if (frame1 == fwd.?) {
                    cq.fr1 = frame2;
                    frame1 = frame2;
                } else break; // doesn't follow on from previous frame
            }

            fwd = cq.fr2;
            const fr = fwd.?;
            frame2 = fr;
            modified = false;

            if ((frame1.frflags & types.frflag_break) != 0) break;

            if ((frame1.frflags & types.frflag_formant_rate) != 0)
                len = @divTrunc(len * 6, 5); // allow slightly greater rate of change for this frame

            for (0..6) |pk| {
                const f1: i32 = frame1.ffreq[pk];
                const f2: i32 = fr.ffreq[pk];

                // forwards
                const diff = f2 - f1;
                var allowed: i32 = undefined;
                if (diff > 0) {
                    allowed = f1 * 2 + f2;
                } else {
                    allowed = f1 + f2 * 2;
                }
                allowed = @divTrunc(allowed * synth.formant_rate[pk], 3000);
                allowed = @divTrunc(allowed * len, 256);

                if (diff > allowed) {
                    if (!modified) {
                        frame2 = copyFrame(synth, fr, false);
                        modified = true;
                    }
                    frame2.ffreq[pk] = types.s16(@as(i32, frame1.ffreq[pk]) + allowed);
                    cq.fr2 = frame2;
                } else if (diff < -allowed) {
                    if (!modified) {
                        frame2 = copyFrame(synth, fr, false);
                        modified = true;
                    }
                    frame2.ffreq[pk] = types.s16(@as(i32, frame1.ffreq[pk]) - allowed);
                    cq.fr2 = frame2;
                }
            }
        }

        ix += 1;
        if (ix >= types.max_wcmdq) ix = 0;
        if (ix == synth.commands.syllable_end) break;
    }

    synth.commands.syllable_start = synth.commands.syllable_end;
}

fn startSyllable(synth: *Synth) void {
    // start of syllable, if not already started
    if (synth.commands.syllable_end == synth.commands.syllable_start) synth.commands.syllable_end = synth.generator.wcmdq_tail;
}

// ---- LookupSpect (synthdata.c) ----

fn lookupSpect(synth: *Synth, this_ph: *const PhonemeDef, which: i32, fmt_params: *SoundParams, n_frames: *i32, plist: *const Phoneme) [*]FrameRef {
    const pd = phoneme_table.phondata;
    const base: usize = @intCast(fmt_params.fmt_addr);

    var nf: i32 = pd[base + 2];
    if (nf >= types.max_seq_frames) nf = types.max_seq_frames - 1;

    synth.commands.seq_len_adjust = fmt_params.fmt2_lenadj + fmt_params.fmt_length;
    var seq_break: usize = 0;

    const stride: usize = if ((phoneme_table.rd16(pd, base + 4) & types.frflag_klatt) != 0) 64 else 44;
    for (0..@as(usize, @intCast(nf))) |ix| {
        const fr = types.romFrame(synth, base + 4 + ix * stride);
        synth.commands.frames_buf[ix].frame = fr;
        synth.commands.frames_buf[ix].frflags = fr.frflags;
        synth.commands.frames_buf[ix].length = fr.length;
        if ((fr.frflags & types.frflag_vowel_centre) != 0) seq_break = ix;
    }

    var frames: [*]FrameRef = @ptrCast(&synth.commands.frames_buf[0]);
    if (seq_break > 0) {
        if (which == 1) {
            nf = @intCast(seq_break + 1);
        } else {
            frames = @ptrCast(&synth.commands.frames_buf[seq_break]); // body of vowel, skip past initial frames
            nf -= @intCast(seq_break);
        }
    }

    // do we need to modify a frame for blending with a consonant?
    if (this_ph.type == .vowel and fmt_params.fmt2_addr == 0 and fmt_params.use_vowelin != 0) {
        const ft = formantTransition2(synth, frames, &nf, @bitCast(fmt_params.transition0), @bitCast(fmt_params.transition1), null, which);
        synth.commands.seq_len_adjust += ft;
    }

    var length1: i32 = 0;
    const nf1: usize = @intCast(nf - 1);
    for (0..nf1) |ix| length1 += frames[ix].length;

    if (fmt_params.fmt2_addr != 0) {
        // a secondary reference has been returned, which is not a wavefile
        // add these spectra to the main sequence
        const base2: usize = @intCast(fmt_params.fmt2_addr);
        const n2: usize = pd[base2 + 2];
        const stride2: usize = if ((phoneme_table.rd16(pd, base2 + 4) & types.frflag_klatt) != 0) 64 else 44;

        // first frame of the addition just sets the length of the last frame of the main seq
        nf -= 1;
        for (0..n2) |ix| {
            const fr = types.romFrame(synth, base2 + 4 + ix * stride2);
            const k: usize = @intCast(nf);
            frames[k].length = fr.length;
            if (ix > 0) {
                frames[k].frame = fr;
                frames[k].frflags = fr.frflags;
            }
            nf += 1;
        }
    }

    if (length1 > 0) {
        var length_factor: i32 = undefined;
        if (which == 2) {
            // adjust the length of the main part to match the standard length specified for the vowel
            // less the front part of the vowel and any added suffix
            var length_std = fmt_params.std_length + synth.commands.seq_len_adjust - 45;
            if (length_std < 10) length_std = 10;
            if ((plist.synthflags & defs.sflag_lengthen) != 0)
                length_std += @as(i32, phoneme_table.phoneme_tab[defs.phon_lengthen].?.std_length) * 2; // phoneme was followed by an extra : symbol

            // can adjust vowel length for stressed syllables here
            length_factor = @divTrunc(length_std * 256, length1);

            for (0..nf1) |ix|
                frames[ix].length = types.s16(@divTrunc(@as(i32, frames[ix].length) * length_factor, 256));
        } else {
            if (which == 1) {
                // front of a vowel
                if (fmt_params.fmt_control == 1) {
                    // This is the default start of a vowel.
                    // Allow very short vowels to have shorter front parts
                    if (fmt_params.std_length < 130)
                        frames[0].length = types.s16(@divTrunc(@as(i32, frames[0].length) * fmt_params.std_length, 130));
                }
            } else {
                // not a vowel
                if (fmt_params.std_length > 0)
                    synth.commands.seq_len_adjust += (fmt_params.std_length - length1);
            }

            if (synth.commands.seq_len_adjust != 0) {
                length_factor = @divTrunc((length1 + synth.commands.seq_len_adjust) * 256, length1);
                for (0..nf1) |ix|
                    frames[ix].length = types.s16(@divTrunc(@as(i32, frames[ix].length) * length_factor, 256));
            }
        }
    }

    n_frames.* = nf;
    return frames;
}

pub fn getEnvelope(index: i32) [*]const u8 {
    return phoneme_table.phondata[@intCast(index)..].ptr;
}

/// which:  0 not a vowel, 1  start of vowel,   2 body and end of vowel
/// modulation: -1 = don't write to wcmdq
pub fn doSpect2(synth: *Synth, this_ph: *const PhonemeDef, which: i32, fmt_params: *SoundParams, list: []Phoneme, ix: usize, modulation_in: i32) i32 {
    var modulation = modulation_in;
    var n_frames: i32 = 0;
    var total_len: i32 = 0;
    var stop_wave = false;
    var frame_lengths: [types.max_seq_frames + 40]i32 = @splat(0);
    const plist = &list[ix];

    if (fmt_params.fmt_addr == 0) return 0;

    var length_mod: i32 = @bitCast(plist.length);
    if (length_mod == 0) length_mod = 256;

    var length_min = @divTrunc(synth.samplerate, 70); // greater than one cycle at low pitch (Hz)
    if (which == 2) {
        const thr = synth.lang_param[defs.lopt_long_vowel_threshold];
        if (thr > 0 and (this_ph.std_length >= thr or (plist.synthflags & defs.sflag_lengthen) != 0 or (this_ph.phflags & defs.ph_long) != 0))
            length_min *= 2; // ensure long vowels are longer
    }

    if (which == 1) {
        // limit the shortening of sonorants before shortened (eg. unstressed vowels)
        const pt = list[ix - 1].type;
        if (this_ph.type == .liquid or pt == .liquid or pt == .nasal) {
            const len = synth.lang_param[defs.lopt_sonorant_min];
            if (length_mod < len) length_mod = len;
        }
    }

    synth.commands.modn_flags = 0;
    const frames = lookupSpect(synth, this_ph, which, fmt_params, &n_frames, plist);

    if (fmt_params.fmt_amp != synth.commands.fmt_amplitude) {
        // an amplitude adjustment is specified for this sequence
        synth.commands.fmt_amplitude = fmt_params.fmt_amp;
        push(synth, .{ .fmt_amplitude = synth.commands.fmt_amplitude });
    }

    var frame1: *Frame = frames[0].frame.?;
    if (synth.voice.klattv[0] != 0) @panic("Klatt voices are not supported");

    if (fmt_params.wav_addr == 0 and synth.commands.wave_flag != 0) {
        // cancel any wavefile that was playing previously
        stop_wave = true;
        synth.commands.wave_flag = 0;
    }

    if (synth.commands.last_frame) |lf| {
        if ((lf.length < 2 or (lf.frflags & types.frflag_vowel_centre) != 0) and (lf.frflags & types.frflag_break) == 0) {
            // last frame of previous sequence was zero-length, replace with first of this sequence
            setLastFrame(synth, frame1);

            if ((lf.frflags & types.frflag_break_lf) != 0) {
                // but flag indicates keep HF peaks in last segment
                const fr = copyFrame(synth, frame1, true);
                for (3..8) |k| {
                    if (k < 7) fr.ffreq[k] = lf.ffreq[k];
                    fr.fheight[k] = lf.fheight[k];
                }
                setLastFrame(synth, fr);
            }
        }
    }

    if (this_ph.type == .vowel and which == 2) {
        smoothSpect(synth); // process previous syllable

        // remember the point in the output queue of the centre of the vowel
        synth.commands.syllable_centre = synth.generator.wcmdq_tail;
    }

    var length_sum: i32 = 0;
    var frameix: usize = 1;
    const nfu: usize = @intCast(n_frames);
    while (frameix < nfu) : (frameix += 1) {
        var length_factor = length_mod;
        const pf = frames[frameix - 1].frflags;
        if ((pf & types.frflag_len_mod) != 0) // reduce effect of length mod
            length_factor = @divTrunc(length_mod * (256 - synth.speed.lenmod_factor) + 256 * synth.speed.lenmod_factor, 256)
        else if ((pf & types.frflag_len_mod2) != 0) // reduce effect of length mod, used for the start of a vowel
            length_factor = @divTrunc(length_mod * (256 - synth.speed.lenmod2_factor) + 256 * synth.speed.lenmod2_factor, 256);

        const frame_length: i32 = frames[frameix - 1].length;
        var len = @divTrunc(frame_length * synth.samplerate, 1000);
        len = @divTrunc(len * length_factor, 256);
        length_sum += len;
        frame_lengths[frameix] = len;
    }

    if (length_sum > 0 and length_sum < length_min) {
        // lengthen, so that the sequence is greater than one cycle at low pitch
        frameix = 1;
        while (frameix < nfu) : (frameix += 1)
            frame_lengths[frameix] = @divTrunc(frame_lengths[frameix] * length_min, length_sum);
    }

    frameix = 1;
    while (frameix < nfu) : (frameix += 1) {
        const frame2: *Frame = frames[frameix].frame.?;

        if (fmt_params.wav_addr != 0 and (frame1.frflags & types.frflag_defer_wav) == 0) {
            // there is a wave file to play along with this synthesis
            synth.commands.seq_len_adjust = 0;

            var wavefile_amp: i32 = undefined;
            if (fmt_params.wav_amp == 0) {
                wavefile_amp = 32;
            } else {
                wavefile_amp = @divTrunc(fmt_params.wav_amp * 32, 100);
            }

            _ = doSample2(synth, fmt_params.wav_addr, which + 0x100, 0, fmt_params.fmt_control, 0, wavefile_amp);
            synth.commands.wave_flag = 1;
            fmt_params.wav_addr = 0;
        }

        if (modulation >= 0) {
            if ((frame1.frflags & types.frflag_modulate) != 0) modulation = 6;
            if (frameix == nfu - 1 and (synth.commands.modn_flags & 0xf00) != 0)
                modulation |= synth.commands.modn_flags; // before or after a glottal stop
        }

        const len = frame_lengths[frameix];
        synth.commands.pitch_length += len;
        synth.commands.amp_length += len;

        if (len == 0) {
            synth.commands.last_frame = null;
            frame1 = frame2;
        } else {
            synth.commands.last_wcmdq = synth.generator.wcmdq_tail;

            if (modulation >= 0) {
                const len_modulation = len + (modulation << 16);
                push(synth, .{ .spectrum = .{
                    .length = len_modulation & 0xffff,
                    .modulation = len_modulation >> 16,
                    .fr1 = frame1,
                    .fr2 = frame2,
                    .stop_wave = stop_wave,
                } });
            }
            frame1 = frame2;
            synth.commands.last_frame = frame1;
            total_len += len;
        }
    }

    if (which != 1 and synth.commands.fmt_amplitude != 0) {
        synth.commands.fmt_amplitude = 0;
        push(synth, .{ .fmt_amplitude = 0 });
    }

    return total_len;
}

pub fn doMarker(synth: *Synth, typ: i32, char_posn: i32, length: i32, value: i32) void {
    // This could be used to return an index to the word currently being spoken
    // Type 1=word, 2=sentence, 3=named marker, 4=play audio, 5=end
    if (generator.wcmdqFree(synth) > 5) {
        push(synth, .{ .marker = .{ .type = typ, .char_posn = char_posn & 0xffffff, .length = length, .value = value } });
    }
}

/// There were embedded commands in the text at this point.  Only markers
/// (M, U) are supported by this port; the others need the embedded-command
/// plumbing of the front end (SetSpeed etc.).
pub fn doEmbedded(synth: *Synth, embix: *usize, sourceix: i32) void {
    while (true) {
        const word = synth.embedded_list[embix.*];
        const value: i32 = @bitCast(word >> 8);
        const command: u32 = word & 0x7f;

        if (command == 0) return; // error

        embix.* += 1;

        switch (command & 0x1f) {
            types.embed_m => doMarker(synth, types.espeakEVENT_MARK, (sourceix & 0x7ff), 0, value),
            types.embed_u => doMarker(synth, types.espeakEVENT_PLAY, 0, 0, value),
            else => @panic("embedded command not supported by the back end"),
        }
        if ((word & 0x80) != 0) break;
    }
}

/// Generate the wavegen commands for the phoneme list `list[1 .. n_ph]`
/// (`list` holds at least n_ph + 3 entries and must not change until done).
/// Returns 1 if it must wait for the queue to drain (call again with
/// resume = true), 0 when the phoneme list is finished.
pub fn generate(synth: *Synth, list: []Phoneme, n_ph: *usize, resume_: bool) i32 {
    var phdata: PhonemeData = .{};
    var phdata_prev: PhonemeData = .{};
    var phdata_next: PhonemeData = .{};
    var phdata_tone: PhonemeData = .{};
    var fmtp: SoundParams = .{};

    if (!resume_) {
        synth.commands.ix = 1;
        synth.commands.embedded_ix = 0;
        synth.commands.word_count = 0;
        synth.commands.pitch_length = 0;
        synth.commands.amp_length = 0;
        synth.commands.last_frame = null;
        synth.commands.last_wcmdq = -1;
        synth.commands.syllable_start = synth.generator.wcmdq_tail;
        synth.commands.syllable_end = synth.generator.wcmdq_tail;
        synth.commands.syllable_centre = -1;
        synth.commands.last_pitch_cmd = -1;
        synth.commands.worddata = .{};
        doPause(synth, 0, 0); // isolate from the previous clause
    }

    const env = intonation.envelope_data;

    while (synth.commands.ix < n_ph.* and synth.commands.ix < types.max_phoneme_list - 2) {
        const ix = synth.commands.ix;
        const p = &list[ix];
        const free_min: i32 = if (p.type == .pause) 10 else if (p.type != .vowel) 15 else types.min_wcmdq;

        if (generator.wcmdqFree(synth) <= free_min) return 1; // wait

        const prev = &list[ix - 1];
        const next = &list[ix + 1];
        const next2 = &list[ix + 2];

        if ((p.synthflags & defs.sflag_embedded) != 0)
            doEmbedded(synth, &synth.commands.embedded_ix, p.sourceix);

        if (p.newword != 0) {
            if ((p.type == .vowel and (synth.lang_param[defs.lopt_word_merge] & 1) != 0) or
                (p.ph.?.phflags & defs.ph_nopause) != 0)
            {} else synth.commands.last_frame = null;

            const sourceix: i32 = p.sourceix & 0x7ff;

            if ((p.newword & defs.phlist_start_of_sentence) != 0)
                doMarker(synth, types.espeakEVENT_SENTENCE, sourceix, 0, 0); // start of sentence

            if ((p.newword & defs.phlist_start_of_word) != 0) {
                doMarker(synth, types.espeakEVENT_WORD, sourceix, p.sourceix >> 11, synth.commands.word_count);
                synth.commands.word_count += 1;
            }
        }

        endAmplitude(synth);

        if (p.prepause > 0 and (p.ph.?.phflags & defs.ph_prevoice) == 0)
            doPause(synth, p.prepause, 1);

        switch (p.type) {
            .pause => {
                doPause(synth, @intCast(p.length), 0);
                p.std_length = p.ph.?.std_length;
            },
            .stop => {
                var released = false;
                const ph = p.ph.?;
                if (next.type == .vowel) {
                    released = true;
                } else if (next.newword == 0) {
                    if (next.type == .liquid) released = true;
                }
                if (!released) p.synthflags |= defs.sflag_next_pause;

                if ((ph.phflags & defs.ph_prevoice) != 0) {
                    // a period of voicing before the release
                    fmtp = .{};
                    program.interpretPhoneme(null, 0x01, list, ix, &phdata, &synth.commands.worddata);
                    fmtp.fmt_addr = phdata.sound_addr[program.pd_fmt];
                    fmtp.fmt_amp = phdata.sound_param[program.pd_fmt];

                    if (synth.commands.last_pitch_cmd < 0) {
                        doAmplitude(synth, next.amp, null);
                        doPitch(synth, env[p.env], next.pitch1, next.pitch2);
                    }

                    _ = doSpect2(synth, ph, 0, &fmtp, list, ix, 0);
                }

                program.interpretPhoneme(null, 0, list, ix, &phdata, &synth.commands.worddata);
                phdata.pd_control |= program.pd_dontlengthen;
                _ = doSample3(synth, &phdata, 0, 0);
            },
            .fricative => {
                program.interpretPhoneme(null, 0, list, ix, &phdata, &synth.commands.worddata);

                if ((p.synthflags & defs.sflag_lengthen) != 0)
                    _ = doSample3(synth, &phdata, @intCast(p.length), 0); // play it twice for [s:] etc.
                _ = doSample3(synth, &phdata, @intCast(p.length), 0);
            },
            .vstop => {
                const ph = p.ph.?;
                fmtp = .{};
                fmtp.fmt_control = program.pd_dontlengthen;

                var pre_voiced = false;
                if (next.type == .vowel) {
                    doAmplitude(synth, p.amp, null);
                    doPitch(synth, env[p.env], p.pitch1, p.pitch2);
                    pre_voiced = true;
                } else if (next.type == .liquid and next.newword == 0) {
                    doAmplitude(synth, next.amp, null);
                    doPitch(synth, env[next.env], next.pitch1, next.pitch2);
                    pre_voiced = true;
                } else {
                    if (synth.commands.last_pitch_cmd < 0) {
                        doAmplitude(synth, next.amp, null);
                        doPitch(synth, env[p.env], p.pitch1, p.pitch2);
                    }
                }

                if (prev.type == .vowel or (ph.phflags & defs.ph_prevoice) != 0) {
                    // a period of voicing before the release
                    program.interpretPhoneme(null, 0x01, list, ix, &phdata, &synth.commands.worddata);
                    fmtp.fmt_addr = phdata.sound_addr[program.pd_fmt];
                    fmtp.fmt_amp = phdata.sound_param[program.pd_fmt];

                    _ = doSpect2(synth, ph, 0, &fmtp, list, ix, 0);
                    if ((p.synthflags & defs.sflag_lengthen) != 0) {
                        doPause(synth, 25, 1);
                        _ = doSpect2(synth, ph, 0, &fmtp, list, ix, 0);
                    }
                } else {
                    if ((p.synthflags & defs.sflag_lengthen) != 0)
                        doPause(synth, 50, 0);
                }

                if (pre_voiced) {
                    // followed by a vowel, or liquid + vowel
                    startSyllable(synth);
                } else p.synthflags |= defs.sflag_next_pause;
                program.interpretPhoneme(null, 0, list, ix, &phdata, &synth.commands.worddata);
                fmtp.fmt_addr = phdata.sound_addr[program.pd_fmt];
                fmtp.fmt_amp = phdata.sound_param[program.pd_fmt];
                fmtp.wav_addr = phdata.sound_addr[program.pd_addwav];
                fmtp.wav_amp = phdata.sound_param[program.pd_addwav];
                _ = doSpect2(synth, ph, 0, &fmtp, list, ix, 0);

                if (p.newword == 0 and next2.newword == 0) {
                    if (next.type == .vfricative) doPause(synth, 20, 0);
                    if (next.type == .fricative) doPause(synth, 12, 0);
                }
            },
            .vfricative => {
                if (next.type == .vowel) {
                    doAmplitude(synth, p.amp, null);
                    doPitch(synth, env[p.env], p.pitch1, p.pitch2);
                } else if (next.type == .liquid) {
                    doAmplitude(synth, next.amp, null);
                    doPitch(synth, env[next.env], next.pitch1, next.pitch2);
                } else {
                    if (synth.commands.last_pitch_cmd < 0) {
                        doAmplitude(synth, p.amp, null);
                        doPitch(synth, env[p.env], p.pitch1, p.pitch2);
                    }
                }

                if (next.type == .vowel or (next.type == .liquid and next.newword == 0)) // ?? test 14.Aug.2007
                    startSyllable(synth)
                else
                    p.synthflags |= defs.sflag_next_pause;
                program.interpretPhoneme(null, 0, list, ix, &phdata, &synth.commands.worddata);
                fmtp = .{};
                fmtp.std_length = phdata.pd_param[program.i_set_length] * 2;
                fmtp.fmt_addr = phdata.sound_addr[program.pd_fmt];
                fmtp.fmt_amp = phdata.sound_param[program.pd_fmt];
                fmtp.wav_addr = phdata.sound_addr[program.pd_addwav];
                fmtp.wav_amp = phdata.sound_param[program.pd_addwav];

                if ((p.synthflags & defs.sflag_lengthen) != 0)
                    _ = doSpect2(synth, p.ph.?, 0, &fmtp, list, ix, 0);
                _ = doSpect2(synth, p.ph.?, 0, &fmtp, list, ix, 0);
            },
            .nasal => {
                fmtp = .{};
                if ((p.synthflags & defs.sflag_seqcontinue) == 0) {
                    doAmplitude(synth, p.amp, null);
                    doPitch(synth, env[p.env], p.pitch1, p.pitch2);
                }

                if (prev.type == .nasal) synth.commands.last_frame = null;

                program.interpretPhoneme(null, 0, list, ix, &phdata, &synth.commands.worddata);
                fmtp.std_length = phdata.pd_param[program.i_set_length] * 2;
                fmtp.fmt_addr = phdata.sound_addr[program.pd_fmt];
                fmtp.fmt_amp = phdata.sound_param[program.pd_fmt];

                if (next.type == .vowel) {
                    startSyllable(synth);
                    _ = doSpect2(synth, p.ph.?, 0, &fmtp, list, ix, 0);
                } else if (prev.type == .vowel and (p.synthflags & defs.sflag_seqcontinue) != 0) {
                    _ = doSpect2(synth, p.ph.?, 0, &fmtp, list, ix, 0);
                } else {
                    synth.commands.last_frame = null; // only for nasal ?
                    _ = doSpect2(synth, p.ph.?, 0, &fmtp, list, ix, 0);
                    synth.commands.last_frame = null;
                }
            },
            .liquid => {
                fmtp = .{};
                var modulation: i32 = 0;
                if ((p.ph.?.phflags & defs.ph_trill) != 0) modulation = 5;

                if ((p.synthflags & defs.sflag_seqcontinue) == 0) {
                    doAmplitude(synth, p.amp, null);
                    doPitch(synth, env[p.env], p.pitch1, p.pitch2);
                }

                if (prev.type == .nasal) synth.commands.last_frame = null;

                if (next.type == .vowel) startSyllable(synth);
                program.interpretPhoneme(null, 0, list, ix, &phdata, &synth.commands.worddata);

                const value = phdata.pd_param[program.i_pause_before] - @as(i32, p.prepause);
                if (value > 0) doPause(synth, value, 1);
                fmtp.std_length = phdata.pd_param[program.i_set_length] * 2;
                fmtp.fmt_addr = phdata.sound_addr[program.pd_fmt];
                fmtp.fmt_amp = phdata.sound_param[program.pd_fmt];
                fmtp.wav_addr = phdata.sound_addr[program.pd_addwav];
                fmtp.wav_amp = phdata.sound_param[program.pd_addwav];
                _ = doSpect2(synth, p.ph.?, 0, &fmtp, list, ix, modulation);
            },
            .vowel => {
                const ph = p.ph.?;
                const stress: i32 = p.stresslevel & 0xf;

                fmtp = .{};

                program.interpretPhoneme(null, 0, list, ix, &phdata, &synth.commands.worddata);
                fmtp.std_length = phdata.pd_param[program.i_set_length] * 2;
                var vowelstart_prev = false;

                fmtp.fmt_addr = phdata.sound_addr[program.pd_vwlstart];
                if (fmtp.fmt_addr != 0 and (phdata.pd_control & program.pd_fornextph) == 0) {
                    // a vowel start has been specified by the Vowel program
                    fmtp.fmt_length = phdata.sound_param[program.pd_vwlstart];
                } else if (prev.type != .pause) {
                    // check the previous phoneme
                    program.interpretPhoneme(null, 0, list, ix - 1, &phdata_prev, null);
                    fmtp.fmt_addr = phdata_prev.sound_addr[program.pd_vwlstart];
                    if (fmtp.fmt_addr != 0 and (phdata_prev.pd_control & program.pd_fornextph) != 0) {
                        // a vowel start has been specified by the previous phoneme
                        vowelstart_prev = true;
                        fmtp.fmt2_lenadj = phdata_prev.sound_param[program.pd_vwlstart];
                    }
                    fmtp.transition0 = phdata_prev.vowel_transition[0];
                    fmtp.transition1 = phdata_prev.vowel_transition[1];
                }

                if (fmtp.fmt_addr == 0) {
                    // use the default start for this vowel
                    fmtp.use_vowelin = 1;
                    fmtp.fmt_control = 1;
                    fmtp.fmt_addr = phdata.sound_addr[program.pd_fmt];
                }

                fmtp.fmt_amp = phdata.sound_param[program.pd_fmt];

                var pitch_env: [*]const u8 = env[p.env];
                var amp_env: ?[*]const u8 = null;
                if (p.tone_ph != 0) {
                    program.interpretPhoneme2WithData(p.tone_ph, program.tonePhoneme(p), &phdata_tone);
                    pitch_env = getEnvelope(phdata_tone.pitch_env);
                    if (phdata_tone.amp_env > 0) amp_env = getEnvelope(phdata_tone.amp_env);
                }

                startSyllable(synth);

                var modulation: i32 = 2;
                if (stress <= 1) {
                    modulation = 1; // 16ths
                } else if (stress >= 7) {
                    modulation = 3;
                }

                if (prev.type == .vstop or prev.type == .vfricative) {
                    doAmplitude(synth, p.amp, amp_env);
                    doPitch(synth, pitch_env, p.pitch1, p.pitch2); // don't use prevocalic rising tone
                    _ = doSpect2(synth, ph, 1, &fmtp, list, ix, modulation);
                } else if (prev.type == .liquid or prev.type == .nasal) {
                    doAmplitude(synth, p.amp, amp_env);
                    _ = doSpect2(synth, ph, 1, &fmtp, list, ix, modulation); // continue with pre-vocalic rising tone
                    doPitch(synth, pitch_env, p.pitch1, p.pitch2);
                } else if (vowelstart_prev) {
                    // VowelStart from the previous phoneme, but not .liquid or .nasal
                    doPitch(synth, env[2], @as(i32, p.pitch2) - 15, p.pitch2);
                    doAmplitude(synth, @as(i32, p.amp) - 1, amp_env);
                    _ = doSpect2(synth, ph, 1, &fmtp, list, ix, modulation); // continue with pre-vocalic rising tone
                    doPitch(synth, pitch_env, p.pitch1, p.pitch2);
                } else {
                    if ((p.synthflags & defs.sflag_seqcontinue) == 0) {
                        doAmplitude(synth, p.amp, amp_env);
                        doPitch(synth, pitch_env, p.pitch1, p.pitch2);
                    }

                    _ = doSpect2(synth, ph, 1, &fmtp, list, ix, modulation);
                }

                fmtp.fmt_addr = phdata.sound_addr[program.pd_fmt];
                fmtp.fmt_amp = phdata.sound_param[program.pd_fmt];
                fmtp.transition0 = 0;
                fmtp.transition1 = 0;

                fmtp.fmt2_addr = phdata.sound_addr[program.pd_vwlend];
                if (fmtp.fmt2_addr != 0) {
                    fmtp.fmt2_lenadj = phdata.sound_param[program.pd_vwlend];
                } else if (next.type != .pause) {
                    fmtp.fmt2_lenadj = 0;
                    program.interpretPhoneme(null, 0, list, ix + 1, &phdata_next, null);

                    fmtp.use_vowelin = 1;
                    fmtp.transition0 = phdata_next.vowel_transition[2]; // always do vowel_transition, even if ph_VWLEND ??  consider [N]
                    fmtp.transition1 = phdata_next.vowel_transition[3];

                    fmtp.fmt2_addr = phdata_next.sound_addr[program.pd_vwlend];
                    if (fmtp.fmt2_addr != 0)
                        fmtp.fmt2_lenadj = phdata_next.sound_param[program.pd_vwlend];
                }

                _ = doSpect2(synth, ph, 2, &fmtp, list, ix, modulation);
            },
            else => {},
        }
        synth.commands.ix += 1;
    }
    endPitch(synth, true);
    if (n_ph.* > 0) {
        doMarker(synth, types.espeakEVENT_END, 0, 0, 0); // end of clause
        n_ph.* = 0;
    }

    return 0; // finished the phoneme list
}
