// Synthesises every line of test/corpus.txt (in order, in one process) with
// the full text -> PCM chain and compares byte for byte with gold/NNN.pcm.
const std = @import("std");
const speak = @import("speak");

test "speak (text -> PCM) matches gold/*.pcm" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    const corpus = try std.Io.Dir.cwd().readFileAlloc(io, "test/corpus.txt", gpa, .unlimited);
    defer gpa.free(corpus);

    var matched: usize = 0;
    var total: usize = 0;
    var it = std.mem.splitScalar(u8, corpus, '\n');
    var ix: usize = 0;
    while (it.next()) |line| : (ix += 1) {
        if (it.peek() == null and line.len == 0) break;
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const gold_path = try std.fmt.allocPrint(arena, "gold/{d:0>3}.pcm", .{ix});
        const gold = try std.Io.Dir.cwd().readFileAlloc(io, gold_path, arena, .unlimited);
        const z = try arena.allocSentinel(u8, line.len, 0);
        @memcpy(z, line);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        try speak.synthText(gpa, z, &out);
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
    std.debug.print("speak: {d}/{d} lines match gold PCM\n", .{ matched, total });
    try std.testing.expectEqual(total, matched);
}
