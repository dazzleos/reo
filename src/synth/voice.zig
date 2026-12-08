//! The voice: how the synthesiser shapes the sound.
const types = @import("types.zig");
const Synth = types.Synth;

const Voice = types.Voice;
const max_tone_adjust = types.max_tone_adjust;

/// eSpeak NG's default voice (its en-us and es voices change none of it).
pub const default: Voice = .{
    .pitch_base = 71 << 12,
    .pitch_range = 4104,
    .consonant_amp = 90,
    .height = .{ 260, 256, 240, 232, 200, 200, 256, 256, 256 },
    .width = .{ 294, 256, 256, 320, 342, 342, 256, 256, 256 },
    .height2 = .{ 260, 256, 240, 232, 200, 200, 256, 256, 256 },
    .breathw = .{ 0, 200, 200, 400, 400, 400, 600, 600, 600 },
    .tone_adjust = toneAdjust(.{ 600, 170, 1200, 135, 2000, 110, 3000, 110, -1, 0, 0, 0 }),
};

/// The voice for a language: its voice file's changes to the default.
pub fn of(language: @import("../text/languages.zig").Language) Voice {
    return switch (language) {
        .mi => maori,
        .ta => tamil,
        .uk => ukrainian,
        .vi => vietnamese,
        .id, .ms => indonesian,
        .ko => korean,
        else => default,
    };
}

/// eSpeak NG's Māori voice ("taken from Jacky").
const maori: Voice = v: {
    var v = default;
    pitch(&v, 115, 130);
    formant(&v, 0, 150, 155, 100);
    formant(&v, 1, 90, 155, 70);
    formant(&v, 2, 95, 70, 64);
    formant(&v, 3, 15, 20, 30);
    formant(&v, 4, 20, 30, 40);
    formant(&v, 5, 65, 20, 65);
    formant(&v, 6, 70, 80, 100);
    formant(&v, 7, 20, 80, 100);
    formant(&v, 8, 100, 95, 80);
    v.voicing = @divTrunc(135 * 64, 100); // voicing 135
    v.consonant_amp = 110; // consonants 110
    break :v v;
};

/// eSpeak NG's Tamil voice: its consonants a little quieter.
const tamil: Voice = v: {
    var v = default;
    v.consonant_amp = 80; // consonants 80
    break :v v;
};

/// eSpeak NG's Ukrainian voice: a little slower.
const ukrainian: Voice = v: {
    var v = default;
    v.speed_percent = 80; // speed 80
    break :v v;
};

/// eSpeak NG's Vietnamese voice: higher, its tone shaped.
const vietnamese: Voice = v: {
    var v = default;
    pitch(&v, 95, 175);
    v.tone_adjust = toneAdjust(.{ 100, 225, 800, 100, 2000, 50, 5400, 75, 8000, 200, -1, -1 });
    break :v v;
};

/// eSpeak NG's Indonesian voice: its consonants quieter.
const indonesian: Voice = v: {
    var v = default;
    v.consonant_amp = 80; // consonants 80 80
    v.consonant_ampv = 80;
    break :v v;
};

/// eSpeak NG's Korean voice: lower.
const korean: Voice = v: {
    var v = default;
    pitch(&v, 80, 118);
    break :v v;
};

/// A voice file's "pitch base top" line.
fn pitch(v: *Voice, base: i32, top: i32) void {
    v.pitch_base = (base - 9) << 12;
    v.pitch_range = (top - base) * 108;
    const factor = @as(f64, @floatFromInt(base - 80)) / 80;
    v.formant_factor = @intFromFloat((1 + factor / 4) * 256); // nominal formant shift for a different voice pitch
}

/// A voice file's "formant n freq height width" line (in percent).
fn formant(v: *Voice, n: usize, freq: i32, height: i32, width: i32) void {
    v.freq[n] = @intFromFloat(@as(f64, @floatFromInt(freq)) * 2.56001);
    v.freq2[n] = v.freq[n];
    v.height[n] = @intFromFloat(@as(f64, @floatFromInt(height)) * 2.56001);
    v.height2[n] = v.height[n];
    v.width[n] = @intFromFloat(@as(f64, @floatFromInt(width)) * 2.56001);
    v.freqadd[n] = 0;
    // (as eSpeak NG does: "probably unnecessary, but removing this would break tests")
    if (n == 0) v.width[0] = @divTrunc(v.width[0] * 105, 100);
}

/// The amplitude of each 8 Hz band of the voice, by straight lines between
/// (frequency, amplitude) points; a frequency of -1 ends the points.
fn toneAdjust(points_in: [12]i32) [max_tone_adjust]u8 {
    @setEvalBranchQuota(20000);
    var points = points_in;
    var table: [max_tone_adjust]u8 = @splat(0);
    var freq1: i32 = 0;
    var height1 = points[1];
    var pt: usize = 0;
    while (pt < 12) : (pt += 2) {
        if (points[pt] == -1) {
            points[pt] = max_tone_adjust * 8;
            if (pt > 0) points[pt + 1] = points[pt - 1];
        }
        const freq2 = @min(@divTrunc(points[pt], 8), max_tone_adjust); // 8 Hz steps
        const height2 = points[pt + 1];
        if (freq1 >= 0 and freq2 > freq1) {
            var ix = freq1;
            while (ix < freq2) : (ix += 1) {
                const y = height1 + @divTrunc((ix - freq1) * (height2 - height1), freq2 - freq1);
                table[@intCast(ix)] = @intCast(@min(y, 255));
            }
        }
        freq1 = freq2;
        height1 = height2;
    }
    return table;
}
