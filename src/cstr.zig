//! Zero terminated strings in fixed buffers.  eSpeak NG keeps words and
//! phoneme strings as C strings; these helpers give them bounded, slice based
//! operations (snprintf semantics: truncate, always terminate).

const std = @import("std");

/// The zero terminated string at `p`.
pub fn span(p: [*]const u8) []const u8 {
    return std.mem.sliceTo(@as([*:0]const u8, @ptrCast(p)), 0);
}

/// Length of the zero terminated string in `s` (all of `s` if unterminated).
pub fn len(s: []const u8) usize {
    return std.mem.indexOfScalar(u8, s, 0) orelse s.len;
}

/// strcpy into `dst`, truncated to fit.
pub fn copy(dst: []u8, src: []const u8) void {
    if (dst.len == 0) return;
    const n = @min(src.len, dst.len - 1);
    @memcpy(dst[0..n], src[0..n]);
    dst[n] = 0;
}

/// strcat onto the string in `dst`, truncated to fit.
pub fn cat(dst: []u8, src: []const u8) void {
    const l = len(dst);
    if (l >= dst.len) return;
    copy(dst[l..], src);
}

/// sprintf into `buf`; returns the string.
pub fn print(buf: []u8, comptime fmt: []const u8, args: anytype) [:0]const u8 {
    const s = std.fmt.bufPrint(buf[0 .. buf.len - 1], fmt, args) catch buf[0..0];
    buf[s.len] = 0;
    return buf[0..s.len :0];
}

/// Builds a zero terminated string in `buf`, dropping what does not fit.
pub const Builder = struct {
    buf: []u8,
    n: usize = 0,

    pub fn str(self: *Builder, s: []const u8) void {
        for (s) |c| self.chr(c);
    }

    pub fn chr(self: *Builder, c: u8) void {
        if (self.n + 1 < self.buf.len) {
            self.buf[self.n] = c;
            self.n += 1;
        }
    }

    pub fn end(self: *Builder) void {
        if (self.buf.len > 0) self.buf[self.n] = 0;
    }
};

test "bounded copy and cat" {
    var b: [6]u8 = undefined;
    copy(&b, "abc");
    cat(&b, "defg");
    try std.testing.expectEqualStrings("abcde", span(&b));
    try std.testing.expectEqualStrings("x=12", print(&b, "x={d}", .{12}));
}
