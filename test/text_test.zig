const std = @import("std");
const speak = @import("speak");
const internal = speak.internal;

test "every module compiles" {
    inline for (comptime std.meta.declarations(internal)) |d| std.testing.refAllDecls(@field(internal, d));
}

// The full comparison against gold/NNN.ph is test/check_front.sh (with the
// phonemes tool).
test "phonemes of corpus line 1" {
    const gpa = std.testing.allocator;
    const speaker = try speak.Speaker.create(gpa, .{});
    defer speaker.destroy(gpa);
    const tr = &speaker.translator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try internal.phonemize.phonemize(tr, gpa, "The quick brown fox jumps over the lazy dog.", &out);
    try std.testing.expectEqualStrings("D@2 kw'Ik br'aUn f'0ks dZ'Vmps ,oUv3 D@2 l'eIzi d'0g\n", out.items);
}
