//! Voice, frame and command queue types of the synthesizer.
//!
//! Only the default formant synthesizer is ported (no Klatt, no mbrola, no
//! libsonic): the en-us voice has klattv[0] == 0 and speed 175.

const std = @import("std");
const phoneme_table = @import("../phonemes/table.zig");
pub const text_types = @import("../text/types.zig");

pub const Phoneme = text_types.Phoneme;
pub const PhonemeDef = phoneme_table.PhonemeDef;

pub const step_size = 64; // 2.9mS at 22 kHz sample rate
pub const max_seq_frames = 25;
pub const max_wcmdq = 170;
pub const min_wcmdq = 25;
pub const max_echo_buf = 5500;
pub const env_len = 128;
pub const max_peaks = 9;
pub const max_phoneme_list = text_types.max_phoneme_list;
pub const max_tone_adjust = 1000;

// flags set for frames within a spectrum sequence
/// Flags of a spectrum frame (from phondata, and set while synthesising).
pub const FrameFlags = packed struct(u16) {
    /// the frame has Klatt parameters (a 64 byte record, not 44)
    klatt: bool = false,
    vowel_centre: bool = false,
    len_mod: bool = false,
    /// a break in the sequence, for the low formants
    seq_break_lf: bool = false,
    /// a break in the sequence: don't merge with the next frame
    seq_break: bool = false,
    formant_rate: bool = false,
    modulate: bool = false,
    defer_wav: bool = false,
    _unused8: u6 = 0,
    len_mod2: bool = false,
    /// a copy, which may be changed
    copied: bool = false,

    pub fn bits(f: FrameFlags) u16 {
        return @bitCast(f);
    }
};

comptime {
    std.debug.assert(@as(u16, @bitCast(FrameFlags{ .defer_wav = true })) == 0x80);
    std.debug.assert(@as(u16, @bitCast(FrameFlags{ .copied = true })) == 0x8000);
}

/// A command passed from synthesize to wavegen through the queue.
pub const Command = union(enum) {
    /// formant synthesis between two frames
    spectrum: Spectrum,
    /// silence, length in samples
    pause: i32,
    /// play part of a wave sample from phondata
    wave: Wave,
    /// start a wave sample that plays along with the next spect commands
    mixed_wave: MixedWave,
    amplitude: Envelope,
    pitch: Pitch,
    marker: Marker,
    /// apply the current voice
    voice,
    embedded: Embedded,
    /// amplitude adjustment for the following frames, percent (0 = 100)
    fmt_amplitude: i32,
};

pub const Spectrum = struct {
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

pub const MixedWave = struct {
    n_samples: i32,
    max_samples: i32,
    index: usize,
    scale: i32,
    amp: i32,
};

/// A pitch or amplitude envelope: its value at each of env_len steps.
pub const EnvelopeShape = *const [env_len]u8;

pub const Envelope = struct {
    /// filled in when the envelope's extent is known
    length: i32,
    env: ?EnvelopeShape,
    value: i32,
};

pub const Pitch = struct {
    /// filled in when the envelope's extent is known
    length: i32,
    env: EnvelopeShape,
    pitch1: i32,
    pitch2: i32,
};

pub const Marker = struct { type: i32, char_posn: i32, length: i32, value: i32 };

pub const Embedded = struct { cmd: i32, value: i32 };

// embedded command numbers
pub const embed_p = 1; // pitch
pub const embed_s = 2; // speed (used in setlengths)
pub const embed_a = 3; // amplitude/volume
pub const embed_r = 4; // pitch range/expression
pub const embed_h = 5; // echo/reverberation
pub const embed_t = 6; // different tone for announcing punctuation (not used)
pub const embed_i = 7; // sound icon
pub const embed_s2 = 8; // speed (used in synthesize)
pub const embed_y = 9; // say-as commands
pub const embed_m = 10; // mark name
pub const embed_u = 11; // audio uri
pub const embed_b = 12; // break
pub const embed_f = 13; // emphasis
pub const max_embedded_values = 15;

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
    frflags: FrameFlags = .{},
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
    frflags: FrameFlags = .{},
    frame: ?*Frame = null,
};

pub const SoundParams = struct {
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
    freq: [max_peaks]i32 = @splat(256),
    height: [max_peaks]i32 = @splat(256),
    width: [max_peaks]i32 = @splat(256),
    freqadd: [max_peaks]i32 = @splat(0),
    freq2: [max_peaks]i32 = @splat(256), // copy of freq[], before the pitch adjustment
    height2: [max_peaks]i32 = @splat(256),
    breath: [max_peaks]i32 = @splat(0),
    breathw: [max_peaks]i32 = @splat(0),
    tone_adjust: [max_tone_adjust]u8 = @splat(170),
};

/// A synthesiser: its voice and its state from one sample to the next.
pub const Synth = struct {
    generator: @import("generator.zig").State = .{},
    commands: @import("commands.zig").State = .{},
    /// The voice (voice in voice.c).
    voice: Voice = .{},
    samplerate: i32 = 22050,
    /// translator->langopts.param[] (LOPT_* order)
    lang_param: [18]i32 = @splat(0),
    speed: SpeedFactors = .{},
    embedded_value: [max_embedded_values]i32 = @splat(0),
    embedded_list: [64]u32 = @splat(0),
    /// formant_rate[] adjusted for the sample rate (voices.c)
    formant_rate: [9]i32 = .{ 240, 170, 170, 170, 170, 170, 170, 170, 170 },
    frames: FramePool = .{},
};

// ---- spectrum frames decoded from phondata ----

const max_rom_frames = 4096;

/// Frames decoded from phondata, so that a frame always has the same address.
pub const FramePool = struct {
    rom_pool: [max_rom_frames]Frame = @splat(.{}),
    rom_off: [max_rom_frames]u32 = undefined,
    n_rom: usize = 0,
};

/// The frame record at byte offset `off` of phondata (same pointer for the
/// same offset, like the C pointer into phondata).
pub fn romFrame(synth: *Synth, off: usize) *Frame {
    const g = &synth.frames;
    for (0..g.n_rom) |i| {
        if (g.rom_off[i] == off) return &g.rom_pool[i];
    }
    std.debug.assert(g.n_rom < max_rom_frames);
    const b = phoneme_table.phondata;
    const fr = &g.rom_pool[g.n_rom];
    g.rom_off[g.n_rom] = @intCast(off);
    g.n_rom += 1;
    fr.* = .{};
    fr.frflags = @bitCast(phoneme_table.rd16(b, off));
    for (0..7) |i| fr.ffreq[i] = @bitCast(phoneme_table.rd16(b, off + 2 + i * 2));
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
