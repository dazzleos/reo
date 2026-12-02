//! Reo, a speech synthesiser derived from eSpeak NG.
//!
//! zig build                  the speak command line (zig-out/bin/speak)
//! zig build test             the tests (against eSpeak NG's output in gold/)
//! zig build tools            phonemes, phl and speak-bench, for checking
//!                            against the C reference (see test/)
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // the library, with eSpeak NG's en-us data built in
    const speak = b.addModule("speak", .{
        .root_source_file = b.path("src/speak.zig"),
        .target = target,
        .optimize = optimize,
    });
    for ([_][]const u8{ "en_dict", "intonations", "phontab", "phonindex", "phondata" }) |name|
        speak.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("data/{s}", .{name})) });

    const cli = addTool(b, "speak", "tools/speak.zig", speak, target, optimize);
    b.getInstallStep().dependOn(&b.addInstallArtifact(cli, .{}).step);

    const tools = b.step("tools", "Build the checking tools (zig-out/bin)");
    for ([_][2][]const u8{
        .{ "phonemes", "tools/phonemes.zig" },
        .{ "phl", "tools/phl.zig" },
        .{ "speak-bench", "tools/bench.zig" },
    }) |t| {
        const exe = addTool(b, t[0], t[1], speak, target, optimize);
        if (std.mem.eql(u8, t[0], "speak-bench"))
            exe.root_module.addAnonymousImport("corpus", .{ .root_source_file = b.path("test/corpus.txt") });
        tools.dependOn(&b.addInstallArtifact(exe, .{}).step);
    }

    const test_step = b.step("test", "Run the tests against eSpeak NG's output (gold/)");
    for ([_][]const u8{ "test/text_test.zig", "test/synth_test.zig", "test/speak_test.zig" }) |path| {
        const t = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(path),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "speak", .module = speak }},
        }) });
        // other languages' dictionaries, for the tests (the library takes them
        // at run time)
        for ([_][]const u8{ "es_dict", "fr_dict", "cmn_dict" }) |name|
            t.root_module.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("data/{s}", .{name})) });
        test_step.dependOn(&b.addRunArtifact(t).step);
    }
}

fn addTool(b: *std.Build, name: []const u8, path: []const u8, speak: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    return b.addExecutable(.{ .name = name, .root_module = b.createModule(.{
        .root_source_file = b.path(path),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "speak", .module = speak }},
    }) });
}
