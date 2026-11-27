const std = @import("std");
const front = @import("front");

test "front compiles" {
    std.testing.refAllDecls(front);
}
