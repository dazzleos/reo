//! Phoneme list -> wavegen command queue (`types.Command`).  Wave data is
//! referenced by its byte offset in phondata.

const std = @import("std");
const phoneme_table = @import("../phonemes/table.zig");
const types = @import("types.zig");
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

const wcmdq = &generator.wcmdq;

const RMS_GLOTTAL1 = 35; // vowel before glottal stop
const RMS_START = 28;
const VOWEL_FRONT_LENGTH = 50;

/// State carried from one call to the next.
const State = struct {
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
    frame_pool: [types.N_WCMDQ]Frame = @splat(.{}),
    frame_pool_ix: usize = 0,
    frames_buf: [64]FrameRef = @splat(.{}),
};

var g: State = .{};

/// Start the synthesiser with the voice in `types.voice` and the phoneme
/// table named `phonemes` (espeak_Initialize() + espeak_SetVoiceByName()).
pub fn init(phonemes: []const u8) error{NoPhonemeTable}!void {
    phoneme_table.init();
    _ = phoneme_table.selectPhonemeTableName(phonemes) orelse return error.NoPhonemeTable;
    generator.wavegenInit(22050, 0);
    synthesizeInit();
    // the voice change queued by SetVoiceByName(), consumed by the first fill
    generator.wcmdq[0] = .voice;
    generator.wcmdq_head = 0;
    generator.wcmdq_tail = 1;
}

pub fn synthesizeInit() void {
    g.last_pitch_cmd = 0;
    g.last_amp_cmd = 0;
    g.last_frame = null;
    g.syllable_centre = -1;
}

fn at(ix: i32) *types.Command {
    return &generator.wcmdq[@intCast(ix)];
}

fn push(cmd: types.Command) void {
    generator.wcmdq[@intCast(generator.wcmdq_tail)] = cmd;
    generator.wcmdqInc();
}

/// The last spect command ends at `frame` instead.
fn setLastFrame(frame: *Frame) void {
    switch (at(g.last_wcmdq).*) {
        .spectrum => |*s| s.fr2 = frame,
        else => {}, // a wave command followed the last frame
    }
}

fn endAmplitude() void {
    if (g.amp_length > 0) {
        switch (at(g.last_amp_cmd).*) {
            .amplitude => |*a| if (a.length == 0) {
                a.length = g.amp_length;
            },
            else => {}, // the slot has been reused
        }
        g.amp_length = 0;
    }
}

fn endPitch(voice_break: bool) void {
    // possible end of pitch envelope, fill in the length
    if (g.pitch_length > 0 and g.last_pitch_cmd >= 0) {
        switch (at(g.last_pitch_cmd).*) {
            .pitch => |*p| if (p.length == 0) {
                p.length = g.pitch_length;
            },
            else => {}, // the slot has been reused
        }
        g.pitch_length = 0;
    }

    if (voice_break) {
        g.last_wcmdq = -1;
        g.last_frame = null;
        g.syllable_end = generator.wcmdq_tail;
        smoothSpect();
        g.syllable_centre = -1;
    }
}

fn doAmplitude(amp: i32, amp_env: ?[*]const u8) void {
    g.last_amp_cmd = generator.wcmdq_tail;
    g.amp_length = 0; // total length of vowel with this amplitude envelope

    push(.{ .amplitude = .{ .length = 0, .env = amp_env, .value = amp } }); // length filled in later from amp_length
}

fn doPitch(env: [*]const u8, pitch1_in: i32, pitch2_in: i32) void {
    var pitch1 = pitch1_in;
    var pitch2 = pitch2_in;
    var e = env;

    endPitch(false);

    if (pitch1 == 255) {
        // pitch was not set
        pitch1 = 55;
        pitch2 = 76;
        e = intonation.envelope_data[0];
    }
    g.last_pitch_cmd = generator.wcmdq_tail;
    g.pitch_length = 0; // total length of spect with this pitch envelope

    if (pitch2 < 0) pitch2 = 0;

    const pitches = (pitch1 << 16) + pitch2;
    push(.{ .pitch = .{ .length = 0, .env = e, .pitch1 = pitches >> 16, .pitch2 = pitches & 0xffff } }); // length filled in later from pitch_length
}

pub fn pauseLength(pause: i32, control: i32) i32 {
    var len: u32 = undefined;

    if (control == 0) {
        if (pause >= 200) {
            len = @intCast(@divTrunc(pause * types.speed.clause_pause_factor, 256));
        } else {
            len = @intCast(@divTrunc(pause * types.speed.pause_factor, 256));
        }
    } else {
        len = @intCast(@divTrunc(pause * types.speed.wav_factor, 256));
    }

    if (len < types.speed.min_pause) len = types.speed.min_pause; // mS, limit the amount to which pauses can be shortened
    return @intCast(len);
}

pub fn doPause(length: i32, control: i32) void {
    // length in nominal mS
    // control = 1, less shortening at fast speeds
    var len: u32 = undefined;
    const sr: u32 = @intCast(types.samplerate);

    if (length == 0) {
        len = 0;
    } else {
        len = @intCast(pauseLength(length, control));

        if (len < 90000) {
            len = (len *% sr) / 1000; // convert from mS to number of samples
        } else {
            const srate2: u32 = sr / 25; // avoid overflow
            len = (len *% srate2) / 40;
        }
    }

    endPitch(true);
    push(.{ .pause = @bitCast(len) });
    g.last_frame = null;

    if (g.fmt_amplitude != 0) {
        g.fmt_amplitude = 0;
        push(.{ .fmt_amplitude = 0 });
    }
}

fn doSample2(index_in: i32, which: i32, std_length_in: i32, control: i32, length_mod: i32, amp: i32) i32 {
    var index: usize = @intCast(index_in & 0x7fffff);
    var std_length = std_length_in;
    const p = phoneme_table.phondata[index..];
    const wav_scale: i32 = p[2];
    var wav_length: i32 = @as(i32, p[1]) * 256;
    wav_length += p[0]; // length in bytes

    if (wav_length == 0) return 0;

    var min_length = types.speed.min_sample_len;

    if (wav_scale == 0) min_length *= 2; // 16 bit samples

    if (std_length > 0) {
        std_length = @divTrunc(std_length * types.samplerate, 1000);
        if (wav_scale == 0) std_length *= 2;

        const x = @divTrunc(min_length * std_length, wav_length);
        if (x > min_length) min_length = x;
    } else {
        // no length specified, use the length of the stored sound
        std_length = wav_length;
    }

    if (length_mod > 0) std_length = @divTrunc(std_length * length_mod, 256);

    var length = @divTrunc(std_length * types.speed.wav_factor, 256);

    if ((control & program.pd_DONTLENGTHEN) != 0) {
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
        g.last_wcmdq = generator.wcmdq_tail;
        const lengths: i32 = @truncate(@as(isize, length) | (@as(isize, wav_length) << 16)); // in samples
        push(.{ .mixed_wave = .{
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

    g.last_wcmdq = generator.wcmdq_tail;
    push(.{ .wave = .{ .length = x, .index = index, .scale = wave.scale, .amp = wave.amp } });

    while (length > len4 * 3) {
        x = len4;
        if (wav_scale == 0) x *= 2;

        g.last_wcmdq = generator.wcmdq_tail;
        push(.{ .wave = .{ .length = len4 * 2, .index = index + @as(usize, @intCast(x)), .scale = wave.scale, .amp = wave.amp } });

        length -= len4 * 2;
    }

    if (length > 0) {
        x = wav_length - length;
        if (wav_scale == 0) x *= 2;
        g.last_wcmdq = generator.wcmdq_tail;
        push(.{ .wave = .{ .length = length, .index = index + @as(usize, @intCast(x)), .scale = wave.scale, .amp = wave.amp } });
    }

    return length;
}

pub fn doSample3(phdata: *const PhonemeData, length_mod: i32, amp: i32) i32 {
    var amp2: i32 = undefined;
    var len: i32 = undefined;
    endPitch(true);

    if (amp == -1) {
        // just get the length, don't produce sound
        amp2 = amp;
    } else {
        amp2 = phdata.sound_param[program.pd_WAV];
        if (amp2 == 0) amp2 = 100;
        amp2 = @divTrunc(amp2 * 32, 100);
    }

    g.seq_len_adjust = 0;

    if (phdata.sound_addr[program.pd_WAV] == 0) {
        len = 0;
    } else {
        len = doSample2(phdata.sound_addr[program.pd_WAV], 2, phdata.pd_param[program.pd_LENGTHMOD] * 2, phdata.pd_control, length_mod, amp2);
    }
    g.last_frame = null;
    return len;
}

// ---- spectrum frame helpers ----

fn allocFrame() *Frame {
    // Allocate a temporary spectrum frame for the wavegen queue. Use a pool which is big
    // enough to use a round-robin without checks.
    g.frame_pool_ix += 1;
    if (g.frame_pool_ix >= types.N_WCMDQ) g.frame_pool_ix = 0;
    return &g.frame_pool[g.frame_pool_ix];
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

fn setFrameRms(fr: *Frame, new_rms: i32) void {
    // Each frame includes its RMS amplitude value, so to set a new
    // RMS just adjust the formant amplitudes by the appropriate ratio
    if (types.voice.klattv[0] != 0) {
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

fn formantsReduceHf(fr: *Frame, level: i32) void {
    // change height of peaks 2 to 8, percentage
    if (types.voice.klattv[0] != 0) return;

    for (2..8) |ix| {
        const x: i32 = @as(i32, fr.fheight[ix]) * level;
        fr.fheight[ix] = types.u8t(@divTrunc(x, 100));
    }
}

fn copyFrame(frame1: *Frame, copy: bool) *Frame {
    // create a copy of the specified frame in temporary buffer
    if (!copy and (frame1.frflags & types.FRFLAG_COPIED) != 0) {
        // this frame has already been copied in temporary rw memory
        return frame1;
    }

    const frame2 = allocFrame();
    frame2.* = frame1.*;
    frame2.length = 0;
    frame2.frflags |= types.FRFLAG_COPIED;
    return frame2;
}

fn duplicateLastFrame(seq: [*]FrameRef, n_frames: i32, length: i32) *Frame {
    const n: usize = @intCast(n_frames);
    seq[n - 1].length = types.s16(length);
    const fr = copyFrame(seq[n - 1].frame.?, true);
    seq[n].frame = fr;
    seq[n].length = 0;
    return fr;
}

fn adjustFormants(fr: *Frame, target_in: i32, min: i32, max: i32, f1_adj: i32, f3_adj_in: i32, hf_reduce: i32, flags: i32) void {
    var f3_adj = f3_adj_in;
    const target = @divTrunc(target_in * types.voice.formant_factor, 256);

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
    formantsReduceHf(fr, hf_reduce);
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

pub fn formantTransition2(seq: [*]FrameRef, n_frames: *i32, data1: u32, data2: u32, other_ph: ?*const PhonemeDef, which: i32) i32 {
    const N_VCOLOUR = 2;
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
        fr = copyFrame(seq[0].frame.?, false);
        seq[0].frame = fr;
        seq[0].length = VOWEL_FRONT_LENGTH;
        if (len > 0) seq[0].length = types.s16(len);
        seq[0].frflags |= types.FRFLAG_LEN_MOD2; // reduce length modification
        fr.?.frflags |= types.FRFLAG_LEN_MOD2;

        const next_rms: i32 = seq[1].frame.?.rms;

        if (types.voice.klattv[0] != 0)
            fr.?.klattp[0] = seq[1].frame.?.klattp[0] -% 4;
        if (f2 != 0) {
            if ((rms & 0x20) != 0)
                setFrameRms(fr.?, @divTrunc(next_rms * (rms & 0x1f), 30));
            adjustFormants(fr.?, f2, f2_min, f2_max, f1, f3_adj, f3_amp, flags);

            if ((rms & 0x20) == 0)
                setFrameRms(fr.?, rms * 2);
        } else {
            if ((flags & 8) != 0) {
                setFrameRms(fr.?, @divTrunc(next_rms * 24, 32));
            } else {
                setFrameRms(fr.?, RMS_START);
            }
        }

        if ((flags & 8) != 0)
            g.modn_flags = 0x800 + (vowelCloseness(fr.?) << 8);
    } else {
        // exit from vowel
        rms = rms * 2;
        if (f2 != 0 or flags != 0) {
            if ((flags & 8) != 0) {
                const ix: usize = @intCast(n_frames.* - 1);
                fr = copyFrame(seq[ix].frame.?, false);
                seq[ix].frame = fr;
                rms = RMS_GLOTTAL1;

                // degree of glottal-stop effect depends on closeness of vowel (indicated by f1 freq)
                g.modn_flags = 0x400 + (vowelCloseness(fr.?) << 8);
            } else {
                const n0 = n_frames.*;
                n_frames.* += 1;
                fr = duplicateLastFrame(seq, n0, len);
                if (len > 36) g.seq_len_adjust += (len - 36);

                if (f2 != 0)
                    adjustFormants(fr.?, f2, f2_min, f2_max, f1, f3_adj, f3_amp, flags);
            }

            setFrameRms(fr.?, rms);

            if (vcolour > 0 and vcolour <= N_VCOLOUR) {
                for (0..@as(usize, @intCast(n_frames.*))) |ix| {
                    fr = copyFrame(seq[ix].frame.?, false);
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
        if ((flags & 4) != 0) f.frflags |= types.FRFLAG_FORMANT_RATE;
        if ((flags & 2) != 0) f.frflags |= types.FRFLAG_BREAK; // don't merge with next frame
    }

    if ((flags & 0x40) != 0) doPause(20, 0); // add a short pause after the consonant

    if ((flags & 16) != 0) return len;
    return 0;
}

fn smoothSpect() void {
    // Limit the rate of frequence change of formants, to reduce chirping
    if (g.syllable_start == g.syllable_end) return;

    if (g.syllable_centre < 0 or g.syllable_centre == g.syllable_start) {
        g.syllable_start = g.syllable_end;
        return;
    }

    const frame_centre = at(g.syllable_centre).spectrum.fr1;

    var frame2: *Frame = frame_centre;
    var modified: bool = false;

    // backwards
    var ix: i32 = g.syllable_centre - 1;
    var frame: *Frame = frame_centre;
    frame2 = frame_centre;
    while (true) {
        if (ix < 0) ix = types.N_WCMDQ - 1;
        const cmd = at(ix);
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

            if ((frame.frflags & types.FRFLAG_BREAK) != 0) break;

            if ((frame.frflags & types.FRFLAG_FORMANT_RATE) != 0)
                len = @divTrunc(len * 12, 10); // allow slightly greater rate of change for this frame (was 12/10)

            for (0..6) |pk| {
                if ((frame.frflags & types.FRFLAG_BREAK_LF) != 0 and pk < 3) continue;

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
                allowed = @divTrunc(allowed * types.formant_rate[pk], 3000);
                allowed = @divTrunc(allowed * len, 256);

                if (diff > allowed) {
                    if (!modified) {
                        frame2 = copyFrame(frame, false);
                        modified = true;
                    }
                    frame2.ffreq[pk] = types.s16(@as(i32, frame1.ffreq[pk]) + allowed);
                    cq.fr1 = frame2;
                } else if (diff < -allowed) {
                    if (!modified) {
                        frame2 = copyFrame(frame, false);
                        modified = true;
                    }
                    frame2.ffreq[pk] = types.s16(@as(i32, frame1.ffreq[pk]) - allowed);
                    cq.fr1 = frame2;
                }
            }
        }

        if (ix == g.syllable_start) break;
        ix -= 1;
    }

    // forwards
    ix = g.syllable_centre;

    var fwd: ?*Frame = null;
    while (true) {
        const cmd = at(ix);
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

            if ((frame1.frflags & types.FRFLAG_BREAK) != 0) break;

            if ((frame1.frflags & types.FRFLAG_FORMANT_RATE) != 0)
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
                allowed = @divTrunc(allowed * types.formant_rate[pk], 3000);
                allowed = @divTrunc(allowed * len, 256);

                if (diff > allowed) {
                    if (!modified) {
                        frame2 = copyFrame(fr, false);
                        modified = true;
                    }
                    frame2.ffreq[pk] = types.s16(@as(i32, frame1.ffreq[pk]) + allowed);
                    cq.fr2 = frame2;
                } else if (diff < -allowed) {
                    if (!modified) {
                        frame2 = copyFrame(fr, false);
                        modified = true;
                    }
                    frame2.ffreq[pk] = types.s16(@as(i32, frame1.ffreq[pk]) - allowed);
                    cq.fr2 = frame2;
                }
            }
        }

        ix += 1;
        if (ix >= types.N_WCMDQ) ix = 0;
        if (ix == g.syllable_end) break;
    }

    g.syllable_start = g.syllable_end;
}

fn startSyllable() void {
    // start of syllable, if not already started
    if (g.syllable_end == g.syllable_start) g.syllable_end = generator.wcmdq_tail;
}

// ---- LookupSpect (synthdata.c) ----

fn lookupSpect(this_ph: *const PhonemeDef, which: i32, fmt_params: *SoundParams, n_frames: *i32, plist: *const Phoneme) [*]FrameRef {
    const pd = phoneme_table.phondata;
    const base: usize = @intCast(fmt_params.fmt_addr);

    var nf: i32 = pd[base + 2];
    if (nf >= types.N_SEQ_FRAMES) nf = types.N_SEQ_FRAMES - 1;

    g.seq_len_adjust = fmt_params.fmt2_lenadj + fmt_params.fmt_length;
    var seq_break: usize = 0;

    const stride: usize = if ((phoneme_table.rd16(pd, base + 4) & types.FRFLAG_KLATT) != 0) 64 else 44;
    for (0..@as(usize, @intCast(nf))) |ix| {
        const fr = types.romFrame(base + 4 + ix * stride);
        g.frames_buf[ix].frame = fr;
        g.frames_buf[ix].frflags = fr.frflags;
        g.frames_buf[ix].length = fr.length;
        if ((fr.frflags & types.FRFLAG_VOWEL_CENTRE) != 0) seq_break = ix;
    }

    var frames: [*]FrameRef = @ptrCast(&g.frames_buf[0]);
    if (seq_break > 0) {
        if (which == 1) {
            nf = @intCast(seq_break + 1);
        } else {
            frames = @ptrCast(&g.frames_buf[seq_break]); // body of vowel, skip past initial frames
            nf -= @intCast(seq_break);
        }
    }

    // do we need to modify a frame for blending with a consonant?
    if (this_ph.type == defs.phVOWEL and fmt_params.fmt2_addr == 0 and fmt_params.use_vowelin != 0) {
        const ft = formantTransition2(frames, &nf, @bitCast(fmt_params.transition0), @bitCast(fmt_params.transition1), null, which);
        g.seq_len_adjust += ft;
    }

    var length1: i32 = 0;
    const nf1: usize = @intCast(nf - 1);
    for (0..nf1) |ix| length1 += frames[ix].length;

    if (fmt_params.fmt2_addr != 0) {
        // a secondary reference has been returned, which is not a wavefile
        // add these spectra to the main sequence
        const base2: usize = @intCast(fmt_params.fmt2_addr);
        const n2: usize = pd[base2 + 2];
        const stride2: usize = if ((phoneme_table.rd16(pd, base2 + 4) & types.FRFLAG_KLATT) != 0) 64 else 44;

        // first frame of the addition just sets the length of the last frame of the main seq
        nf -= 1;
        for (0..n2) |ix| {
            const fr = types.romFrame(base2 + 4 + ix * stride2);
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
            var length_std = fmt_params.std_length + g.seq_len_adjust - 45;
            if (length_std < 10) length_std = 10;
            if ((plist.synthflags & defs.SFLAG_LENGTHEN) != 0)
                length_std += @as(i32, phoneme_table.phoneme_tab[defs.phonLENGTHEN].?.std_length) * 2; // phoneme was followed by an extra : symbol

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
                    g.seq_len_adjust += (fmt_params.std_length - length1);
            }

            if (g.seq_len_adjust != 0) {
                length_factor = @divTrunc((length1 + g.seq_len_adjust) * 256, length1);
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
pub fn doSpect2(this_ph: *const PhonemeDef, which: i32, fmt_params: *SoundParams, list: []Phoneme, ix: usize, modulation_in: i32) i32 {
    var modulation = modulation_in;
    var n_frames: i32 = 0;
    var total_len: i32 = 0;
    var stop_wave = false;
    var frame_lengths: [types.N_SEQ_FRAMES + 40]i32 = @splat(0);
    const plist = &list[ix];

    if (fmt_params.fmt_addr == 0) return 0;

    var length_mod: i32 = @bitCast(plist.length);
    if (length_mod == 0) length_mod = 256;

    var length_min = @divTrunc(types.samplerate, 70); // greater than one cycle at low pitch (Hz)
    if (which == 2) {
        const thr = types.lang_param[defs.LOPT_LONG_VOWEL_THRESHOLD];
        if (thr > 0 and (this_ph.std_length >= thr or (plist.synthflags & defs.SFLAG_LENGTHEN) != 0 or (this_ph.phflags & defs.phLONG) != 0))
            length_min *= 2; // ensure long vowels are longer
    }

    if (which == 1) {
        // limit the shortening of sonorants before shortened (eg. unstressed vowels)
        const pt = list[ix - 1].type;
        if (this_ph.type == defs.phLIQUID or pt == defs.phLIQUID or pt == defs.phNASAL) {
            const len = types.lang_param[defs.LOPT_SONORANT_MIN];
            if (length_mod < len) length_mod = len;
        }
    }

    g.modn_flags = 0;
    const frames = lookupSpect(this_ph, which, fmt_params, &n_frames, plist);

    if (fmt_params.fmt_amp != g.fmt_amplitude) {
        // an amplitude adjustment is specified for this sequence
        g.fmt_amplitude = fmt_params.fmt_amp;
        push(.{ .fmt_amplitude = g.fmt_amplitude });
    }

    var frame1: *Frame = frames[0].frame.?;
    if (types.voice.klattv[0] != 0) @panic("Klatt voices are not supported");

    if (fmt_params.wav_addr == 0 and g.wave_flag != 0) {
        // cancel any wavefile that was playing previously
        stop_wave = true;
        g.wave_flag = 0;
    }

    if (g.last_frame) |lf| {
        if ((lf.length < 2 or (lf.frflags & types.FRFLAG_VOWEL_CENTRE) != 0) and (lf.frflags & types.FRFLAG_BREAK) == 0) {
            // last frame of previous sequence was zero-length, replace with first of this sequence
            setLastFrame(frame1);

            if ((lf.frflags & types.FRFLAG_BREAK_LF) != 0) {
                // but flag indicates keep HF peaks in last segment
                const fr = copyFrame(frame1, true);
                for (3..8) |k| {
                    if (k < 7) fr.ffreq[k] = lf.ffreq[k];
                    fr.fheight[k] = lf.fheight[k];
                }
                setLastFrame(fr);
            }
        }
    }

    if (this_ph.type == defs.phVOWEL and which == 2) {
        smoothSpect(); // process previous syllable

        // remember the point in the output queue of the centre of the vowel
        g.syllable_centre = generator.wcmdq_tail;
    }

    var length_sum: i32 = 0;
    var frameix: usize = 1;
    const nfu: usize = @intCast(n_frames);
    while (frameix < nfu) : (frameix += 1) {
        var length_factor = length_mod;
        const pf = frames[frameix - 1].frflags;
        if ((pf & types.FRFLAG_LEN_MOD) != 0) // reduce effect of length mod
            length_factor = @divTrunc(length_mod * (256 - types.speed.lenmod_factor) + 256 * types.speed.lenmod_factor, 256)
        else if ((pf & types.FRFLAG_LEN_MOD2) != 0) // reduce effect of length mod, used for the start of a vowel
            length_factor = @divTrunc(length_mod * (256 - types.speed.lenmod2_factor) + 256 * types.speed.lenmod2_factor, 256);

        const frame_length: i32 = frames[frameix - 1].length;
        var len = @divTrunc(frame_length * types.samplerate, 1000);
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

        if (fmt_params.wav_addr != 0 and (frame1.frflags & types.FRFLAG_DEFER_WAV) == 0) {
            // there is a wave file to play along with this synthesis
            g.seq_len_adjust = 0;

            var wavefile_amp: i32 = undefined;
            if (fmt_params.wav_amp == 0) {
                wavefile_amp = 32;
            } else {
                wavefile_amp = @divTrunc(fmt_params.wav_amp * 32, 100);
            }

            _ = doSample2(fmt_params.wav_addr, which + 0x100, 0, fmt_params.fmt_control, 0, wavefile_amp);
            g.wave_flag = 1;
            fmt_params.wav_addr = 0;
        }

        if (modulation >= 0) {
            if ((frame1.frflags & types.FRFLAG_MODULATE) != 0) modulation = 6;
            if (frameix == nfu - 1 and (g.modn_flags & 0xf00) != 0)
                modulation |= g.modn_flags; // before or after a glottal stop
        }

        const len = frame_lengths[frameix];
        g.pitch_length += len;
        g.amp_length += len;

        if (len == 0) {
            g.last_frame = null;
            frame1 = frame2;
        } else {
            g.last_wcmdq = generator.wcmdq_tail;

            if (modulation >= 0) {
                const len_modulation = len + (modulation << 16);
                push(.{ .spectrum = .{
                    .length = len_modulation & 0xffff,
                    .modulation = len_modulation >> 16,
                    .fr1 = frame1,
                    .fr2 = frame2,
                    .stop_wave = stop_wave,
                } });
            }
            frame1 = frame2;
            g.last_frame = frame1;
            total_len += len;
        }
    }

    if (which != 1 and g.fmt_amplitude != 0) {
        g.fmt_amplitude = 0;
        push(.{ .fmt_amplitude = 0 });
    }

    return total_len;
}

pub fn doMarker(typ: i32, char_posn: i32, length: i32, value: i32) void {
    // This could be used to return an index to the word currently being spoken
    // Type 1=word, 2=sentence, 3=named marker, 4=play audio, 5=end
    if (generator.wcmdqFree() > 5) {
        push(.{ .marker = .{ .type = typ, .char_posn = char_posn & 0xffffff, .length = length, .value = value } });
    }
}

/// There were embedded commands in the text at this point.  Only markers
/// (M, U) are supported by this port; the others need the embedded-command
/// plumbing of the front end (SetSpeed etc.).
pub fn doEmbedded(embix: *usize, sourceix: i32) void {
    while (true) {
        const word = types.embedded_list[embix.*];
        const value: i32 = @bitCast(word >> 8);
        const command: u32 = word & 0x7f;

        if (command == 0) return; // error

        embix.* += 1;

        switch (command & 0x1f) {
            types.EMBED_M => doMarker(types.espeakEVENT_MARK, (sourceix & 0x7ff), 0, value),
            types.EMBED_U => doMarker(types.espeakEVENT_PLAY, 0, 0, value),
            else => @panic("embedded command not supported by the back end"),
        }
        if ((word & 0x80) != 0) break;
    }
}

/// Generate the wavegen commands for the phoneme list `list[1 .. n_ph]`
/// (`list` holds at least n_ph + 3 entries and must not change until done).
/// Returns 1 if it must wait for the queue to drain (call again with
/// resume = true), 0 when the phoneme list is finished.
pub fn generate(list: []Phoneme, n_ph: *usize, resume_: bool) i32 {
    var phdata: PhonemeData = .{};
    var phdata_prev: PhonemeData = .{};
    var phdata_next: PhonemeData = .{};
    var phdata_tone: PhonemeData = .{};
    var fmtp: SoundParams = .{};

    if (!resume_) {
        g.ix = 1;
        g.embedded_ix = 0;
        g.word_count = 0;
        g.pitch_length = 0;
        g.amp_length = 0;
        g.last_frame = null;
        g.last_wcmdq = -1;
        g.syllable_start = generator.wcmdq_tail;
        g.syllable_end = generator.wcmdq_tail;
        g.syllable_centre = -1;
        g.last_pitch_cmd = -1;
        g.worddata = .{};
        doPause(0, 0); // isolate from the previous clause
    }

    const env = intonation.envelope_data;

    while (g.ix < n_ph.* and g.ix < types.N_PHONEME_LIST - 2) {
        const ix = g.ix;
        const p = &list[ix];
        const free_min: i32 = if (p.type == defs.phPAUSE) 10 else if (p.type != defs.phVOWEL) 15 else types.MIN_WCMDQ;

        if (generator.wcmdqFree() <= free_min) return 1; // wait

        const prev = &list[ix - 1];
        const next = &list[ix + 1];
        const next2 = &list[ix + 2];

        if ((p.synthflags & defs.SFLAG_EMBEDDED) != 0)
            doEmbedded(&g.embedded_ix, p.sourceix);

        if (p.newword != 0) {
            if ((p.type == defs.phVOWEL and (types.lang_param[defs.LOPT_WORD_MERGE] & 1) != 0) or
                (p.ph.?.phflags & defs.phNOPAUSE) != 0)
            {} else g.last_frame = null;

            const sourceix: i32 = p.sourceix & 0x7ff;

            if ((p.newword & defs.PHLIST_START_OF_SENTENCE) != 0)
                doMarker(types.espeakEVENT_SENTENCE, sourceix, 0, 0); // start of sentence

            if ((p.newword & defs.PHLIST_START_OF_WORD) != 0) {
                doMarker(types.espeakEVENT_WORD, sourceix, p.sourceix >> 11, g.word_count);
                g.word_count += 1;
            }
        }

        endAmplitude();

        if (p.prepause > 0 and (p.ph.?.phflags & defs.phPREVOICE) == 0)
            doPause(p.prepause, 1);

        switch (p.type) {
            defs.phPAUSE => {
                doPause(@intCast(p.length), 0);
                p.std_length = p.ph.?.std_length;
            },
            defs.phSTOP => {
                var released = false;
                const ph = p.ph.?;
                if (next.type == defs.phVOWEL) {
                    released = true;
                } else if (next.newword == 0) {
                    if (next.type == defs.phLIQUID) released = true;
                }
                if (!released) p.synthflags |= defs.SFLAG_NEXT_PAUSE;

                if ((ph.phflags & defs.phPREVOICE) != 0) {
                    // a period of voicing before the release
                    fmtp = .{};
                    program.interpretPhoneme(null, 0x01, list, ix, &phdata, &g.worddata);
                    fmtp.fmt_addr = phdata.sound_addr[program.pd_FMT];
                    fmtp.fmt_amp = phdata.sound_param[program.pd_FMT];

                    if (g.last_pitch_cmd < 0) {
                        doAmplitude(next.amp, null);
                        doPitch(env[p.env], next.pitch1, next.pitch2);
                    }

                    _ = doSpect2(ph, 0, &fmtp, list, ix, 0);
                }

                program.interpretPhoneme(null, 0, list, ix, &phdata, &g.worddata);
                phdata.pd_control |= program.pd_DONTLENGTHEN;
                _ = doSample3(&phdata, 0, 0);
            },
            defs.phFRICATIVE => {
                program.interpretPhoneme(null, 0, list, ix, &phdata, &g.worddata);

                if ((p.synthflags & defs.SFLAG_LENGTHEN) != 0)
                    _ = doSample3(&phdata, @intCast(p.length), 0); // play it twice for [s:] etc.
                _ = doSample3(&phdata, @intCast(p.length), 0);
            },
            defs.phVSTOP => {
                const ph = p.ph.?;
                fmtp = .{};
                fmtp.fmt_control = program.pd_DONTLENGTHEN;

                var pre_voiced = false;
                if (next.type == defs.phVOWEL) {
                    doAmplitude(p.amp, null);
                    doPitch(env[p.env], p.pitch1, p.pitch2);
                    pre_voiced = true;
                } else if (next.type == defs.phLIQUID and next.newword == 0) {
                    doAmplitude(next.amp, null);
                    doPitch(env[next.env], next.pitch1, next.pitch2);
                    pre_voiced = true;
                } else {
                    if (g.last_pitch_cmd < 0) {
                        doAmplitude(next.amp, null);
                        doPitch(env[p.env], p.pitch1, p.pitch2);
                    }
                }

                if (prev.type == defs.phVOWEL or (ph.phflags & defs.phPREVOICE) != 0) {
                    // a period of voicing before the release
                    program.interpretPhoneme(null, 0x01, list, ix, &phdata, &g.worddata);
                    fmtp.fmt_addr = phdata.sound_addr[program.pd_FMT];
                    fmtp.fmt_amp = phdata.sound_param[program.pd_FMT];

                    _ = doSpect2(ph, 0, &fmtp, list, ix, 0);
                    if ((p.synthflags & defs.SFLAG_LENGTHEN) != 0) {
                        doPause(25, 1);
                        _ = doSpect2(ph, 0, &fmtp, list, ix, 0);
                    }
                } else {
                    if ((p.synthflags & defs.SFLAG_LENGTHEN) != 0)
                        doPause(50, 0);
                }

                if (pre_voiced) {
                    // followed by a vowel, or liquid + vowel
                    startSyllable();
                } else p.synthflags |= defs.SFLAG_NEXT_PAUSE;
                program.interpretPhoneme(null, 0, list, ix, &phdata, &g.worddata);
                fmtp.fmt_addr = phdata.sound_addr[program.pd_FMT];
                fmtp.fmt_amp = phdata.sound_param[program.pd_FMT];
                fmtp.wav_addr = phdata.sound_addr[program.pd_ADDWAV];
                fmtp.wav_amp = phdata.sound_param[program.pd_ADDWAV];
                _ = doSpect2(ph, 0, &fmtp, list, ix, 0);

                if (p.newword == 0 and next2.newword == 0) {
                    if (next.type == defs.phVFRICATIVE) doPause(20, 0);
                    if (next.type == defs.phFRICATIVE) doPause(12, 0);
                }
            },
            defs.phVFRICATIVE => {
                if (next.type == defs.phVOWEL) {
                    doAmplitude(p.amp, null);
                    doPitch(env[p.env], p.pitch1, p.pitch2);
                } else if (next.type == defs.phLIQUID) {
                    doAmplitude(next.amp, null);
                    doPitch(env[next.env], next.pitch1, next.pitch2);
                } else {
                    if (g.last_pitch_cmd < 0) {
                        doAmplitude(p.amp, null);
                        doPitch(env[p.env], p.pitch1, p.pitch2);
                    }
                }

                if (next.type == defs.phVOWEL or (next.type == defs.phLIQUID and next.newword == 0)) // ?? test 14.Aug.2007
                    startSyllable()
                else
                    p.synthflags |= defs.SFLAG_NEXT_PAUSE;
                program.interpretPhoneme(null, 0, list, ix, &phdata, &g.worddata);
                fmtp = .{};
                fmtp.std_length = phdata.pd_param[program.i_SET_LENGTH] * 2;
                fmtp.fmt_addr = phdata.sound_addr[program.pd_FMT];
                fmtp.fmt_amp = phdata.sound_param[program.pd_FMT];
                fmtp.wav_addr = phdata.sound_addr[program.pd_ADDWAV];
                fmtp.wav_amp = phdata.sound_param[program.pd_ADDWAV];

                if ((p.synthflags & defs.SFLAG_LENGTHEN) != 0)
                    _ = doSpect2(p.ph.?, 0, &fmtp, list, ix, 0);
                _ = doSpect2(p.ph.?, 0, &fmtp, list, ix, 0);
            },
            defs.phNASAL => {
                fmtp = .{};
                if ((p.synthflags & defs.SFLAG_SEQCONTINUE) == 0) {
                    doAmplitude(p.amp, null);
                    doPitch(env[p.env], p.pitch1, p.pitch2);
                }

                if (prev.type == defs.phNASAL) g.last_frame = null;

                program.interpretPhoneme(null, 0, list, ix, &phdata, &g.worddata);
                fmtp.std_length = phdata.pd_param[program.i_SET_LENGTH] * 2;
                fmtp.fmt_addr = phdata.sound_addr[program.pd_FMT];
                fmtp.fmt_amp = phdata.sound_param[program.pd_FMT];

                if (next.type == defs.phVOWEL) {
                    startSyllable();
                    _ = doSpect2(p.ph.?, 0, &fmtp, list, ix, 0);
                } else if (prev.type == defs.phVOWEL and (p.synthflags & defs.SFLAG_SEQCONTINUE) != 0) {
                    _ = doSpect2(p.ph.?, 0, &fmtp, list, ix, 0);
                } else {
                    g.last_frame = null; // only for nasal ?
                    _ = doSpect2(p.ph.?, 0, &fmtp, list, ix, 0);
                    g.last_frame = null;
                }
            },
            defs.phLIQUID => {
                fmtp = .{};
                var modulation: i32 = 0;
                if ((p.ph.?.phflags & defs.phTRILL) != 0) modulation = 5;

                if ((p.synthflags & defs.SFLAG_SEQCONTINUE) == 0) {
                    doAmplitude(p.amp, null);
                    doPitch(env[p.env], p.pitch1, p.pitch2);
                }

                if (prev.type == defs.phNASAL) g.last_frame = null;

                if (next.type == defs.phVOWEL) startSyllable();
                program.interpretPhoneme(null, 0, list, ix, &phdata, &g.worddata);

                const value = phdata.pd_param[program.i_PAUSE_BEFORE] - @as(i32, p.prepause);
                if (value > 0) doPause(value, 1);
                fmtp.std_length = phdata.pd_param[program.i_SET_LENGTH] * 2;
                fmtp.fmt_addr = phdata.sound_addr[program.pd_FMT];
                fmtp.fmt_amp = phdata.sound_param[program.pd_FMT];
                fmtp.wav_addr = phdata.sound_addr[program.pd_ADDWAV];
                fmtp.wav_amp = phdata.sound_param[program.pd_ADDWAV];
                _ = doSpect2(p.ph.?, 0, &fmtp, list, ix, modulation);
            },
            defs.phVOWEL => {
                const ph = p.ph.?;
                const stress: i32 = p.stresslevel & 0xf;

                fmtp = .{};

                program.interpretPhoneme(null, 0, list, ix, &phdata, &g.worddata);
                fmtp.std_length = phdata.pd_param[program.i_SET_LENGTH] * 2;
                var vowelstart_prev = false;

                fmtp.fmt_addr = phdata.sound_addr[program.pd_VWLSTART];
                if (fmtp.fmt_addr != 0 and (phdata.pd_control & program.pd_FORNEXTPH) == 0) {
                    // a vowel start has been specified by the Vowel program
                    fmtp.fmt_length = phdata.sound_param[program.pd_VWLSTART];
                } else if (prev.type != defs.phPAUSE) {
                    // check the previous phoneme
                    program.interpretPhoneme(null, 0, list, ix - 1, &phdata_prev, null);
                    fmtp.fmt_addr = phdata_prev.sound_addr[program.pd_VWLSTART];
                    if (fmtp.fmt_addr != 0 and (phdata_prev.pd_control & program.pd_FORNEXTPH) != 0) {
                        // a vowel start has been specified by the previous phoneme
                        vowelstart_prev = true;
                        fmtp.fmt2_lenadj = phdata_prev.sound_param[program.pd_VWLSTART];
                    }
                    fmtp.transition0 = phdata_prev.vowel_transition[0];
                    fmtp.transition1 = phdata_prev.vowel_transition[1];
                }

                if (fmtp.fmt_addr == 0) {
                    // use the default start for this vowel
                    fmtp.use_vowelin = 1;
                    fmtp.fmt_control = 1;
                    fmtp.fmt_addr = phdata.sound_addr[program.pd_FMT];
                }

                fmtp.fmt_amp = phdata.sound_param[program.pd_FMT];

                var pitch_env: [*]const u8 = env[p.env];
                var amp_env: ?[*]const u8 = null;
                if (p.tone_ph != 0) {
                    program.interpretPhoneme2WithData(p.tone_ph, program.tonePhoneme(p), &phdata_tone);
                    pitch_env = getEnvelope(phdata_tone.pitch_env);
                    if (phdata_tone.amp_env > 0) amp_env = getEnvelope(phdata_tone.amp_env);
                }

                startSyllable();

                var modulation: i32 = 2;
                if (stress <= 1) {
                    modulation = 1; // 16ths
                } else if (stress >= 7) {
                    modulation = 3;
                }

                if (prev.type == defs.phVSTOP or prev.type == defs.phVFRICATIVE) {
                    doAmplitude(p.amp, amp_env);
                    doPitch(pitch_env, p.pitch1, p.pitch2); // don't use prevocalic rising tone
                    _ = doSpect2(ph, 1, &fmtp, list, ix, modulation);
                } else if (prev.type == defs.phLIQUID or prev.type == defs.phNASAL) {
                    doAmplitude(p.amp, amp_env);
                    _ = doSpect2(ph, 1, &fmtp, list, ix, modulation); // continue with pre-vocalic rising tone
                    doPitch(pitch_env, p.pitch1, p.pitch2);
                } else if (vowelstart_prev) {
                    // VowelStart from the previous phoneme, but not phLIQUID or phNASAL
                    doPitch(env[2], @as(i32, p.pitch2) - 15, p.pitch2);
                    doAmplitude(@as(i32, p.amp) - 1, amp_env);
                    _ = doSpect2(ph, 1, &fmtp, list, ix, modulation); // continue with pre-vocalic rising tone
                    doPitch(pitch_env, p.pitch1, p.pitch2);
                } else {
                    if ((p.synthflags & defs.SFLAG_SEQCONTINUE) == 0) {
                        doAmplitude(p.amp, amp_env);
                        doPitch(pitch_env, p.pitch1, p.pitch2);
                    }

                    _ = doSpect2(ph, 1, &fmtp, list, ix, modulation);
                }

                fmtp.fmt_addr = phdata.sound_addr[program.pd_FMT];
                fmtp.fmt_amp = phdata.sound_param[program.pd_FMT];
                fmtp.transition0 = 0;
                fmtp.transition1 = 0;

                fmtp.fmt2_addr = phdata.sound_addr[program.pd_VWLEND];
                if (fmtp.fmt2_addr != 0) {
                    fmtp.fmt2_lenadj = phdata.sound_param[program.pd_VWLEND];
                } else if (next.type != defs.phPAUSE) {
                    fmtp.fmt2_lenadj = 0;
                    program.interpretPhoneme(null, 0, list, ix + 1, &phdata_next, null);

                    fmtp.use_vowelin = 1;
                    fmtp.transition0 = phdata_next.vowel_transition[2]; // always do vowel_transition, even if ph_VWLEND ??  consider [N]
                    fmtp.transition1 = phdata_next.vowel_transition[3];

                    fmtp.fmt2_addr = phdata_next.sound_addr[program.pd_VWLEND];
                    if (fmtp.fmt2_addr != 0)
                        fmtp.fmt2_lenadj = phdata_next.sound_param[program.pd_VWLEND];
                }

                _ = doSpect2(ph, 2, &fmtp, list, ix, modulation);
            },
            else => {},
        }
        g.ix += 1;
    }
    endPitch(true);
    if (n_ph.* > 0) {
        doMarker(types.espeakEVENT_END, 0, 0, 0); // end of clause
        n_ph.* = 0;
    }

    return 0; // finished the phoneme list
}
