//! Voice, frame and command queue types of the synthesizer.
//!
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

/// A command passed from synthesize to wavegen through the queue.
pub const Command = union(enum) {
    /// formant synthesis between two frames
    spect: Spect,
    /// silence, length in samples
    pause: i32,
    /// play part of a wave sample from phondata
    wave: Wave,
    /// start a wave sample that plays along with the next spect commands
    wave2: Wave2,
    amplitude: Envelope,
    pitch: Pitch,
    marker: Marker,
    /// apply the current voice
    voice,
    embedded: Embedded,
    /// amplitude adjustment for the following frames, percent (0 = 100)
    fmt_amplitude: i32,
};

pub const Spect = struct {
    length: i32,
    modulation: i32,
    fr1: *Frame,
    fr2: *Frame,
    /// also stop a wave sample started by wave2
    stop_wave: bool,
};

pub const Wave = struct {
    length: i32,
    /// byte offset in phondata
    index: usize,
    scale: i32,
    amp: i32,
};

pub const Wave2 = struct {
    n_samples: i32,
    max_samples: i32,
    index: usize,
    scale: i32,
    amp: i32,
};

pub const Envelope = struct {
    /// filled in when the envelope's extent is known
    length: i32,
    env: ?[*]const u8,
    value: i32,
};

pub const Pitch = struct {
    /// filled in when the envelope's extent is known
    length: i32,
    env: ?[*]const u8,
    pitch1: i32,
    pitch2: i32,
};

pub const Marker = struct { type: i32, char_posn: i32, length: i32, value: i32 };

pub const Embedded = struct { cmd: i32, value: i32 };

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
/// State carried from one call to the next.
const State = struct {
    rom_pool: [MAX_ROM_FRAMES]Frame = @splat(.{}),
    rom_off: [MAX_ROM_FRAMES]u32 = undefined,
    n_rom: usize = 0,
};

var g: State = .{};

/// The frame record at byte offset `off` of phondata (same pointer for the
/// same offset, like the C pointer into phondata).
pub fn romFrame(off: usize) *Frame {
    for (0..g.n_rom) |i| {
        if (g.rom_off[i] == off) return &g.rom_pool[i];
    }
    std.debug.assert(g.n_rom < MAX_ROM_FRAMES);
    const b = phonemes.phondata;
    const fr = &g.rom_pool[g.n_rom];
    g.rom_off[g.n_rom] = @intCast(off);
    g.n_rom += 1;
    fr.* = .{};
    fr.frflags = phonemes.rd16(b, off);
    for (0..7) |i| fr.ffreq[i] = @bitCast(phonemes.rd16(b, off + 2 + i * 2));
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
