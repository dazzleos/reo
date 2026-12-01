// Back end: phoneme list (.phl, see test/phlist/FORMAT.md)
// -> wavegen command queue -> 16 bit mono PCM at 22050 Hz.
//
// Replicates the driving loop of speech.c Synthesize() / SpeakNextClause()
// (output buffer of `outbuf_size` bytes, Generate()/WavegenFill() interleaved).

const std = @import("std");
pub const types = @import("types.zig");
const Synth = types.Synth;
pub const generator = @import("generator.zig");
pub const commands = @import("commands.zig");
pub const phoneme_table = @import("../phonemes/table.zig");

/// espeak_Initialize(.., buf_length=0): min_buffer_length = 60 ms ->
/// (60*22050 + 1000 - 0) / 500 bytes
pub const outbuf_size = 2648;

pub const Clause = struct {
    speed: [8]i32 = @splat(0),
    embedded_value: [types.max_embedded_values]i32 = @splat(0),
    embedded_list: [64]u32 = @splat(0),
    n_ph: usize = 0,
    /// phoneme_list[0 .. n_ph+3]
    ph: []types.Phoneme = &.{},
};

pub const Phl = struct {
    clauses: []Clause,
};

fn num(tok: []const u8) !i64 {
    return std.fmt.parseInt(i64, tok, 10);
}

fn nums(it: *std.mem.TokenIterator(u8, .any), comptime T: type, out: []T) !void {
    for (out) |*o| {
        const tok = it.next() orelse return error.BadPhl;
        const U = @Int(.unsigned, @bitSizeOf(T));
        const u: U = @truncate(@as(u64, @bitCast(try num(tok))));
        o.* = @bitCast(u);
    }
}

test {
    std.testing.refAllDecls(@This());
}

/// Replays .phl dumps through a synthesiser of its own.
pub const Replay = struct {
    synth: Synth = .{},
    started: bool = false,
    phoneme_list: [types.max_phoneme_list + 4]types.Phoneme = @splat(.{}),
    n_phoneme_list: usize = 0,

    pub fn create(gpa: std.mem.Allocator) !*Replay {
        const self = try gpa.create(Replay);
        self.* = .{};
        return self;
    }

    pub fn destroy(self: *Replay, gpa: std.mem.Allocator) void {
        gpa.destroy(self);
    }

    /// Parse a .phl; the voice / translator header is applied to the global
    /// synth state.  Memory comes from `arena`.
    pub fn parse(self: *Replay, arena: std.mem.Allocator, text: []const u8) !Phl {
        var clauses: std.ArrayList(Clause) = .empty;
        var cur: ?*Clause = null;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            var it = std.mem.tokenizeAny(u8, line, " \t\r");
            const key = it.next() orelse continue;
            const v = &self.synth.voice;
            if (std.mem.eql(u8, key, "clause")) {
                try clauses.append(arena, .{});
                cur = &clauses.items[clauses.items.len - 1];
            } else if (std.mem.eql(u8, key, "speed")) {
                try nums(&it, i32, &cur.?.speed);
            } else if (std.mem.eql(u8, key, "embedded_value")) {
                try nums(&it, i32, &cur.?.embedded_value);
            } else if (std.mem.eql(u8, key, "nph")) {
                const c = cur.?;
                c.n_ph = @intCast(try num(it.next().?));
                c.ph = try arena.alloc(types.Phoneme, c.n_ph + 3);
                @memset(c.ph, .{});
            } else if (std.mem.eql(u8, key, "ph")) {
                const c = cur.?;
                var a: [17]i64 = undefined;
                for (&a) |*x| x.* = try num(it.next() orelse return error.BadPhl);
                const ix: usize = @intCast(a[0]);
                c.ph[ix] = .{
                    .synthflags = @bitCast(@as(u16, @truncate(@as(u64, @bitCast(a[1]))))),
                    .phcode = @truncate(@as(u64, @bitCast(a[2]))),
                    .stresslevel = @truncate(@as(u64, @bitCast(a[3]))),
                    .sourceix = @truncate(@as(u64, @bitCast(a[4]))),
                    .wordstress = @truncate(@as(u64, @bitCast(a[5]))),
                    .tone_ph = @truncate(@as(u64, @bitCast(a[6]))),
                    .length = @truncate(@as(u64, @bitCast(a[7]))),
                    .env = @truncate(@as(u64, @bitCast(a[8]))),
                    .type = @fromBackingInt(@intCast(@as(u8, @truncate(@as(u64, @bitCast(a[9])))))),
                    .prepause = @truncate(@as(u64, @bitCast(a[10]))),
                    .amp = @truncate(@as(u64, @bitCast(a[11]))),
                    .newword = @truncate(@as(u64, @bitCast(a[12]))),
                    .pitch1 = @truncate(@as(u64, @bitCast(a[13]))),
                    .pitch2 = @truncate(@as(u64, @bitCast(a[14]))),
                    .std_length = @truncate(@as(u64, @bitCast(a[15]))),
                };
                const code: usize = @intCast(a[16]);
                c.ph[ix].ph = phoneme_table.phoneme_tab[code];
            } else if (std.mem.eql(u8, key, "embedded_list")) {
                var tmp: [64]i64 = undefined;
                try nums(&it, i64, &tmp);
                for (tmp, 0..) |x, i| cur.?.embedded_list[i] = @truncate(@as(u64, @bitCast(x)));
            } else if (std.mem.eql(u8, key, "voice.phoneme_tab_ix")) {
                phoneme_table.selectPhonemeTable(@intCast(try num(it.next().?)));
            } else if (std.mem.eql(u8, key, "voice.pitch_base")) {
                v.pitch_base = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.pitch_range")) {
                v.pitch_range = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.speedf")) {
                var a: [3]i32 = undefined;
                try nums(&it, i32, &a);
                v.speedf1 = a[0];
                v.speedf2 = a[1];
                v.speedf3 = a[2];
            } else if (std.mem.eql(u8, key, "voice.speed_percent")) {
                v.speed_percent = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.flutter")) {
                v.flutter = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.roughness")) {
                v.roughness = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.echo")) {
                var a: [2]i32 = undefined;
                try nums(&it, i32, &a);
                v.echo_delay = a[0];
                v.echo_amp = a[1];
            } else if (std.mem.eql(u8, key, "voice.n_harmonic_peaks")) {
                v.n_harmonic_peaks = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.peak_shape")) {
                v.peak_shape = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.voicing")) {
                v.voicing = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.formant_factor")) {
                v.formant_factor = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.consonant_amp")) {
                var a: [2]i32 = undefined;
                try nums(&it, i32, &a);
                v.consonant_amp = a[0];
                v.consonant_ampv = a[1];
            } else if (std.mem.eql(u8, key, "voice.samplerate")) {
                v.samplerate = @intCast(try num(it.next().?));
            } else if (std.mem.eql(u8, key, "voice.klattv")) {
                try nums(&it, i32, &v.klattv);
            } else if (std.mem.eql(u8, key, "voice.freq")) {
                try nums(&it, i32, &v.freq);
            } else if (std.mem.eql(u8, key, "voice.height")) {
                try nums(&it, i32, &v.height);
            } else if (std.mem.eql(u8, key, "voice.width")) {
                try nums(&it, i32, &v.width);
            } else if (std.mem.eql(u8, key, "voice.freqadd")) {
                try nums(&it, i32, &v.freqadd);
            } else if (std.mem.eql(u8, key, "voice.freq2")) {
                try nums(&it, i32, &v.freq2);
            } else if (std.mem.eql(u8, key, "voice.height2")) {
                try nums(&it, i32, &v.height2);
            } else if (std.mem.eql(u8, key, "voice.breath")) {
                try nums(&it, i32, &v.breath);
            } else if (std.mem.eql(u8, key, "voice.breathw")) {
                try nums(&it, i32, &v.breathw);
            } else if (std.mem.eql(u8, key, "voice.tone_adjust")) {
                try nums(&it, u8, &v.tone_adjust);
            } else if (std.mem.eql(u8, key, "tr.param")) {
                try nums(&it, i32, &self.synth.lang_param);
            }
        }
        return .{ .clauses = try clauses.toOwnedSlice(arena) };
    }

    fn loadClause(self: *Replay, c: *const Clause) void {
        self.synth.speed = .{
            .pause_factor = c.speed[0],
            .clause_pause_factor = c.speed[1],
            .min_pause = @bitCast(c.speed[2]),
            .wav_factor = c.speed[3],
            .lenmod_factor = c.speed[4],
            .lenmod2_factor = c.speed[5],
            .min_sample_len = c.speed[6],
            .fast_settings = c.speed[7],
        };
        self.synth.embedded_value = c.embedded_value;
        self.synth.embedded_list = c.embedded_list;
        @memcpy(self.phoneme_list[0 .. c.n_ph + 3], c.ph);
        self.n_phoneme_list = c.n_ph;
    }

    /// One espeak_Synth() call (speech.c Synthesize()): all clauses of the
    /// line are synthesised and the PCM appended to `out`.
    pub fn synthLine(self: *Replay, gpa: std.mem.Allocator, phl: Phl, out: *std.ArrayList(u8)) !void {
        const synth = &self.synth;
        if (!self.started) {
            // the .phl header has set the voice
            try commands.init(synth, @import("voice.zig").en_us_phonemes);
            self.started = true;
        }
        var next: usize = 0;

        // SpeakNextClause(0)
        if (next < phl.clauses.len) {
            self.loadClause(&phl.clauses[next]);
            next += 1;
            _ = commands.generate(synth, &self.phoneme_list, &self.n_phoneme_list, false);
        }

        var chunk: [outbuf_size / 2]i16 = undefined;
        while (true) {
            const n = generator.fill(synth, &chunk);
            try out.appendSlice(gpa, std.mem.sliceAsBytes(chunk[0..n]));

            if (commands.generate(synth, &self.phoneme_list, &self.n_phoneme_list, true) == 0) {
                if (generator.wcmdqUsed(synth) == 0) {
                    // SpeakNextClause(1)
                    if (next >= phl.clauses.len) return;
                    self.loadClause(&phl.clauses[next]);
                    next += 1;
                    _ = commands.generate(synth, &self.phoneme_list, &self.n_phoneme_list, false);
                }
            }
        }
    }
};
