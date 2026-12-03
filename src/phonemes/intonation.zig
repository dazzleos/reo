//! Pitch (intonation) calculation for a clause: calcPitches() assigns
//! pitch1/pitch2/env/stresslevel to the vowels of the phoneme list.
//!
//! The pitches of tone languages (vi, zh, hak) are not ported: this port is
//! English only.
//!
//! The tunes come from the compiled `intonations` file (an array of 68 byte
//! TUNE records), embedded as the module "intonations".

const std = @import("std");
const types = @import("../text/types.zig");
const translator = @import("../text/translator.zig");
const phoneme_table = @import("table.zig");
const program = @import("program.zig");

const Translator = translator.Translator;
const Phoneme = types.Phoneme;

pub const intonations_bytes: []const u8 = @embedFile("intonations");

// bits in Syllable.flags
const syl_rise = 1;
const syl_emphasis = 2;
const syl_end_clause = 4;

const Syllable = struct {
    stress: u8 = 0,
    env: u8 = 0,
    flags: u8 = 0, // bit 0=pitch rising, bit1=emphasized, bit2=end of clause
    nextph_type: types.PhonemeType = .pause,
    pitch1: u8 = 0,
    pitch2: u8 = 0,
};

/// One tune record of the intonations file.
pub const Tune = struct {
    name: [12]u8,
    flags: [4]u8,
    head_extend: [8]i8,

    prehead_start: u8,
    prehead_end: u8,
    stressed_env: u8,
    stressed_drop: u8,
    secondary_drop: u8,
    unstressed_shape: u8,

    onset: u8,
    head_start: u8,
    head_end: u8,
    head_last: u8,

    head_max_steps: u8,
    n_head_extend: u8,

    unstr_start: [3]i8, // for: onset, head, last
    unstr_end: [3]i8,

    nucleus0_env: u8, // pitch envelope, tonic syllable is at end, no tail
    nucleus0_max: u8,
    nucleus0_min: u8,

    nucleus1_env: u8, // when followed by a tail
    nucleus1_max: u8,
    nucleus1_min: u8,
    tail_start: u8,
    tail_end: u8,

    split_nucleus_env: u8,
    split_nucleus_max: u8,
    split_nucleus_min: u8,
    split_tail_start: u8,
    split_tail_end: u8,
    split_tune: u8,
};

/// sizeof(TUNE) in the intonations file
pub const tune_size = 68;

/// The number of the tune called `name` in the intonations file, or null.
pub fn lookupTune(name: []const u8) ?u8 {
    var ix: usize = 0;
    while ((ix + 1) * tune_size <= intonations_bytes.len) : (ix += 1) {
        const tune_name = std.mem.sliceTo(intonations_bytes[ix * tune_size ..][0..12], 0);
        if (std.mem.eql(u8, tune_name, name)) return @intCast(ix);
    }
    return null;
}

/// Decode tune number `ix` of the intonations file.
pub fn getTune(ix: usize) Tune {
    const b = intonations_bytes[ix * tune_size ..][0..tune_size];
    var t: Tune = undefined;
    @memcpy(&t.name, b[0..12]);
    @memcpy(&t.flags, b[12..16]);
    for (0..8) |k| t.head_extend[k] = @bitCast(b[16 + k]);
    t.prehead_start = b[24];
    t.prehead_end = b[25];
    t.stressed_env = b[26];
    t.stressed_drop = b[27];
    t.secondary_drop = b[28];
    t.unstressed_shape = b[29];
    t.onset = b[30];
    t.head_start = b[31];
    t.head_end = b[32];
    t.head_last = b[33];
    t.head_max_steps = b[34];
    t.n_head_extend = b[35];
    for (0..3) |k| {
        t.unstr_start[k] = @bitCast(b[36 + k]);
        t.unstr_end[k] = @bitCast(b[39 + k]);
    }
    t.nucleus0_env = b[42];
    t.nucleus0_max = b[43];
    t.nucleus0_min = b[44];
    t.nucleus1_env = b[45];
    t.nucleus1_max = b[46];
    t.nucleus1_min = b[47];
    t.tail_start = b[48];
    t.tail_end = b[49];
    t.split_nucleus_env = b[50];
    t.split_nucleus_max = b[51];
    t.split_nucleus_min = b[52];
    t.split_tail_start = b[53];
    t.split_tail_end = b[54];
    t.split_tune = b[55];
    return t;
}

/// Pitch data for tone types
pub const PITCHfall = 0;
pub const PITCHrise = 2;
pub const PITCHfrise = 4; // and 3 must be for the variant preceded by 'r'
pub const PITCHfrise2 = 6; // and 5 must be the 'r' variant

pub const env_len = 128; // length of pitch envelopes
pub const max_envelope_data = 20;

pub const env_fall: [128]u8 = .{
    0xff, 0xfd, 0xfa, 0xf8, 0xf6, 0xf4, 0xf2, 0xf0, 0xee, 0xec, 0xea, 0xe8, 0xe6, 0xe4, 0xe2, 0xe0,
    0xde, 0xdc, 0xda, 0xd8, 0xd6, 0xd4, 0xd2, 0xd0, 0xce, 0xcc, 0xca, 0xc8, 0xc6, 0xc4, 0xc2, 0xc0,
    0xbe, 0xbc, 0xba, 0xb8, 0xb6, 0xb4, 0xb2, 0xb0, 0xae, 0xac, 0xaa, 0xa8, 0xa6, 0xa4, 0xa2, 0xa0,
    0x9e, 0x9c, 0x9a, 0x98, 0x96, 0x94, 0x92, 0x90, 0x8e, 0x8c, 0x8a, 0x88, 0x86, 0x84, 0x82, 0x80,
    0x7e, 0x7c, 0x7a, 0x78, 0x76, 0x74, 0x72, 0x70, 0x6e, 0x6c, 0x6a, 0x68, 0x66, 0x64, 0x62, 0x60,
    0x5e, 0x5c, 0x5a, 0x58, 0x56, 0x54, 0x52, 0x50, 0x4e, 0x4c, 0x4a, 0x48, 0x46, 0x44, 0x42, 0x40,
    0x3e, 0x3c, 0x3a, 0x38, 0x36, 0x34, 0x32, 0x30, 0x2e, 0x2c, 0x2a, 0x28, 0x26, 0x24, 0x22, 0x20,
    0x1e, 0x1c, 0x1a, 0x18, 0x16, 0x14, 0x12, 0x10, 0x0e, 0x0c, 0x0a, 0x08, 0x06, 0x04, 0x02, 0x00,
};

const env_rise: [128]u8 = .{
    0x00, 0x02, 0x04, 0x06, 0x08, 0x0a, 0x0c, 0x0e, 0x10, 0x12, 0x14, 0x16, 0x18, 0x1a, 0x1c, 0x1e,
    0x20, 0x22, 0x24, 0x26, 0x28, 0x2a, 0x2c, 0x2e, 0x30, 0x32, 0x34, 0x36, 0x38, 0x3a, 0x3c, 0x3e,
    0x40, 0x42, 0x44, 0x46, 0x48, 0x4a, 0x4c, 0x4e, 0x50, 0x52, 0x54, 0x56, 0x58, 0x5a, 0x5c, 0x5e,
    0x60, 0x62, 0x64, 0x66, 0x68, 0x6a, 0x6c, 0x6e, 0x70, 0x72, 0x74, 0x76, 0x78, 0x7a, 0x7c, 0x7e,
    0x80, 0x82, 0x84, 0x86, 0x88, 0x8a, 0x8c, 0x8e, 0x90, 0x92, 0x94, 0x96, 0x98, 0x9a, 0x9c, 0x9e,
    0xa0, 0xa2, 0xa4, 0xa6, 0xa8, 0xaa, 0xac, 0xae, 0xb0, 0xb2, 0xb4, 0xb6, 0xb8, 0xba, 0xbc, 0xbe,
    0xc0, 0xc2, 0xc4, 0xc6, 0xc8, 0xca, 0xcc, 0xce, 0xd0, 0xd2, 0xd4, 0xd6, 0xd8, 0xda, 0xdc, 0xde,
    0xe0, 0xe2, 0xe4, 0xe6, 0xe8, 0xea, 0xec, 0xee, 0xf0, 0xf2, 0xf4, 0xf6, 0xf8, 0xfa, 0xfd, 0xff,
};

const env_frise: [128]u8 = .{
    0xff, 0xf4, 0xea, 0xe0, 0xd6, 0xcc, 0xc3, 0xba, 0xb1, 0xa8, 0x9f, 0x97, 0x8f, 0x87, 0x7f, 0x78,
    0x71, 0x6a, 0x63, 0x5c, 0x56, 0x50, 0x4a, 0x44, 0x3f, 0x39, 0x34, 0x2f, 0x2b, 0x26, 0x22, 0x1e,
    0x1a, 0x17, 0x13, 0x10, 0x0d, 0x0b, 0x08, 0x06, 0x04, 0x02, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x07, 0x08, 0x0a, 0x0c, 0x0e, 0x10, 0x13, 0x15, 0x17,
    0x1a, 0x1d, 0x1f, 0x22, 0x25, 0x28, 0x2c, 0x2e, 0x30, 0x32, 0x34, 0x36, 0x39, 0x3b, 0x3d, 0x40,
    0x42, 0x45, 0x47, 0x4a, 0x4c, 0x4f, 0x51, 0x54, 0x57, 0x5a, 0x5d, 0x5f, 0x62, 0x65, 0x68, 0x6b,
    0x6e, 0x71, 0x74, 0x78, 0x7b, 0x7e, 0x81, 0x85, 0x88, 0x8b, 0x8f, 0x92, 0x96, 0x99, 0x9d, 0xa0,
    0xa4, 0xa8, 0xac, 0xaf, 0xb3, 0xb7, 0xbb, 0xbf, 0xc3, 0xc7, 0xcb, 0xcf, 0xd3, 0xd7, 0xdb, 0xe0,
};

const env_r_frise: [128]u8 = .{
    0xcf, 0xcc, 0xc9, 0xc6, 0xc3, 0xc0, 0xbd, 0xb9, 0xb4, 0xb0, 0xab, 0xa7, 0xa2, 0x9c, 0x97, 0x92,
    0x8c, 0x86, 0x81, 0x7b, 0x75, 0x6f, 0x69, 0x63, 0x5d, 0x57, 0x50, 0x4a, 0x44, 0x3e, 0x38, 0x33,
    0x2d, 0x27, 0x22, 0x1c, 0x17, 0x12, 0x0d, 0x08, 0x04, 0x02, 0x02, 0x01, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x01, 0x01, 0x02, 0x03, 0x04, 0x05, 0x07, 0x08, 0x0a, 0x0c, 0x0d, 0x0f, 0x12, 0x14, 0x16,
    0x19, 0x1b, 0x1e, 0x21, 0x24, 0x27, 0x2a, 0x2d, 0x30, 0x34, 0x36, 0x38, 0x3a, 0x3c, 0x3f, 0x41,
    0x43, 0x46, 0x48, 0x4b, 0x4d, 0x50, 0x52, 0x55, 0x58, 0x5a, 0x5d, 0x60, 0x63, 0x66, 0x69, 0x6c,
    0x6f, 0x72, 0x75, 0x78, 0x7b, 0x7e, 0x81, 0x85, 0x88, 0x8b, 0x8f, 0x92, 0x96, 0x99, 0x9d, 0xa0,
    0xa4, 0xa8, 0xac, 0xaf, 0xb3, 0xb7, 0xbb, 0xbf, 0xc3, 0xc7, 0xcb, 0xcf, 0xd3, 0xd7, 0xdb, 0xe0,
};

const env_frise2: [128]u8 = .{
    0xff, 0xf9, 0xf4, 0xee, 0xe9, 0xe4, 0xdf, 0xda, 0xd5, 0xd0, 0xcb, 0xc6, 0xc1, 0xbd, 0xb8, 0xb3,
    0xaf, 0xaa, 0xa6, 0xa1, 0x9d, 0x99, 0x95, 0x90, 0x8c, 0x88, 0x84, 0x80, 0x7d, 0x79, 0x75, 0x71,
    0x6e, 0x6a, 0x67, 0x63, 0x60, 0x5d, 0x59, 0x56, 0x53, 0x50, 0x4d, 0x4a, 0x47, 0x44, 0x41, 0x3e,
    0x3c, 0x39, 0x37, 0x34, 0x32, 0x2f, 0x2d, 0x2b, 0x28, 0x26, 0x24, 0x22, 0x20, 0x1e, 0x1c, 0x1a,
    0x19, 0x17, 0x15, 0x14, 0x12, 0x11, 0x0f, 0x0e, 0x0d, 0x0c, 0x0a, 0x09, 0x08, 0x07, 0x06, 0x05,
    0x05, 0x04, 0x03, 0x02, 0x02, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x01, 0x02, 0x02, 0x03, 0x04, 0x04, 0x05, 0x06, 0x07, 0x08,
    0x09, 0x0a, 0x0b, 0x0c, 0x0e, 0x0f, 0x10, 0x12, 0x13, 0x15, 0x17, 0x18, 0x1a, 0x1c, 0x1e, 0x20,
};

const env_r_frise2: [128]u8 = .{
    0xd0, 0xce, 0xcd, 0xcc, 0xca, 0xc8, 0xc7, 0xc5, 0xc3, 0xc1, 0xc0, 0xbd, 0xbb, 0xb8, 0xb5, 0xb3,
    0xb0, 0xad, 0xaa, 0xa7, 0xa3, 0xa0, 0x9d, 0x99, 0x96, 0x92, 0x8f, 0x8b, 0x87, 0x84, 0x80, 0x7c,
    0x78, 0x74, 0x70, 0x6d, 0x69, 0x65, 0x61, 0x5d, 0x59, 0x55, 0x51, 0x4d, 0x4a, 0x46, 0x42, 0x3e,
    0x3b, 0x37, 0x34, 0x31, 0x2f, 0x2d, 0x2a, 0x28, 0x26, 0x24, 0x22, 0x20, 0x1e, 0x1c, 0x1a, 0x19,
    0x17, 0x15, 0x14, 0x12, 0x11, 0x0f, 0x0e, 0x0d, 0x0c, 0x0a, 0x09, 0x08, 0x07, 0x06, 0x05, 0x05,
    0x04, 0x03, 0x02, 0x02, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x01, 0x02, 0x02, 0x03, 0x04, 0x04, 0x05, 0x06, 0x07, 0x08,
    0x09, 0x0a, 0x0b, 0x0c, 0x0e, 0x0f, 0x10, 0x12, 0x13, 0x15, 0x17, 0x18, 0x1a, 0x1c, 0x1e, 0x20,
};

const env_risefall: [128]u8 = .{
    0x98, 0x99, 0x99, 0x9a, 0x9c, 0x9d, 0x9f, 0xa1, 0xa4, 0xa7, 0xa9, 0xac, 0xb0, 0xb3, 0xb6, 0xba,
    0xbe, 0xc1, 0xc5, 0xc9, 0xcd, 0xd1, 0xd4, 0xd8, 0xdc, 0xdf, 0xe3, 0xe6, 0xea, 0xed, 0xf0, 0xf2,
    0xf5, 0xf7, 0xf9, 0xfb, 0xfc, 0xfd, 0xfe, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xfe, 0xfd,
    0xfb, 0xfa, 0xf8, 0xf6, 0xf3, 0xf1, 0xee, 0xec, 0xe9, 0xe6, 0xe4, 0xe0, 0xdd, 0xda, 0xd7, 0xd3,
    0xd0, 0xcc, 0xc8, 0xc4, 0xc0, 0xbc, 0xb8, 0xb4, 0xb0, 0xac, 0xa7, 0xa3, 0x9f, 0x9a, 0x96, 0x91,
    0x8d, 0x88, 0x84, 0x7f, 0x7b, 0x76, 0x72, 0x6d, 0x69, 0x65, 0x60, 0x5c, 0x58, 0x54, 0x50, 0x4c,
    0x48, 0x44, 0x40, 0x3c, 0x39, 0x35, 0x32, 0x2f, 0x2b, 0x28, 0x26, 0x23, 0x20, 0x1d, 0x1a, 0x17,
    0x15, 0x12, 0x0f, 0x0d, 0x0a, 0x08, 0x07, 0x05, 0x03, 0x02, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
};

const env_rise2: [128]u8 = .{
    0x00, 0x00, 0x00, 0x00, 0x01, 0x01, 0x01, 0x02, 0x02, 0x03, 0x03, 0x04, 0x04, 0x05, 0x06, 0x06,
    0x07, 0x08, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0c, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12, 0x13, 0x14,
    0x16, 0x17, 0x18, 0x19, 0x1b, 0x1c, 0x1d, 0x1f, 0x20, 0x22, 0x23, 0x25, 0x26, 0x28, 0x29, 0x2b,
    0x2d, 0x2f, 0x30, 0x32, 0x34, 0x36, 0x38, 0x3a, 0x3c, 0x3e, 0x40, 0x42, 0x44, 0x47, 0x49, 0x4b,
    0x4e, 0x50, 0x52, 0x55, 0x57, 0x5a, 0x5d, 0x5f, 0x62, 0x65, 0x67, 0x6a, 0x6d, 0x70, 0x73, 0x76,
    0x79, 0x7c, 0x7f, 0x82, 0x86, 0x89, 0x8c, 0x90, 0x93, 0x96, 0x9a, 0x9d, 0xa0, 0xa3, 0xa6, 0xa9,
    0xac, 0xaf, 0xb2, 0xb5, 0xb8, 0xbb, 0xbe, 0xc1, 0xc4, 0xc7, 0xca, 0xcd, 0xd0, 0xd3, 0xd6, 0xd9,
    0xdc, 0xdf, 0xe2, 0xe4, 0xe7, 0xe9, 0xec, 0xee, 0xf0, 0xf2, 0xf4, 0xf6, 0xf8, 0xfa, 0xfb, 0xfd,
};

const env_fall2: [128]u8 = .{
    0xfe, 0xfe, 0xfd, 0xfd, 0xfc, 0xfb, 0xfb, 0xfa, 0xfa, 0xf9, 0xf8, 0xf8, 0xf7, 0xf7, 0xf6, 0xf6,
    0xf5, 0xf4, 0xf4, 0xf3, 0xf3, 0xf2, 0xf2, 0xf1, 0xf0, 0xf0, 0xef, 0xee, 0xee, 0xed, 0xec, 0xeb,
    0xea, 0xea, 0xe9, 0xe8, 0xe7, 0xe6, 0xe5, 0xe4, 0xe3, 0xe2, 0xe1, 0xe0, 0xde, 0xdd, 0xdc, 0xdb,
    0xd9, 0xd8, 0xd6, 0xd5, 0xd3, 0xd2, 0xd0, 0xce, 0xcc, 0xcb, 0xc9, 0xc7, 0xc5, 0xc3, 0xc0, 0xbe,
    0xbc, 0xb9, 0xb7, 0xb5, 0xb2, 0xaf, 0xad, 0xaa, 0xa7, 0xa4, 0xa1, 0x9e, 0x9a, 0x97, 0x94, 0x90,
    0x8d, 0x89, 0x85, 0x81, 0x7d, 0x79, 0x75, 0x71, 0x6d, 0x68, 0x64, 0x61, 0x5e, 0x5b, 0x57, 0x54,
    0x51, 0x4d, 0x4a, 0x46, 0x43, 0x40, 0x3c, 0x39, 0x35, 0x32, 0x2e, 0x2a, 0x27, 0x23, 0x1f, 0x1c,
    0x18, 0x14, 0x11, 0x0d, 0x0b, 0x09, 0x07, 0x05, 0x04, 0x03, 0x02, 0x01, 0x00, 0x00, 0x00, 0x00,
};

const env_fallrise3: [128]u8 = .{
    0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xfe, 0xfd, 0xfc, 0xfa, 0xf8, 0xf6, 0xf4, 0xf1, 0xee, 0xeb,
    0xe8, 0xe5, 0xe1, 0xde, 0xda, 0xd6, 0xd2, 0xcd, 0xc9, 0xc4, 0xbf, 0xba, 0xb6, 0xb0, 0xab, 0xa6,
    0xa1, 0x9c, 0x96, 0x91, 0x8b, 0x86, 0x80, 0x7b, 0x75, 0x6f, 0x6a, 0x64, 0x5f, 0x59, 0x54, 0x4f,
    0x49, 0x44, 0x3f, 0x3a, 0x35, 0x30, 0x2b, 0x26, 0x22, 0x1d, 0x19, 0x15, 0x11, 0x0d, 0x0a, 0x07,
    0x04, 0x03, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x01, 0x02, 0x04, 0x05,
    0x07, 0x09, 0x0b, 0x0d, 0x10, 0x12, 0x15, 0x18, 0x1b, 0x1e, 0x22, 0x25, 0x29, 0x2d, 0x31, 0x35,
    0x3a, 0x3e, 0x43, 0x48, 0x4c, 0x51, 0x57, 0x5b, 0x5e, 0x62, 0x65, 0x68, 0x6b, 0x6e, 0x71, 0x74,
    0x76, 0x78, 0x7b, 0x7c, 0x7e, 0x80, 0x81, 0x82, 0x83, 0x83, 0x84, 0x84, 0x83, 0x83, 0x82, 0x81,
};

const env_fallrise4: [128]u8 = .{
    0x72, 0x72, 0x71, 0x71, 0x70, 0x6f, 0x6d, 0x6c, 0x6a, 0x68, 0x66, 0x64, 0x61, 0x5f, 0x5c, 0x5a,
    0x57, 0x54, 0x51, 0x4e, 0x4b, 0x48, 0x45, 0x42, 0x3f, 0x3b, 0x38, 0x35, 0x32, 0x2f, 0x2c, 0x29,
    0x26, 0x23, 0x20, 0x1d, 0x1b, 0x18, 0x16, 0x14, 0x12, 0x10, 0x0e, 0x0c, 0x0b, 0x0a, 0x09, 0x08,
    0x07, 0x07, 0x07, 0x07, 0x07, 0x06, 0x05, 0x05, 0x05, 0x05, 0x05, 0x05, 0x05, 0x05, 0x05, 0x06,
    0x07, 0x07, 0x08, 0x09, 0x0a, 0x0c, 0x0d, 0x0f, 0x10, 0x12, 0x14, 0x16, 0x18, 0x1b, 0x1d, 0x20,
    0x23, 0x26, 0x29, 0x2c, 0x2f, 0x33, 0x37, 0x3b, 0x3f, 0x43, 0x47, 0x4c, 0x51, 0x56, 0x5b, 0x60,
    0x65, 0x6a, 0x6f, 0x74, 0x79, 0x7f, 0x84, 0x89, 0x8f, 0x95, 0x9b, 0xa1, 0xa7, 0xad, 0xb3, 0xba,
    0xc0, 0xc7, 0xce, 0xd5, 0xdc, 0xe3, 0xea, 0xf1, 0xf5, 0xf7, 0xfa, 0xfc, 0xfd, 0xfe, 0xff, 0xff,
};

const env_risefallrise: [128]u8 = .{
    0x7f, 0x7f, 0x7f, 0x80, 0x81, 0x83, 0x84, 0x87, 0x89, 0x8c, 0x8f, 0x92, 0x96, 0x99, 0x9d, 0xa1,
    0xa5, 0xaa, 0xae, 0xb2, 0xb7, 0xbb, 0xc0, 0xc5, 0xc9, 0xcd, 0xd2, 0xd6, 0xda, 0xde, 0xe2, 0xe6,
    0xea, 0xed, 0xf0, 0xf3, 0xf5, 0xf8, 0xfa, 0xfb, 0xfc, 0xfd, 0xfe, 0xfe, 0xfd, 0xfc, 0xfb, 0xf9,
    0xf7, 0xf4, 0xf0, 0xec, 0xe7, 0xe2, 0xdc, 0xd5, 0xce, 0xc6, 0xbd, 0xb4, 0xa9, 0x9e, 0x92, 0x88,
    0x82, 0x7d, 0x77, 0x72, 0x6c, 0x66, 0x60, 0x5a, 0x54, 0x4e, 0x49, 0x42, 0x3c, 0x37, 0x32, 0x2d,
    0x28, 0x24, 0x1f, 0x1b, 0x18, 0x14, 0x11, 0x0e, 0x0c, 0x09, 0x07, 0x06, 0x05, 0x04, 0x04, 0x04,
    0x04, 0x05, 0x06, 0x08, 0x0a, 0x0d, 0x10, 0x14, 0x18, 0x1d, 0x23, 0x29, 0x2f, 0x37, 0x3e, 0x47,
    0x50, 0x5a, 0x64, 0x70, 0x7c, 0x83, 0x85, 0x88, 0x8a, 0x8c, 0x8e, 0x8f, 0x91, 0x92, 0x93, 0x93,
};

/// The built-in pitch envelopes, indexed by envelope number.
pub const envelope_data: [max_envelope_data]*const [128]u8 = .{
    &env_fall,         &env_fall,
    &env_rise,         &env_rise,
    &env_frise,        &env_r_frise,
    &env_frise2,       &env_r_frise2,
    &env_risefall,     &env_risefall,

    &env_fallrise3,    &env_fallrise3,
    &env_fallrise4,    &env_fallrise4,
    &env_fall2,        &env_fall2,
    &env_rise2,        &env_rise2,
    &env_risefallrise, &env_risefallrise,
};

// indexed by stress
const min_drop: [8]i32 = .{ 6, 7, 9, 9, 20, 20, 20, 25 };

// pitch change during the main part of the clause
const drops_0: [8]i32 = .{ 9, 9, 16, 16, 16, 23, 55, 32 };

// overflow table values are 64ths of the body pitch range (between body_start and body_end)
const oflow: [5]i8 = .{ 0, 40, 24, 8, 0 };
const oflow_emf: [5]i8 = .{ 10, 52, 32, 20, 10 };
const oflow_less: [5]i8 = .{ 6, 38, 24, 14, 4 };

const max_tone_head_table = 13;
const max_tone_nucleus_table = 13;

const ToneHead = struct {
    pre_start: u8,
    pre_end: u8,

    body_start: u8,
    body_end: u8,

    body_drops: *const [8]i32,
    body_max_steps: u8,
    body_lower_u: i8,

    n_overflow: u8,
    overflow: *const [5]i8,
};

const ToneNucleus = struct {
    pitch_env0: u8, // pitch envelope, tonic syllable at end
    tonic_max0: u8,
    tonic_min0: u8,

    pitch_env1: u8, // followed by unstressed
    tonic_max1: u8,
    tonic_min1: u8,

    backwards: ?[]const i16,

    tail_start: u8,
    tail_end: u8,
    flags: u8,
};

const t_emph = 1;

fn th(ps: u8, pe: u8, bs: u8, be: u8, steps: u8, lower: i8, ov: *const [5]i8) ToneHead {
    return .{
        .pre_start = ps,
        .pre_end = pe,
        .body_start = bs,
        .body_end = be,
        .body_drops = &drops_0,
        .body_max_steps = steps,
        .body_lower_u = lower,
        .n_overflow = 5,
        .overflow = ov,
    };
}

const tone_head_table: [max_tone_head_table]ToneHead = .{
    th(46, 57, 78, 50, 3, 7, &oflow), // 0 statement
    th(46, 57, 78, 46, 3, 7, &oflow), // 1 comma
    th(46, 57, 78, 46, 3, 7, &oflow), // 2 question
    th(46, 57, 90, 50, 3, 9, &oflow_emf), // 3 exclamation
    th(46, 57, 78, 50, 3, 7, &oflow), // 4 statement, emphatic
    th(46, 57, 74, 55, 4, 7, &oflow_less), // 5 statement, less intonation
    th(46, 57, 74, 55, 4, 7, &oflow_less), // 6 comma, less intonation
    th(46, 57, 74, 55, 4, 7, &oflow_less), // 7 comma, less intonation, less rise
    th(46, 57, 78, 50, 3, 7, &oflow), // 8 pitch raises at end of sentence
    th(46, 57, 78, 46, 3, 7, &oflow), // 9 comma
    th(46, 57, 78, 50, 3, 7, &oflow), // 10  question
    th(34, 41, 41, 32, 3, 7, &oflow_less), // 11 test
    th(46, 57, 55, 50, 3, 7, &oflow_less), // 12 test
};

fn tn(e0: u8, max0: u8, min0: u8, e1: u8, max1: u8, min1: u8, ts: u8, te: u8, flags: u8) ToneNucleus {
    return .{
        .pitch_env0 = e0,
        .tonic_max0 = max0,
        .tonic_min0 = min0,
        .pitch_env1 = e1,
        .tonic_max1 = max1,
        .tonic_min1 = min1,
        .backwards = null,
        .tail_start = ts,
        .tail_end = te,
        .flags = flags,
    };
}

const tone_nucleus_table: [max_tone_nucleus_table]ToneNucleus = .{
    tn(PITCHfall, 64, 8, PITCHfall, 70, 18, 24, 12, 0), //  0 statement
    tn(PITCHfrise, 80, 18, PITCHfrise2, 78, 22, 34, 52, 0), //  1 comma
    tn(PITCHfrise, 88, 22, PITCHfrise2, 82, 22, 34, 64, 0), //  2 question
    tn(PITCHfall, 92, 8, PITCHfall, 92, 80, 76, 8, t_emph), //  3 exclamation
    tn(PITCHfall, 86, 4, PITCHfall, 94, 66, 34, 10, 0), //  4 statement, emphatic
    tn(PITCHfall, 62, 10, PITCHfall, 62, 20, 28, 16, 0), //  5 statement, less intonation
    tn(PITCHfrise, 68, 18, PITCHfrise2, 68, 22, 30, 44, 0), //  6 comma, less intonation
    tn(PITCHfrise2, 64, 16, PITCHfall, 66, 32, 32, 18, 0), //  7 comma, less intonation, less rise
    tn(PITCHrise, 68, 46, PITCHfall, 42, 32, 46, 58, 0), //  8 pitch raises at end of sentence
    tn(PITCHfrise, 78, 24, PITCHfrise2, 72, 22, 42, 52, 0), //  9 comma
    tn(PITCHfrise, 88, 34, PITCHfall, 64, 32, 46, 82, 0), // 10 question
    tn(PITCHfall, 56, 12, PITCHfall, 56, 20, 24, 12, 0), // 11 test
    tn(PITCHfall, 70, 18, PITCHfall, 70, 24, 32, 20, 0), // 12 test
};

const stress_secondary = 3;
const stress_primary = 4;
const primary_stressed = 6;
const primary_last = 7;

const option_emphasize_penultimate = 0x200;

// state shared between countPitchVowels() and the calcGroupPitches*() functions
/// This module's state, in the translator (`tr.shared.intonation`).
pub const State = struct {
    tone_pitch_env: i32 = 0, // used to return pitch envelope
    number_pre: usize = 0,
    number_tail: i32 = 0,
    last_primary: ?usize = null,
    tone_posn: usize = 0,
    tone_posn2: usize = 0,
    no_tonic: bool = false,
};

fn countPitchVowels(tr: *Translator, syllable_tab: []Syllable, start: usize, end: usize, clause_end: usize) void {
    var max_stress: i32 = 0;
    var max_stress_posn: usize = 0; // last syllable ot the highest stress
    var max_stress_posn2: usize = 0; // penuntimate syllable of the highest stress

    var number_pre: ?usize = null; // number of vowels before 1st primary stress
    tr.shared.intonation.number_tail = 0; // number between tonic syllable and next primary
    tr.shared.intonation.last_primary = null;

    var ix = start;
    while (ix < end) : (ix += 1) {
        const stress: i32 = syllable_tab[ix].stress; // marked stress level

        if (stress >= max_stress) {
            if (stress > max_stress)
                max_stress_posn2 = ix
            else
                max_stress_posn2 = max_stress_posn;
            max_stress_posn = ix;
            max_stress = stress;
        }
        if (stress >= stress_primary) {
            if (number_pre == null)
                number_pre = ix - start;

            tr.shared.intonation.last_primary = ix;
        }
    }

    tr.shared.intonation.number_pre = number_pre orelse end;

    tr.shared.intonation.number_tail = @as(i32, @intCast(end)) - @as(i32, @intCast(max_stress_posn)) - 1;
    tr.shared.intonation.tone_posn = max_stress_posn;
    tr.shared.intonation.tone_posn2 = max_stress_posn2;

    if (tr.shared.intonation.no_tonic) {
        tr.shared.intonation.tone_posn = end; // next position after the end of the truncated clause
        tr.shared.intonation.tone_posn2 = end;
    } else if (tr.shared.intonation.last_primary) |last_primary| {
        if (end == clause_end)
            syllable_tab[last_primary].stress = primary_last;
    } else {
        // no primary stress. Use the highest stress
        syllable_tab[tr.shared.intonation.tone_posn].stress = primary_last;
    }
}

// Count number of primary stresses up to tonic syllable or body_reset
fn countIncrements(syllable_tab: []Syllable, ix_in: usize, end_ix: usize, min_stress: i32) i32 {
    var ix = ix_in;
    var count: i32 = 0;

    while (ix < end_ix) {
        const stress: i32 = syllable_tab[ix].stress;
        ix += 1;
        if (stress >= primary_last)
            break;

        if (stress >= min_stress)
            count += 1;
    }
    return count;
}

// Set the pitch of a vowel in syllable_tab
fn setPitch(syl: *Syllable, base_in: i32, drop_in: i32) void {
    var base = base_in;
    var drop = drop_in;
    var flags: u8 = 0;

    if (base < 0) base = 0;

    var pitch2 = base;

    if (drop < 0) {
        flags = syl_rise;
        drop = -drop;
    }

    var pitch1 = pitch2 + drop;
    if (pitch1 < 0)
        pitch1 = 0;

    if (pitch1 > 254) pitch1 = 254;
    if (pitch2 > 254) pitch2 = 254;

    syl.pitch1 = @intCast(pitch1);
    syl.pitch2 = @intCast(pitch2);
    syl.flags |= flags;
}

fn countUnstressed(syllable_tab: []Syllable, start: usize, end: usize, limit: i32) i32 {
    var ix = start;
    while (ix <= end) : (ix += 1) {
        if (syllable_tab[ix].stress >= limit)
            break;
    }
    return @intCast(ix - start);
}

fn setHeadIntonation(syllable_tab: []Syllable, tune: *const Tune, syl_ix_in: usize, end_ix: usize) usize {
    var syl_ix = syl_ix_in;
    var pitch: i32 = 0;
    var increment: i32 = 0;
    var n_steps: i32 = 0;
    var overflow_ix: usize = 0;
    var n_unstressed: i32 = 0;
    var unstressed_ix: i32 = 0;
    var unstressed_inc: i32 = 0;
    var used_onset = false;
    var head_final = end_ix;
    const secondary = 2;

    const pitch_range: i32 = (@as(i32, tune.head_end) - @as(i32, tune.head_start)) * 256;
    const pitch_range_abs: i32 = @intCast(@abs(pitch_range));
    const drops = &drops_0; // this should be controlled by tune->head_drops
    var initial = true;

    var stage: usize = 0; // onset, head, last
    if (tune.onset == 255)
        stage = 1; // no onset specified

    if (tune.head_last != 255) {
        // find the last primary stress in the body
        // from end_ix - 1 down to syl_ix
        var ix = end_ix;
        while (ix > syl_ix) {
            ix -= 1;
            if (syllable_tab[ix].stress >= 4) {
                head_final = ix;
                break;
            }
        }
    }

    while (syl_ix < end_ix) {
        const syl = &syllable_tab[syl_ix];
        const stress: i32 = syl.stress;

        if (initial or (stress >= 4)) {
            // a primary stress

            if (initial or (stress == 5)) {
                initial = false;
                overflow_ix = 0;

                if (tune.onset == 255) {
                    n_steps = countIncrements(syllable_tab, syl_ix, head_final, 4);
                    pitch = @as(i32, tune.head_start) * 256;
                } else {
                    // a pitch has been specified for the onset syllable, don't include it in the pitch incrementing
                    n_steps = countIncrements(syllable_tab, syl_ix + 1, head_final, 4);
                    pitch = @as(i32, tune.onset) * 256;
                    used_onset = true;
                }

                if (n_steps > tune.head_max_steps)
                    n_steps = tune.head_max_steps;

                if (n_steps > 1)
                    increment = @divTrunc(pitch_range, n_steps - 1)
                else
                    increment = 0;
            } else if (syl_ix == head_final) {
                // a pitch has been specified for the last primary stress before the nucleus
                pitch = @as(i32, tune.head_last) * 256;
                stage = 2;
            } else {
                if (used_onset) {
                    stage = 1;
                    used_onset = false;
                    pitch = @as(i32, tune.head_start) * 256;
                    n_steps += 1;
                } else if (n_steps > 0) {
                    pitch += increment;
                } else {
                    pitch = (@as(i32, tune.head_end) * 256) + @divTrunc(pitch_range_abs * @as(i32, tune.head_extend[overflow_ix]), 64);
                    overflow_ix += 1;
                    if (overflow_ix >= tune.n_head_extend)
                        overflow_ix = 0;
                }
            }

            n_steps -= 1;
        }

        if (stress >= stress_primary) {
            n_unstressed = countUnstressed(syllable_tab, syl_ix + 1, end_ix, secondary);
            unstressed_ix = 0;
            syl.stress = primary_stressed;
            syl.env = tune.stressed_env;
            setPitch(syl, @divTrunc(pitch, 256), tune.stressed_drop);
        } else if (stress >= secondary) {
            n_unstressed = countUnstressed(syllable_tab, syl_ix + 1, end_ix, secondary);
            unstressed_ix = 0;
            setPitch(syl, @divTrunc(pitch, 256), drops[@intCast(stress)]);
        } else {
            if (n_unstressed > 1)
                unstressed_inc = @divTrunc(@as(i32, tune.unstr_end[stage]) - @as(i32, tune.unstr_start[stage]), n_unstressed - 1)
            else
                unstressed_inc = 0;

            setPitch(syl, @divTrunc(pitch, 256) + @as(i32, tune.unstr_start[stage]) + (unstressed_inc * unstressed_ix), drops[@intCast(stress)]);
            unstressed_ix += 1;
        }

        syl_ix += 1;
    }
    return syl_ix;
}

/// Calculate pitches until next RESET or tonic syllable, or end.
///    Increment pitch if stress is >= min_stress.
///    Used for tonic segment
fn calcPitchSegment(syllable_tab: []Syllable, ix_in: usize, end_ix: usize, h: *const ToneHead, n: *const ToneNucleus, min_stress: i32, continuing: bool) usize {
    var ix = ix_in;
    var pitch: i32 = 0;
    var increment: i32 = 0;
    var n_primary: i32 = 0;
    var n_steps: i32 = 0;
    var initial: bool = undefined;
    var overflow: usize = 0;
    var n_overflow: usize = undefined;
    var overflow_tab: *const [5]i8 = undefined;

    const continue_tab: [5]i8 = .{ -26, 32, 20, 8, 0 };

    const drops = h.body_drops;
    const pitch_range: i32 = (@as(i32, h.body_end) - @as(i32, h.body_start)) * 256;
    const pitch_range_abs: i32 = @intCast(@abs(pitch_range));

    if (continuing) {
        initial = false;
        overflow = 0;
        n_overflow = 5;
        overflow_tab = &continue_tab;
        increment = @divTrunc(pitch_range, @as(i32, h.body_max_steps) - 1);
    } else {
        n_overflow = h.n_overflow;
        overflow_tab = h.overflow;
        initial = true;
    }

    while (ix < end_ix) {
        const syl = &syllable_tab[ix];
        const stress: i32 = syl.stress;

        if (initial or (stress >= min_stress)) {
            // a primary stress

            if (initial or (stress == 5)) {
                initial = false;
                overflow = 0;
                n_primary = countIncrements(syllable_tab, ix, end_ix, min_stress);
                n_steps = n_primary;

                if (n_steps > h.body_max_steps)
                    n_steps = h.body_max_steps;

                if (n_steps > 1)
                    increment = @divTrunc(pitch_range, n_steps - 1)
                else
                    increment = 0;

                pitch = @as(i32, h.body_start) * 256;
            } else {
                if (n_steps > 0) {
                    pitch += increment;
                } else {
                    pitch = (@as(i32, h.body_end) * 256) + @divTrunc(pitch_range_abs * @as(i32, overflow_tab[overflow]), 64);
                    overflow += 1;
                    if (overflow >= n_overflow) {
                        overflow = 0;
                        overflow_tab = h.overflow;
                    }
                }
            }

            n_steps -= 1;

            n_primary -= 1;
            if (n.backwards) |bw| {
                if (n_primary < 2)
                    pitch = @as(i32, bw[@intCast(n_primary)]) * 256;
            }
        }

        if (stress >= stress_primary) {
            syl.stress = primary_stressed;
            setPitch(syl, @divTrunc(pitch, 256), drops[@intCast(stress)]);
        } else if (stress >= stress_secondary) {
            setPitch(syl, @divTrunc(pitch, 256), drops[@intCast(stress)]);
        } else {
            // unstressed, drop pitch if preceded by stress_primary
            const prev_stress: i32 = if (ix > 0) syllable_tab[ix - 1].stress else 0;
            if ((prev_stress & 0x3f) >= stress_secondary)
                setPitch(syl, @divTrunc(pitch, 256) - @as(i32, h.body_lower_u), drops[@intCast(stress)])
            else
                setPitch(syl, @divTrunc(pitch, 256), drops[@intCast(stress)]);
        }

        ix += 1;
    }
    return ix;
}

/// Set a linear pitch change over a number of syllables.
/// Used for pre-head, unstressed syllables in the body, and the tail
pub fn setPitchGradient(syllable_tab: []Syllable, start_ix: usize, end_ix: usize, start_pitch: i32, end_pitch: i32) void {
    var increment = (end_pitch - start_pitch) * 256;
    if (end_ix <= start_ix)
        return;
    const n_increments: i32 = @intCast(end_ix - start_ix);

    if (n_increments > 1)
        increment = @divTrunc(increment, n_increments);

    var pitch = start_pitch * 256;

    var ix = start_ix;
    while (ix < end_ix) : (ix += 1) {
        const syl = &syllable_tab[ix];
        const stress: usize = syl.stress;

        if (increment > 0) {
            setPitch(syl, @divTrunc(pitch, 256), -@divTrunc(increment, 256));
            pitch += increment;
        } else {
            var drop = -@divTrunc(increment, 256);
            if (drop < min_drop[stress])
                drop = min_drop[stress];

            pitch += increment;

            if (drop > 18)
                drop = 18;
            setPitch(syl, @divTrunc(pitch, 256), drop);
        }
    }
}

// Calculate pitch values for the vowels in this tone group
fn calcGroupPitches2(tr: *Translator, syllable_tab: []Syllable, start: usize, end: usize, tune_number: usize) i32 {
    const tune = getTune(tune_number);
    var ix = start;

    // vowels before the first primary stress

    setPitchGradient(syllable_tab, ix, ix + tr.shared.intonation.number_pre, tune.prehead_start, tune.prehead_end);
    ix += tr.shared.intonation.number_pre;

    // body of tonic segment

    if ((tr.shared.option_tone_flags & option_emphasize_penultimate) != 0)
        tr.shared.intonation.tone_posn = tr.shared.intonation.tone_posn2; // put tone on the penultimate stressed word
    ix = setHeadIntonation(syllable_tab, &tune, ix, tr.shared.intonation.tone_posn);

    if (tr.shared.intonation.no_tonic)
        return 0;

    // tonic syllable

    if (tr.shared.intonation.number_tail == 0) {
        tr.shared.intonation.tone_pitch_env = tune.nucleus0_env;
        const drop = @as(i32, tune.nucleus0_max) - @as(i32, tune.nucleus0_min);
        setPitch(&syllable_tab[ix], tune.nucleus0_min, drop);
        ix += 1;
    } else {
        tr.shared.intonation.tone_pitch_env = tune.nucleus1_env;
        const drop = @as(i32, tune.nucleus1_max) - @as(i32, tune.nucleus1_min);
        setPitch(&syllable_tab[ix], tune.nucleus1_min, drop);
        ix += 1;
    }

    syllable_tab[tr.shared.intonation.tone_posn].env = @intCast(tr.shared.intonation.tone_pitch_env);
    if (syllable_tab[tr.shared.intonation.tone_posn].stress == stress_primary)
        syllable_tab[tr.shared.intonation.tone_posn].stress = primary_stressed;

    // tail, after the tonic syllable

    setPitchGradient(syllable_tab, ix, end, tune.tail_start, tune.tail_end);

    return tr.shared.intonation.tone_pitch_env;
}

/// Calculate pitch values for the vowels in this tone group, from the tunes
/// file (`tunes`) or the built-in tone tables.
fn calcGroupPitches(tr: *Translator, syllable_tab: []Syllable, tunes: bool, start: usize, end: usize, tune_number: usize) i32 {
    if (tunes)
        return calcGroupPitches2(tr, syllable_tab, start, end, tune_number);

    const continuing = start > 0;

    const h = &tone_head_table[tune_number];
    const n = &tone_nucleus_table[tune_number];
    var ix = start;

    // vowels before the first primary stress

    setPitchGradient(syllable_tab, ix, ix + tr.shared.intonation.number_pre, h.pre_start, h.pre_end);
    ix += tr.shared.intonation.number_pre;

    // body of tonic segment

    if ((tr.shared.option_tone_flags & option_emphasize_penultimate) != 0)
        tr.shared.intonation.tone_posn = tr.shared.intonation.tone_posn2; // put tone on the penultimate stressed word
    ix = calcPitchSegment(syllable_tab, ix, tr.shared.intonation.tone_posn, h, n, stress_primary, continuing);

    if (tr.shared.intonation.no_tonic)
        return 0;

    // tonic syllable

    if ((n.flags & t_emph) != 0)
        syllable_tab[ix].flags |= syl_emphasis;

    if (tr.shared.intonation.number_tail == 0) {
        tr.shared.intonation.tone_pitch_env = n.pitch_env0;
        const drop = @as(i32, n.tonic_max0) - @as(i32, n.tonic_min0);
        setPitch(&syllable_tab[ix], n.tonic_min0, drop);
        ix += 1;
    } else {
        tr.shared.intonation.tone_pitch_env = n.pitch_env1;
        const drop = @as(i32, n.tonic_max1) - @as(i32, n.tonic_min1);
        setPitch(&syllable_tab[ix], n.tonic_min1, drop);
        ix += 1;
    }

    syllable_tab[tr.shared.intonation.tone_posn].env = @intCast(tr.shared.intonation.tone_pitch_env);
    if (syllable_tab[tr.shared.intonation.tone_posn].stress == stress_primary)
        syllable_tab[tr.shared.intonation.tone_posn].stress = primary_stressed;

    // tail, after the tonic syllable

    setPitchGradient(syllable_tab, ix, end, n.tail_start, n.tail_end);

    return tr.shared.intonation.tone_pitch_env;
}

/// The code of the phoneme with the two-letter mnemonic `m1 m2` (a tone).
fn tone(m1: u8, m2: u8) u8 {
    return phoneme_table.phonemeCode(@as(u32, m1) | (@as(u32, m2) << 8));
}

/// The pitches of a tone language's clause (Mandarin's, Vietnamese's): each syllable's
/// tone, after tone sandhi.
fn calcPitchesTone(tr: *Translator, list: []Phoneme) void {
    const tab = phoneme_table.tab();
    const is_mandarin = tr.translator_name == types.langCode('z', 'h') or
        tr.translator_name == ('c' << 16) | ('m' << 8) | 'n';

    // the last stressed syllable
    var final_stressed: usize = 0;
    for (list, 0..) |p, ix| {
        if (p.type == .vowel and p.stresslevel >= 4) final_stressed = ix;
    }
    list[final_stressed].stresslevel = 7;

    // Vietnamese: a clause's last syllable without a tone falls (tone 7)
    if (tr.translator_name == types.langCode('v', 'i') and list[final_stressed].tone_ph == 0)
        list[final_stressed].tone_ph = phoneme_table.phonemeCode('7');

    var pause = true;
    var tone_promoted = false;
    var prev_p: *Phoneme = &list[0];
    var prev_tph = tab[types.phon_pause].?; // forget across word boundary
    var prevw_tph = prev_tph; // remember across word boundary

    // tone sandhi
    for (list, 0..) |*p, ix| {
        if (p.type == .pause and p.ph.?.std_length > 50) {
            pause = true; // there is a pause since the previous vowel
            prevw_tph = tab[types.phon_pause].?; // forget previous tone
        }
        if (p.newword != 0) prev_tph = tab[types.phon_pause].?; // forget across word boundaries

        if (!p.synthflags.syllable) continue;
        var tone_ph = p.tone_ph;
        var tph = tab[tone_ph].?;

        if (is_mandarin) {
            if (tone_ph == 0) {
                if (pause or tone_promoted) {
                    tone_ph = tone('5', '5'); // no previous vowel, use tone 1
                    tone_promoted = true;
                } else {
                    tone_ph = tone('1', '1'); // default tone 5
                }
                p.tone_ph = tone_ph;
                tph = tab[tone_ph].?;
            } else tone_promoted = false;

            if (ix == final_stressed) {
                if (tph.mnemonic == 0x3535 or tph.mnemonic == 0x3135) {
                    // change sentence final tone 1 or 4 to stress 6, not 7
                    list[final_stressed].stresslevel = 6;
                }
            }

            if (prevw_tph.mnemonic == 0x343132) { // [214]
                if (tph.mnemonic == 0x343132) // [214]
                    prev_p.tone_ph = tone('3', '5')
                else
                    prev_p.tone_ph = tone('2', '1');
            }
            if (prev_tph.mnemonic == 0x3135 and tph.mnemonic == 0x3135) // [51] + [51]
                prev_p.tone_ph = tone('5', '3');

            if (tph.mnemonic == 0x3131) { // [11] Tone 5
                // tone 5, change its level depending on the previous tone (across word boundaries)
                if (prevw_tph.mnemonic == 0x3535) p.tone_ph = tone('2', '2');
                if (prevw_tph.mnemonic == 0x3533) p.tone_ph = tone('3', '3');
                if (prevw_tph.mnemonic == 0x343132) p.tone_ph = tone('4', '4');

                // tone 5 is unstressed (shorter)
                p.stresslevel = 0; // diminished stress
            }
        }

        prev_p = p;
        prevw_tph = tph;
        prev_tph = tph;
        pause = false;
    }

    // convert tone numbers to pitch (with no pitch gradient through the clause)
    for (list) |*p| {
        if (!p.synthflags.syllable) continue;
        if (p.tone_ph == 0) p.tone_ph = types.phon_default_tone; // no tone specified, use default tone 1
        p.pitch1 = tab[p.tone_ph].?.start_type;
        p.pitch2 = tab[p.tone_ph].?.end_type;
    }
}

/// Calculate the pitch (pitch1, pitch2, env) and final stresslevel of the
/// vowels of the clause.  `list` is phoneme_list[0..n_phoneme_list].
/// clause_type: 0=. 1=, 2=? 3=! 4=none
pub fn calcPitches(tr: *Translator, clause_type: i32, list: []Phoneme) void {
    var n_st: usize = 0;
    var n_primary: i32 = 0;

    // one extra entry (the terminating 0 entry), and one more because
    // unpacking can run one entry past it
    var syllable_tab: [types.max_phoneme_list + 2]Syllable = @splat(Syllable{});

    var ix: usize = 0;
    while (ix + 1 < list.len) : (ix += 1) {
        const p = &list[ix];
        syllable_tab[ix].flags = 0;
        if (p.synthflags.syllable) {
            syllable_tab[n_st].env = PITCHfall;
            syllable_tab[n_st].nextph_type = list[ix + 1].type;
            syllable_tab[n_st].stress = p.stresslevel;
            n_st += 1;

            if (p.stresslevel >= 4)
                n_primary += 1;
        } else if (p.ph != null and p.ph.?.code == types.phon_pause_clause and n_st > 0) {
            syllable_tab[n_st - 1].flags |= syl_end_clause;
        }
    }
    syllable_tab[n_st].stress = 0; // extra 0 entry at the end

    if (n_st == 0)
        return; // nothing to do

    if (tr.langopts.tone_language == 1) {
        calcPitchesTone(tr, list);
        return;
    }

    var option = tr.langopts.intonation_group;
    if (option >= types.intonation_types)
        option = 1;

    var group_tone: usize = undefined;
    var group_tone_comma: usize = undefined;
    if (option == 0) {
        group_tone = tr.langopts.tunes[@intCast(clause_type)];
        group_tone_comma = tr.langopts.tunes[1];
    } else {
        group_tone = tr.punct_to_tone[@intCast(option)][@intCast(clause_type)];
        group_tone_comma = tr.punct_to_tone[@intCast(option)][1]; // emphatic form of statement
    }

    // incomplete clause, used for abbreviations such as Mr. Dr. Mrs.
    tr.shared.intonation.no_tonic = clause_type == 4;

    var st_start: usize = 0;
    var count_primary: i32 = 0;
    var st_ix: usize = 0;
    while (st_ix < n_st) : (st_ix += 1) {
        const syl = &syllable_tab[st_ix];

        if (syl.stress >= 4)
            count_primary += 1;

        if (syl.stress == 6) {
            // reduce the stress of the previous stressed syllable (review only the previous few syllables)
            // from st_ix - 1 down to the later of st_start and st_ix - 3
            const lowest = @max(st_start, st_ix -| 3);
            ix = st_ix;
            while (ix > lowest) {
                ix -= 1;
                if (syllable_tab[ix].stress == 6)
                    break;
                if (syllable_tab[ix].stress == 4) {
                    syllable_tab[ix].stress = 3;
                    break;
                }
            }

            // are the next primary syllables also emphasized ?
            ix = st_ix + 1;
            while (ix < n_st) : (ix += 1) {
                if (syllable_tab[ix].stress == 4)
                    break;
                if (syllable_tab[ix].stress == 6) {
                    // emphasize this syllable, but don't end the current tone group
                    syllable_tab[st_ix].flags = syl_emphasis;
                    syl.stress = 5;
                    break;
                }
            }
        }

        if (syl.stress == 6) {
            // an emphasized syllable, end the tone group after the next primary stress
            syllable_tab[st_ix].flags = syl_emphasis;

            var count: i32 = 0;
            if ((n_primary - count_primary) > 1)
                count = 1;

            ix = st_ix + 1;
            while (ix < n_st) : (ix += 1) {
                if (syllable_tab[ix].stress > 4)
                    break;
                if (syllable_tab[ix].stress == 4) {
                    count += 1;
                    if (count > 1)
                        break;
                }
            }

            countPitchVowels(tr, &syllable_tab, st_start, ix, n_st);
            if ((ix < n_st) or (clause_type == 0)) {
                _ = calcGroupPitches(tr, &syllable_tab, option == 0, st_start, ix, group_tone); // split into > 1 tone groups

                if ((clause_type == 1) or (clause_type == 2))
                    group_tone = tr.langopts.tunes[1] // , or ?  remainder has comma-tone
                else
                    group_tone = tr.langopts.tunes[0]; // . or !  remainder has statement tone
            } else {
                _ = calcGroupPitches(tr, &syllable_tab, option == 0, st_start, ix, group_tone);
            }

            st_start = ix;
        }
        if ((st_start < st_ix) and ((syl.flags & syl_end_clause) != 0)) {
            // end of clause after this syllable, indicated by a phon_pause_clause phoneme
            const st_clause_end = st_ix + 1;
            countPitchVowels(tr, &syllable_tab, st_start, st_clause_end, st_clause_end);
            _ = calcGroupPitches(tr, &syllable_tab, option == 0, st_start, st_clause_end, group_tone_comma);
            st_start = st_clause_end;
        }
    }

    if (st_start < st_ix) {
        countPitchVowels(tr, &syllable_tab, st_start, st_ix, n_st);
        _ = calcGroupPitches(tr, &syllable_tab, option == 0, st_start, st_ix, group_tone);
    }

    // unpack pitch data
    st_ix = 0;
    ix = 0;
    while (ix < list.len) : (ix += 1) {
        const p = &list[ix];
        p.stresslevel = syllable_tab[st_ix].stress;

        if (p.synthflags.syllable) {
            const syl = &syllable_tab[st_ix];

            p.pitch1 = syl.pitch1;
            p.pitch2 = syl.pitch2;

            p.env = PITCHfall;
            if ((syl.flags & syl_rise) != 0)
                p.env = PITCHrise
            else if (p.stresslevel > 5)
                p.env = syl.env;

            if (p.pitch1 > p.pitch2) {
                // swap so that pitch2 is the higher
                const x = p.pitch1;
                p.pitch1 = p.pitch2;
                p.pitch2 = x;
            }

            if (p.tone_ph != 0) {
                if (program.tonePhoneme(p)) |ph| {
                    const x: i32 = @divTrunc(@as(i32, p.pitch1) + @as(i32, p.pitch2), 2);
                    p.pitch2 = @truncate(@as(u32, @bitCast(x + @as(i32, ph.end_type))));
                    p.pitch1 = @truncate(@as(u32, @bitCast(x + @as(i32, ph.start_type))));
                }
            }

            if ((syl.flags & syl_emphasis) != 0)
                p.stresslevel |= 8; // emphasized

            st_ix += 1;
        }
    }
}
