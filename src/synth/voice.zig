//! The voices: how the synthesiser shapes the sound (eSpeak NG's en-us voice).
const types = @import("types.zig");
const Synth = types.Synth;

const Voice = types.Voice;
const max_tone_adjust = types.max_tone_adjust;

/// The en-us voice: eSpeak NG's defaults with its formant heights and
/// widths, breath widths and consonant amplitude.
pub const en_us: Voice = .{
    .pitch_base = 71 << 12,
    .pitch_range = 4104,
    .consonant_amp = 90,
    .height = .{ 260, 256, 240, 232, 200, 200, 256, 256, 256 },
    .width = .{ 294, 256, 256, 320, 342, 342, 256, 256, 256 },
    .height2 = .{ 260, 256, 240, 232, 200, 200, 256, 256, 256 },
    .breathw = .{ 0, 200, 200, 400, 400, 400, 600, 600, 600 },
    .tone_adjust = toneAdjust(.{ 600, 170, 1200, 135, 2000, 110, 3000, 110, -1, 0, 0, 0 }),
};

/// The voice's phoneme table.
pub const en_us_phonemes = "en-us";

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
