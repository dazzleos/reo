//! reo-speech <socket> [<dictionaries>...]: speech as a service.
//!
//! Listens on the Unix socket <socket> for clients, each with a speaker of
//! its own.  Languages other than English need their dictionary,
//! <name>_dict (es_dict, ...) in one of the <dictionaries> folders; one
//! put there later (a language pack installed) is found when its language
//! is asked for.
//!
//! A client sends lines, and gets lines back:
//!
//!     language <name>   the language to speak (en_us, en_gb, en_nz, mi,
//!                       hi, ne, mr, kn, ml, or, pa, gu, bn, te, ta, ur, ru, uk, tr, vi, id, it,
//!                       fa, sw, pl, ms, nl, ro, es, fr, de, pt_br, pt_pt, ar,
//!                       ja, cmn, ko):
//!                       answered "ok", or "unavailable"
//!     say <text>        say the text, stopping what is being said: the
//!                       answer is "audio <n>" lines, each followed by <n>
//!                       samples (16 bit little endian, mono, 22050 Hz),
//!                       then "done"
//!     stop              stop what is being said
//!
//! Each "say" ends with one "done", whether it finished or was stopped.
//! Audio is made a chunk at a time as the client reads it, so a "stop"
//! takes effect at once.
const std = @import("std");
const linux = std.os.linux;
const reo = @import("reo");

const max_clients = 8;
const max_dirs = 16;
const max_line = 16 * 1024;
/// Samples in each "audio" chunk (about 46 ms).
const chunk_samples = 1024;

pub fn main(init: std.process.Init) u8 {
    var args = init.minimal.args.iterate();
    _ = args.next();
    const socket_path = args.next() orelse {
        std.debug.print("usage: reo-speech <socket> [<dictionaries>...]\n", .{});
        return 2;
    };
    var dirs: [max_dirs][]const u8 = undefined;
    var n_dirs: usize = 0;
    while (args.next()) |dir| {
        if (n_dirs == max_dirs) break;
        dirs[n_dirs] = dir;
        n_dirs += 1;
    }
    var service: Service = .{ .gpa = init.gpa, .dictionaries = dirs[0..n_dirs] };
    service.run(socket_path) catch |err| {
        std.debug.print("reo-speech: {s}\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}

const Service = struct {
    gpa: std.mem.Allocator,
    /// The folders the dictionaries are in.
    dictionaries: []const []const u8,
    /// The dictionaries found, read when it starts or when their language
    /// is first asked for (kept, as speakers use them: their own, and other
    /// languages' for their words). Never moved, as speakers hold them.
    loaded_buf: [std.enums.values(reo.Language).len]reo.Dictionary = undefined,
    n_loaded: usize = 0,
    clients: [max_clients]?*Client = @splat(null),

    fn run(s: *Service, socket_path: []const u8) !void {
        s.readDictionaries();
        const listener = try listen(socket_path);
        // A client which goes away is noticed by its writes failing.
        var ignore: linux.Sigaction = .{ .handler = .{ .handler = linux.SIG.IGN }, .mask = linux.sigemptyset(), .flags = 0 };
        _ = linux.sigaction(linux.SIG.PIPE, &ignore, null);
        while (true) {
            var fds: [1 + max_clients]linux.pollfd = undefined;
            fds[0] = .{ .fd = listener, .events = linux.POLL.IN, .revents = 0 };
            var busy = false; // a client has audio to make
            for (s.clients, fds[1..]) |client, *f| {
                f.* = .{ .fd = -1, .events = 0, .revents = 0 };
                const c = client orelse continue;
                f.fd = c.fd;
                f.events = linux.POLL.IN;
                if (c.out_pos < c.out.items.len) f.events |= linux.POLL.OUT else if (c.speech != null) busy = true;
            }
            _ = linux.poll(&fds, fds.len, if (busy) 0 else -1);

            if (fds[0].revents != 0) s.accept(listener);
            for (&s.clients, fds[1..]) |*slot, f| {
                const c = slot.* orelse continue;
                if (!c.step(s, f.revents)) {
                    c.destroy(s.gpa);
                    slot.* = null;
                }
            }
        }
    }

    fn accept(s: *Service, listener: linux.fd_t) void {
        const rc = linux.accept4(listener, null, null, linux.SOCK.CLOEXEC | linux.SOCK.NONBLOCK);
        if (linux.errno(rc) != .SUCCESS) return;
        const fd: linux.fd_t = @intCast(rc);
        for (&s.clients) |*slot| {
            if (slot.* == null) {
                slot.* = Client.create(s.gpa, fd) catch break;
                return;
            }
        }
        _ = linux.close(fd);
    }

    fn loaded(s: *const Service) []const reo.Dictionary {
        return s.loaded_buf[0..s.n_loaded];
    }

    /// Every language's dictionary that is there and not yet read, read
    /// (one for each dictionary: Portugal's serves Brazil's Portuguese too).
    fn readDictionaries(s: *Service) void {
        for (std.enums.values(reo.Language)) |language| {
            if (language.isEnglish() or s.has(language)) continue;
            for (s.dictionaries) |dir| {
                var path_buf: [4096]u8 = undefined;
                const path = std.fmt.bufPrintSentinel(&path_buf, "{s}/{s}_dict", .{ dir, language.dictionaryName() }, 0) catch continue;
                const data = readFile(s.gpa, path) orelse continue;
                s.loaded_buf[s.n_loaded] = .{ .language = language, .data = data };
                s.n_loaded += 1;
                break;
            }
        }
    }

    /// Whether `language`'s dictionary has been read.
    fn has(s: *const Service, language: reo.Language) bool {
        for (s.loaded()) |d| if (std.mem.eql(u8, d.language.dictionaryName(), language.dictionaryName())) return true;
        return false;
    }

    /// Whether `language` can be spoken (English always can; the others
    /// need their dictionary, looked for again if it was not there).
    fn speaks(s: *Service, language: reo.Language) bool {
        if (language.isEnglish() or s.has(language)) return true;
        s.readDictionaries();
        return s.has(language);
    }
};

const Client = struct {
    fd: linux.fd_t,
    language: reo.Language = .en_us,
    /// Made when first needed, and again after speech is stopped part way.
    speaker: ?*reo.Speaker = null,
    /// What has been read and not yet acted on.
    in: std.ArrayList(u8) = .empty,
    /// The text being said (the speech reads it as it goes).
    text: std.ArrayList(u8) = .empty,
    speech: ?reo.Speech = null,
    /// What is to be written, and how much of it has been.
    out: std.ArrayList(u8) = .empty,
    out_pos: usize = 0,

    fn create(gpa: std.mem.Allocator, fd: linux.fd_t) !*Client {
        const c = try gpa.create(Client);
        c.* = .{ .fd = fd };
        return c;
    }

    fn destroy(c: *Client, gpa: std.mem.Allocator) void {
        _ = linux.close(c.fd);
        c.dropSpeaker(gpa);
        c.in.deinit(gpa);
        c.text.deinit(gpa);
        c.out.deinit(gpa);
        gpa.destroy(c);
    }

    fn dropSpeaker(c: *Client, gpa: std.mem.Allocator) void {
        if (c.speaker) |sp| sp.destroy(gpa);
        c.speaker = null;
    }

    /// Reads, acts and writes as `revents` allows; false once the client
    /// has gone.
    fn step(c: *Client, s: *Service, revents: i16) bool {
        if (revents & (linux.POLL.ERR | linux.POLL.NVAL) != 0) return false;
        if (revents & (linux.POLL.IN | linux.POLL.HUP) != 0) {
            var buf: [4096]u8 = undefined;
            const rc = linux.read(c.fd, &buf, buf.len);
            switch (linux.errno(rc)) {
                .SUCCESS => {
                    if (rc == 0) return false;
                    c.in.appendSlice(s.gpa, buf[0..rc]) catch return false;
                },
                .AGAIN, .INTR => {},
                else => return false,
            }
            var start: usize = 0;
            while (std.mem.indexOfScalarPos(u8, c.in.items, start, '\n')) |end| : (start = end + 1)
                c.command(s, c.in.items[start..end]) catch return false;
            c.in.replaceRangeAssumeCapacity(0, start, &.{});
            if (c.in.items.len > max_line) return false;
        }
        // Make the next chunk once the last is written.
        if (c.out_pos == c.out.items.len) {
            c.out.clearRetainingCapacity();
            c.out_pos = 0;
            c.next(s.gpa) catch return false;
        }
        while (c.out_pos < c.out.items.len) {
            const rest = c.out.items[c.out_pos..];
            const rc = linux.write(c.fd, rest.ptr, rest.len);
            switch (linux.errno(rc)) {
                .SUCCESS => c.out_pos += rc,
                .AGAIN, .INTR => break,
                else => return false,
            }
        }
        return true;
    }

    fn command(c: *Client, s: *Service, line: []const u8) !void {
        if (std.mem.startsWith(u8, line, "say ")) {
            try c.stop(s.gpa);
            const sp = c.speaker orelse sp: {
                c.speaker = try reo.Speaker.create(s.gpa, .{ .language = c.language, .dictionaries = s.loaded() });
                break :sp c.speaker.?;
            };
            c.text.clearRetainingCapacity();
            try c.text.appendSlice(s.gpa, line["say ".len..]);
            c.speech = sp.speech(c.text.items);
        } else if (std.mem.eql(u8, line, "stop")) {
            try c.stop(s.gpa);
        } else if (std.mem.startsWith(u8, line, "language ")) {
            const language = std.meta.stringToEnum(reo.Language, line["language ".len..]) orelse {
                try c.out.appendSlice(s.gpa, "unavailable\n");
                return;
            };
            if (!s.speaks(language)) {
                try c.out.appendSlice(s.gpa, "unavailable\n");
                return;
            }
            try c.stop(s.gpa);
            if (language != c.language) c.dropSpeaker(s.gpa);
            c.language = language;
            try c.out.appendSlice(s.gpa, "ok\n");
        }
    }

    /// Stops what is being said, queuing its "done".  A speaker stopped
    /// part way still has the rest queued, so it is made afresh.
    fn stop(c: *Client, gpa: std.mem.Allocator) !void {
        if (c.speech == null) return;
        c.speech = null;
        c.dropSpeaker(gpa);
        try c.out.appendSlice(gpa, "done\n");
    }

    /// Queues the next chunk of what is being said, or its "done".
    fn next(c: *Client, gpa: std.mem.Allocator) !void {
        const speech = if (c.speech) |*sp| sp else return;
        var samples: [chunk_samples]i16 = undefined;
        const n = speech.read(&samples);
        if (n == 0) {
            c.speech = null;
            try c.out.appendSlice(gpa, "done\n");
            return;
        }
        try c.out.print(gpa, "audio {d}\n", .{n});
        for (samples[0..n]) |x| try c.out.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(i16, x)));
    }
};

/// A socket listening at `path`, replacing what was there.
fn listen(path: []const u8) !linux.fd_t {
    var addr: linux.sockaddr.un = .{ .path = @splat(0) };
    if (path.len >= addr.path.len) return error.NameTooLong;
    @memcpy(addr.path[0..path.len], path);
    _ = linux.unlink(@ptrCast(&addr.path));
    const fd: linux.fd_t = @intCast(try check(linux.socket(linux.AF.UNIX, linux.SOCK.STREAM | linux.SOCK.CLOEXEC, 0)));
    _ = try check(linux.bind(fd, @ptrCast(&addr), @sizeOf(linux.sockaddr.un)));
    _ = try check(linux.listen(fd, 8));
    return fd;
}

fn check(rc: usize) error{SystemCall}!usize {
    return if (linux.errno(rc) == .SUCCESS) rc else error.SystemCall;
}

/// All of the file at `path`, or null.
fn readFile(gpa: std.mem.Allocator, path: [:0]const u8) ?[]const u8 {
    const fd: linux.fd_t = @intCast(check(linux.open(path, .{ .CLOEXEC = true }, 0)) catch return null);
    defer _ = linux.close(fd);
    var data: std.ArrayList(u8) = .empty;
    errdefer data.deinit(gpa);
    var buf: [64 * 1024]u8 = undefined;
    while (true) {
        const n = check(linux.read(fd, &buf, buf.len)) catch {
            data.deinit(gpa);
            return null;
        };
        if (n == 0) break;
        data.appendSlice(gpa, buf[0..n]) catch {
            data.deinit(gpa);
            return null;
        };
    }
    return data.toOwnedSlice(gpa) catch null;
}
