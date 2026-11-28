// usage: back <outdir> <a.phl> [b.phl ...]
// Synthesises the .phl files in order in one process (wavegen state persists
// from one line to the next) and writes <outdir>/<basename>.pcm for each.
const std = @import("std");
const back = @import("back");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var args = init.minimal.args.iterate();
    _ = args.next();
    back.wg.trace_on = true; // TEMP debugging
    const outdir = args.next() orelse {
        try std.Io.File.stderr().writeStreamingAll(io, "usage: back <outdir> <file.phl>...\n");
        std.process.exit(2);
    };
    try std.Io.Dir.cwd().createDirPath(io, outdir);
    while (args.next()) |path| {
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const text = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
        const phl = try back.parse(arena, text);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        try back.synthLine(gpa, phl, &out);
        const base = std.fs.path.stem(path);
        const name = try std.fmt.allocPrint(arena, "{s}/{s}.pcm", .{ outdir, base });
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = name, .data = out.items });
    }
}
