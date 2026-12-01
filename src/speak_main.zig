// usage: speak "text" out.wav      (16 bit mono 22050 Hz WAV)
//        speak --corpus corpus.txt outdir (outdir/NNN.pcm per line)
//        speak --phl "text"           (phoneme list after CalcLengths)
//        speak --raw "text" out.pcm (headerless PCM)
const std = @import("std");
const speak = @import("speak");

fn le32(v: u32) [4]u8 {
    return @bitCast(std.mem.nativeToLittle(u32, v));
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var args = init.minimal.args.iterate();
    _ = args.next();
    var raw = false;
    var text_arg = args.next();
    if (text_arg != null and std.mem.eql(u8, text_arg.?, "--phl")) {
        // speak --phl "text": the phoneme list after CalcLengths, to stdout
        const t = args.next() orelse std.process.exit(2);
        const z = try gpa.allocSentinel(u8, t.len, 0);
        defer gpa.free(z);
        @memcpy(z, t);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        try speak.dumpPhl(gpa, z, &out);
        try std.Io.File.stdout().writeStreamingAll(io, out.items);
        return;
    }
    if (text_arg != null and std.mem.eql(u8, text_arg.?, "--corpus")) {
        // speak --corpus corpus.txt outdir: every line, in one process (as
        // eSpeak NG state carries over between calls), to outdir/NNN.pcm
        const corpus = args.next() orelse std.process.exit(2);
        const dir = args.next() orelse std.process.exit(2);
        const data = try std.Io.Dir.cwd().readFileAlloc(io, corpus, gpa, .unlimited);
        defer gpa.free(data);
        try std.Io.Dir.cwd().createDirPath(io, dir);
        var it = std.mem.splitScalar(u8, data, '\n');
        var k: usize = 0;
        while (it.next()) |line| : (k += 1) {
            if (it.peek() == null and line.len == 0) break;
            const z = try gpa.allocSentinel(u8, line.len, 0);
            defer gpa.free(z);
            @memcpy(z, line);
            var pcm: std.ArrayList(u8) = .empty;
            defer pcm.deinit(gpa);
            try speak.synthText(gpa, z, &pcm);
            var name: [4096]u8 = undefined;
            const sub = try std.fmt.bufPrint(&name, "{s}/{d:0>3}.pcm", .{ dir, k });
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = sub, .data = pcm.items });
        }
        return;
    }
    if (text_arg != null and std.mem.eql(u8, text_arg.?, "--raw")) {
        raw = true;
        text_arg = args.next();
    }
    const text = text_arg orelse {
        try std.Io.File.stderr().writeStreamingAll(io, "usage: speak [--raw] \"text\" out.wav\n");
        std.process.exit(2);
    };
    const path = args.next() orelse {
        try std.Io.File.stderr().writeStreamingAll(io, "usage: speak [--raw] \"text\" out.wav\n");
        std.process.exit(2);
    };

    const z = try gpa.allocSentinel(u8, text.len, 0);
    defer gpa.free(z);
    @memcpy(z, text);

    var pcm: std.ArrayList(u8) = .empty;
    defer pcm.deinit(gpa);
    try speak.synthText(gpa, z, &pcm);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    if (!raw) {
        const n: u32 = @intCast(pcm.items.len);
        try out.appendSlice(gpa, "RIFF");
        try out.appendSlice(gpa, &le32(36 + n));
        try out.appendSlice(gpa, "WAVEfmt ");
        try out.appendSlice(gpa, &le32(16));
        try out.appendSlice(gpa, &.{ 1, 0, 1, 0 }); // PCM, mono
        try out.appendSlice(gpa, &le32(22050));
        try out.appendSlice(gpa, &le32(22050 * 2));
        try out.appendSlice(gpa, &.{ 2, 0, 16, 0 });
        try out.appendSlice(gpa, "data");
        try out.appendSlice(gpa, &le32(n));
    }
    try out.appendSlice(gpa, pcm.items);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items });
}
