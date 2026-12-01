//! Speaks every line of test/corpus.txt, in order in one process (eSpeak NG
//! keeps state from one text to the next), and compares with the eSpeak NG
//! output in gold/: samples with NNN.pcm, phoneme strings with NNN.ph.
const std = @import("std");
const speak = @import("speak");

const testing = std.testing;

fn readCorpus() ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(testing.io, "test/corpus.txt", testing.allocator, .unlimited);
}

/// gold/NNN.<ext>
fn readGold(arena: std.mem.Allocator, ix: usize, ext: []const u8) ![]u8 {
    const path = try std.fmt.allocPrint(arena, "gold/{d:0>3}.{s}", .{ ix, ext });
    return std.Io.Dir.cwd().readFileAlloc(testing.io, path, arena, .unlimited);
}

/// gold PCM is 16 bit little endian
fn goldSamples(arena: std.mem.Allocator, bytes: []const u8) ![]i16 {
    const samples = try arena.alloc(i16, bytes.len / 2);
    for (samples, 0..) |*s, i| s.* = std.mem.readInt(i16, bytes[i * 2 ..][0..2], .little);
    return samples;
}

fn streamed(gpa: std.mem.Allocator, text: []const u8) ![]i16 {
    var samples: std.ArrayList(i16) = .empty;
    var speech = try speak.Speech.init(text);
    var buf: [37]i16 = undefined;
    while (true) {
        const n = speech.read(&buf);
        if (n == 0) break;
        try samples.appendSlice(gpa, buf[0..n]);
    }
    return samples.items;
}

test "say() and Speech match eSpeak NG on the corpus" {
    const corpus = try readCorpus();
    defer testing.allocator.free(corpus);

    var lines = std.mem.splitScalar(u8, corpus, '\n');
    var ix: usize = 0;
    var mismatches: usize = 0;
    while (lines.next()) |line| : (ix += 1) {
        if (lines.peek() == null and line.len == 0) break;
        var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        const gold = try goldSamples(arena, try readGold(arena, ix, "pcm"));
        // alternate lines are streamed through a small, odd sized buffer
        const samples = if (ix % 2 == 0) try speak.say(arena, line) else try streamed(arena, line);
        if (!std.mem.eql(i16, samples, gold)) {
            mismatches += 1;
            std.debug.print("line {d:0>3}: {d} samples, gold {d}, first difference at {d}\n", .{
                ix, samples.len, gold.len, std.mem.indexOfDiff(i16, samples, gold) orelse 0,
            });
        }
    }
    try testing.expectEqual(0, mismatches);
}

test "Phonemizer gives eSpeak NG's phonemes" {
    const corpus = try readCorpus();
    defer testing.allocator.free(corpus);

    var lines = std.mem.splitScalar(u8, corpus, '\n');
    var ix: usize = 0;
    while (lines.next()) |line| : (ix += 1) {
        if (lines.peek() == null and line.len == 0) break;
        var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        var got: std.ArrayList(u8) = .empty;
        var phonemizer = try speak.Phonemizer.init(line);
        var buf: [1024]u8 = undefined;
        while (phonemizer.next()) |clause| {
            try got.appendSlice(arena, clause.phonemeString(&buf));
            try got.append(arena, '\n');
            var waveform = speak.Waveform.init(clause);
            var samples: [512]i16 = undefined;
            while (waveform.read(&samples) > 0) {}
        }
        try testing.expectEqualStrings(try readGold(arena, ix, "ph"), got.items);
    }
}
