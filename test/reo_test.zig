//! Speaks every line of test/corpus.txt, in order in one process (eSpeak NG
//! keeps state from one text to the next), and compares with the eSpeak NG
//! output in gold/: samples with NNN.pcm, phoneme strings with NNN.ph.
const std = @import("std");
const reo = @import("reo");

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

fn streamed(speaker: *reo.Speaker, gpa: std.mem.Allocator, text: []const u8) ![]i16 {
    var samples: std.ArrayList(i16) = .empty;
    var speech = speaker.speech(text);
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
    const speaker = try reo.Speaker.create(testing.allocator, .{});
    defer speaker.destroy(testing.allocator);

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
        const samples = if (ix % 2 == 0) try speaker.say(arena, line) else try streamed(speaker, arena, line);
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
    const speaker = try reo.Speaker.create(testing.allocator, .{});
    defer speaker.destroy(testing.allocator);

    var lines = std.mem.splitScalar(u8, corpus, '\n');
    var ix: usize = 0;
    while (lines.next()) |line| : (ix += 1) {
        if (lines.peek() == null and line.len == 0) break;
        var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();

        var got: std.ArrayList(u8) = .empty;
        var phonemizer = speaker.phonemizer(line);
        var buf: [1024]u8 = undefined;
        while (phonemizer.next()) |clause| {
            try got.appendSlice(arena, clause.phonemeString(&buf));
            try got.append(arena, '\n');
            var waveform = speaker.waveform(clause);
            var samples: [512]i16 = undefined;
            while (waveform.read(&samples) > 0) {}
        }
        try testing.expectEqualStrings(try readGold(arena, ix, "ph"), got.items);
    }
}

const spanish: reo.Options = .{ .language = .es, .dictionaries = &.{.{ .language = .es, .data = @embedFile("es_dict") }} };

test "spanish" {
    const s = try reo.Speaker.create(testing.allocator, spanish);
    defer s.destroy(testing.allocator);
    var phonemizer = s.phonemizer("Hola, ¿cómo estás?");
    var buf: [256]u8 = undefined;
    var got: std.ArrayList(u8) = .empty;
    defer got.deinit(testing.allocator);
    while (phonemizer.next()) |clause| {
        try got.appendSlice(testing.allocator, clause.phonemeString(&buf));
        try got.append(testing.allocator, '\n');
        var w = s.waveform(clause);
        var samples: [512]i16 = undefined;
        while (w.read(&samples) > 0) {}
    }
    try testing.expectEqualStrings("'ola\nk'omo est'as\n", got.items);
}

test "french, with english words" {
    const s = try reo.Speaker.create(testing.allocator, .{ .language = .fr, .dictionaries = &.{.{ .language = .fr, .data = @embedFile("fr_dict") }} });
    defer s.destroy(testing.allocator);
    var phonemizer = s.phonemizer("Facebook et Google.");
    var buf: [256]u8 = undefined;
    const clause = phonemizer.next().?;
    try testing.expectEqualStrings("(en)f'eIsbUk(fr) e (en)g'u:g@L(fr)", clause.phonemeString(&buf));
}

test "mandarin, a tone language" {
    const s = try reo.Speaker.create(testing.allocator, .{ .language = .cmn, .dictionaries = &.{.{ .language = .cmn, .data = @embedFile("cmn_dict") }} });
    defer s.destroy(testing.allocator);
    var phonemizer = s.phonemizer("你好。");
    var buf: [256]u8 = undefined;
    const clause = phonemizer.next().?;
    try testing.expectEqualStrings("ni35X'Au214_|", clause.phonemeString(&buf));
    const samples = try s.say(testing.allocator, "你好。");
    defer testing.allocator.free(samples);
    try testing.expect(samples.len > 0);
}

test "a language other than English needs its dictionary" {
    try testing.expectError(error.NoDictionary, reo.Speaker.create(testing.allocator, .{ .language = .es }));
}

test "speakers are independent" {
    const gpa = testing.allocator;
    const texts = [_][]const u8{ "Hello World. How are you today?", "El niño come una manzana en el jardín, ¿verdad?" };
    const options = [_]reo.Options{ .{}, spanish };

    // each text alone, from a fresh speaker
    var alone: [2][]i16 = undefined;
    for (texts, options, &alone) |text, o, *out| {
        const s = try reo.Speaker.create(gpa, o);
        defer s.destroy(gpa);
        out.* = try s.say(gpa, text);
    }
    defer for (alone) |a| gpa.free(a);

    // both at once, a buffer from each in turn
    var speakers: [2]*reo.Speaker = undefined;
    for (&speakers, options) |*s, o| s.* = try reo.Speaker.create(gpa, o);
    defer for (speakers) |s| s.destroy(gpa);
    var speeches = [2]reo.Speech{ speakers[0].speech(texts[0]), speakers[1].speech(texts[1]) };
    var got = [2]std.ArrayList(i16){ .empty, .empty };
    defer for (&got) |*g| g.deinit(gpa);
    var buf: [500]i16 = undefined;
    var active: usize = 2;
    while (active > 0) {
        active = 0;
        for (&speeches, &got) |*sp, *g| {
            const n = sp.read(&buf);
            if (n > 0) active += 1;
            try g.appendSlice(gpa, buf[0..n]);
        }
    }
    for (alone, got) |a, g| try testing.expectEqualSlices(i16, a, g.items);
}

test "speakers on two threads at once" {
    const gpa = testing.allocator;
    const texts = [_][]const u8{ "There are seven new messages in your inbox.", "Cuesta 5,99 €, el 50 % de 200 personas." };
    const options = [_]reo.Options{ .{}, spanish };
    var alone: [2][]i16 = undefined;
    for (texts, options, &alone) |text, o, *out| {
        const s = try reo.Speaker.create(gpa, o);
        defer s.destroy(gpa);
        out.* = try s.say(gpa, text);
    }
    defer for (alone) |a| gpa.free(a);

    const Job = struct {
        text: []const u8,
        options: reo.Options,
        result: ?[]i16 = null,
        fn run(job: *@This()) void {
            const s = reo.Speaker.create(std.heap.page_allocator, job.options) catch return;
            defer s.destroy(std.heap.page_allocator);
            // a few times over, so the threads overlap
            for (0..5) |_| {
                if (job.result) |r| std.heap.page_allocator.free(r);
                job.result = s.say(std.heap.page_allocator, job.text) catch null;
            }
        }
    };
    var jobs = [2]Job{ .{ .text = texts[0], .options = options[0] }, .{ .text = texts[1], .options = options[1] } };
    var threads: [2]std.Thread = undefined;
    for (&threads, &jobs) |*t, *j| t.* = try std.Thread.spawn(.{}, Job.run, .{j});
    for (threads) |t| t.join();
    defer for (jobs) |j| if (j.result) |r| std.heap.page_allocator.free(r);
    for (jobs) |j| try testing.expect(j.result != null);
    // the last of five runs carries state from the four before it, so it is
    // compared with five runs on one thread
    for (texts, options, jobs) |text, o, j| {
        const s = try reo.Speaker.create(gpa, o);
        defer s.destroy(gpa);
        var last: []i16 = &.{};
        for (0..5) |_| {
            gpa.free(last);
            last = try s.say(gpa, text);
        }
        defer gpa.free(last);
        try testing.expectEqualSlices(i16, last, j.result.?);
    }
}
