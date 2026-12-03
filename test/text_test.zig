const std = @import("std");
const reo = @import("reo");
const internal = reo.internal;

test "every module compiles" {
    inline for (comptime std.meta.declarations(internal)) |d| std.testing.refAllDecls(@field(internal, d));
}

// The full comparison against gold/NNN.ph is test/check_front.sh (with the
// phonemes tool).
test "phonemes of corpus line 1" {
    const gpa = std.testing.allocator;
    const speaker = try reo.Speaker.create(gpa, .{});
    defer speaker.destroy(gpa);
    const tr = &speaker.translator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try internal.phonemize.phonemize(tr, gpa, "The quick brown fox jumps over the lazy dog.", &out);
    try std.testing.expectEqualStrings("D@2 kw'Ik br'aUn f'0ks dZ'Vmps ,oUv3 D@2 l'eIzi d'0g\n", out.items);
}

const foreign = reo.internal.foreign;
const testing = std.testing;

test "Māori words in New Zealand English" {
    for ([_][]const u8{ "kia", "ora", "whānau", "taupō", "whangarei", "paraparaumu", "ruapehu", "tamaki", "aotearoa" }) |w|
        try testing.expectEqualStrings("mi", foreign.languageOf(.en_nz, w).?);
    // Not in other English.
    try testing.expect(foreign.languageOf(.en_us, "whangarei") == null);
    try testing.expect(foreign.languageOf(.en_gb, "kia") == null);
}

test "English words are English" {
    for ([_][]const u8{ "time", "more", "here", "where", "white", "tune", "potato", "a", "the", "mate", "puke", "monkey", "panama" }) |w|
        try testing.expect(foreign.languageOf(.en_nz, w) == null);
}

test "Spanish words in any English" {
    for ([_][]const u8{ "jalapeño", "señor", "bogotá", "corazón", "niño" }) |w| {
        try testing.expectEqualStrings("es", foreign.languageOf(.en_us, w).?);
        try testing.expectEqualStrings("es", foreign.languageOf(.en_nz, w).?);
    }
    // "é" alone is French as often: English's own (café); "ü" German; á
    // with a letter Spanish has not, another language's.
    for ([_][]const u8{ "café", "über", "müller", "dvořák", "são" }) |w|
        try testing.expect(foreign.languageOf(.en_us, w) == null);
    // Not in other languages (their dictionaries say).
    try testing.expect(foreign.languageOf(.fr, "señor") == null);
}
