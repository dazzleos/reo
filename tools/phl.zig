//! phl <outdir> <a.phl> [b.phl ...]: synthesises phoneme lists dumped by
//! the C reference (test/phlist/), in order in one process (the generator's
//! state carries over), to <outdir>/<basename>.pcm, to check the synthesiser
//! on its own.
const std = @import("std");
const phl = @import("speak").internal.phl;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var args = init.minimal.args.iterate();
    _ = args.next();
    const outdir = args.next() orelse {
        try std.Io.File.stderr().writeStreamingAll(io, "usage: phl <outdir> <file.phl>...\n");
        std.process.exit(2);
    };
    try std.Io.Dir.cwd().createDirPath(io, outdir);
    const replay = try phl.Replay.create(gpa);
    defer replay.destroy(gpa);
    while (args.next()) |path| {
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const text = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
        const dump = try replay.parse(arena, text);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        try replay.synthLine(gpa, dump, &out);
        const base = std.fs.path.stem(path);
        const name = try std.fmt.allocPrint(arena, "{s}/{s}.pcm", .{ outdir, base });
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = name, .data = out.items });
    }
}
