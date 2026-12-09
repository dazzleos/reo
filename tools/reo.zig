//! The Reo speech synthesiser from the command line.
//!
//! reo "text" out.wav                  16 bit mono WAV
//! reo --raw "text" out.pcm            headerless samples
//! reo --phonemes "text"               the phonemes of each clause
//! reo --corpus corpus.txt outdir      every line to outdir/NNN.pcm, in one
//!                                     process (eSpeak NG keeps state between texts)
//! reo --phl "text"                    phoneme lists after the lengths are set (debugging)
//!
//! Before these, `--language es` speaks another language (en_us, en_gb,
//! en_nz, mi, hi, ne, mr, kn, ml, or, pa, gu, bn, te, ta, ur, ru, uk, tr, vi, id, it, fa, sw, pl,
//! ms, nl, ro, es, fr,
//! de, pt_br, pt_pt, ar, ja, cmn, ko), and `--like-espeak` says exactly what
//! eSpeak NG says (English saying no other languages' words in them).
const std = @import("std");
const reo = @import("reo");
const dictionaries = @import("dictionaries");

const usage =
    \\usage: reo [--language xx] [--like-espeak] ...
    \\       reo [--raw] "text" out.wav
    \\       reo --phonemes "text"
    \\       reo --corpus corpus.txt outdir
    \\       reo --phl "text"
    \\
;

fn fail(io: std.Io) noreturn {
    std.Io.File.stderr().writeStreamingAll(io, usage) catch {};
    std.process.exit(2);
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    var args = init.minimal.args.iterate();
    _ = args.next();
    var first = args.next() orelse fail(io);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var options: reo.Options = .{ .dictionaries = &dictionaries.all };
    while (true) {
        if (std.mem.eql(u8, first, "--language")) {
            const name = args.next() orelse fail(io);
            options.language = std.meta.stringToEnum(reo.Language, name) orelse fail(io);
        } else if (std.mem.eql(u8, first, "--like-espeak")) {
            options.like_espeak = true;
        } else break;
        first = args.next() orelse fail(io);
    }
    const speaker = try reo.Speaker.create(gpa, options);
    defer speaker.destroy(gpa);

    if (std.mem.eql(u8, first, "--phonemes")) {
        const text = args.next() orelse fail(io);
        var phonemizer = speaker.phonemizer(text);
        var buf: [1024]u8 = undefined;
        while (phonemizer.next()) |clause| {
            try out.appendSlice(gpa, clause.phonemeString(&buf));
            try out.append(gpa, '\n');
            // synthesise it, as the next clause can only be read after that
            var waveform = speaker.waveform(clause);
            var samples: [1024]i16 = undefined;
            while (waveform.read(&samples) > 0) {}
        }
        try std.Io.File.stdout().writeStreamingAll(io, out.items);
    } else if (std.mem.eql(u8, first, "--phl")) {
        const text = args.next() orelse fail(io);
        try reo.dumpPhl(speaker, gpa, text, &out);
        try std.Io.File.stdout().writeStreamingAll(io, out.items);
    } else if (std.mem.eql(u8, first, "--corpus")) {
        const corpus = args.next() orelse fail(io);
        const dir = args.next() orelse fail(io);
        const data = try cwd.readFileAlloc(io, corpus, gpa, .unlimited);
        defer gpa.free(data);
        try cwd.createDirPath(io, dir);
        var lines = std.mem.splitScalar(u8, data, '\n');
        var k: usize = 0;
        while (lines.next()) |line| : (k += 1) {
            if (lines.peek() == null and line.len == 0) break;
            const samples = try speaker.say(gpa, line);
            defer gpa.free(samples);
            var name: [4096]u8 = undefined;
            const path = try std.fmt.bufPrint(&name, "{s}/{d:0>3}.pcm", .{ dir, k });
            out.clearRetainingCapacity();
            try appendSamples(gpa, &out, samples);
            try cwd.writeFile(io, .{ .sub_path = path, .data = out.items });
        }
    } else {
        const raw = std.mem.eql(u8, first, "--raw");
        const text = if (raw) args.next() orelse fail(io) else first;
        const path = args.next() orelse fail(io);
        const samples = try speaker.say(gpa, text);
        defer gpa.free(samples);
        if (!raw) try writeWavHeader(gpa, &out, samples.len);
        try appendSamples(gpa, &out, samples);
        try cwd.writeFile(io, .{ .sub_path = path, .data = out.items });
    }
}

/// 16 bit little endian, as in WAV files.
fn appendSamples(gpa: std.mem.Allocator, out: *std.ArrayList(u8), samples: []const i16) !void {
    for (samples) |s| try out.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(i16, s)));
}

fn writeWavHeader(gpa: std.mem.Allocator, out: *std.ArrayList(u8), n_samples: usize) !void {
    const data_len: u32 = @intCast(n_samples * 2);
    const le = std.mem.nativeToLittle;
    try out.appendSlice(gpa, "RIFF");
    try out.appendSlice(gpa, &std.mem.toBytes(le(u32, 36 + data_len)));
    try out.appendSlice(gpa, "WAVEfmt ");
    try out.appendSlice(gpa, &std.mem.toBytes(le(u32, 16)));
    try out.appendSlice(gpa, &std.mem.toBytes(le(u16, 1))); // PCM
    try out.appendSlice(gpa, &std.mem.toBytes(le(u16, 1))); // mono
    try out.appendSlice(gpa, &std.mem.toBytes(le(u32, reo.sample_rate)));
    try out.appendSlice(gpa, &std.mem.toBytes(le(u32, reo.sample_rate * 2)));
    try out.appendSlice(gpa, &std.mem.toBytes(le(u16, 2))); // bytes per sample
    try out.appendSlice(gpa, &std.mem.toBytes(le(u16, 16))); // bits per sample
    try out.appendSlice(gpa, "data");
    try out.appendSlice(gpa, &std.mem.toBytes(le(u32, data_len)));
}
