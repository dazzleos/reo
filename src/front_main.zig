const std = @import("std");
const front = @import("front");

pub fn main(init: std.process.Init) !void {
    _ = front;
    try std.Io.File.stdout().writeStreamingAll(init.io, "front: not implemented yet\n");
}
