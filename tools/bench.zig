//! speak-bench [repeats]: times speaking test/corpus.txt (built in).
//! Prints how long synthesis took against how long the speech lasts, and
//! the time to the first samples of a sentence (the latency a listener hears).
const std = @import("std");
const speak = @import("speak");

const corpus = @embedFile("corpus");

fn now() u64 {
    var ts: std.os.linux.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var args = init.minimal.args.iterate();
    _ = args.next();
    const repeats = if (args.next()) |a| try std.fmt.parseInt(usize, a, 10) else 1;

    var samples_total: usize = 0;
    var first_total: u64 = 0;
    var n_lines: usize = 0;
    var buf: [1024]i16 = undefined;
    const speaker = try speak.Speaker.create(gpa, .{});
    defer speaker.destroy(gpa);

    const start = now();
    for (0..repeats) |_| {
        var lines = std.mem.splitScalar(u8, corpus, '\n');
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const t0 = now();
            var speech = speaker.speech(line);
            var first = true;
            while (true) {
                const n = speech.read(&buf);
                if (n == 0) break;
                if (first) {
                    first_total += now() - t0;
                    first = false;
                }
                samples_total += n;
            }
            n_lines += 1;
        }
    }
    const elapsed = now() - start;

    const audio_s = @as(f64, @floatFromInt(samples_total)) / speak.sample_rate;
    const cpu_s = @as(f64, @floatFromInt(elapsed)) / std.time.ns_per_s;
    var out_buf: [512]u8 = undefined;
    const out = try std.fmt.bufPrint(&out_buf,
        \\{d} sentences, {d:.1} s of speech in {d:.3} s
        \\real-time factor {d:.4} ({d:.1}x faster than real time)
        \\first samples after {d:.2} ms on average
        \\
    , .{
        n_lines,         audio_s,         cpu_s,
        cpu_s / audio_s, audio_s / cpu_s, @as(f64, @floatFromInt(first_total)) / @as(f64, @floatFromInt(n_lines)) / 1e6,
    });
    try std.Io.File.stdout().writeStreamingAll(io, out);
}
