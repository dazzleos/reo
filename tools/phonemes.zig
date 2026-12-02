//! phonemes <corpus.txt>: for every line k of the corpus, "=== NNN" and the
//! phoneme strings as espeak_TextToPhonemes gives them (as in gold/NNN.ph).
//! phonemes --phl <corpus.txt>: the phoneme lists instead.
//! phonemes --lookup word...: dictionary entries.
//! Before these, `--language es --dictionary es_dict` uses another language.
const std = @import("std");
const speak = @import("speak");
const internal = speak.internal;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var args = init.minimal.args.iterate();
    _ = args.next();
    const usage = "usage: phonemes [--language xx --dictionary xx_dict] <corpus.txt> | --phl <corpus.txt> | --lookup word...\n";
    var path = args.next() orelse {
        try std.Io.File.stderr().writeStreamingAll(io, usage);
        std.process.exit(2);
    };
    var options: speak.Options = .{};
    var dictionary: ?[]u8 = null;
    defer if (dictionary) |d| gpa.free(d);
    while (true) {
        if (std.mem.eql(u8, path, "--language")) {
            options.language = std.meta.stringToEnum(speak.Language, args.next() orelse std.process.exit(2)) orelse std.process.exit(2);
        } else if (std.mem.eql(u8, path, "--dictionary")) {
            dictionary = try std.Io.Dir.cwd().readFileAlloc(io, args.next() orelse std.process.exit(2), gpa, .unlimited);
            options.dictionary = dictionary;
        } else break;
        path = args.next() orelse std.process.exit(2);
    }
    const speaker = try speak.Speaker.create(gpa, options);
    defer speaker.destroy(gpa);
    speaker.activate();
    const tr = &speaker.translator;
    if (std.mem.eql(u8, path, "--lookup")) {
        var o: std.ArrayList(u8) = .empty;
        defer o.deinit(gpa);
        while (args.next()) |w| {
            var ph: internal.types.Phonemes = .{};
            var dec: [400]u8 = undefined;
            const f: u32 = if (internal.dictionary.lookup(tr, w, &ph)) |a| a.bits() else 0;
            const decoded = internal.dictionary.decodePhonemes(ph.items(), &dec);
            const s = try std.fmt.allocPrint(gpa, "{s}: hash={d} flags=0x{x} ph='{s}'\n", .{ w, internal.dictionary.hashDictionary(w), f, decoded });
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
        if (phl) try internal.phonemize.dumpPhl(tr, gpa, z, &out) else try internal.phonemize.phonemize(tr, gpa, z, &out);
    }
    try std.Io.File.stdout().writeStreamingAll(io, out.items);
}
