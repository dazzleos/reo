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

pub const max_phoneme_tabs = 150;
pub const max_phoneme_tab = 256;
pub const max_phoneme_tab_name = 32;

/// The kind of sound a phoneme is.
pub const PhonemeType = enum(u8) {
    pause = 0,
    stress = 1,
    vowel = 2,
    liquid = 3,
    stop = 4,
    vstop = 5, // voiced stop
    fricative = 6,
    vfricative = 7, // voiced fricative
    nasal = 8,
    virtual = 9,
    deleted = 14,
    invalid = 15,
    _,
};

/// The properties of a phoneme, from its definition.
pub const PhonemeFlags = packed struct(u32) {
    _unused0: bool = false,
    unstressed: bool = false,
    _unused2: bool = false,
    voiceless: bool = false,
    voiced: bool = false,
    sibilant: bool = false,
    /// no link to the next phoneme
    nolink: bool = false,
    trill: bool = false,
    _unused8: bool = false,
    palatal: bool = false,
    _unused10: u4 = 0,
    /// a break after the phoneme
    brkafter: bool = false,
    _unused15: bool = false,
    /// place of articulation
    place: u4 = 0,
    nonsyllabic: bool = false,
    long: bool = false,
    lengthenstop: bool = false,
    rhotic: bool = false,
    nopause: bool = false,
    prevoice: bool = false,
    _unused26: u2 = 0,
    flag1: bool = false,
    flag2: bool = false,
    _unused30: u2 = 0,

    pub fn bits(f: PhonemeFlags) u32 {
        return @bitCast(f);
    }

    pub fn any(f: PhonemeFlags, mask: PhonemeFlags) bool {
        return f.bits() & mask.bits() != 0;
    }
};

comptime {
    std.debug.assert(@as(u32, @bitCast(PhonemeFlags{ .unstressed = true })) == 1 << 1);
    std.debug.assert(@as(u32, @bitCast(PhonemeFlags{ .brkafter = true })) == 1 << 14);
    std.debug.assert(@as(u32, @bitCast(PhonemeFlags{ .place = 0xf })) == 0xf << 16);
    std.debug.assert(@as(u32, @bitCast(PhonemeFlags{ .prevoice = true })) == 1 << 25);
    std.debug.assert(@as(u32, @bitCast(PhonemeFlags{ .flag2 = true })) == 1 << 29);
}

/// One entry of a phoneme table (PHONEME_TAB, 16 bytes in phontab).
pub const PhonemeDef = struct {
    mnemonic: u32,
    phflags: PhonemeFlags,
    program: u16,
    code: u8,
    type: PhonemeType,
    start_type: u8,
    end_type: u8,
    std_length: u8,
    length_mod: u8,
};

const phoneme_tab_size = 16;
const max_phonemes_total = 8192;

pub const PhonemeTable = struct {
    n_phonemes: u8 = 0,
    includes: u8 = 0,
    name: [max_phoneme_tab_name]u8 = @splat(0),
    first: u32 = 0, // index into phoneme_storage
};

var storage: [max_phonemes_total]PhonemeDef = undefined;
pub var phoneme_tab_list: [max_phoneme_tabs]PhonemeTable = @splat(.{});
pub var n_phoneme_tables: usize = 0;
pub var samplerate_phdata: u32 = 0;
var loaded = false;

/// The tables are parsed once and shared by every speaker.
var mutex: std.atomic.Mutex = .unlocked;

fn lock() void {
    while (!mutex.tryLock()) std.atomic.spinLoopHint();
}

fn unlock() void {
    mutex.unlock();
}

/// A selected phoneme table (with the tables it includes), indexed by
/// phoneme code.  Each speaker has its own selection, and makes it the
/// active one on its thread while it works (see `activate`).
pub const Selection = struct {
    tab: [max_phoneme_tab]?*const PhonemeDef = @splat(null),
    /// one more than the highest phoneme code
    n: usize = 0,
    /// the selected table's number
    current: ?usize = null,
};

var unused_selection: Selection = .{};
threadlocal var active: *Selection = &unused_selection;

/// Make `selection` the one the phoneme functions use on this thread.
pub fn activate(selection: *Selection) void {
    active = selection;
}

/// The active selection's phonemes, indexed by phoneme code.
pub fn tab() *[max_phoneme_tab]?*const PhonemeDef {
    return &active.tab;
}

/// One more than the highest phoneme code of the active selection.
pub fn count() usize {
    return active.n;
}

/// Little-endian readers for the eSpeak data files.
pub fn rd16(b: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, b[off..][0..2], .little);
}

pub fn rd32(b: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, b[off..][0..4], .little);
}

/// Parse the embedded phontab.  Idempotent; called implicitly by the other
/// functions.
/// Parse the embedded phoneme tables (once; safe to call from any thread).
pub fn init() void {
    lock();
    defer unlock();
    initLocked();
}

fn initLocked() void {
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
        @memcpy(&phoneme_tab_list[ix].name, phontab_bytes[p..][0..max_phoneme_tab_name]);
        p += max_phoneme_tab_name;
        phoneme_tab_list[ix].first = @intCast(total);
        for (0..n) |k| {
            const q = p + k * phoneme_tab_size;
            storage[total + k] = .{
                .mnemonic = rd32(phontab_bytes, q),
                .phflags = @bitCast(rd32(phontab_bytes, q + 4)),
                .program = std.mem.readInt(u16, phontab_bytes[q + 8 ..][0..2], .little),
                .code = phontab_bytes[q + 10],
                .type = @fromBackingInt(@intCast(phontab_bytes[q + 11])),
                .start_type = phontab_bytes[q + 12],
                .end_type = phontab_bytes[q + 13],
                .std_length = phontab_bytes[q + 14],
                .length_mod = phontab_bytes[q + 15],
            };
        }
        total += n;
        p += n * phoneme_tab_size;
    }
}

/// Word `ix` of phonindex.
pub fn phonindex(ix: usize) u16 {
    return std.mem.readInt(u16, phonindex_bytes[ix * 2 ..][0..2], .little);
}

fn setUpPhonemeTable(number: usize) void {
    const includes = phoneme_tab_list[number].includes;
    if (includes > 0) setUpPhonemeTable(includes - 1);

    const l = &phoneme_tab_list[number];
    for (0..l.n_phonemes) |ix| {
        const ph = &storage[l.first + ix];
        active.tab[ph.code] = ph;
        if (ph.code > active.n) {
            for (active.n + 1..ph.code) |k| active.tab[k] = null;
            active.n = ph.code;
        }
    }
}

/// Select phoneme table `number` in the active selection.
pub fn selectPhonemeTable(number: usize) void {
    init();
    if (active.current == number) return;
    active.n = 0;
    @memset(&active.tab, null);
    setUpPhonemeTable(number);
    active.n += 1;
    active.current = number;
}

/// The number of the phoneme table with this name, or null.
pub fn lookupPhonemeTable(name: []const u8) ?usize {
    init();
    for (0..n_phoneme_tables) |ix| {
        const nm = std.mem.sliceTo(&phoneme_tab_list[ix].name, 0);
        if (std.mem.eql(u8, nm, name)) return ix;
    }
    return null;
}

/// Select a phoneme table by name; returns its number or null.
pub fn selectPhonemeTableName(name: []const u8) ?usize {
    const ix = lookupPhonemeTable(name) orelse return null;
    selectPhonemeTable(ix);
    return ix;
}

pub fn phonemeCode(mnem: u32) u8 {
    for (0..active.n) |ix| {
        if (active.tab[ix]) |ph| {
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
    var selection: Selection = .{};
    activate(&selection);
    const ix = selectPhonemeTableName("en-us") orelse return error.NoTable;
    try std.testing.expect(ix < n_phoneme_tables);
    try std.testing.expect(tab()[9] != null); // phon_pause
}
