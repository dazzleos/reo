const std = @import("std");
const front = @import("front");

test "front compiles" {
    std.testing.refAllDecls(front);
    inline for (comptime std.meta.declarations(front)) |d| {
        const decl = @field(front, d);
        if (@TypeOf(decl) == type and @typeInfo(decl) == .@"struct") std.testing.refAllDecls(decl);
    }
}

// The full 109-line comparison against gold/NNN.ph is done by test/check_front.sh
// (it drives the `front` CLI and diffs).
test "phonemes of corpus line 1" {
    const gpa = std.testing.allocator;
    try std.testing.expect(front.translate.Init());
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try front.textphon.phonemize(gpa, "The quick brown fox jumps over the lazy dog.", &out);
    try std.testing.expectEqualStrings("D@2 kw'Ik br'aUn f'0ks dZ'Vmps ,oUv3 D@2 l'eIzi d'0g\n", out.items);
}
