//! The formant synthesizer: runs the wavegen command queue and writes PCM.
//!
//! All integer arithmetic of the C original is 32-bit `int` with wrap-around;
//! it is reproduced with the wrapping operators (`+%` `*%` `-%`) and `shl`.

const std = @import("std");
const phonemes = @import("phonemes.zig");
const t = @import("synth_types.zig");
const intonation = @import("intonation.zig");
const tabs = @import("wavegen_tables.zig");

const Frame = t.Frame;
const Voice = t.Voice;
const N_PEAKS = t.N_PEAKS;
const STEPSIZE = t.STEPSIZE;
const N_WCMDQ = t.N_WCMDQ;

const N_LOWHARM = 30;
const MAX_HARMONIC = 400; // 400 * 50Hz = 20 kHz, more than enough
const N_ROUGHNESS = 8;
const N_FLUTTER = 0x170;
const N_WAVEMULT = 128;
const MAX_PITCH_VALUE = 101;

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
    pitch_env: ?[*]const u8 = null,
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

pub var wcmdq: [N_WCMDQ][4]isize = @splat(@splat(0));
pub var wcmdq_head: i32 = 0;
pub var wcmdq_tail: i32 = 0;

pub fn wcmdqFree() i32 {
    var i = wcmdq_head - wcmdq_tail;
    if (i <= 0) i += N_WCMDQ;
    return i;
}

pub fn wcmdqUsed() i32 {
    return N_WCMDQ - wcmdqFree();
}

pub fn wcmdqInc() void {
    wcmdq_tail += 1;
    if (wcmdq_tail >= N_WCMDQ) wcmdq_tail = 0;
}

fn wcmdqIncHead() void {
    wcmdq_head += 1;
    if (wcmdq_head >= N_WCMDQ) wcmdq_head = 0;
}

// ---- output buffer ----

pub var out_buf: [16384]u8 = undefined;
pub var out_ptr: usize = 0;
pub var out_end: usize = 0;

inline fn put16(v: i32) void {
    out_buf[out_ptr] = @truncate(@as(u32, @bitCast(v)));
    out_buf[out_ptr + 1] = @truncate(@as(u32, @bitCast(v >> 8)));
    out_ptr += 2;
}

/// The synthesizer's state, carried from one call to the next.
const State = struct {
    wvoice: ?*const Voice = null,
    v2: Voice = .{},

    option_harmonic1: i32 = 10,
    flutter_amp: i32 = 64,
    general_amplitude: i32 = 60,
    consonant_amp: i32 = 26,

    PHASE_INC_FACTOR: i32 = 0,

    peaks: [N_PEAKS]Peak = @splat(.{}),
    peak_harmonic: [N_PEAKS]i32 = @splat(0),
    peak_height: [N_PEAKS]i32 = @splat(0),

    echo_head: usize = 0,
    echo_tail: usize = 0,
    echo_amp: i32 = 0,
    echo_buf: [t.N_ECHO_BUF]i16 = @splat(0),
    echo_length: i32 = 0,

    voicing: i32 = 0,

    harm_inc: [N_LOWHARM]i32 = @splat(0),
    harmspect: usize = 0, // base offset in hspect of the current spectrum
    hswitch: usize = 0,
    hspect: [2 * MAX_HARMONIC + 1024]i32 = @splat(0), // 2 copies, we interpolate between them

    nsamples: i32 = 0,
    modulation_type: i32 = 0,
    glottal_flag: i32 = 0,
    glottal_reduce: i32 = 0,

    wdata: WgenData = .{},

    amp_ix: i32 = 0,
    amp_inc: i32 = 0,
    amplitude_env: ?[*]const u8 = null,

    samplecount: i32 = 0,
    samplecount_start: i32 = 0,
    end_wave: i32 = 0,
    wavephase: i32 = 0,
    phaseinc: i32 = 0,
    cycle_samples: i32 = 0,
    cbytes: i32 = 0,
    hf_factor: i32 = 0,

    wavemult_offset: i32 = 0,
    wavemult_max: i32 = 0,
    wavemult: [N_WAVEMULT]u8 = tabs.wavemult,

    pk_shape: *const [257]u8 = &tabs.pk_shape2,

    Flutter_inc: i32 = 0,
    Flutter_ix: i32 = 0,

    // statics of Wavegen()
    maxh: i32 = 0,
    maxh2: i32 = 0,
    agc: i32 = 256,
    h_switch_sign: i32 = 0,
    cycle_count: i32 = 0,
    amplitude2: i32 = 0,

    // statics of PlaySilence() / PlayWave() / WavegenFill2()
    ps_n_samples: i32 = 0,
    pw_n_samples: i32 = 0,
    pw_ix: usize = 0,
    wf_resume: bool = false,
    echo_complete: i32 = 0,
};

var g: State = .{};

const embedded_default = [t.N_EMBEDDED_VALUES]i32{ 0, 50, 175, 100, 50, 0, 0, 0, 175, 0, 0, 0, 0, 0, 0 };
const embedded_max = [t.N_EMBEDDED_VALUES]i32{ 0, 0x7fff, 2000, 300, 99, 99, 99, 0, 2000, 0, 0, 0, 0, 4, 0 };

pub fn wavegenInit(rate: i32, wavemult_fact_in: i32) void {
    var wavemult_fact = wavemult_fact_in;
    if (wavemult_fact == 0) wavemult_fact = 60; // default

    g.wvoice = null;
    t.samplerate = rate;
    g.PHASE_INC_FACTOR = @divTrunc(0x8000000, t.samplerate); // assumes pitch is Hz*32
    g.Flutter_inc = @divTrunc(64 * t.samplerate, rate);
    g.samplecount = 0;
    g.nsamples = 0;
    g.wavephase = 0x7fffffff;

    g.wdata.amplitude = 32;
    g.wdata.amplitude_fmt = 100;

    for (0..t.N_EMBEDDED_VALUES) |ix| t.embedded_value[ix] = embedded_default[ix];

    // set up window to generate a spread of harmonics from a
    // single peak for HF g.peaks
    g.wavemult_max = @divTrunc(t.samplerate * wavemult_fact, 256 * 50);
    if (g.wavemult_max > N_WAVEMULT) g.wavemult_max = N_WAVEMULT;

    g.wavemult_offset = @divTrunc(g.wavemult_max, 2);

    if (t.samplerate != 22050) {
        var ix: usize = 0;
        while (ix < @as(usize, @intCast(g.wavemult_max))) : (ix += 1) {
            const x = 127 * (1.0 - @cos((std.math.pi * 2) * @as(f64, @floatFromInt(ix)) / @as(f64, @floatFromInt(g.wavemult_max))));
            g.wavemult[ix] = @intFromFloat(x);
        }
    }

    g.pk_shape = &tabs.pk_shape2;
}

pub fn getAmplitude() i32 {
    // normal, none, reduced, moderate, strong
    const amp_emphasis = [5]i32{ 16, 16, 10, 16, 22 };

    const amp = @divTrunc(t.embedded_value[t.EMBED_A] * 55, 100);
    g.general_amplitude = @divTrunc(amp * amp_emphasis[@intCast(t.embedded_value[t.EMBED_F])], 16);
    return g.general_amplitude;
}

fn wavegenSetEcho() void {
    const wv = g.wvoice orelse return;

    g.voicing = wv.voicing;
    var delay = wv.echo_delay;
    var amp = wv.echo_amp;

    @memset(&g.echo_buf, 0);
    g.echo_tail = 0;

    if (t.embedded_value[t.EMBED_H] > 0) {
        // set echo from an embedded command in the text
        amp = t.embedded_value[t.EMBED_H];
        delay = 130;
    }

    if (delay < 0) delay = 0;
    if (amp < 0) amp = 0;
    if (amp > 100) amp = 100;
    if (t.samplerate > 0 and delay > @divTrunc((t.N_ECHO_BUF - 1) * 1000, t.samplerate))
        delay = @divTrunc((t.N_ECHO_BUF - 1) * 1000, t.samplerate);

    if (delay == 0) amp = 0;

    const eh = @divTrunc(delay * t.samplerate, 1000);
    g.echo_head = @intCast(eh);
    g.echo_length = eh; // ensure completion of echo at the end of speech
    if (amp == 0) g.echo_length = 0;
    if (amp > 20) g.echo_length = eh * 2; // perhaps allow 2 echo periods if the echo is loud.

    // g.echo_amp units are 1/256ths of the amplitude of the original sound.
    g.echo_amp = amp;
    // compensate (partially) for increase in amplitude due to echo
    g.general_amplitude = getAmplitude();
    g.general_amplitude = @divTrunc(g.general_amplitude * (500 - amp), 500);
}

inline fn hs(base: usize, h: i32) *i32 {
    return &g.hspect[base + @as(usize, @intCast(h))];
}

fn peaksToHarmspect(pitch: i32, htab: usize, control: i32) i32 {
    const wv = g.wvoice orelse return 1;

    // Calculate the amplitude of each  harmonics from the formants
    // Only for formants 0 to 5
    // control 0=initial call, 1=every 64 cycles
    // pitch and freqs are Hz<<16

    const nh: usize = @intCast(wv.n_harmonic_peaks);

    // initialise as much of *out as we will need
    var hmax = @divTrunc(g.peaks[nh].freq +% g.peaks[nh].right, pitch);
    if (hmax >= MAX_HARMONIC) hmax = MAX_HARMONIC - 1;

    // restrict highest harmonic to half the samplerate
    const hmax_samplerate = @divTrunc(shl(@divTrunc(t.samplerate * 19, 40), 16), pitch); // only 95% of Nyquist freq

    if (hmax > hmax_samplerate) hmax = hmax_samplerate;

    var h: i32 = 0;
    while (h <= hmax) : (h += 1) hs(htab, h).* = 0;

    var pk: usize = 0;
    while (pk <= nh) : (pk += 1) {
        const p = &g.peaks[pk];
        const fp = p.freq; // centre freq of peak
        if (p.height == 0 or fp == 0) continue;

        const fhi = p.freq +% p.right; // high freq of peak
        h = @divTrunc(p.freq -% p.left, pitch) + 1;
        if (h <= 0) h = 1;

        var f = pitch *% h;
        while (f < fp) : (f +%= pitch) {
            const sh: i32 = g.pk_shape[@intCast(@divTrunc(fp -% f, p.left >> 8))];
            hs(htab, h).* +%= sh *% p.height;
            h += 1;
        }
        while (f < fhi) : (f +%= pitch) {
            const sh: i32 = g.pk_shape[@intCast(@divTrunc(f -% fp, p.right >> 8))];
            hs(htab, h).* +%= sh *% p.height;
            h += 1;
        }
    }

    // increase bass
    var y: i32 = g.peaks[1].height *% 10; // addition as a multiple of 1/256s
    const h2 = @divTrunc(shl(1000, 16), pitch); // decrease until 1000Hz
    if (h2 > 0) {
        const x = @divTrunc(y, h2);
        h = 1;
        while (y > 0) {
            hs(htab, h).* +%= y;
            h += 1;
            y -%= x;
        }
    }

    // find the nearest harmonic for HF g.peaks where we don't use shape
    while (pk < N_PEAKS) : (pk += 1) {
        const x = g.peaks[pk].height >> 14;
        g.peak_height[pk] = @divTrunc(x *% x *% 5, 2);

        // find the nearest harmonic for HF g.peaks where we don't use shape
        if (control == 0) {
            // set this initially, but make changes only at the quiet point
            g.peak_harmonic[pk] = @divTrunc(g.peaks[pk].freq, pitch);
        }
        // only use harmonics up to half the samplerate
        if (g.peak_harmonic[pk] >= hmax_samplerate) g.peak_height[pk] = 0;
    }

    // convert from the square-rooted values
    var f: i32 = 0;
    h = 0;
    while (h <= hmax) : ({
        h += 1;
        f +%= pitch;
    }) {
        const x = hs(htab, h).* >> 15;
        hs(htab, h).* = (x *% x) >> 8;

        const ix = f >> 19;
        if (ix < t.N_TONE_ADJUST) {
            // index tone_adjust with Hz/8
            hs(htab, h).* = (hs(htab, h).* *% @as(i32, wv.tone_adjust[@intCast(ix)])) >> 13;
        }
    }

    // adjust the amplitude of the first harmonic, affects tonal quality
    const h1 = hs(htab, 1).* *% g.option_harmonic1;
    hs(htab, 1).* = @divTrunc(h1, 8);

    // calc intermediate increments of LF harmonics
    if ((control & 1) != 0) {
        var k: i32 = 1;
        while (k < N_LOWHARM) : (k += 1) {
            g.harm_inc[@intCast(k)] = (hs(htab, k).* -% hs(g.harmspect, k).*) >> 3;
        }
    }

    return hmax; // highest harmonic number
}

fn advanceParameters() void {
    // Called every 64 samples to increment the formant freq, height, and widths
    const wv = g.wvoice orelse return;

    var x: i32 = 0;

    // advance the pitch
    g.wdata.pitch_ix +%= g.wdata.pitch_inc;
    var ix: i32 = g.wdata.pitch_ix >> 8;
    if (ix > 127) ix = 127;
    if (g.wdata.pitch_env) |e| x = @as(i32, e[@intCast(ix)]) *% g.wdata.pitch_range;
    g.wdata.pitch = (x >> 8) +% g.wdata.pitch_base;

    g.amp_ix +%= g.amp_inc;

    // add pitch flutter
    if (g.Flutter_ix >= (N_FLUTTER * 64)) g.Flutter_ix = 0;
    x = (@as(i32, tabs.Flutter_tab[@intCast(g.Flutter_ix >> 6)]) - 0x80) *% g.flutter_amp;
    g.Flutter_ix += g.Flutter_inc;
    g.wdata.pitch +%= x;

    if (g.wdata.pitch < 102400) g.wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    if (g.samplecount == g.samplecount_start) return;

    var k: usize = 0;
    const nh: usize = @intCast(wv.n_harmonic_peaks);
    while (k <= nh) : (k += 1) {
        const p = &g.peaks[k];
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
        const p = &g.peaks[k];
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

fn wavegen(length: i32, modulation: i32, resume_: bool, fr1: *const Frame, fr2: *const Frame) i32 {
    if (!resume_) setSynth(length, modulation, fr1, fr2);

    const wv = g.wvoice orelse return 0;
    const nh: usize = @intCast(wv.n_harmonic_peaks);

    // continue until the output buffer is full, or
    // the required number of samples have been produced

    while (true) {
        if (g.end_wave == 0 and g.samplecount == g.nsamples) return 0;

        if ((g.samplecount & 0x3f) == 0) {
            // every 64 samples, adjust the parameters
            if (g.samplecount == 0) {
                g.hswitch = 0;
                g.harmspect = 0;
                g.maxh2 = peaksToHarmspect(shl(g.wdata.pitch, 4), 0, 0);

                // adjust amplitude to compensate for fewer harmonics at higher pitch
                g.amplitude2 = @divTrunc((g.wdata.amplitude *% (g.wdata.pitch >> 8)) *% g.wdata.amplitude_fmt, shl(10000, 3));

                // switch sign of harmonics above about 900Hz, to reduce max peak amplitude
                g.h_switch_sign = @divTrunc(890, g.wdata.pitch >> 12);
            } else advanceParameters();

            // pitch is Hz<<12
            g.phaseinc = (g.wdata.pitch >> 7) *% g.PHASE_INC_FACTOR;
            g.cycle_samples = @divTrunc(t.samplerate, g.wdata.pitch >> 12); // sr/(pitch*2)
            g.hf_factor = g.wdata.pitch >> 11;

            g.maxh = g.maxh2;
            g.harmspect = g.hswitch * MAX_HARMONIC;
            g.hswitch ^= 1;
            g.maxh2 = peaksToHarmspect(shl(g.wdata.pitch, 4), g.hswitch * MAX_HARMONIC, 1);

            // SetBreath(): the en-us voice has no breath formants
        } else if ((g.samplecount & 0x07) == 0) {
            var h: i32 = 1;
            while (h < N_LOWHARM and h <= g.maxh2 and h <= g.maxh) : (h += 1)
                hs(g.harmspect, h).* +%= g.harm_inc[@intCast(h)];

            // bring automatic gain control back towards unity
            if (g.agc < 256) g.agc += 1;
        }

        g.samplecount += 1;

        if (g.wavephase > 0) {
            g.wavephase +%= g.phaseinc;
            if (g.wavephase < 0) {
                // sign has changed, reached a quiet point in the waveform
                g.cbytes = g.wavemult_offset - @divTrunc(g.cycle_samples, 2);
                if (g.samplecount > g.nsamples) return 0;

                g.cycle_count += 1;

                var pk: usize = nh + 1;
                while (pk < N_PEAKS) : (pk += 1) {
                    // find the nearest harmonic for HF g.peaks where we don't use shape
                    g.peak_harmonic[pk] = @divTrunc(@divTrunc(g.peaks[pk].freq, g.wdata.pitch *% 8) + 1, 2);
                }

                // adjust amplitude to compensate for fewer harmonics at higher pitch
                g.amplitude2 = @divTrunc((g.wdata.amplitude *% (g.wdata.pitch >> 8)) *% g.wdata.amplitude_fmt, shl(10000, 3));

                if (g.glottal_flag > 0) {
                    if (g.glottal_flag == 3) {
                        if ((g.nsamples - g.samplecount) < (g.cycle_samples * 2)) {
                            // Vowel before glottal-stop.
                            // This is the start of the penultimate cycle, reduce its amplitude
                            g.glottal_flag = 2;
                            g.amplitude2 = @divTrunc(g.amplitude2 *% g.glottal_reduce, 256);
                        }
                    } else if (g.glottal_flag == 4) {
                        // Vowel following a glottal-stop.
                        // This is the start of the second cycle, reduce its amplitude
                        g.glottal_flag = 2;
                        g.amplitude2 = @divTrunc(g.amplitude2 *% g.glottal_reduce, 256);
                    } else g.glottal_flag -= 1;
                }

                if (g.amplitude_env) |env| {
                    // amplitude envelope is only used for creaky voice effect on certain vowels/tones
                    var ix = g.amp_ix >> 8;
                    if (ix > 127) ix = 127;
                    const amp: i32 = env[@intCast(ix)];
                    g.amplitude2 = @divTrunc(g.amplitude2 *% amp, 128);
                }

                // introduce roughness into the sound by reducing the amplitude of
                var modn_period: i32 = 0;
                var modn_amp: i32 = 1;
                if (t.voice.roughness >= 0 and t.voice.roughness < N_ROUGHNESS) {
                    modn_period = tabs.modulation_tab[@intCast(t.voice.roughness)][@intCast(g.modulation_type)];
                    modn_amp = modn_period & 0xf;
                    modn_period = modn_period >> 4;
                }

                if (modn_period != 0) {
                    if (modn_period == 0xf) {
                        // just once
                        g.amplitude2 = @divTrunc(g.amplitude2 *% modn_amp, 16);
                        g.modulation_type = 0;
                    } else {
                        // reduce amplitude every [modn_period} cycles
                        if (@rem(g.cycle_count, modn_period) == 0)
                            g.amplitude2 = @divTrunc(g.amplitude2 *% modn_amp, 16);
                    }
                }
            }
        } else g.wavephase +%= g.phaseinc;

        const waveph: u16 = @truncate(@as(u32, @bitCast(g.wavephase)) >> 16);
        var total: i32 = 0;

        // apply HF g.peaks, formants 6,7,8
        // add a single harmonic and then spread this my multiplying by a
        // window.  This is to reduce the processing power needed to add the
        // higher frequence harmonics.
        g.cbytes += 1;
        if (g.cbytes >= 0 and g.cbytes < g.wavemult_max) {
            var pk: usize = nh + 1;
            while (pk < N_PEAKS) : (pk += 1) {
                const theta: u16 = @truncate(@as(u32, @bitCast(g.peak_harmonic[pk] *% @as(i32, waveph))));
                total = @truncate(@as(i64, total) + @as(i64, tabs.sin_tab[theta >> 5]) * g.peak_height[pk]);
            }

            // spread the g.peaks by multiplying by a window
            total = @truncate(@as(i64, @divTrunc(total, g.hf_factor)) * g.wavemult[@intCast(g.cbytes)]);
        }

        // apply main g.peaks, formants 0 to 5
        var theta: u16 = waveph;

        var h: i32 = 1;
        while (h <= g.h_switch_sign) : (h += 1) {
            total +%= @as(i32, tabs.sin_tab[theta >> 5]) *% hs(g.harmspect, h).*;
            theta +%= waveph;
        }
        while (h <= g.maxh) : (h += 1) {
            total -%= @as(i32, tabs.sin_tab[theta >> 5]) *% hs(g.harmspect, h).*;
            theta +%= waveph;
        }

        if (g.voicing != 64) total = (total >> 6) *% g.voicing;

        if (wv.breath[0] != 0) @panic("breath formants not supported");

        // mix with sampled wave if required
        var z2: i32 = 0;
        if (g.wdata.mix_wavefile_ix < g.wdata.n_mix_wavefile) {
            const pd = phonemes.phondata;
            const base: i64 = @intCast(g.wdata.mix_wavefile);
            var sample: i32 = undefined;
            if (g.wdata.mix_wave_scale == 0) {
                // a 16 bit sample
                const at: usize = @intCast(base + g.wdata.mix_wavefile_ix + g.wdata.mix_wavefile_offset);
                const c: i8 = @bitCast(pd[at + 1]);
                sample = @as(i32, pd[at]) + @as(i32, c) * 256;
                g.wdata.mix_wavefile_ix += 2;
            } else {
                // a 8 bit sample, scaled
                const at: usize = @intCast(base + g.wdata.mix_wavefile_offset + g.wdata.mix_wavefile_ix);
                const c: i8 = @bitCast(pd[at]);
                sample = @as(i32, c) *% g.wdata.mix_wave_scale;
                g.wdata.mix_wavefile_ix += 1;
            }
            z2 = (sample *% g.wdata.amplitude_v) >> 10;
            z2 = @divTrunc(z2 *% g.wdata.mix_wave_amp, 32);

            if ((g.wdata.mix_wavefile_ix + g.wdata.mix_wavefile_offset) >= g.wdata.mix_wavefile_max) // reached the end of available WAV data
                g.wdata.mix_wavefile_offset -= @divTrunc(g.wdata.mix_wavefile_max * 3, 4);
        }

        var z1: i32 = z2 +% (((total >> 8) *% g.amplitude2) >> 13);

        const echo: i32 = @as(i32, g.echo_buf[g.echo_tail]) *% g.echo_amp;
        g.echo_tail += 1;
        z1 +%= echo >> 8;
        if (g.echo_tail >= t.N_ECHO_BUF) g.echo_tail = 0;

        var z: i32 = (z1 *% g.agc) >> 8;

        // check for overflow, 16bit signed samples
        if (z >= 32768) {
            const ov = @divTrunc(8388608, z1) - 1; // 8388608 is 2^23, i.e. max value * 256
            if (ov < g.agc) g.agc = ov; // set g.agc to number of 1/256ths to multiply the sample by
            z = (z1 *% g.agc) >> 8; // reduce sample by g.agc value to prevent overflow
        } else if (z <= -32768) {
            const ov = @divTrunc(-8388608, z1) - 1;
            if (ov < g.agc) g.agc = ov;
            z = (z1 *% g.agc) >> 8;
        }
        put16(z);

        g.echo_buf[g.echo_head] = @truncate(z);
        g.echo_head += 1;
        if (g.echo_head >= t.N_ECHO_BUF) g.echo_head = 0;

        if (out_ptr + 2 > out_end) return 1;
    }
}

fn playSilence(length: i32, resume_: bool) i32 {
    g.nsamples = 0;
    g.samplecount = 0;
    g.wavephase = 0x7fffffff;

    if (length == 0) return 0;

    if (!resume_) g.ps_n_samples = length;

    while (true) {
        const c = g.ps_n_samples;
        g.ps_n_samples -%= 1;
        if (!(c > 0)) break;

        const value: i32 = (@as(i32, g.echo_buf[g.echo_tail]) *% g.echo_amp) >> 8;
        g.echo_tail += 1;

        if (g.echo_tail >= t.N_ECHO_BUF) g.echo_tail = 0;

        put16(value);

        g.echo_buf[g.echo_head] = @truncate(value);
        g.echo_head += 1;
        if (g.echo_head >= t.N_ECHO_BUF) g.echo_head = 0;

        if (out_ptr + 2 > out_end) return 1;
    }
    return 0;
}

fn playWave(length: i32, resume_: bool, data_off: usize, scale: i32, amp: i32) i32 {
    const data = phonemes.phondata;

    if (!resume_) {
        g.pw_n_samples = length;
        g.pw_ix = 0;
    }

    g.nsamples = 0;
    g.samplecount = 0;

    while (true) {
        const c0 = g.pw_n_samples;
        g.pw_n_samples -%= 1;
        if (!(c0 > 0)) break;

        var value: i32 = undefined;
        if (scale == 0) {
            // 16 bits data
            const c: i8 = @bitCast(data[data_off + g.pw_ix + 1]);
            value = @as(i32, data[data_off + g.pw_ix]) + @as(i32, c) * 256;
            g.pw_ix += 2;
        } else {
            // 8 bit data, shift by the specified scale factor
            const c: i8 = @bitCast(data[data_off + g.pw_ix]);
            value = @as(i32, c) *% scale;
            g.pw_ix += 1;
        }
        value *%= (g.consonant_amp *% g.general_amplitude); // reduce strength of consonant
        value = value >> 10;
        value = @divTrunc(value *% amp, 32);

        value +%= ((@as(i32, g.echo_buf[g.echo_tail]) *% g.echo_amp) >> 8);
        g.echo_tail += 1;

        if (value > 32767) {
            value = 32767;
        } else if (value < -32768) {
            value = -32768;
        }

        if (g.echo_tail >= t.N_ECHO_BUF) g.echo_tail = 0;

        put16(value);

        g.echo_buf[g.echo_head] = @truncate(@divTrunc(value * 3, 4));
        g.echo_head += 1;
        if (g.echo_head >= t.N_ECHO_BUF) g.echo_head = 0;

        if (out_ptr + 2 > out_end) return 1;
    }
    return 0;
}

fn setWithRange0(value: i32, max: i32) i32 {
    if (value < 0) return 0;
    if (value > max) return max;
    return value;
}

fn setPitchFormants() void {
    if (g.wvoice == null) return;

    var factor: i32 = 256;

    // adjust formants to give better results for a different voice pitch
    var pitch_value = t.embedded_value[t.EMBED_P];
    if (pitch_value > MAX_PITCH_VALUE) pitch_value = MAX_PITCH_VALUE;

    if (pitch_value > 50) {
        // only adjust if the pitch is higher than normal
        factor = 256 + @divTrunc(25 * (pitch_value - 50), 50);
    }

    for (0..6) |ix| g.v2.freq[ix] = @divTrunc(g.v2.freq2[ix] * factor, 256);

    factor = t.embedded_value[t.EMBED_T] * 3;
    g.v2.height[0] = @divTrunc(g.v2.height2[0] * (256 - factor * 2), 256);
    g.v2.height[1] = @divTrunc(g.v2.height2[1] * (256 - factor), 256);
}

pub fn setEmbedded(control: i32, value: i32) void {
    // there was an embedded command in the text at this point
    var sign: i32 = 0;

    const command: i32 = control & 0x1f;
    if ((control & 0x60) == 0x60) {
        sign = -1;
    } else if ((control & 0x60) == 0x40) sign = 1;

    if (command < t.N_EMBEDDED_VALUES) {
        const c: usize = @intCast(command);
        if (sign == 0) {
            t.embedded_value[c] = value;
        } else t.embedded_value[c] += (value * sign);
        t.embedded_value[c] = setWithRange0(t.embedded_value[c], embedded_max[c]);
    }

    switch (command) {
        t.EMBED_T => {
            wavegenSetEcho(); // and drop through to case P
            setPitchFormants();
        },
        t.EMBED_P => setPitchFormants(),
        t.EMBED_A => g.general_amplitude = getAmplitude(), // amplitude
        t.EMBED_F => g.general_amplitude = getAmplitude(), // emphasis
        t.EMBED_H => wavegenSetEcho(),
        else => {},
    }
}

pub fn wavegenSetVoice(v: *const Voice) void {
    g.v2 = v.*;
    g.wvoice = &g.v2;

    if (v.peak_shape == 0) {
        g.pk_shape = &tabs.pk_shape1;
    } else g.pk_shape = &tabs.pk_shape2;

    g.consonant_amp = @divTrunc(v.consonant_amp * 26, 100);
    if (t.samplerate <= 11000) {
        g.consonant_amp = g.consonant_amp * 2; // emphasize consonants at low sample rates
        g.option_harmonic1 = 6;
    }
    wavegenSetEcho();
    setPitchFormants();
}

fn setAmplitude(length: i32, amp_env: ?[*]const u8, value: i32) void {
    const wv = g.wvoice orelse return;

    g.amp_ix = 0;
    if (length == 0) {
        g.amp_inc = 0;
    } else g.amp_inc = @divTrunc(256 * t.ENV_LEN * STEPSIZE, length);

    g.wdata.amplitude = @divTrunc(value * g.general_amplitude, 16);
    g.wdata.amplitude_v = @divTrunc(g.wdata.amplitude * wv.consonant_ampv * 15, 100); // for wave mixed with voiced sounds

    g.amplitude_env = amp_env;
}

fn setPitch2(voice: *const Voice, pitch1_in: i32, pitch2_in: i32, pitch_base: *i32, pitch_range: *i32) void {
    var pitch1 = pitch1_in;
    var pitch2 = pitch2_in;

    if (pitch1 > pitch2) {
        const x = pitch1; // swap values
        pitch1 = pitch2;
        pitch2 = x;
    }

    var pitch_value = t.embedded_value[t.EMBED_P];
    if (pitch_value > MAX_PITCH_VALUE) pitch_value = MAX_PITCH_VALUE;
    pitch_value -= t.embedded_value[t.EMBED_T]; // adjust tone for announcing punctuation
    if (pitch_value < 0) pitch_value = 0;

    var base = @divTrunc(voice.pitch_base *% @as(i32, tabs.pitch_adjust_tab[@intCast(pitch_value)]), 128);
    const range = @divTrunc(voice.pitch_range *% t.embedded_value[t.EMBED_R], 50);

    // compensate for change in pitch when the range is narrowed or widened
    base -%= (range - voice.pitch_range) *% 18;

    pitch_base.* = base +% @divTrunc(pitch1 *% range, 2);
    pitch_range.* = base +% @divTrunc(pitch2 *% range, 2) -% pitch_base.*;
}

fn setPitch(length: i32, env: ?[*]const u8, pitch1: i32, pitch2: i32) void {
    const wv = g.wvoice orelse return;

    // length in samples

    g.wdata.pitch_env = env orelse @ptrCast(&intonation.env_fall); // default

    g.wdata.pitch_ix = 0;
    if (length == 0) {
        g.wdata.pitch_inc = 0;
    } else g.wdata.pitch_inc = @divTrunc(256 * t.ENV_LEN * STEPSIZE, length);

    setPitch2(wv, pitch1, pitch2, &g.wdata.pitch_base, &g.wdata.pitch_range);
    // set initial pitch
    g.wdata.pitch = ((@as(i32, g.wdata.pitch_env.?[0]) *% g.wdata.pitch_range) >> 8) +% g.wdata.pitch_base; // Hz << 12
    if (g.wdata.pitch < 102400) g.wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    g.flutter_amp = wv.flutter;
}

fn setSynth(length: i32, modn: i32, fr1: *const Frame, fr2: *const Frame) void {
    const wv = g.wvoice orelse return;
    const v = wv;

    const glottal_reduce_tab1 = [4]i32{ 0x30, 0x30, 0x40, 0x50 }; // vowel before [?], amp * 1/256
    const glottal_reduce_tab2 = [4]i32{ 0x90, 0xa0, 0xb0, 0xc0 }; // vowel after [?], amp * 1/256

    g.end_wave = 1;

    // any additional information in the param1 ?
    g.modulation_type = modn & 0xff;

    g.glottal_flag = 0;
    if ((modn & 0x400) != 0) {
        g.glottal_flag = 3; // before a glottal stop
        g.glottal_reduce = glottal_reduce_tab1[@intCast((modn >> 8) & 3)];
    }
    if ((modn & 0x800) != 0) {
        g.glottal_flag = 4; // after a glottal stop
        g.glottal_reduce = glottal_reduce_tab2[@intCast((modn >> 8) & 3)];
    }

    var qix: i32 = wcmdq_head + 1;
    while (true) : (qix += 1) {
        if (qix >= N_WCMDQ) qix = 0;
        if (qix == wcmdq_tail) break;

        const cmd = wcmdq[@intCast(qix)][0];
        if (cmd == t.WCMD_SPECT) {
            g.end_wave = 0; // next wave generation is from another spectrum
            break;
        }
        if (cmd == t.WCMD_WAVE or cmd == t.WCMD_PAUSE)
            break; // next is not from spectrum, so continue until end of wave cycle
    }

    // round the length to a multiple of the stepsize
    var length2 = (length + STEPSIZE / 2) & ~@as(i32, 0x3f);
    if (length2 == 0) length2 = STEPSIZE;

    // add this length to any left over from the previous synth
    g.samplecount_start = g.samplecount;
    g.nsamples += length2;

    const length4 = @divTrunc(length2, 4);
    const l2f: f64 = @floatFromInt(length2);
    const l4f: f64 = @floatFromInt(length4);

    g.peaks[7].freq = shl(7800 *% v.freq[7] +% v.freqadd[7] *% 256, 8);
    g.peaks[8].freq = shl(9000 *% v.freq[8] +% v.freqadd[8] *% 256, 8);

    const nh: usize = @intCast(v.n_harmonic_peaks);

    for (0..8) |ix| {
        const p = &g.peaks[ix];
        if (ix < 7) {
            p.freq1 = @floatFromInt(shl(@as(i32, fr1.ffreq[ix]) *% v.freq[ix] +% v.freqadd[ix] *% 256, 8));
            p.freq = @intFromFloat(p.freq1);
            const next: f64 = @floatFromInt(shl(@as(i32, fr2.ffreq[ix]) *% v.freq[ix] +% v.freqadd[ix] *% 256, 8));
            p.freq_inc = ((next - p.freq1) * (STEPSIZE / 4)) / l4f; // lower headroom for fixed point math
        }

        p.height1 = @floatFromInt(shl(@as(i32, fr1.fheight[ix]) *% v.height[ix], 6));
        p.height = @intFromFloat(p.height1);
        var next: f64 = @floatFromInt(shl(@as(i32, fr2.fheight[ix]) *% v.height[ix], 6));
        p.height_inc = ((next - p.height1) * STEPSIZE) / l2f;

        if (ix <= 5 and ix <= nh) {
            p.left1 = @floatFromInt(shl(@as(i32, fr1.fwidth[ix]) *% v.width[ix], 10));
            p.left = @intFromFloat(p.left1);
            next = @floatFromInt(shl(@as(i32, fr2.fwidth[ix]) *% v.width[ix], 10));
            p.left_inc = ((next - p.left1) * STEPSIZE) / l2f;

            if (ix < 3) {
                p.right1 = @floatFromInt(shl(@as(i32, fr1.fright[ix]) *% v.width[ix], 10));
                p.right = @intFromFloat(p.right1);
                next = @floatFromInt(shl(@as(i32, fr2.fright[ix]) *% v.width[ix], 10));
                p.right_inc = ((next - p.right1) * STEPSIZE) / l2f;
            } else p.right = p.left;
        }
    }
}

/// Pick up next wavegen commands from the queue
/// return: 0  output buffer has been filled
/// return: 1  input command queue is now empty
fn wavegenFill2() i32 {
    if (g.wdata.pitch < 102400) g.wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    while (out_ptr < out_end) {
        if (wcmdqUsed() <= 0) {
            if (g.echo_complete > 0) {
                // continue to play silence until echo is completed
                g.wf_resume = playSilence(g.echo_complete, g.wf_resume) != 0;
                if (g.wf_resume) return 0; // not yet finished
            }
            return 1; // queue empty, close sound channel
        }

        var result: i32 = 0;
        const q = &wcmdq[@intCast(wcmdq_head)];
        const length: i32 = @truncate(q[1]);

        switch (q[0] & 0xff) {
            t.WCMD_PITCH => setPitch(length, if (q[2] == 0) null else t.qToPtr([*]const u8, q[2]), @intCast(q[3] >> 16), @intCast(q[3] & 0xffff)),
            t.WCMD_PHONEME_ALIGNMENT => {},
            t.WCMD_PAUSE => {
                if (!g.wf_resume) g.echo_complete -= length;
                g.wdata.n_mix_wavefile = 0;
                g.wdata.amplitude_fmt = 100;
                result = playSilence(length, g.wf_resume);
            },
            t.WCMD_WAVE => {
                g.echo_complete = g.echo_length;
                g.wdata.n_mix_wavefile = 0;
                result = playWave(length, g.wf_resume, @intCast(q[2]), @intCast(q[3] & 0xff), @intCast(q[3] >> 8));
            },
            t.WCMD_WAVE2 => {
                // wave file to be played at the same time as synthesis
                g.wdata.mix_wave_amp = @intCast(q[3] >> 8);
                g.wdata.mix_wave_scale = @intCast(q[3] & 0xff);
                g.wdata.n_mix_wavefile = length & 0xffff;
                g.wdata.mix_wavefile_max = (length >> 16) & 0xffff;
                if (g.wdata.mix_wave_scale == 0) {
                    g.wdata.n_mix_wavefile *= 2;
                    g.wdata.mix_wavefile_max *= 2;
                }
                g.wdata.mix_wavefile_ix = 0;
                g.wdata.mix_wavefile_offset = 0;
                g.wdata.mix_wavefile = @intCast(q[2]);
            },
            t.WCMD_SPECT2, t.WCMD_SPECT => {
                // as WCMD_SPECT but stop any concurrent wave file
                if ((q[0] & 0xff) == t.WCMD_SPECT2) g.wdata.n_mix_wavefile = 0;
                g.echo_complete = g.echo_length;
                result = wavegen(length & 0xffff, @intCast(q[1] >> 16), g.wf_resume, t.qToPtr(*const Frame, q[2]), t.qToPtr(*const Frame, q[3]));
            },
            t.WCMD_MARKER => {},
            t.WCMD_AMPLITUDE => setAmplitude(length, if (q[2] == 0) null else t.qToPtr([*]const u8, q[2]), @intCast(q[3])),
            t.WCMD_VOICE => wavegenSetVoice(&t.voice),
            t.WCMD_EMBEDDED => setEmbedded(@intCast(q[1]), @intCast(q[2])),
            t.WCMD_FMT_AMPLITUDE => {
                g.wdata.amplitude_fmt = @intCast(q[1]);
                if (g.wdata.amplitude_fmt == 0) g.wdata.amplitude_fmt = 100; // percentage, but value=0 means 100%
            },
            else => @panic("wavegen command not supported"),
        }

        if (result == 0) {
            wcmdqIncHead();
            g.wf_resume = false;
        } else g.wf_resume = true;
    }

    return 0;
}

pub fn wavegenFill() i32 {
    return wavegenFill2();
}
