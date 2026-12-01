//! speak: the whole chain, text -> front end -> CalcLengths -> back end -> PCM
//! (16 bit mono, 22050 Hz), for the en-us voice.
const std = @import("std");
pub const front = @import("front.zig");
pub const back = @import("back.zig");
pub const setlengths = @import("setlengths.zig");
const st = front.state;
const t = back.t;

/// The en-us voice (voice.* and tr.* header lines of a .phl).
const voice_hdr = @embedFile("voice_hdr");

var initialised = false;
/// phonemes of the current clause, in st.phoneme_list, still to synthesise
var n_phoneme_list: usize = 0;

/// espeak_Initialize() + espeak_SetVoiceByName("en-us").
pub fn init() !void {
    if (initialised) return;
    initialised = true;
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    _ = try back.parse(arena_state.allocator(), voice_hdr);
    if (!front.translate.Init()) return error.InitFailed;
    back.init();
    setlengths.initSpeed();
}

/// Fetch the next clause from the front end, run CalcLengths and hand the
/// phoneme list to the back end.
fn loadNext() void {
    const c = front.textphon.nextClause();
    const n = c.list.len;
    setlengths.calcLengths(&st.translator, st.phoneme_list[0..], n);
    n_phoneme_list = n;
    t.embedded_list = @splat(0);
}

/// Write the phoneme list of every clause of `text`, after CalcLengths, in
/// the "ph" line format of the C reference's .phl dumps (for debugging).
pub fn dumpPhl(gpa: std.mem.Allocator, text: [:0]const u8, out: *std.ArrayList(u8)) !void {
    try init();
    front.textphon.begin(text);
    var k: usize = 0;
    while (true) : (k += 1) {
        const c = front.textphon.nextClause();
        const n = c.list.len;
        setlengths.calcLengths(&st.translator, st.phoneme_list[0..], n);
        var buf: [256]u8 = undefined;
        try out.appendSlice(gpa, try std.fmt.bufPrint(&buf, "clause {d}\n", .{k}));
        for (st.phoneme_list[0 .. n + 3], 0..) |p, ix| {
            try out.appendSlice(gpa, try std.fmt.bufPrint(&buf, "ph {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d} {d}\n", .{
                ix,       p.synthflags, p.phcode,                    p.stresslevel, p.sourceix, p.wordstress, p.tone_ph,
                p.length, p.env,        p.type,                      p.prepause,    p.amp,      p.newword,    p.pitch1,
                p.pitch2, p.std_length, if (p.ph) |q| q.code else 0,
            }));
        }
        if (front.textphon.eof()) break;
    }
}

/// One espeak_Synth() call (speech.c Synthesize()): all clauses of `text`
/// are synthesised and the PCM appended to `out`.
pub fn synthText(gpa: std.mem.Allocator, text: [:0]const u8, out: *std.ArrayList(u8)) !void {
    try init();
    const wg = back.wg;
    front.textphon.begin(text);

    // SpeakNextClause(0)
    loadNext();
    _ = back.synthesize.generate(&st.phoneme_list, &n_phoneme_list, false);

    while (true) {
        wg.out_ptr = 0;
        wg.out_end = back.outbuf_size;
        _ = wg.wavegenFill();
        try out.appendSlice(gpa, wg.out_buf[0..wg.out_ptr]);

        if (back.synthesize.generate(&st.phoneme_list, &n_phoneme_list, true) == 0) {
            if (wg.wcmdqUsed() == 0) {
                // SpeakNextClause(1)
                if (front.textphon.eof()) return;
                loadNext();
                _ = back.synthesize.generate(&st.phoneme_list, &n_phoneme_list, false);
            }
        }
    }
}

test {
    std.testing.refAllDecls(@This());
}
