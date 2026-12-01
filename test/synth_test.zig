//! Synthesises test/phlist/NNN.phl (the C reference's phoneme lists for the
//! corpus, in order, in one process) and compares with gold/NNN.pcm.
const std = @import("std");
const phl = @import("speak").internal.phl;

test "the synthesiser matches gold/*.pcm" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var matched: usize = 0;
    var total: usize = 0;
    var ix: usize = 0;
    while (ix < 1000) : (ix += 1) {
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const phl_path = try std.fmt.allocPrint(arena, "test/phlist/{d:0>3}.phl", .{ix});
        const text = std.Io.Dir.cwd().readFileAlloc(io, phl_path, arena, .unlimited) catch break;
        const gold_path = try std.fmt.allocPrint(arena, "gold/{d:0>3}.pcm", .{ix});
        const gold = try std.Io.Dir.cwd().readFileAlloc(io, gold_path, arena, .unlimited);
        const dump = try phl.parse(arena, text);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        try phl.synthLine(gpa, dump, &out);
        total += 1;
        if (std.mem.eql(u8, out.items, gold)) {
            matched += 1;
        } else {
            var d: usize = 0;
            const n = @min(out.items.len, gold.len);
            while (d < n and out.items[d] == gold[d]) d += 1;
            std.debug.print("line {d:0>3}: MISMATCH got {d} bytes, gold {d} bytes, first diff at byte {d}\n", .{ ix, out.items.len, gold.len, d });
        }
    }
    std.debug.print("synthesiser: {d}/{d} lines match gold PCM\n", .{ matched, total });
    try std.testing.expectEqual(total, matched);
}

test "the en-us voice is eSpeak NG's" {
    const internal = @import("speak").internal;
    const types = internal.synth_types;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    // test/voice_hdr: the voice and language lines of the C reference's .phl dumps
    const text = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "test/voice_hdr", arena_state.allocator(), .unlimited);
    const saved = types.current.voice;
    defer types.current.voice = saved;
    _ = try phl.parse(arena_state.allocator(), text);
    try std.testing.expectEqualDeep(types.current.voice, internal.voice.en_us);
    try std.testing.expectEqual(80, internal.phoneme_table.lookupPhonemeTable(internal.voice.en_us_phonemes));
    const tr = &internal.translator.current;
    try std.testing.expect(internal.clause.init(tr));
    try std.testing.expectEqualSlices(i32, &types.current.lang_param, &tr.langopts.param);
}
