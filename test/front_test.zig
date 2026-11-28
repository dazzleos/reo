const std = @import("std");
const front = @import("front");

test "front compiles" {
    std.testing.refAllDecls(front);
    inline for (comptime std.meta.declarations(front)) |d| {
        const decl = @field(front, d);
        if (@TypeOf(decl) == type and @typeInfo(decl) == .@"struct") std.testing.refAllDecls(decl);
    }
}
