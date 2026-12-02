//! The formant synthesizer: runs the wavegen command queue and writes PCM.
//!
//! The arithmetic is 32-bit and wraps around, as eSpeak NG's does, with the
//! wrapping operators (`+%` `*%` `-%`) and `shl`.

const std = @import("std");
const phoneme_table = @import("../phonemes/table.zig");
const types = @import("types.zig");
const Synth = types.Synth;
const intonation = @import("../phonemes/intonation.zig");
const tables = @import("generator_tables.zig");

const Frame = types.Frame;
const Voice = types.Voice;
const max_peaks = types.max_peaks;
const step_size = types.step_size;
const max_wcmdq = types.max_wcmdq;

const max_lowharm = 30;
const max_harmonic = 400; // 400 * 50Hz = 20 kHz, more than enough
const max_roughness = 8;
const max_flutter = 0x170;
const max_wavemult = 128;
const max_pitch_value = 101;

/// `a << n` with C (wrapping) semantics.
inline fn shl(a: i32, n: u5) i32 {
    return @bitCast(@as(u32, @bitCast(a)) << n);
}

const Peak = struct {
    freq: i32 = 0, // Hz<<16
    height: i32 = 0,
    left: i32 = 0,
    right: i32 = 0,
    freq1: f64 = 0,
    height1: f64 = 0,
    left1: f64 = 0,
    right1: f64 = 0,
    freq_inc: f64 = 0,
    height_inc: f64 = 0,
    left_inc: f64 = 0,
    right_inc: f64 = 0,
};

const WgenData = struct {
    pitch_env: ?types.EnvelopeShape = null,
    pitch: i32 = 0, // pitch Hz*256
    pitch_ix: i32 = 0,
    pitch_inc: i32 = 0,
    pitch_base: i32 = 0,
    pitch_range: i32 = 0,

    mix_wavefile: usize = 0, // byte offset in phondata
    n_mix_wavefile: i32 = 0,
    mix_wave_scale: i32 = 0,
    mix_wave_amp: i32 = 0,
    mix_wavefile_ix: i32 = 0,
    mix_wavefile_max: i32 = 0,
    mix_wavefile_offset: i32 = 0,

    amplitude: i32 = 0,
    amplitude_v: i32 = 0,
    amplitude_fmt: i32 = 0,
};

// ---- the queue of operations passed to wavegen from synthesize ----

pub fn wcmdqFree(synth: *Synth) usize {
    const head = synth.generator.wcmdq_head;
    const tail = synth.generator.wcmdq_tail;
    return if (head > tail) head - tail else head + max_wcmdq - tail;
}

pub fn wcmdqUsed(synth: *Synth) usize {
    return max_wcmdq - wcmdqFree(synth);
}

pub fn wcmdqInc(synth: *Synth) void {
    synth.generator.wcmdq_tail += 1;
    if (synth.generator.wcmdq_tail >= max_wcmdq) synth.generator.wcmdq_tail = 0;
}

fn wcmdqIncHead(synth: *Synth) void {
    synth.generator.wcmdq_head += 1;
    if (synth.generator.wcmdq_head >= max_wcmdq) synth.generator.wcmdq_head = 0;
}

// ---- output buffer ----

inline fn put16(synth: *Synth, v: i32) void {
    synth.generator.out[synth.generator.out_n] = @truncate(v);
    synth.generator.out_n += 1;
}

/// The synthesizer's state, carried from one call to the next.
/// This module's state, in the Synth (`synth.generator`).
pub const State = struct {
    wcmdq: [max_wcmdq]types.Command = @splat(.{ .pause = 0 }),
    wcmdq_head: usize = 0,
    wcmdq_tail: usize = 0,
    /// Samples are written to out[0..out_n] by fill().
    out: []i16 = &.{},
    out_n: usize = 0,
    wvoice: ?*const Voice = null,
    v2: Voice = .{},

    option_harmonic1: i32 = 10,
    flutter_amp: i32 = 64,
    general_amplitude: i32 = 60,
    consonant_amp: i32 = 26,

    phase_inc_factor: i32 = 0,

    peaks: [max_peaks]Peak = @splat(.{}),
    peak_harmonic: [max_peaks]i32 = @splat(0),
    peak_height: [max_peaks]i32 = @splat(0),

    echo_head: usize = 0,
    echo_tail: usize = 0,
    echo_amp: i32 = 0,
    echo_buf: [types.max_echo_buf]i16 = @splat(0),
    echo_length: i32 = 0,

    voicing: i32 = 0,

    harm_inc: [max_lowharm]i32 = @splat(0),
    harmspect: usize = 0, // base offset in hspect of the current spectrum
    hswitch: usize = 0,
    hspect: [2 * max_harmonic + 1024]i32 = @splat(0), // 2 copies, we interpolate between them

    nsamples: usize = 0,
    modulation_type: i32 = 0,
    glottal_flag: i32 = 0,
    glottal_reduce: i32 = 0,

    wdata: WgenData = .{},

    amp_ix: i32 = 0,
    amp_inc: i32 = 0,
    amplitude_env: ?types.EnvelopeShape = null,

    samplecount: usize = 0,
    samplecount_start: usize = 0,
    end_wave: i32 = 0,
    wavephase: i32 = 0,
    phaseinc: i32 = 0,
    cycle_samples: i32 = 0,
    cbytes: i32 = 0,
    hf_factor: i32 = 0,

    wavemult_offset: i32 = 0,
    wavemult_max: i32 = 0,
    wavemult: [max_wavemult]u8 = tables.wavemult,

    pk_shape: *const [257]u8 = &tables.pk_shape2,

    Flutter_inc: i32 = 0,
    Flutter_ix: i32 = 0,

    // statics of Wavegen()
    maxh: i32 = 0,
    maxh2: i32 = 0,
    agc: i32 = 256,
    h_switch_sign: i32 = 0,
    cycle_count: i32 = 0,
    amplitude2: i32 = 0,

    // progress through silences and waves
    ps_n_samples: i32 = 0,
    pw_n_samples: i32 = 0,
    pw_ix: usize = 0,
    wf_resume: bool = false,
    echo_complete: i32 = 0,
};

const embedded_default = [types.max_embedded_values]i32{ 0, 50, 175, 100, 50, 0, 0, 0, 175, 0, 0, 0, 0, 0, 0 };
const embedded_max = [types.max_embedded_values]i32{ 0, 0x7fff, 2000, 300, 99, 99, 99, 0, 2000, 0, 0, 0, 0, 4, 0 };

pub fn wavegenInit(synth: *Synth, rate: i32, wavemult_fact_in: i32) void {
    var wavemult_fact = wavemult_fact_in;
    if (wavemult_fact == 0) wavemult_fact = 60; // default

    synth.generator.wvoice = null;
    synth.samplerate = rate;
    synth.generator.phase_inc_factor = @divTrunc(0x8000000, synth.samplerate); // assumes pitch is Hz*32
    synth.generator.Flutter_inc = @divTrunc(64 * synth.samplerate, rate);
    synth.generator.samplecount = 0;
    synth.generator.nsamples = 0;
    synth.generator.wavephase = 0x7fffffff;

    synth.generator.wdata.amplitude = 32;
    synth.generator.wdata.amplitude_fmt = 100;

    for (0..types.max_embedded_values) |ix| synth.embedded_value[ix] = embedded_default[ix];

    // set up window to generate a spread of harmonics from a
    // single peak for HF peaks
    synth.generator.wavemult_max = @divTrunc(synth.samplerate * wavemult_fact, 256 * 50);
    if (synth.generator.wavemult_max > max_wavemult) synth.generator.wavemult_max = max_wavemult;

    synth.generator.wavemult_offset = @divTrunc(synth.generator.wavemult_max, 2);

    if (synth.samplerate != 22050) {
        var ix: usize = 0;
        while (ix < @as(usize, @intCast(synth.generator.wavemult_max))) : (ix += 1) {
            const x = 127 * (1.0 - @cos((std.math.pi * 2) * @as(f64, @floatFromInt(ix)) / @as(f64, @floatFromInt(synth.generator.wavemult_max))));
            synth.generator.wavemult[ix] = @intFromFloat(x);
        }
    }

    synth.generator.pk_shape = &tables.pk_shape2;
}

pub fn getAmplitude(synth: *Synth) i32 {
    // normal, none, reduced, moderate, strong
    const amp_emphasis = [5]i32{ 16, 16, 10, 16, 22 };

    const amp = @divTrunc(synth.embedded_value[types.embed_a] * 55, 100);
    synth.generator.general_amplitude = @divTrunc(amp * amp_emphasis[@intCast(synth.embedded_value[types.embed_f])], 16);
    return synth.generator.general_amplitude;
}

fn wavegenSetEcho(synth: *Synth) void {
    const wv = synth.generator.wvoice orelse return;

    synth.generator.voicing = wv.voicing;
    var delay = wv.echo_delay;
    var amp = wv.echo_amp;

    @memset(&synth.generator.echo_buf, 0);
    synth.generator.echo_tail = 0;

    if (synth.embedded_value[types.embed_h] > 0) {
        // set echo from an embedded command in the text
        amp = synth.embedded_value[types.embed_h];
        delay = 130;
    }

    if (delay < 0) delay = 0;
    if (amp < 0) amp = 0;
    if (amp > 100) amp = 100;
    if (synth.samplerate > 0 and delay > @divTrunc((types.max_echo_buf - 1) * 1000, synth.samplerate))
        delay = @divTrunc((types.max_echo_buf - 1) * 1000, synth.samplerate);

    if (delay == 0) amp = 0;

    const eh = @divTrunc(delay * synth.samplerate, 1000);
    synth.generator.echo_head = @intCast(eh);
    synth.generator.echo_length = eh; // ensure completion of echo at the end of speech
    if (amp == 0) synth.generator.echo_length = 0;
    if (amp > 20) synth.generator.echo_length = eh * 2; // perhaps allow 2 echo periods if the echo is loud.

    // echo_amp units are 1/256ths of the amplitude of the original sound.
    synth.generator.echo_amp = amp;
    // compensate (partially) for increase in amplitude due to echo
    synth.generator.general_amplitude = getAmplitude(synth);
    synth.generator.general_amplitude = @divTrunc(synth.generator.general_amplitude * (500 - amp), 500);
}

inline fn hs(synth: *Synth, base: usize, h: i32) *i32 {
    return &synth.generator.hspect[base + @as(usize, @intCast(h))];
}

/// `initial`: the first call for a frame (else the update every 64 cycles).
fn peaksToHarmspect(synth: *Synth, pitch: i32, htab: usize, initial: bool) i32 {
    const wv = synth.generator.wvoice orelse return 1;

    // Calculate the amplitude of each  harmonics from the formants
    // Only for formants 0 to 5
    // pitch and freqs are Hz<<16

    const nh: usize = @intCast(wv.n_harmonic_peaks);

    // initialise as much of *synth.generator.out as we will need
    var hmax = @divTrunc(synth.generator.peaks[nh].freq +% synth.generator.peaks[nh].right, pitch);
    if (hmax >= max_harmonic) hmax = max_harmonic - 1;

    // restrict highest harmonic to half the samplerate
    const hmax_samplerate = @divTrunc(shl(@divTrunc(synth.samplerate * 19, 40), 16), pitch); // only 95% of Nyquist freq

    if (hmax > hmax_samplerate) hmax = hmax_samplerate;

    var h: i32 = 0;
    while (h <= hmax) : (h += 1) hs(synth, htab, h).* = 0;

    var pk: usize = 0;
    while (pk <= nh) : (pk += 1) {
        const p = &synth.generator.peaks[pk];
        const fp = p.freq; // centre freq of peak
        if (p.height == 0 or fp == 0) continue;

        const fhi = p.freq +% p.right; // high freq of peak
        h = @divTrunc(p.freq -% p.left, pitch) + 1;
        if (h <= 0) h = 1;

        var f = pitch *% h;
        while (f < fp) : (f +%= pitch) {
            const sh: i32 = synth.generator.pk_shape[@intCast(@divTrunc(fp -% f, p.left >> 8))];
            hs(synth, htab, h).* +%= sh *% p.height;
            h += 1;
        }
        while (f < fhi) : (f +%= pitch) {
            const sh: i32 = synth.generator.pk_shape[@intCast(@divTrunc(f -% fp, p.right >> 8))];
            hs(synth, htab, h).* +%= sh *% p.height;
            h += 1;
        }
    }

    // increase bass
    var y: i32 = synth.generator.peaks[1].height *% 10; // addition as a multiple of 1/256s
    const h2 = @divTrunc(shl(1000, 16), pitch); // decrease until 1000Hz
    if (h2 > 0) {
        const x = @divTrunc(y, h2);
        h = 1;
        while (y > 0) {
            hs(synth, htab, h).* +%= y;
            h += 1;
            y -%= x;
        }
    }

    // find the nearest harmonic for HF peaks where we don't use shape
    while (pk < max_peaks) : (pk += 1) {
        const x = synth.generator.peaks[pk].height >> 14;
        synth.generator.peak_height[pk] = @divTrunc(x *% x *% 5, 2);

        // find the nearest harmonic for HF peaks where we don't use shape
        if (initial) {
            // set this initially, but make changes only at the quiet point
            synth.generator.peak_harmonic[pk] = @divTrunc(synth.generator.peaks[pk].freq, pitch);
        }
        // only use harmonics up to half the samplerate
        if (synth.generator.peak_harmonic[pk] >= hmax_samplerate) synth.generator.peak_height[pk] = 0;
    }

    // convert from the square-rooted values
    var f: i32 = 0;
    h = 0;
    while (h <= hmax) : ({
        h += 1;
        f +%= pitch;
    }) {
        const x = hs(synth, htab, h).* >> 15;
        hs(synth, htab, h).* = (x *% x) >> 8;

        const ix = f >> 19;
        if (ix < types.max_tone_adjust) {
            // index tone_adjust with Hz/8
            hs(synth, htab, h).* = (hs(synth, htab, h).* *% @as(i32, wv.tone_adjust[@intCast(ix)])) >> 13;
        }
    }

    // adjust the amplitude of the first harmonic, affects tonal quality
    const h1 = hs(synth, htab, 1).* *% synth.generator.option_harmonic1;
    hs(synth, htab, 1).* = @divTrunc(h1, 8);

    // calc intermediate increments of LF harmonics
    if (!initial) {
        var k: i32 = 1;
        while (k < max_lowharm) : (k += 1) {
            synth.generator.harm_inc[@intCast(k)] = (hs(synth, htab, k).* -% hs(synth, synth.generator.harmspect, k).*) >> 3;
        }
    }

    return hmax; // highest harmonic number
}

fn advanceParameters(synth: *Synth) void {
    // Called every 64 samples to increment the formant freq, height, and widths
    const wv = synth.generator.wvoice orelse return;

    var x: i32 = 0;

    // advance the pitch
    synth.generator.wdata.pitch_ix +%= synth.generator.wdata.pitch_inc;
    var ix: i32 = synth.generator.wdata.pitch_ix >> 8;
    if (ix > 127) ix = 127;
    if (synth.generator.wdata.pitch_env) |e| x = @as(i32, e[@intCast(ix)]) *% synth.generator.wdata.pitch_range;
    synth.generator.wdata.pitch = (x >> 8) +% synth.generator.wdata.pitch_base;

    synth.generator.amp_ix +%= synth.generator.amp_inc;

    // add pitch flutter
    if (synth.generator.Flutter_ix >= (max_flutter * 64)) synth.generator.Flutter_ix = 0;
    x = (@as(i32, tables.Flutter_tab[@intCast(synth.generator.Flutter_ix >> 6)]) - 0x80) *% synth.generator.flutter_amp;
    synth.generator.Flutter_ix += synth.generator.Flutter_inc;
    synth.generator.wdata.pitch +%= x;

    if (synth.generator.wdata.pitch < 102400) synth.generator.wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    if (synth.generator.samplecount == synth.generator.samplecount_start) return;

    var k: usize = 0;
    const nh: usize = @intCast(wv.n_harmonic_peaks);
    while (k <= nh) : (k += 1) {
        const p = &synth.generator.peaks[k];
        p.freq1 += p.freq_inc;
        p.freq = @intFromFloat(p.freq1);
        p.height1 += p.height_inc;
        p.height = @intFromFloat(p.height1);
        if (p.height < 0) p.height = 0;
        p.left1 += p.left_inc;
        p.left = @intFromFloat(p.left1);
        if (k < 3) {
            p.right1 += p.right_inc;
            p.right = @intFromFloat(p.right1);
        } else p.right = p.left;
    }
    while (k < 8) : (k += 1) {
        const p = &synth.generator.peaks[k];
        // formants 6,7,8 don't have a width parameter
        if (k < 7) {
            p.freq1 += p.freq_inc;
            p.freq = @intFromFloat(p.freq1);
        }
        p.height1 += p.height_inc;
        p.height = @intFromFloat(p.height1);
        if (p.height < 0) p.height = 0;
    }
}

fn wavegen(synth: *Synth, length: i32, modulation: i32, resume_: bool, fr1: *const Frame, fr2: *const Frame) i32 {
    if (!resume_) setSynth(synth, length, modulation, fr1, fr2);

    const wv = synth.generator.wvoice orelse return 0;
    const nh: usize = @intCast(wv.n_harmonic_peaks);

    // continue until the output buffer is full, or
    // the required number of samples have been produced

    while (true) {
        if (synth.generator.end_wave == 0 and synth.generator.samplecount == synth.generator.nsamples) return 0;

        if ((synth.generator.samplecount & 0x3f) == 0) {
            // every 64 samples, adjust the parameters
            if (synth.generator.samplecount == 0) {
                synth.generator.hswitch = 0;
                synth.generator.harmspect = 0;
                synth.generator.maxh2 = peaksToHarmspect(synth, shl(synth.generator.wdata.pitch, 4), 0, true);

                // adjust amplitude to compensate for fewer harmonics at higher pitch
                synth.generator.amplitude2 = @divTrunc((synth.generator.wdata.amplitude *% (synth.generator.wdata.pitch >> 8)) *% synth.generator.wdata.amplitude_fmt, shl(10000, 3));

                // switch sign of harmonics above about 900Hz, to reduce max peak amplitude
                synth.generator.h_switch_sign = @divTrunc(890, synth.generator.wdata.pitch >> 12);
            } else advanceParameters(synth);

            // pitch is Hz<<12
            synth.generator.phaseinc = (synth.generator.wdata.pitch >> 7) *% synth.generator.phase_inc_factor;
            synth.generator.cycle_samples = @divTrunc(synth.samplerate, synth.generator.wdata.pitch >> 12); // sr/(pitch*2)
            synth.generator.hf_factor = synth.generator.wdata.pitch >> 11;

            synth.generator.maxh = synth.generator.maxh2;
            synth.generator.harmspect = synth.generator.hswitch * max_harmonic;
            synth.generator.hswitch ^= 1;
            synth.generator.maxh2 = peaksToHarmspect(synth, shl(synth.generator.wdata.pitch, 4), synth.generator.hswitch * max_harmonic, false);

            // (no breath: the en-us voice has no breath formants)
        } else if ((synth.generator.samplecount & 0x07) == 0) {
            var h: i32 = 1;
            while (h < max_lowharm and h <= synth.generator.maxh2 and h <= synth.generator.maxh) : (h += 1)
                hs(synth, synth.generator.harmspect, h).* +%= synth.generator.harm_inc[@intCast(h)];

            // bring automatic gain control back towards unity
            if (synth.generator.agc < 256) synth.generator.agc += 1;
        }

        synth.generator.samplecount += 1;

        if (synth.generator.wavephase > 0) {
            synth.generator.wavephase +%= synth.generator.phaseinc;
            if (synth.generator.wavephase < 0) {
                // sign has changed, reached a quiet point in the waveform
                synth.generator.cbytes = synth.generator.wavemult_offset - @divTrunc(synth.generator.cycle_samples, 2);
                if (synth.generator.samplecount > synth.generator.nsamples) return 0;

                synth.generator.cycle_count += 1;

                var pk: usize = nh + 1;
                while (pk < max_peaks) : (pk += 1) {
                    // find the nearest harmonic for HF peaks where we don't use shape
                    synth.generator.peak_harmonic[pk] = @divTrunc(@divTrunc(synth.generator.peaks[pk].freq, synth.generator.wdata.pitch *% 8) + 1, 2);
                }

                // adjust amplitude to compensate for fewer harmonics at higher pitch
                synth.generator.amplitude2 = @divTrunc((synth.generator.wdata.amplitude *% (synth.generator.wdata.pitch >> 8)) *% synth.generator.wdata.amplitude_fmt, shl(10000, 3));

                if (synth.generator.glottal_flag > 0) {
                    if (synth.generator.glottal_flag == 3) {
                        if ((synth.generator.nsamples - synth.generator.samplecount) < (synth.generator.cycle_samples * 2)) {
                            // Vowel before glottal-stop.
                            // This is the start of the penultimate cycle, reduce its amplitude
                            synth.generator.glottal_flag = 2;
                            synth.generator.amplitude2 = @divTrunc(synth.generator.amplitude2 *% synth.generator.glottal_reduce, 256);
                        }
                    } else if (synth.generator.glottal_flag == 4) {
                        // Vowel following a glottal-stop.
                        // This is the start of the second cycle, reduce its amplitude
                        synth.generator.glottal_flag = 2;
                        synth.generator.amplitude2 = @divTrunc(synth.generator.amplitude2 *% synth.generator.glottal_reduce, 256);
                    } else synth.generator.glottal_flag -= 1;
                }

                if (synth.generator.amplitude_env) |env| {
                    // amplitude envelope is only used for creaky voice effect on certain vowels/tones
                    var ix = synth.generator.amp_ix >> 8;
                    if (ix > 127) ix = 127;
                    const amp: i32 = env[@intCast(ix)];
                    synth.generator.amplitude2 = @divTrunc(synth.generator.amplitude2 *% amp, 128);
                }

                // introduce roughness into the sound by reducing the amplitude of
                var modn_period: i32 = 0;
                var modn_amp: i32 = 1;
                if (synth.voice.roughness >= 0 and synth.voice.roughness < max_roughness) {
                    modn_period = tables.modulation_tab[@intCast(synth.voice.roughness)][@intCast(synth.generator.modulation_type)];
                    modn_amp = modn_period & 0xf;
                    modn_period = modn_period >> 4;
                }

                if (modn_period != 0) {
                    if (modn_period == 0xf) {
                        // just once
                        synth.generator.amplitude2 = @divTrunc(synth.generator.amplitude2 *% modn_amp, 16);
                        synth.generator.modulation_type = 0;
                    } else {
                        // reduce amplitude every [modn_period} cycles
                        if (@rem(synth.generator.cycle_count, modn_period) == 0)
                            synth.generator.amplitude2 = @divTrunc(synth.generator.amplitude2 *% modn_amp, 16);
                    }
                }
            }
        } else synth.generator.wavephase +%= synth.generator.phaseinc;

        const waveph: u16 = @truncate(@as(u32, @bitCast(synth.generator.wavephase)) >> 16);
        var total: i32 = 0;

        // apply HF peaks, formants 6,7,8
        // add a single harmonic and then spread this my multiplying by a
        // window.  This is to reduce the processing power needed to add the
        // higher frequence harmonics.
        synth.generator.cbytes += 1;
        if (synth.generator.cbytes >= 0 and synth.generator.cbytes < synth.generator.wavemult_max) {
            var pk: usize = nh + 1;
            while (pk < max_peaks) : (pk += 1) {
                const theta: u16 = @truncate(@as(u32, @bitCast(synth.generator.peak_harmonic[pk] *% @as(i32, waveph))));
                total = @truncate(@as(i64, total) + @as(i64, tables.sin_tab[theta >> 5]) * synth.generator.peak_height[pk]);
            }

            // spread the peaks by multiplying by a window
            total = @truncate(@as(i64, @divTrunc(total, synth.generator.hf_factor)) * synth.generator.wavemult[@intCast(synth.generator.cbytes)]);
        }

        // apply main peaks, formants 0 to 5
        var theta: u16 = waveph;

        var h: i32 = 1;
        while (h <= synth.generator.h_switch_sign) : (h += 1) {
            total +%= @as(i32, tables.sin_tab[theta >> 5]) *% hs(synth, synth.generator.harmspect, h).*;
            theta +%= waveph;
        }
        while (h <= synth.generator.maxh) : (h += 1) {
            total -%= @as(i32, tables.sin_tab[theta >> 5]) *% hs(synth, synth.generator.harmspect, h).*;
            theta +%= waveph;
        }

        if (synth.generator.voicing != 64) total = (total >> 6) *% synth.generator.voicing;

        if (wv.breath[0] != 0) @panic("breath formants not supported");

        // mix with sampled wave if required
        var z2: i32 = 0;
        if (synth.generator.wdata.mix_wavefile_ix < synth.generator.wdata.n_mix_wavefile) {
            const pd = phoneme_table.phondata;
            const base: i64 = @intCast(synth.generator.wdata.mix_wavefile);
            var sample: i32 = undefined;
            if (synth.generator.wdata.mix_wave_scale == 0) {
                // a 16 bit sample
                const at: usize = @intCast(base + synth.generator.wdata.mix_wavefile_ix + synth.generator.wdata.mix_wavefile_offset);
                const c: i8 = @bitCast(pd[at + 1]);
                sample = @as(i32, pd[at]) + @as(i32, c) * 256;
                synth.generator.wdata.mix_wavefile_ix += 2;
            } else {
                // a 8 bit sample, scaled
                const at: usize = @intCast(base + synth.generator.wdata.mix_wavefile_offset + synth.generator.wdata.mix_wavefile_ix);
                const c: i8 = @bitCast(pd[at]);
                sample = @as(i32, c) *% synth.generator.wdata.mix_wave_scale;
                synth.generator.wdata.mix_wavefile_ix += 1;
            }
            z2 = (sample *% synth.generator.wdata.amplitude_v) >> 10;
            z2 = @divTrunc(z2 *% synth.generator.wdata.mix_wave_amp, 32);

            if ((synth.generator.wdata.mix_wavefile_ix + synth.generator.wdata.mix_wavefile_offset) >= synth.generator.wdata.mix_wavefile_max) // reached the end of available WAV data
                synth.generator.wdata.mix_wavefile_offset -= @divTrunc(synth.generator.wdata.mix_wavefile_max * 3, 4);
        }

        var z1: i32 = z2 +% (((total >> 8) *% synth.generator.amplitude2) >> 13);

        const echo: i32 = @as(i32, synth.generator.echo_buf[synth.generator.echo_tail]) *% synth.generator.echo_amp;
        synth.generator.echo_tail += 1;
        z1 +%= echo >> 8;
        if (synth.generator.echo_tail >= types.max_echo_buf) synth.generator.echo_tail = 0;

        var z: i32 = (z1 *% synth.generator.agc) >> 8;

        // check for overflow, 16bit signed samples
        if (z >= 32768) {
            const ov = @divTrunc(8388608, z1) - 1; // 8388608 is 2^23, i.e. max value * 256
            if (ov < synth.generator.agc) synth.generator.agc = ov; // set agc to number of 1/256ths to multiply the sample by
            z = (z1 *% synth.generator.agc) >> 8; // reduce sample by agc value to prevent overflow
        } else if (z <= -32768) {
            const ov = @divTrunc(-8388608, z1) - 1;
            if (ov < synth.generator.agc) synth.generator.agc = ov;
            z = (z1 *% synth.generator.agc) >> 8;
        }
        put16(synth, z);

        synth.generator.echo_buf[synth.generator.echo_head] = @truncate(z);
        synth.generator.echo_head += 1;
        if (synth.generator.echo_head >= types.max_echo_buf) synth.generator.echo_head = 0;

        if (synth.generator.out_n >= synth.generator.out.len) return 1;
    }
}

fn playSilence(synth: *Synth, length: i32, resume_: bool) i32 {
    synth.generator.nsamples = 0;
    synth.generator.samplecount = 0;
    synth.generator.wavephase = 0x7fffffff;

    if (length == 0) return 0;

    if (!resume_) synth.generator.ps_n_samples = length;

    while (true) {
        const c = synth.generator.ps_n_samples;
        synth.generator.ps_n_samples -%= 1;
        if (!(c > 0)) break;

        const value: i32 = (@as(i32, synth.generator.echo_buf[synth.generator.echo_tail]) *% synth.generator.echo_amp) >> 8;
        synth.generator.echo_tail += 1;

        if (synth.generator.echo_tail >= types.max_echo_buf) synth.generator.echo_tail = 0;

        put16(synth, value);

        synth.generator.echo_buf[synth.generator.echo_head] = @truncate(value);
        synth.generator.echo_head += 1;
        if (synth.generator.echo_head >= types.max_echo_buf) synth.generator.echo_head = 0;

        if (synth.generator.out_n >= synth.generator.out.len) return 1;
    }
    return 0;
}

fn playWave(synth: *Synth, length: i32, resume_: bool, data_off: usize, scale: i32, amp: i32) i32 {
    const data = phoneme_table.phondata;

    if (!resume_) {
        synth.generator.pw_n_samples = length;
        synth.generator.pw_ix = 0;
    }

    synth.generator.nsamples = 0;
    synth.generator.samplecount = 0;

    while (true) {
        const c0 = synth.generator.pw_n_samples;
        synth.generator.pw_n_samples -%= 1;
        if (!(c0 > 0)) break;

        var value: i32 = undefined;
        if (scale == 0) {
            // 16 bits data
            const c: i8 = @bitCast(data[data_off + synth.generator.pw_ix + 1]);
            value = @as(i32, data[data_off + synth.generator.pw_ix]) + @as(i32, c) * 256;
            synth.generator.pw_ix += 2;
        } else {
            // 8 bit data, shift by the specified scale factor
            const c: i8 = @bitCast(data[data_off + synth.generator.pw_ix]);
            value = @as(i32, c) *% scale;
            synth.generator.pw_ix += 1;
        }
        value *%= (synth.generator.consonant_amp *% synth.generator.general_amplitude); // reduce strength of consonant
        value = value >> 10;
        value = @divTrunc(value *% amp, 32);

        value +%= ((@as(i32, synth.generator.echo_buf[synth.generator.echo_tail]) *% synth.generator.echo_amp) >> 8);
        synth.generator.echo_tail += 1;

        if (value > 32767) {
            value = 32767;
        } else if (value < -32768) {
            value = -32768;
        }

        if (synth.generator.echo_tail >= types.max_echo_buf) synth.generator.echo_tail = 0;

        put16(synth, value);

        synth.generator.echo_buf[synth.generator.echo_head] = @truncate(@divTrunc(value * 3, 4));
        synth.generator.echo_head += 1;
        if (synth.generator.echo_head >= types.max_echo_buf) synth.generator.echo_head = 0;

        if (synth.generator.out_n >= synth.generator.out.len) return 1;
    }
    return 0;
}

fn setWithRange0(value: i32, max: i32) i32 {
    if (value < 0) return 0;
    if (value > max) return max;
    return value;
}

fn setPitchFormants(synth: *Synth) void {
    if (synth.generator.wvoice == null) return;

    var factor: i32 = 256;

    // adjust formants to give better results for a different voice pitch
    var pitch_value = synth.embedded_value[types.embed_p];
    if (pitch_value > max_pitch_value) pitch_value = max_pitch_value;

    if (pitch_value > 50) {
        // only adjust if the pitch is higher than normal
        factor = 256 + @divTrunc(25 * (pitch_value - 50), 50);
    }

    for (0..6) |ix| synth.generator.v2.freq[ix] = @divTrunc(synth.generator.v2.freq2[ix] * factor, 256);

    factor = synth.embedded_value[types.embed_t] * 3;
    synth.generator.v2.height[0] = @divTrunc(synth.generator.v2.height2[0] * (256 - factor * 2), 256);
    synth.generator.v2.height[1] = @divTrunc(synth.generator.v2.height2[1] * (256 - factor), 256);
}

pub fn setEmbedded(synth: *Synth, control: i32, value: i32) void {
    // there was an embedded command in the text at this point
    var sign: i32 = 0;

    const command: i32 = control & 0x1f;
    if ((control & 0x60) == 0x60) {
        sign = -1;
    } else if ((control & 0x60) == 0x40) sign = 1;

    if (command < types.max_embedded_values) {
        const c: usize = @intCast(command);
        if (sign == 0) {
            synth.embedded_value[c] = value;
        } else synth.embedded_value[c] += (value * sign);
        synth.embedded_value[c] = setWithRange0(synth.embedded_value[c], embedded_max[c]);
    }

    switch (command) {
        types.embed_t => {
            wavegenSetEcho(synth); // and drop through to case P
            setPitchFormants(synth);
        },
        types.embed_p => setPitchFormants(synth),
        types.embed_a => synth.generator.general_amplitude = getAmplitude(synth), // amplitude
        types.embed_f => synth.generator.general_amplitude = getAmplitude(synth), // emphasis
        types.embed_h => wavegenSetEcho(synth),
        else => {},
    }
}

pub fn wavegenSetVoice(synth: *Synth, v: *const Voice) void {
    synth.generator.v2 = v.*;
    synth.generator.wvoice = &synth.generator.v2;

    if (v.peak_shape == 0) {
        synth.generator.pk_shape = &tables.pk_shape1;
    } else synth.generator.pk_shape = &tables.pk_shape2;

    synth.generator.consonant_amp = @divTrunc(v.consonant_amp * 26, 100);
    if (synth.samplerate <= 11000) {
        synth.generator.consonant_amp = synth.generator.consonant_amp * 2; // emphasize consonants at low sample rates
        synth.generator.option_harmonic1 = 6;
    }
    wavegenSetEcho(synth);
    setPitchFormants(synth);
}

fn setAmplitude(synth: *Synth, length: i32, amp_env: ?types.EnvelopeShape, value: i32) void {
    const wv = synth.generator.wvoice orelse return;

    synth.generator.amp_ix = 0;
    if (length == 0) {
        synth.generator.amp_inc = 0;
    } else synth.generator.amp_inc = @divTrunc(256 * types.env_len * step_size, length);

    synth.generator.wdata.amplitude = @divTrunc(value * synth.generator.general_amplitude, 16);
    synth.generator.wdata.amplitude_v = @divTrunc(synth.generator.wdata.amplitude * wv.consonant_ampv * 15, 100); // for wave mixed with voiced sounds

    synth.generator.amplitude_env = amp_env;
}

fn setPitch2(synth: *Synth, voice: *const Voice, pitch1_in: i32, pitch2_in: i32, pitch_base: *i32, pitch_range: *i32) void {
    var pitch1 = pitch1_in;
    var pitch2 = pitch2_in;

    if (pitch1 > pitch2) {
        const x = pitch1; // swap values
        pitch1 = pitch2;
        pitch2 = x;
    }

    var pitch_value = synth.embedded_value[types.embed_p];
    if (pitch_value > max_pitch_value) pitch_value = max_pitch_value;
    pitch_value -= synth.embedded_value[types.embed_t]; // adjust tone for announcing punctuation
    if (pitch_value < 0) pitch_value = 0;

    var base = @divTrunc(voice.pitch_base *% @as(i32, tables.pitch_adjust_tab[@intCast(pitch_value)]), 128);
    const range = @divTrunc(voice.pitch_range *% synth.embedded_value[types.embed_r], 50);

    // compensate for change in pitch when the range is narrowed or widened
    base -%= (range - voice.pitch_range) *% 18;

    pitch_base.* = base +% @divTrunc(pitch1 *% range, 2);
    pitch_range.* = base +% @divTrunc(pitch2 *% range, 2) -% pitch_base.*;
}

fn setPitch(synth: *Synth, length: i32, env: types.EnvelopeShape, pitch1: i32, pitch2: i32) void {
    const wv = synth.generator.wvoice orelse return;

    // length in samples

    synth.generator.wdata.pitch_env = env;

    synth.generator.wdata.pitch_ix = 0;
    if (length == 0) {
        synth.generator.wdata.pitch_inc = 0;
    } else synth.generator.wdata.pitch_inc = @divTrunc(256 * types.env_len * step_size, length);

    setPitch2(synth, wv, pitch1, pitch2, &synth.generator.wdata.pitch_base, &synth.generator.wdata.pitch_range);
    // set initial pitch
    synth.generator.wdata.pitch = ((@as(i32, synth.generator.wdata.pitch_env.?[0]) *% synth.generator.wdata.pitch_range) >> 8) +% synth.generator.wdata.pitch_base; // Hz << 12
    if (synth.generator.wdata.pitch < 102400) synth.generator.wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    synth.generator.flutter_amp = wv.flutter;
}

fn setSynth(synth: *Synth, length: i32, modn: i32, fr1: *const Frame, fr2: *const Frame) void {
    const wv = synth.generator.wvoice orelse return;
    const v = wv;

    const glottal_reduce_tab1 = [4]i32{ 0x30, 0x30, 0x40, 0x50 }; // vowel before [?], amp * 1/256
    const glottal_reduce_tab2 = [4]i32{ 0x90, 0xa0, 0xb0, 0xc0 }; // vowel after [?], amp * 1/256

    synth.generator.end_wave = 1;

    // any additional information in the param1 ?
    synth.generator.modulation_type = modn & 0xff;

    synth.generator.glottal_flag = 0;
    if ((modn & 0x400) != 0) {
        synth.generator.glottal_flag = 3; // before a glottal stop
        synth.generator.glottal_reduce = glottal_reduce_tab1[@intCast((modn >> 8) & 3)];
    }
    if ((modn & 0x800) != 0) {
        synth.generator.glottal_flag = 4; // after a glottal stop
        synth.generator.glottal_reduce = glottal_reduce_tab2[@intCast((modn >> 8) & 3)];
    }

    var qix = synth.generator.wcmdq_head + 1;
    while (true) : (qix += 1) {
        if (qix >= max_wcmdq) qix = 0;
        if (qix == synth.generator.wcmdq_tail) break;

        switch (synth.generator.wcmdq[qix]) {
            .spectrum => |s| if (!s.stop_wave) {
                synth.generator.end_wave = 0; // next wave generation is from another spectrum
                break;
            },
            .wave, .pause => break, // next is not from spectrum, so continue until end of wave cycle
            else => {},
        }
    }

    // round the length to a multiple of the stepsize
    var length2 = (length + step_size / 2) & ~@as(i32, 0x3f);
    if (length2 == 0) length2 = step_size;

    // add this length to any left over from the previous synth
    synth.generator.samplecount_start = synth.generator.samplecount;
    synth.generator.nsamples += @intCast(length2); // at least step_size

    const length4 = @divTrunc(length2, 4);
    const l2f: f64 = @floatFromInt(length2);
    const l4f: f64 = @floatFromInt(length4);

    synth.generator.peaks[7].freq = shl(7800 *% v.freq[7] +% v.freqadd[7] *% 256, 8);
    synth.generator.peaks[8].freq = shl(9000 *% v.freq[8] +% v.freqadd[8] *% 256, 8);

    const nh: usize = @intCast(v.n_harmonic_peaks);

    for (0..8) |ix| {
        const p = &synth.generator.peaks[ix];
        if (ix < 7) {
            p.freq1 = @floatFromInt(shl(@as(i32, fr1.ffreq[ix]) *% v.freq[ix] +% v.freqadd[ix] *% 256, 8));
            p.freq = @intFromFloat(p.freq1);
            const next: f64 = @floatFromInt(shl(@as(i32, fr2.ffreq[ix]) *% v.freq[ix] +% v.freqadd[ix] *% 256, 8));
            p.freq_inc = ((next - p.freq1) * (step_size / 4)) / l4f; // lower headroom for fixed point math
        }

        p.height1 = @floatFromInt(shl(@as(i32, fr1.fheight[ix]) *% v.height[ix], 6));
        p.height = @intFromFloat(p.height1);
        var next: f64 = @floatFromInt(shl(@as(i32, fr2.fheight[ix]) *% v.height[ix], 6));
        p.height_inc = ((next - p.height1) * step_size) / l2f;

        if (ix <= 5 and ix <= nh) {
            p.left1 = @floatFromInt(shl(@as(i32, fr1.fwidth[ix]) *% v.width[ix], 10));
            p.left = @intFromFloat(p.left1);
            next = @floatFromInt(shl(@as(i32, fr2.fwidth[ix]) *% v.width[ix], 10));
            p.left_inc = ((next - p.left1) * step_size) / l2f;

            if (ix < 3) {
                p.right1 = @floatFromInt(shl(@as(i32, fr1.fright[ix]) *% v.width[ix], 10));
                p.right = @intFromFloat(p.right1);
                next = @floatFromInt(shl(@as(i32, fr2.fright[ix]) *% v.width[ix], 10));
                p.right_inc = ((next - p.right1) * step_size) / l2f;
            } else p.right = p.left;
        }
    }
}

/// Pick up next wavegen commands from the queue
/// return: 0  output buffer has been filled
/// return: 1  input command queue is now empty
fn wavegenFill2(synth: *Synth) i32 {
    if (synth.generator.wdata.pitch < 102400) synth.generator.wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    while (synth.generator.out_n < synth.generator.out.len) {
        if (wcmdqUsed(synth) == 0) {
            if (synth.generator.echo_complete > 0) {
                // continue to play silence until echo is completed
                synth.generator.wf_resume = playSilence(synth, synth.generator.echo_complete, synth.generator.wf_resume) != 0;
                if (synth.generator.wf_resume) return 0; // not yet finished
            }
            return 1; // queue empty, close sound channel
        }

        var result: i32 = 0;
        switch (synth.generator.wcmdq[synth.generator.wcmdq_head]) {
            .pitch => |p| setPitch(synth, p.length, p.env, p.pitch1, p.pitch2),
            .pause => |length| {
                if (!synth.generator.wf_resume) synth.generator.echo_complete -= length;
                synth.generator.wdata.n_mix_wavefile = 0;
                synth.generator.wdata.amplitude_fmt = 100;
                result = playSilence(synth, length, synth.generator.wf_resume);
            },
            .wave => |w| {
                synth.generator.echo_complete = synth.generator.echo_length;
                synth.generator.wdata.n_mix_wavefile = 0;
                result = playWave(synth, w.length, synth.generator.wf_resume, w.index, w.scale, w.amp);
            },
            .mixed_wave => |w| {
                // wave file to be played at the same time as synthesis
                synth.generator.wdata.mix_wave_amp = w.amp;
                synth.generator.wdata.mix_wave_scale = w.scale;
                synth.generator.wdata.n_mix_wavefile = w.n_samples;
                synth.generator.wdata.mix_wavefile_max = w.max_samples;
                if (synth.generator.wdata.mix_wave_scale == 0) {
                    synth.generator.wdata.n_mix_wavefile *= 2;
                    synth.generator.wdata.mix_wavefile_max *= 2;
                }
                synth.generator.wdata.mix_wavefile_ix = 0;
                synth.generator.wdata.mix_wavefile_offset = 0;
                synth.generator.wdata.mix_wavefile = w.index;
            },
            .spectrum => |s| {
                if (s.stop_wave) synth.generator.wdata.n_mix_wavefile = 0;
                synth.generator.echo_complete = synth.generator.echo_length;
                result = wavegen(synth, s.length, s.modulation, synth.generator.wf_resume, s.fr1, s.fr2);
            },
            .marker => {},
            .amplitude => |a| setAmplitude(synth, a.length, a.env, a.value),
            .voice => wavegenSetVoice(synth, &synth.voice),
            .embedded => |e| setEmbedded(synth, e.cmd, e.value),
            .fmt_amplitude => |amp| {
                synth.generator.wdata.amplitude_fmt = amp;
                if (synth.generator.wdata.amplitude_fmt == 0) synth.generator.wdata.amplitude_fmt = 100; // percentage, but value=0 means 100%
            },
        }

        if (result == 0) {
            wcmdqIncHead(synth);
            synth.generator.wf_resume = false;
        } else synth.generator.wf_resume = true;
    }

    return 0;
}

/// Run queued commands until `buf` is full or the queue is empty; returns
/// the number of samples written.
pub fn fill(synth: *Synth, buf: []i16) usize {
    synth.generator.out = buf;
    synth.generator.out_n = 0;
    _ = wavegenFill2(synth);
    return synth.generator.out_n;
}
