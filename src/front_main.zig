//! front CLI: `front <corpus.txt>` prints, for every line k of the corpus,
//! a header "=== NNN" followed by the phoneme string(s) as espeak_TextToPhonemes
//! would produce them (same content as gold/NNN.ph).
const std = @import("std");
const front = @import("front");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var args = init.minimal.args.iterate();
    _ = args.next();
    const path = args.next() orelse {
        try std.Io.File.stderr().writeStreamingAll(io, "usage: front <corpus.txt> | front --lookup word...\n");
        std.process.exit(2);
    };
    if (std.mem.eql(u8, path, "--lookup")) {
        if (!front.translate.Init()) std.process.exit(1);
        var o: std.ArrayList(u8) = .empty;
        defer o.deinit(gpa);
        while (args.next()) |w| {
            var ph: [200]u8 = @splat(0);
            var dec: [400]u8 = @splat(0);
            const f = front.dict.Lookup(&front.state.translator, w.ptr, &ph, ph.len);
            front.dict.DecodePhonemes(&ph, &dec);
            const s = try std.fmt.allocPrint(gpa, "{s}: hash={d} flags=0x{x} ph='{s}'\n", .{ w, front.dict.HashDictionary(w.ptr), f, std.mem.sliceTo(&dec, 0) });
            defer gpa.free(s);
            try o.appendSlice(gpa, s);
        }
        try std.Io.File.stdout().writeStreamingAll(io, o.items);
        return;
    }
    var phl = false;
    var corpus = path;
    if (std.mem.eql(u8, path, "--phl")) {
        phl = true;
        corpus = args.next() orelse std.process.exit(2);
    }
    const data = try std.Io.Dir.cwd().readFileAlloc(io, corpus, gpa, .unlimited);
    defer gpa.free(data);

    if (!front.translate.Init()) {
        try std.Io.File.stderr().writeStreamingAll(io, "front: init failed\n");
        std.process.exit(1);
    }

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var it = std.mem.splitScalar(u8, data, '\n');
    var k: usize = 0;
    while (it.next()) |line| : (k += 1) {
        if (it.peek() == null and line.len == 0) break;
        const z = try gpa.allocSentinel(u8, line.len, 0);
        @memcpy(z, line);
        defer gpa.free(z);
        var hdr: [16]u8 = undefined;
        try out.appendSlice(gpa, try std.fmt.bufPrint(&hdr, "=== {d:0>3}\n", .{k}));
        if (phl) try front.textphon.dumpPhl(gpa, z, &out) else try front.textphon.phonemize(gpa, z, &out);
    }
    try std.Io.File.stdout().writeStreamingAll(io, out.items);
}
