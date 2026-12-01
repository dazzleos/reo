// Ported from eSpeak NG (synthdata.c: LoadPhData, SetUpPhonemeTable,
// SelectPhonemeTable, LookupPhonemeTable, PhonemeCode, LookupPhonemeString).
//
// Copyright (C) 2005 to 2014 by Jonathan Duddington
// email: jonsd@users.sourceforge.net
// Copyright (C) 2015-2017 Reece H. Dunn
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

//! The compiled phoneme data: phontab (phoneme tables), phonindex (phoneme
//! programs, u16 words) and phondata (spectra, wave data, envelopes).  All three
//! are embedded in the binary; nothing is read at run time.
//!
//! This is a standalone module (no relative imports) so that both the front
//! end and the back end can import it as "phonemes".

const std = @import("std");

pub const phontab_bytes: []const u8 = @embedFile("phontab");
pub const phonindex_bytes: []const u8 = @embedFile("phonindex");
pub const phondata: []const u8 = @embedFile("phondata");

pub const version_phdata: u32 = 0x014801;

pub const N_PHONEME_TABS = 150;
pub const N_PHONEME_TAB = 256;
pub const N_PHONEME_TAB_NAME = 32;

// phoneme types
pub const phPAUSE = 0;
pub const phSTRESS = 1;
pub const phVOWEL = 2;
pub const phLIQUID = 3;
pub const phSTOP = 4;
pub const phVSTOP = 5;
pub const phFRICATIVE = 6;
pub const phVFRICATIVE = 7;
pub const phNASAL = 8;
pub const phVIRTUAL = 9;
pub const phDELETED = 14;
pub const phINVALID = 15;

/// One entry of a phoneme table (PHONEME_TAB, 16 bytes in phontab).
pub const PhonemeTab = struct {
    mnemonic: u32,
    phflags: u32,
    program: u16,
    code: u8,
    type: u8,
    start_type: u8,
    end_type: u8,
    std_length: u8,
    length_mod: u8,
};

const PHONEME_TAB_SIZE = 16;
const MAX_PHONEMES_TOTAL = 8192;

pub const PhonemeTabList = struct {
    n_phonemes: u8 = 0,
    includes: u8 = 0,
    name: [N_PHONEME_TAB_NAME]u8 = @splat(0),
    first: u32 = 0, // index into phoneme_storage
};

var storage: [MAX_PHONEMES_TOTAL]PhonemeTab = undefined;
pub var phoneme_tab_list: [N_PHONEME_TABS]PhonemeTabList = @splat(.{});
pub var n_phoneme_tables: usize = 0;
pub var samplerate_phdata: u32 = 0;
var loaded = false;

/// The current phoneme table (phoneme_tab[] in C): indexed by phoneme code.
pub var phoneme_tab: [N_PHONEME_TAB]?*const PhonemeTab = @splat(null);
pub var n_phoneme_tab: usize = 0;
var current_phoneme_table: i32 = -1;
pub var phoneme_tab_number: usize = 0;

/// Little-endian readers for the eSpeak data files.
pub fn rd16(b: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, b[off..][0..2], .little);
}

pub fn rd32(b: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, b[off..][0..4], .little);
}

/// Parse the embedded phontab.  Idempotent; called implicitly by the other
/// functions.
pub fn init() void {
    if (loaded) return;
    loaded = true;
    const version = rd32(phondata, 0);
    std.debug.assert(version == version_phdata);
    samplerate_phdata = rd32(phondata, 4);

    var p: usize = 0;
    n_phoneme_tables = phontab_bytes[0];
    p += 4;
    var total: usize = 0;
    for (0..n_phoneme_tables) |ix| {
        const n: usize = phontab_bytes[p];
        phoneme_tab_list[ix].n_phonemes = phontab_bytes[p];
        phoneme_tab_list[ix].includes = phontab_bytes[p + 1];
        p += 4;
        @memcpy(&phoneme_tab_list[ix].name, phontab_bytes[p..][0..N_PHONEME_TAB_NAME]);
        p += N_PHONEME_TAB_NAME;
        phoneme_tab_list[ix].first = @intCast(total);
        for (0..n) |k| {
            const q = p + k * PHONEME_TAB_SIZE;
            storage[total + k] = .{
                .mnemonic = rd32(phontab_bytes, q),
                .phflags = rd32(phontab_bytes, q + 4),
                .program = std.mem.readInt(u16, phontab_bytes[q + 8 ..][0..2], .little),
                .code = phontab_bytes[q + 10],
                .type = phontab_bytes[q + 11],
                .start_type = phontab_bytes[q + 12],
                .end_type = phontab_bytes[q + 13],
                .std_length = phontab_bytes[q + 14],
                .length_mod = phontab_bytes[q + 15],
            };
        }
        total += n;
        p += n * PHONEME_TAB_SIZE;
    }
}

/// Word `ix` of phonindex (phoneme_index[] in C).
pub fn phonindex(ix: usize) u16 {
    return std.mem.readInt(u16, phonindex_bytes[ix * 2 ..][0..2], .little);
}

fn setUpPhonemeTable(number: usize) void {
    const includes = phoneme_tab_list[number].includes;
    if (includes > 0) setUpPhonemeTable(includes - 1);

    const l = &phoneme_tab_list[number];
    for (0..l.n_phonemes) |ix| {
        const ph = &storage[l.first + ix];
        phoneme_tab[ph.code] = ph;
        if (ph.code > n_phoneme_tab) {
            for (n_phoneme_tab + 1..ph.code) |k| phoneme_tab[k] = null;
            n_phoneme_tab = ph.code;
        }
    }
}

pub fn selectPhonemeTable(number: usize) void {
    init();
    if (current_phoneme_table == @as(i32, @intCast(number))) return;
    n_phoneme_tab = 0;
    @memset(&phoneme_tab, null);
    setUpPhonemeTable(number);
    n_phoneme_tab += 1;
    current_phoneme_table = @intCast(number);
}

/// Returns the phoneme table number with this name (and makes it the current
/// phoneme_tab_number), or null.
pub fn lookupPhonemeTable(name: []const u8) ?usize {
    init();
    for (0..n_phoneme_tables) |ix| {
        const nm = std.mem.sliceTo(&phoneme_tab_list[ix].name, 0);
        if (std.mem.eql(u8, nm, name)) {
            phoneme_tab_number = ix;
            return ix;
        }
    }
    return null;
}

/// Select a phoneme set by name; returns the table number or null.
pub fn selectPhonemeTableName(name: []const u8) ?usize {
    const ix = lookupPhonemeTable(name) orelse return null;
    selectPhonemeTable(ix);
    return ix;
}

pub fn phonemeCode(mnem: u32) u8 {
    for (0..n_phoneme_tab) |ix| {
        if (phoneme_tab[ix]) |ph| {
            if (ph.mnemonic == mnem) return ph.code;
        }
    }
    return 0;
}

/// Pack up to 4 characters into a mnemonic word and look up its code.
pub fn lookupPhonemeString(string: []const u8) u8 {
    var mnem: u32 = 0;
    for (0..4) |ix| {
        if (ix >= string.len or string[ix] == 0) break;
        mnem |= @as(u32, string[ix]) << @intCast(ix * 8);
    }
    return phonemeCode(mnem);
}

test "en-us phoneme table loads" {
    const ix = selectPhonemeTableName("en-us") orelse return error.NoTable;
    try std.testing.expect(ix < n_phoneme_tables);
    try std.testing.expect(phoneme_tab[9] != null); // phonPAUSE
}
