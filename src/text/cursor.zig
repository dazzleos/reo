//! A position in a word buffer.
//!
//! Words are translated in place, in 0-terminated buffers which start with a
//! 0 and usually a space, so that the spelling rules can look at the letters
//! either side of a word.  A cursor reads 0 outside its buffer.
const chars = @import("characters.zig");

pub const Cursor = struct {
    buf: []u8,
    pos: usize = 0,

    /// The byte here (0 outside the buffer).
    pub inline fn get(c: Cursor) u8 {
        return if (c.pos < c.buf.len) c.buf[c.pos] else 0;
    }

    /// The byte `off` bytes from here (0 outside the buffer).
    pub inline fn at(c: Cursor, off: isize) u8 {
        const i = @as(isize, @intCast(c.pos)) + off;
        return if (i >= 0 and i < c.buf.len) c.buf[@intCast(i)] else 0;
    }

    /// The byte `n` bytes on (0 outside the buffer).
    pub inline fn peek(c: Cursor, n: usize) u8 {
        return if (c.pos + n < c.buf.len) c.buf[c.pos + n] else 0;
    }

    /// Set the byte `off` bytes from here.
    pub inline fn set(c: Cursor, off: isize, b: u8) void {
        c.buf[@intCast(@as(isize, @intCast(c.pos)) + off)] = b;
    }

    /// The cursor `n` bytes on.
    pub inline fn plus(c: Cursor, n: usize) Cursor {
        return .{ .buf = c.buf, .pos = c.pos + n };
    }

    /// The cursor `n` bytes back.
    pub inline fn minus(c: Cursor, n: usize) Cursor {
        return .{ .buf = c.buf, .pos = c.pos - n };
    }

    /// The cursor `n` bytes on (or back, if negative).
    pub inline fn offset(c: Cursor, n: isize) Cursor {
        return .{ .buf = c.buf, .pos = @intCast(@as(isize, @intCast(c.pos)) + n) };
    }

    /// The text from here to the end of the buffer.
    pub inline fn rest(c: Cursor) []u8 {
        return c.buf[c.pos..];
    }

    /// Decode the UTF-8 character here into `out`; returns its length.
    pub inline fn char(c: Cursor, out: *u21) usize {
        return chars.utf8In(out, c.rest().ptr);
    }

    /// Decode the UTF-8 character which ends here (backwards from here,
    /// as chars.utf8In2); returns its length.
    pub inline fn charBack(c: Cursor, out: *u21) usize {
        return chars.utf8In2(out, c.rest().ptr, true);
    }

    /// The bytes from here up to the next 0.
    pub fn string(c: Cursor) []u8 {
        var n: usize = c.pos;
        while (n < c.buf.len and c.buf[n] != 0) n += 1;
        return c.buf[c.pos..n];
    }
};
