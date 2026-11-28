// Ported from eSpeak NG (synthesize.h, voice.h, wavegen.h and the frame
// access parts of synthdata.c): shared types, constants and state of the back
// end (phoneme list -> PCM).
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

//! Only the default formant synthesizer is ported (no Klatt, no mbrola, no
//! libsonic): the en-us voice has klattv[0] == 0 and speed 175.

const std = @import("std");
const phonemes = @import("phonemes.zig");
pub const defs = @import("translate_defs.zig");

pub const PhonemeList = defs.PhonemeList;
pub const PhonemeTab = phonemes.PhonemeTab;

pub const STEPSIZE = 64; // 2.9mS at 22 kHz sample rate
pub const N_SEQ_FRAMES = 25;
pub const N_WCMDQ = 170;
pub const MIN_WCMDQ = 25;
pub const N_ECHO_BUF = 5500;
pub const ENV_LEN = 128;
pub const N_PEAKS = 9;
pub const N_PHONEME_LIST = defs.N_PHONEME_LIST;
pub const N_TONE_ADJUST = 1000;

// flags set for frames within a spectrum sequence
pub const FRFLAG_KLATT: u16 = 0x01;
pub const FRFLAG_VOWEL_CENTRE: u16 = 0x02;
pub const FRFLAG_LEN_MOD: u16 = 0x04;
pub const FRFLAG_BREAK_LF: u16 = 0x08;
pub const FRFLAG_BREAK: u16 = 0x10;
pub const FRFLAG_FORMANT_RATE: u16 = 0x20;
pub const FRFLAG_MODULATE: u16 = 0x40;
pub const FRFLAG_DEFER_WAV: u16 = 0x80;
pub const FRFLAG_LEN_MOD2: u16 = 0x4000;
pub const FRFLAG_COPIED: u16 = 0x8000;

// wavegen commands
pub const WCMD_KLATT = 1;
pub const WCMD_KLATT2 = 2;
pub const WCMD_SPECT = 3;
pub const WCMD_SPECT2 = 4;
pub const WCMD_PAUSE = 5;
pub const WCMD_WAVE = 6;
pub const WCMD_WAVE2 = 7;
pub const WCMD_AMPLITUDE = 8;
pub const WCMD_PITCH = 9;
pub const WCMD_MARKER = 10;
pub const WCMD_VOICE = 11;
pub const WCMD_EMBEDDED = 12;
pub const WCMD_MBROLA_DATA = 13;
pub const WCMD_FMT_AMPLITUDE = 14;
pub const WCMD_SONIC_SPEED = 15;
pub const WCMD_PHONEME_ALIGNMENT = 16;

// embedded command numbers
pub const EMBED_P = 1; // pitch
pub const EMBED_S = 2; // speed (used in setlengths)
pub const EMBED_A = 3; // amplitude/volume
pub const EMBED_R = 4; // pitch range/expression
pub const EMBED_H = 5; // echo/reverberation
pub const EMBED_T = 6; // different tone for announcing punctuation (not used)
pub const EMBED_I = 7; // sound icon
pub const EMBED_S2 = 8; // speed (used in synthesize)
pub const EMBED_Y = 9; // say-as commands
pub const EMBED_M = 10; // mark name
pub const EMBED_U = 11; // audio uri
pub const EMBED_B = 12; // break
pub const EMBED_F = 13; // emphasis
pub const N_EMBEDDED_VALUES = 15;

// espeak_EVENT_TYPE (only the values used for queue markers)
pub const espeakEVENT_WORD = 1;
pub const espeakEVENT_SENTENCE = 2;
pub const espeakEVENT_MARK = 3;
pub const espeakEVENT_PLAY = 4;
pub const espeakEVENT_END = 5;
pub const espeakEVENT_PHONEME = 7;

/// One spectrum frame (frame_t / frame_t2 in synthesize.h).  The compiled
/// phondata stores them as 44 byte records (64 byte with Klatt data); they are
/// decoded on first use (see `romFrame`) so that a frame keeps its identity
/// (pointer) like the C pointer into phondata.
pub const Frame = struct {
    frflags: u16 = 0,
    ffreq: [7]i16 = @splat(0),
    length: u8 = 0,
    rms: u8 = 0,
    fheight: [8]u8 = @splat(0),
    fwidth: [6]u8 = @splat(0), // width/4  f0-5
    fright: [3]u8 = @splat(0), // width/4  f0-2
    bw: [4]u8 = @splat(0),
    klattp: [5]u8 = @splat(0),
};

pub const FrameRef = struct {
    length: i16 = 0,
    frflags: u16 = 0,
    frame: ?*Frame = null,
};

pub const FmtParams = struct {
    fmt_control: i32 = 0,
    use_vowelin: i32 = 0,
    fmt_addr: i32 = 0,
    fmt_length: i32 = 0,
    fmt_amp: i32 = 0,
    fmt2_addr: i32 = 0,
    fmt2_lenadj: i32 = 0,
    wav_addr: i32 = 0,
    wav_amp: i32 = 0,
    transition0: i32 = 0,
    transition1: i32 = 0,
    std_length: i32 = 0,
};

pub const SpeedFactors = struct {
    pause_factor: i32 = 0,
    clause_pause_factor: i32 = 0,
    min_pause: u32 = 0,
    wav_factor: i32 = 0,
    lenmod_factor: i32 = 0,
    lenmod2_factor: i32 = 0,
    min_sample_len: i32 = 0,
    fast_settings: i32 = 0,
};

/// voice_t (voice.h): the fields used by the back end and CalcLengths.
pub const Voice = struct {
    pitch_base: i32 = 0, // pitch adjustment from the voice, <<12
    pitch_range: i32 = 0, // standard = 0x1000
    speedf1: i32 = 256,
    speedf2: i32 = 238,
    speedf3: i32 = 232,
    speed_percent: i32 = 100,
    flutter: i32 = 64,
    roughness: i32 = 2,
    echo_delay: i32 = 0,
    echo_amp: i32 = 0,
    n_harmonic_peaks: i32 = 5,
    peak_shape: i32 = 0,
    voicing: i32 = 64,
    formant_factor: i32 = 256,
    consonant_amp: i32 = 100,
    consonant_ampv: i32 = 100,
    samplerate: i32 = 22050,
    klattv: [8]i32 = @splat(0),
    freq: [N_PEAKS]i32 = @splat(256),
    height: [N_PEAKS]i32 = @splat(256),
    width: [N_PEAKS]i32 = @splat(256),
    freqadd: [N_PEAKS]i32 = @splat(0),
    freq2: [N_PEAKS]i32 = @splat(256), // copy of freq[], before the pitch adjustment
    height2: [N_PEAKS]i32 = @splat(256),
    breath: [N_PEAKS]i32 = @splat(0),
    breathw: [N_PEAKS]i32 = @splat(0),
    tone_adjust: [N_TONE_ADJUST]u8 = @splat(170),
};

// ---- shared state ----

/// The voice (voice in voice.c).
pub var voice: Voice = .{};
pub var samplerate: i32 = 22050;
/// translator->langopts.param[] (LOPT_* order)
pub var lang_param: [18]i32 = @splat(0);
pub var speed: SpeedFactors = .{};
pub var embedded_value: [N_EMBEDDED_VALUES]i32 = @splat(0);
pub var embedded_list: [64]u32 = @splat(0);
/// formant_rate[] adjusted for the sample rate (voices.c)
pub var formant_rate: [9]i32 = .{ 240, 170, 170, 170, 170, 170, 170, 170, 170 };

/// the phonemes of the clause being generated
pub var n_phoneme_list: usize = 0;
pub var phoneme_list: [N_PHONEME_LIST + 4]PhonemeList = @splat(.{});

// ---- spectrum frames decoded from phondata ----

const MAX_ROM_FRAMES = 4096;
var rom_pool: [MAX_ROM_FRAMES]Frame = @splat(.{});
var rom_off: [MAX_ROM_FRAMES]u32 = undefined;
var n_rom: usize = 0;

fn rd16(b: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, b[off..][0..2], .little);
}

/// The frame record at byte offset `off` of phondata (same pointer for the
/// same offset, like the C pointer into phondata).
pub fn romFrame(off: usize) *Frame {
    for (0..n_rom) |i| {
        if (rom_off[i] == off) return &rom_pool[i];
    }
    std.debug.assert(n_rom < MAX_ROM_FRAMES);
    const b = phonemes.phondata;
    const fr = &rom_pool[n_rom];
    rom_off[n_rom] = @intCast(off);
    n_rom += 1;
    fr.* = .{};
    fr.frflags = rd16(b, off);
    for (0..7) |i| fr.ffreq[i] = @bitCast(rd16(b, off + 2 + i * 2));
    fr.length = b[off + 16];
    fr.rms = b[off + 17];
    for (0..8) |i| fr.fheight[i] = b[off + 18 + i];
    for (0..6) |i| fr.fwidth[i] = b[off + 26 + i];
    for (0..3) |i| fr.fright[i] = b[off + 32 + i];
    for (0..4) |i| fr.bw[i] = b[off + 35 + i];
    for (0..5) |i| fr.klattp[i] = b[off + 39 + i];
    return fr;
}

// ---- helpers for pointers in the command queue ----

pub inline fn s16(x: i32) i16 {
    return @truncate(x);
}

pub inline fn u8t(x: i32) u8 {
    const u: u32 = @bitCast(x);
    return @truncate(u);
}

pub inline fn ptrToQ(p: anytype) isize {
    return @bitCast(@intFromPtr(p));
}

pub inline fn qToPtr(comptime T: type, v: isize) T {
    return @ptrFromInt(@as(usize, @bitCast(v)));
}
