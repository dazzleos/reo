// Ported from eSpeak NG (common.c: utf8_in, utf8_out, IsAlpha, IsDigit, IsSpace,
// IsBracket, towlower2, StringToWord ...).
//
// Copyright (C) 2005 to 2013 by Jonathan Duddington
// email: jonsd@users.sourceforge.net
// Copyright (C) 2013-2017 Reece H. Dunn
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program; if not, see: <http://www.gnu.org/licenses/>.

//! Character helpers.  The C code uses the libc/ucd wide-character
//! classification functions; this port implements them for ASCII, Latin-1,
//! Latin Extended-A/B, Greek and Cyrillic, which is all that English text needs.

const std = @import("std");

pub const CP = [*]const u8;

/// Read a unicode character from a UTF-8 string. Returns bytes used.
pub fn utf8_in(c: *i32, buf: CP) usize {
    return utf8_in2(c, buf, false);
}

pub fn utf8_in2(c: *i32, buf_in: CP, backwards: bool) usize {
    var buf = buf_in;
    while ((buf[0] & 0xc0) == 0x80) {
        if (backwards) buf -= 1 else buf += 1;
    }
    const mask = [4]u8{ 0xff, 0x1f, 0x0f, 0x07 };
    var n_bytes: usize = 0;
    var c1: i32 = buf[0];
    buf += 1;
    if ((c1 & 0x80) != 0) {
        if ((c1 & 0xe0) == 0xc0) n_bytes = 1 else if ((c1 & 0xf0) == 0xe0) n_bytes = 2 else if ((c1 & 0xf8) == 0xf0) n_bytes = 3;
        c1 &= mask[n_bytes];
        var ix: usize = 0;
        while (ix < n_bytes) : (ix += 1) {
            if (buf[0] == 0) break; // truncated
            c1 = (c1 << 6) + (buf[0] & 0x3f);
            buf += 1;
        }
        n_bytes = ix;
    }
    c.* = c1;
    return n_bytes + 1;
}

/// Write a character as UTF-8, returns the number of bytes written.
pub fn utf8_out(c: u32, buf: [*]u8) usize {
    const code = [4]u8{ 0, 0xc0, 0xe0, 0xf0 };
    if (c < 0x80) {
        buf[0] = @intCast(c);
        return 1;
    }
    if (c >= 0x110000) {
        buf[0] = ' ';
        return 1;
    }
    const n_bytes: u5 = if (c < 0x0800) 1 else if (c < 0x10000) 2 else 3;
    var shift: u5 = 6 * n_bytes;
    buf[0] = code[n_bytes] | @as(u8, @intCast(c >> shift));
    var j: usize = 0;
    while (j < n_bytes) : (j += 1) {
        shift -= 6;
        buf[j + 1] = @intCast(0x80 + ((c >> shift) & 0x3f));
    }
    return n_bytes + 1;
}

pub fn strlen(p: CP) usize {
    var n: usize = 0;
    while (p[n] != 0) n += 1;
    return n;
}

pub fn isSpaceAscii(c: u8) bool {
    return c == ' ' or (c >= 9 and c <= 13);
}

pub fn isAlphaAscii(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z');
}

pub fn iswalpha(c: u32) bool {
    if (c < 0x80) return isAlphaAscii(@intCast(c));
    if (c == 0xaa or c == 0xb5 or c == 0xba) return true;
    if (c >= 0xc0 and c <= 0x24f) return c != 0xd7 and c != 0xf7;
    if (c >= 0x250 and c <= 0x2af) return true; // IPA
    if (c >= 0x370 and c <= 0x3ff) return c != 0x37e and c != 0x387;
    if (c >= 0x400 and c <= 0x52f) return true;
    return c > 0x530 and c < 0x2000;
}

pub fn iswdigit(c: u32) bool {
    return c >= '0' and c <= '9';
}

pub fn iswspace(c: u32) bool {
    return c == ' ' or (c >= 9 and c <= 13) or c == 0x85 or c == 0xa0 or c == 0x1680 or
        (c >= 0x2000 and c <= 0x200a) or c == 0x2028 or c == 0x2029 or c == 0x202f or
        c == 0x205f or c == 0x3000;
}

pub fn towlower(c: u32) u32 {
    if (c < 0x80) return if (c >= 'A' and c <= 'Z') c + 32 else c;
    if ((c >= 0xc0 and c <= 0xde and c != 0xd7)) return c + 32;
    if (c >= 0x100 and c <= 0x17f) {
        if ((c >= 0x139 and c <= 0x148) or (c >= 0x179 and c <= 0x17e)) return if (c & 1 == 1) c + 1 else c;
        if (c == 0x130 or c == 0x138 or c == 0x149 or c == 0x178) return c;
        return if (c & 1 == 0) c + 1 else c;
    }
    if (c >= 0x391 and c <= 0x3a9) return c + 32;
    if (c >= 0x410 and c <= 0x42f) return c + 32;
    if (c >= 0x400 and c <= 0x40f) return c + 80;
    return c;
}

pub fn towupper(c: u32) u32 {
    if (c < 0x80) return if (c >= 'a' and c <= 'z') c - 32 else c;
    if ((c >= 0xe0 and c <= 0xfe and c != 0xf7)) return c - 32;
    if (c == 0xff) return 0x178;
    if (c >= 0x100 and c <= 0x17f) {
        if ((c >= 0x139 and c <= 0x148) or (c >= 0x179 and c <= 0x17e)) return if (c & 1 == 0) c - 1 else c;
        if (c == 0x131 or c == 0x138 or c == 0x149 or c == 0x178) return c;
        return if (c & 1 == 1) c - 1 else c;
    }
    if (c >= 0x3b1 and c <= 0x3c9 and c != 0x3c2) return c - 32;
    if (c >= 0x430 and c <= 0x44f) return c - 32;
    if (c >= 0x450 and c <= 0x45f) return c - 80;
    return c;
}

pub fn iswupper(c: u32) bool {
    return towlower(c) != c;
}

pub fn iswlower(c: u32) bool {
    return towupper(c) != c or c == 0xdf;
}

pub fn IsAlpha(c: u32) bool {
    if (iswalpha(c)) return true;
    if (c < 0x300) return false;
    if (c >= 0x300 and c <= 0x36f) return true; // combining accents
    return false;
}

pub fn IsDigit09(c: u32) bool {
    return c >= '0' and c <= '9';
}

pub fn IsDigit(c: u32) bool {
    if (iswdigit(c)) return true;
    return c >= 0x966 and c <= 0x96f;
}

pub fn IsSpace(c: u32) bool {
    if (c == 0) return false;
    if (c >= 0x2500 and c < 0x25a0) return true; // box drawing characters
    if (c >= 0xfff9 and c <= 0xffff) return true; // unicode specials
    return iswspace(c);
}

/// can't use isspace() because on Windows, isspace(0xe1) gives TRUE !
pub fn isspace2(c: u32) bool {
    if ((c & 0xff) == 0 or c > ' ') return false;
    return true;
}

const brackets = [_]u32{ '(', ')', '[', ']', '{', '}', '<', '>', '"', '\'', '`', 0xab, 0xbb, 0x300a, 0x300b, 0xe000 + '<' };

pub fn IsBracket(c: i32) bool {
    if (c >= 0x2014 and c <= 0x201f) return true;
    for (brackets) |b| if (b == c) return true;
    return false;
}

/// Pack up to 4 characters into a word
pub fn StringToWord(string: CP) u32 {
    var word: u32 = 0;
    var ix: u5 = 0;
    while (ix < 4) : (ix += 1) {
        if (string[ix] == 0) break;
        word |= @as(u32, string[ix]) << (ix * 8);
    }
    return word;
}

test "utf8 round trip" {
    var buf: [8]u8 = @splat(0);
    const n = utf8_out(0x2c8, &buf);
    var c: i32 = 0;
    try std.testing.expectEqual(n, utf8_in(&c, &buf));
    try std.testing.expectEqual(@as(i32, 0x2c8), c);
}
