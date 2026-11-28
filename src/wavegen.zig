// Ported from eSpeak NG (wavegen.c): the default formant synthesizer and the
// wavegen command queue (wcmdq / WavegenFill).  Klatt, mbrola and libsonic are
// not ported.
//
// Copyright (C) 2005 to 2013 by Jonathan Duddington
// email: jonsd@users.sourceforge.net
// Copyright (C) 2015-2016 Reece H. Dunn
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

// ---- state ----

var wvoice: ?*const Voice = null;
var v2: Voice = .{};

var option_harmonic1: i32 = 10;
var flutter_amp: i32 = 64;
var general_amplitude: i32 = 60;
var consonant_amp: i32 = 26;

var PHASE_INC_FACTOR: i32 = 0;

var peaks: [N_PEAKS]Peak = @splat(.{});
var peak_harmonic: [N_PEAKS]i32 = @splat(0);
var peak_height: [N_PEAKS]i32 = @splat(0);

var echo_head: usize = 0;
var echo_tail: usize = 0;
var echo_amp: i32 = 0;
var echo_buf: [t.N_ECHO_BUF]i16 = @splat(0);
var echo_length: i32 = 0;

var voicing: i32 = 0;

var harm_inc: [N_LOWHARM]i32 = @splat(0);
var harmspect: usize = 0; // base offset in hspect of the current spectrum
var hswitch: usize = 0;
var hspect: [2 * MAX_HARMONIC + 1024]i32 = @splat(0); // 2 copies, we interpolate between them

var nsamples: i32 = 0;
var modulation_type: i32 = 0;
var glottal_flag: i32 = 0;
var glottal_reduce: i32 = 0;

var wdata: WgenData = .{};

var amp_ix: i32 = 0;
var amp_inc: i32 = 0;
var amplitude_env: ?[*]const u8 = null;

var samplecount: i32 = 0;
var samplecount_start: i32 = 0;
var end_wave: i32 = 0;
var wavephase: i32 = 0;
var phaseinc: i32 = 0;
var cycle_samples: i32 = 0;
var cbytes: i32 = 0;
var hf_factor: i32 = 0;

var wavemult_offset: i32 = 0;
var wavemult_max: i32 = 0;
var wavemult: [N_WAVEMULT]u8 = tabs.wavemult;

var pk_shape: *const [257]u8 = &tabs.pk_shape2;

var Flutter_inc: i32 = 0;
var Flutter_ix: i32 = 0;

// statics of Wavegen()
var maxh: i32 = 0;
var maxh2: i32 = 0;
var agc: i32 = 256;
var h_switch_sign: i32 = 0;
var cycle_count: i32 = 0;
var amplitude2: i32 = 0;

// statics of PlaySilence() / PlayWave() / WavegenFill2()
var ps_n_samples: i32 = 0;
var pw_n_samples: i32 = 0;
var pw_ix: usize = 0;
var wf_resume: bool = false;
var echo_complete: i32 = 0;

const embedded_default = [t.N_EMBEDDED_VALUES]i32{ 0, 50, 175, 100, 50, 0, 0, 0, 175, 0, 0, 0, 0, 0, 0 };
const embedded_max = [t.N_EMBEDDED_VALUES]i32{ 0, 0x7fff, 2000, 300, 99, 99, 99, 0, 2000, 0, 0, 0, 0, 4, 0 };

pub fn wavegenInit(rate: i32, wavemult_fact_in: i32) void {
    var wavemult_fact = wavemult_fact_in;
    if (wavemult_fact == 0) wavemult_fact = 60; // default

    wvoice = null;
    t.samplerate = rate;
    PHASE_INC_FACTOR = @divTrunc(0x8000000, t.samplerate); // assumes pitch is Hz*32
    Flutter_inc = @divTrunc(64 * t.samplerate, rate);
    samplecount = 0;
    nsamples = 0;
    wavephase = 0x7fffffff;

    wdata.amplitude = 32;
    wdata.amplitude_fmt = 100;

    for (0..t.N_EMBEDDED_VALUES) |ix| t.embedded_value[ix] = embedded_default[ix];

    // set up window to generate a spread of harmonics from a
    // single peak for HF peaks
    wavemult_max = @divTrunc(t.samplerate * wavemult_fact, 256 * 50);
    if (wavemult_max > N_WAVEMULT) wavemult_max = N_WAVEMULT;

    wavemult_offset = @divTrunc(wavemult_max, 2);

    if (t.samplerate != 22050) {
        var ix: usize = 0;
        while (ix < @as(usize, @intCast(wavemult_max))) : (ix += 1) {
            const x = 127 * (1.0 - @cos((std.math.pi * 2) * @as(f64, @floatFromInt(ix)) / @as(f64, @floatFromInt(wavemult_max))));
            wavemult[ix] = @intFromFloat(x);
        }
    }

    pk_shape = &tabs.pk_shape2;
}

pub fn getAmplitude() i32 {
    // normal, none, reduced, moderate, strong
    const amp_emphasis = [5]i32{ 16, 16, 10, 16, 22 };

    const amp = @divTrunc(t.embedded_value[t.EMBED_A] * 55, 100);
    general_amplitude = @divTrunc(amp * amp_emphasis[@intCast(t.embedded_value[t.EMBED_F])], 16);
    return general_amplitude;
}

fn wavegenSetEcho() void {
    const wv = wvoice orelse return;

    voicing = wv.voicing;
    var delay = wv.echo_delay;
    var amp = wv.echo_amp;

    @memset(&echo_buf, 0);
    echo_tail = 0;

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
    echo_head = @intCast(eh);
    echo_length = eh; // ensure completion of echo at the end of speech
    if (amp == 0) echo_length = 0;
    if (amp > 20) echo_length = eh * 2; // perhaps allow 2 echo periods if the echo is loud.

    // echo_amp units are 1/256ths of the amplitude of the original sound.
    echo_amp = amp;
    // compensate (partially) for increase in amplitude due to echo
    general_amplitude = getAmplitude();
    general_amplitude = @divTrunc(general_amplitude * (500 - amp), 500);
}

inline fn hs(base: usize, h: i32) *i32 {
    return &hspect[base + @as(usize, @intCast(h))];
}

fn peaksToHarmspect(pitch: i32, htab: usize, control: i32) i32 {
    const wv = wvoice orelse return 1;

    // Calculate the amplitude of each  harmonics from the formants
    // Only for formants 0 to 5
    // control 0=initial call, 1=every 64 cycles
    // pitch and freqs are Hz<<16

    const nh: usize = @intCast(wv.n_harmonic_peaks);

    // initialise as much of *out as we will need
    var hmax = @divTrunc(peaks[nh].freq +% peaks[nh].right, pitch);
    if (hmax >= MAX_HARMONIC) hmax = MAX_HARMONIC - 1;

    // restrict highest harmonic to half the samplerate
    const hmax_samplerate = @divTrunc(shl(@divTrunc(t.samplerate * 19, 40), 16), pitch); // only 95% of Nyquist freq

    if (hmax > hmax_samplerate) hmax = hmax_samplerate;

    var h: i32 = 0;
    while (h <= hmax) : (h += 1) hs(htab, h).* = 0;

    var pk: usize = 0;
    while (pk <= nh) : (pk += 1) {
        const p = &peaks[pk];
        const fp = p.freq; // centre freq of peak
        if (p.height == 0 or fp == 0) continue;

        const fhi = p.freq +% p.right; // high freq of peak
        h = @divTrunc(p.freq -% p.left, pitch) + 1;
        if (h <= 0) h = 1;

        var f = pitch *% h;
        while (f < fp) : (f +%= pitch) {
            const sh: i32 = pk_shape[@intCast(@divTrunc(fp -% f, p.left >> 8))];
            hs(htab, h).* +%= sh *% p.height;
            h += 1;
        }
        while (f < fhi) : (f +%= pitch) {
            const sh: i32 = pk_shape[@intCast(@divTrunc(f -% fp, p.right >> 8))];
            hs(htab, h).* +%= sh *% p.height;
            h += 1;
        }
    }

    // increase bass
    var y: i32 = peaks[1].height *% 10; // addition as a multiple of 1/256s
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

    // find the nearest harmonic for HF peaks where we don't use shape
    while (pk < N_PEAKS) : (pk += 1) {
        const x = peaks[pk].height >> 14;
        peak_height[pk] = @divTrunc(x *% x *% 5, 2);

        // find the nearest harmonic for HF peaks where we don't use shape
        if (control == 0) {
            // set this initially, but make changes only at the quiet point
            peak_harmonic[pk] = @divTrunc(peaks[pk].freq, pitch);
        }
        // only use harmonics up to half the samplerate
        if (peak_harmonic[pk] >= hmax_samplerate) peak_height[pk] = 0;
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
    const h1 = hs(htab, 1).* *% option_harmonic1;
    hs(htab, 1).* = @divTrunc(h1, 8);

    // calc intermediate increments of LF harmonics
    if ((control & 1) != 0) {
        var k: i32 = 1;
        while (k < N_LOWHARM) : (k += 1) {
            harm_inc[@intCast(k)] = (hs(htab, k).* -% hs(harmspect, k).*) >> 3;
        }
    }

    return hmax; // highest harmonic number
}

fn advanceParameters() void {
    // Called every 64 samples to increment the formant freq, height, and widths
    const wv = wvoice orelse return;

    var x: i32 = 0;

    // advance the pitch
    wdata.pitch_ix +%= wdata.pitch_inc;
    var ix: i32 = wdata.pitch_ix >> 8;
    if (ix > 127) ix = 127;
    if (wdata.pitch_env) |e| x = @as(i32, e[@intCast(ix)]) *% wdata.pitch_range;
    wdata.pitch = (x >> 8) +% wdata.pitch_base;

    amp_ix +%= amp_inc;

    // add pitch flutter
    if (Flutter_ix >= (N_FLUTTER * 64)) Flutter_ix = 0;
    x = (@as(i32, tabs.Flutter_tab[@intCast(Flutter_ix >> 6)]) - 0x80) *% flutter_amp;
    Flutter_ix += Flutter_inc;
    wdata.pitch +%= x;

    if (wdata.pitch < 102400) wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    if (samplecount == samplecount_start) return;

    var k: usize = 0;
    const nh: usize = @intCast(wv.n_harmonic_peaks);
    while (k <= nh) : (k += 1) {
        const p = &peaks[k];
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
        const p = &peaks[k];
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

pub var trace_on = false;
var trace_nc: usize = 0;
var trace_ns: usize = 0;

fn wavegen(length: i32, modulation: i32, resume_: bool, fr1: *const Frame, fr2: *const Frame) i32 {
    if (!resume_) setSynth(length, modulation, fr1, fr2);

    const wv = wvoice orelse return 0;
    const nh: usize = @intCast(wv.n_harmonic_peaks);

    // continue until the output buffer is full, or
    // the required number of samples have been produced

    while (true) {
        if (end_wave == 0 and samplecount == nsamples) return 0;

        if ((samplecount & 0x3f) == 0) {
            // every 64 samples, adjust the parameters
            if (samplecount == 0) {
                hswitch = 0;
                harmspect = 0;
                maxh2 = peaksToHarmspect(shl(wdata.pitch, 4), 0, 0);

                // adjust amplitude to compensate for fewer harmonics at higher pitch
                amplitude2 = @divTrunc((wdata.amplitude *% (wdata.pitch >> 8)) *% wdata.amplitude_fmt, shl(10000, 3));

                // switch sign of harmonics above about 900Hz, to reduce max peak amplitude
                h_switch_sign = @divTrunc(890, wdata.pitch >> 12);
            } else advanceParameters();

            // pitch is Hz<<12
            phaseinc = (wdata.pitch >> 7) *% PHASE_INC_FACTOR;
            cycle_samples = @divTrunc(t.samplerate, wdata.pitch >> 12); // sr/(pitch*2)
            hf_factor = wdata.pitch >> 11;

            maxh = maxh2;
            harmspect = hswitch * MAX_HARMONIC;
            hswitch ^= 1;
            maxh2 = peaksToHarmspect(shl(wdata.pitch, 4), hswitch * MAX_HARMONIC, 1);

            // SetBreath(): the en-us voice has no breath formants
        } else if ((samplecount & 0x07) == 0) {
            var h: i32 = 1;
            while (h < N_LOWHARM and h <= maxh2 and h <= maxh) : (h += 1)
                hs(harmspect, h).* +%= harm_inc[@intCast(h)];

            // bring automatic gain control back towards unity
            if (agc < 256) agc += 1;
        }

        samplecount += 1;

        if (wavephase > 0) {
            wavephase +%= phaseinc;
            if (wavephase < 0) {
                // sign has changed, reached a quiet point in the waveform
                cbytes = wavemult_offset - @divTrunc(cycle_samples, 2);
                if (samplecount > nsamples) return 0;

                cycle_count += 1;

                var pk: usize = nh + 1;
                while (pk < N_PEAKS) : (pk += 1) {
                    // find the nearest harmonic for HF peaks where we don't use shape
                    peak_harmonic[pk] = @divTrunc(@divTrunc(peaks[pk].freq, wdata.pitch *% 8) + 1, 2);
                }

                // adjust amplitude to compensate for fewer harmonics at higher pitch
                amplitude2 = @divTrunc((wdata.amplitude *% (wdata.pitch >> 8)) *% wdata.amplitude_fmt, shl(10000, 3));

                if (glottal_flag > 0) {
                    if (glottal_flag == 3) {
                        if ((nsamples - samplecount) < (cycle_samples * 2)) {
                            // Vowel before glottal-stop.
                            // This is the start of the penultimate cycle, reduce its amplitude
                            glottal_flag = 2;
                            amplitude2 = @divTrunc(amplitude2 *% glottal_reduce, 256);
                        }
                    } else if (glottal_flag == 4) {
                        // Vowel following a glottal-stop.
                        // This is the start of the second cycle, reduce its amplitude
                        glottal_flag = 2;
                        amplitude2 = @divTrunc(amplitude2 *% glottal_reduce, 256);
                    } else glottal_flag -= 1;
                }

                if (amplitude_env) |env| {
                    // amplitude envelope is only used for creaky voice effect on certain vowels/tones
                    var ix = amp_ix >> 8;
                    if (ix > 127) ix = 127;
                    const amp: i32 = env[@intCast(ix)];
                    amplitude2 = @divTrunc(amplitude2 *% amp, 128);
                }

                // introduce roughness into the sound by reducing the amplitude of
                var modn_period: i32 = 0;
                var modn_amp: i32 = 1;
                if (t.voice.roughness >= 0 and t.voice.roughness < N_ROUGHNESS) {
                    modn_period = tabs.modulation_tab[@intCast(t.voice.roughness)][@intCast(modulation_type)];
                    modn_amp = modn_period & 0xf;
                    modn_period = modn_period >> 4;
                }

                if (modn_period != 0) {
                    if (modn_period == 0xf) {
                        // just once
                        amplitude2 = @divTrunc(amplitude2 *% modn_amp, 16);
                        modulation_type = 0;
                    } else {
                        // reduce amplitude every [modn_period} cycles
                        if (@rem(cycle_count, modn_period) == 0)
                            amplitude2 = @divTrunc(amplitude2 *% modn_amp, 16);
                    }
                }
            }
        } else wavephase +%= phaseinc;

        const waveph: u16 = @truncate(@as(u32, @bitCast(wavephase)) >> 16);
        var total: i32 = 0;

        // apply HF peaks, formants 6,7,8
        // add a single harmonic and then spread this my multiplying by a
        // window.  This is to reduce the processing power needed to add the
        // higher frequence harmonics.
        cbytes += 1;
        if (cbytes >= 0 and cbytes < wavemult_max) {
            var pk: usize = nh + 1;
            while (pk < N_PEAKS) : (pk += 1) {
                const theta: u16 = @truncate(@as(u32, @bitCast(peak_harmonic[pk] *% @as(i32, waveph))));
                total = @truncate(@as(i64, total) + @as(i64, tabs.sin_tab[theta >> 5]) * peak_height[pk]);
            }

            // spread the peaks by multiplying by a window
            total = @truncate(@as(i64, @divTrunc(total, hf_factor)) * wavemult[@intCast(cbytes)]);
        }

        // apply main peaks, formants 0 to 5
        var theta: u16 = waveph;

        var h: i32 = 1;
        while (h <= h_switch_sign) : (h += 1) {
            total +%= @as(i32, tabs.sin_tab[theta >> 5]) *% hs(harmspect, h).*;
            theta +%= waveph;
        }
        while (h <= maxh) : (h += 1) {
            total -%= @as(i32, tabs.sin_tab[theta >> 5]) *% hs(harmspect, h).*;
            theta +%= waveph;
        }

        if (voicing != 64) total = (total >> 6) *% voicing;

        if (wv.breath[0] != 0) @panic("breath formants not supported");

        // mix with sampled wave if required
        var z2: i32 = 0;
        if (wdata.mix_wavefile_ix < wdata.n_mix_wavefile) {
            const pd = phonemes.phondata;
            const base: i64 = @intCast(wdata.mix_wavefile);
            var sample: i32 = undefined;
            if (wdata.mix_wave_scale == 0) {
                // a 16 bit sample
                const at: usize = @intCast(base + wdata.mix_wavefile_ix + wdata.mix_wavefile_offset);
                const c: i8 = @bitCast(pd[at + 1]);
                sample = @as(i32, pd[at]) + @as(i32, c) * 256;
                wdata.mix_wavefile_ix += 2;
            } else {
                // a 8 bit sample, scaled
                const at: usize = @intCast(base + wdata.mix_wavefile_offset + wdata.mix_wavefile_ix);
                const c: i8 = @bitCast(pd[at]);
                sample = @as(i32, c) *% wdata.mix_wave_scale;
                wdata.mix_wavefile_ix += 1;
            }
            z2 = (sample *% wdata.amplitude_v) >> 10;
            z2 = @divTrunc(z2 *% wdata.mix_wave_amp, 32);

            if ((wdata.mix_wavefile_ix + wdata.mix_wavefile_offset) >= wdata.mix_wavefile_max) // reached the end of available WAV data
                wdata.mix_wavefile_offset -= @divTrunc(wdata.mix_wavefile_max * 3, 4);
        }

        var z1: i32 = z2 +% (((total >> 8) *% amplitude2) >> 13);
        if (trace_on and z1 != 0 and trace_ns < 60) {
            trace_ns += 1;
            std.debug.print("S sc={d} total={d} amp2={d} pitch={d} maxh={d} agc={d} z1={d} ph={d}\n", .{ samplecount, total, amplitude2, wdata.pitch, maxh, agc, z1, wavephase });
        }

        const echo: i32 = @as(i32, echo_buf[echo_tail]) *% echo_amp;
        echo_tail += 1;
        z1 +%= echo >> 8;
        if (echo_tail >= t.N_ECHO_BUF) echo_tail = 0;

        var z: i32 = (z1 *% agc) >> 8;

        // check for overflow, 16bit signed samples
        if (z >= 32768) {
            const ov = @divTrunc(8388608, z1) - 1; // 8388608 is 2^23, i.e. max value * 256
            if (ov < agc) agc = ov; // set agc to number of 1/256ths to multiply the sample by
            z = (z1 *% agc) >> 8; // reduce sample by agc value to prevent overflow
        } else if (z <= -32768) {
            const ov = @divTrunc(-8388608, z1) - 1;
            if (ov < agc) agc = ov;
            z = (z1 *% agc) >> 8;
        }
        put16(z);

        echo_buf[echo_head] = @truncate(z);
        echo_head += 1;
        if (echo_head >= t.N_ECHO_BUF) echo_head = 0;

        if (out_ptr + 2 > out_end) return 1;
    }
}

fn playSilence(length: i32, resume_: bool) i32 {
    nsamples = 0;
    samplecount = 0;
    wavephase = 0x7fffffff;

    if (length == 0) return 0;

    if (!resume_) ps_n_samples = length;

    while (true) {
        const c = ps_n_samples;
        ps_n_samples -%= 1;
        if (!(c > 0)) break;

        const value: i32 = (@as(i32, echo_buf[echo_tail]) *% echo_amp) >> 8;
        echo_tail += 1;

        if (echo_tail >= t.N_ECHO_BUF) echo_tail = 0;

        put16(value);

        echo_buf[echo_head] = @truncate(value);
        echo_head += 1;
        if (echo_head >= t.N_ECHO_BUF) echo_head = 0;

        if (out_ptr + 2 > out_end) return 1;
    }
    return 0;
}

fn playWave(length: i32, resume_: bool, data_off: usize, scale: i32, amp: i32) i32 {
    const data = phonemes.phondata;

    if (!resume_) {
        pw_n_samples = length;
        pw_ix = 0;
    }

    nsamples = 0;
    samplecount = 0;

    while (true) {
        const c0 = pw_n_samples;
        pw_n_samples -%= 1;
        if (!(c0 > 0)) break;

        var value: i32 = undefined;
        if (scale == 0) {
            // 16 bits data
            const c: i8 = @bitCast(data[data_off + pw_ix + 1]);
            value = @as(i32, data[data_off + pw_ix]) + @as(i32, c) * 256;
            pw_ix += 2;
        } else {
            // 8 bit data, shift by the specified scale factor
            const c: i8 = @bitCast(data[data_off + pw_ix]);
            value = @as(i32, c) *% scale;
            pw_ix += 1;
        }
        value *%= (consonant_amp *% general_amplitude); // reduce strength of consonant
        value = value >> 10;
        value = @divTrunc(value *% amp, 32);

        value +%= ((@as(i32, echo_buf[echo_tail]) *% echo_amp) >> 8);
        echo_tail += 1;

        if (value > 32767) {
            value = 32767;
        } else if (value < -32768) {
            value = -32768;
        }

        if (echo_tail >= t.N_ECHO_BUF) echo_tail = 0;

        put16(value);

        echo_buf[echo_head] = @truncate(@divTrunc(value * 3, 4));
        echo_head += 1;
        if (echo_head >= t.N_ECHO_BUF) echo_head = 0;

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
    if (wvoice == null) return;

    var factor: i32 = 256;

    // adjust formants to give better results for a different voice pitch
    var pitch_value = t.embedded_value[t.EMBED_P];
    if (pitch_value > MAX_PITCH_VALUE) pitch_value = MAX_PITCH_VALUE;

    if (pitch_value > 50) {
        // only adjust if the pitch is higher than normal
        factor = 256 + @divTrunc(25 * (pitch_value - 50), 50);
    }

    for (0..6) |ix| v2.freq[ix] = @divTrunc(v2.freq2[ix] * factor, 256);

    factor = t.embedded_value[t.EMBED_T] * 3;
    v2.height[0] = @divTrunc(v2.height2[0] * (256 - factor * 2), 256);
    v2.height[1] = @divTrunc(v2.height2[1] * (256 - factor), 256);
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
        t.EMBED_A => general_amplitude = getAmplitude(), // amplitude
        t.EMBED_F => general_amplitude = getAmplitude(), // emphasis
        t.EMBED_H => wavegenSetEcho(),
        else => {},
    }
}

pub fn wavegenSetVoice(v: *const Voice) void {
    v2 = v.*;
    wvoice = &v2;

    if (v.peak_shape == 0) {
        pk_shape = &tabs.pk_shape1;
    } else pk_shape = &tabs.pk_shape2;

    consonant_amp = @divTrunc(v.consonant_amp * 26, 100);
    if (t.samplerate <= 11000) {
        consonant_amp = consonant_amp * 2; // emphasize consonants at low sample rates
        option_harmonic1 = 6;
    }
    wavegenSetEcho();
    setPitchFormants();
}

fn setAmplitude(length: i32, amp_env: ?[*]const u8, value: i32) void {
    const wv = wvoice orelse return;

    amp_ix = 0;
    if (length == 0) {
        amp_inc = 0;
    } else amp_inc = @divTrunc(256 * t.ENV_LEN * STEPSIZE, length);

    wdata.amplitude = @divTrunc(value * general_amplitude, 16);
    wdata.amplitude_v = @divTrunc(wdata.amplitude * wv.consonant_ampv * 15, 100); // for wave mixed with voiced sounds

    amplitude_env = amp_env;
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
    const wv = wvoice orelse return;

    // length in samples

    wdata.pitch_env = env orelse @ptrCast(&intonation.env_fall); // default

    wdata.pitch_ix = 0;
    if (length == 0) {
        wdata.pitch_inc = 0;
    } else wdata.pitch_inc = @divTrunc(256 * t.ENV_LEN * STEPSIZE, length);

    setPitch2(wv, pitch1, pitch2, &wdata.pitch_base, &wdata.pitch_range);
    // set initial pitch
    wdata.pitch = ((@as(i32, wdata.pitch_env.?[0]) *% wdata.pitch_range) >> 8) +% wdata.pitch_base; // Hz << 12
    if (wdata.pitch < 102400) wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    flutter_amp = wv.flutter;
}

fn setSynth(length: i32, modn: i32, fr1: *const Frame, fr2: *const Frame) void {
    const wv = wvoice orelse return;
    const v = wv;

    const glottal_reduce_tab1 = [4]i32{ 0x30, 0x30, 0x40, 0x50 }; // vowel before [?], amp * 1/256
    const glottal_reduce_tab2 = [4]i32{ 0x90, 0xa0, 0xb0, 0xc0 }; // vowel after [?], amp * 1/256

    end_wave = 1;

    // any additional information in the param1 ?
    modulation_type = modn & 0xff;

    glottal_flag = 0;
    if ((modn & 0x400) != 0) {
        glottal_flag = 3; // before a glottal stop
        glottal_reduce = glottal_reduce_tab1[@intCast((modn >> 8) & 3)];
    }
    if ((modn & 0x800) != 0) {
        glottal_flag = 4; // after a glottal stop
        glottal_reduce = glottal_reduce_tab2[@intCast((modn >> 8) & 3)];
    }

    var qix: i32 = wcmdq_head + 1;
    while (true) : (qix += 1) {
        if (qix >= N_WCMDQ) qix = 0;
        if (qix == wcmdq_tail) break;

        const cmd = wcmdq[@intCast(qix)][0];
        if (cmd == t.WCMD_SPECT) {
            end_wave = 0; // next wave generation is from another spectrum
            break;
        }
        if (cmd == t.WCMD_WAVE or cmd == t.WCMD_PAUSE)
            break; // next is not from spectrum, so continue until end of wave cycle
    }

    // round the length to a multiple of the stepsize
    var length2 = (length + STEPSIZE / 2) & ~@as(i32, 0x3f);
    if (length2 == 0) length2 = STEPSIZE;

    // add this length to any left over from the previous synth
    samplecount_start = samplecount;
    nsamples += length2;

    const length4 = @divTrunc(length2, 4);
    const l2f: f64 = @floatFromInt(length2);
    const l4f: f64 = @floatFromInt(length4);

    peaks[7].freq = shl(7800 *% v.freq[7] +% v.freqadd[7] *% 256, 8);
    peaks[8].freq = shl(9000 *% v.freq[8] +% v.freqadd[8] *% 256, 8);

    const nh: usize = @intCast(v.n_harmonic_peaks);

    for (0..8) |ix| {
        const p = &peaks[ix];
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
    if (wdata.pitch < 102400) wdata.pitch = 102400; // min pitch, 25 Hz  (25 << 12)

    while (out_ptr < out_end) {
        if (wcmdqUsed() <= 0) {
            if (echo_complete > 0) {
                // continue to play silence until echo is completed
                wf_resume = playSilence(echo_complete, wf_resume) != 0;
                if (wf_resume) return 0; // not yet finished
            }
            return 1; // queue empty, close sound channel
        }

        var result: i32 = 0;
        const q = &wcmdq[@intCast(wcmdq_head)];
        const length: i32 = @truncate(q[1]);
        if (trace_on and trace_nc < 60) {
            trace_nc += 1;
            std.debug.print("CMD {d} len={d} q3={x}\n", .{ q[0] & 0xff, length, q[3] });
        }

        switch (q[0] & 0xff) {
            t.WCMD_PITCH => setPitch(length, if (q[2] == 0) null else t.qToPtr([*]const u8, q[2]), @intCast(q[3] >> 16), @intCast(q[3] & 0xffff)),
            t.WCMD_PHONEME_ALIGNMENT => {},
            t.WCMD_PAUSE => {
                if (!wf_resume) echo_complete -= length;
                wdata.n_mix_wavefile = 0;
                wdata.amplitude_fmt = 100;
                result = playSilence(length, wf_resume);
            },
            t.WCMD_WAVE => {
                echo_complete = echo_length;
                wdata.n_mix_wavefile = 0;
                result = playWave(length, wf_resume, @intCast(q[2]), @intCast(q[3] & 0xff), @intCast(q[3] >> 8));
            },
            t.WCMD_WAVE2 => {
                // wave file to be played at the same time as synthesis
                wdata.mix_wave_amp = @intCast(q[3] >> 8);
                wdata.mix_wave_scale = @intCast(q[3] & 0xff);
                wdata.n_mix_wavefile = length & 0xffff;
                wdata.mix_wavefile_max = (length >> 16) & 0xffff;
                if (wdata.mix_wave_scale == 0) {
                    wdata.n_mix_wavefile *= 2;
                    wdata.mix_wavefile_max *= 2;
                }
                wdata.mix_wavefile_ix = 0;
                wdata.mix_wavefile_offset = 0;
                wdata.mix_wavefile = @intCast(q[2]);
            },
            t.WCMD_SPECT2, t.WCMD_SPECT => {
                // as WCMD_SPECT but stop any concurrent wave file
                if ((q[0] & 0xff) == t.WCMD_SPECT2) wdata.n_mix_wavefile = 0;
                echo_complete = echo_length;
                result = wavegen(length & 0xffff, @intCast(q[1] >> 16), wf_resume, t.qToPtr(*const Frame, q[2]), t.qToPtr(*const Frame, q[3]));
            },
            t.WCMD_MARKER => {},
            t.WCMD_AMPLITUDE => setAmplitude(length, if (q[2] == 0) null else t.qToPtr([*]const u8, q[2]), @intCast(q[3])),
            t.WCMD_VOICE => wavegenSetVoice(&t.voice),
            t.WCMD_EMBEDDED => setEmbedded(@intCast(q[1]), @intCast(q[2])),
            t.WCMD_FMT_AMPLITUDE => {
                wdata.amplitude_fmt = @intCast(q[1]);
                if (wdata.amplitude_fmt == 0) wdata.amplitude_fmt = 100; // percentage, but value=0 means 100%
            },
            else => @panic("wavegen command not supported"),
        }

        if (result == 0) {
            wcmdqIncHead();
            wf_resume = false;
        } else wf_resume = true;
    }

    return 0;
}

pub fn wavegenFill() i32 {
    return wavegenFill2();
}
