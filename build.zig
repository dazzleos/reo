//! Reo, a speech synthesiser derived from eSpeak NG.
//!
//! zig build                  the reo command line and the reo-speech
//!                            service (zig-out/bin)
//! zig build test             the tests (against eSpeak NG's output in gold/)
//! zig build tools            phonemes, phl and reo-bench, for checking
//!                            against the C reference (see test/)
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // the library, with eSpeak NG's en-us data built in
    const reo = b.addModule("reo", .{
        .root_source_file = b.path("src/reo.zig"),
        .target = target,
        .optimize = optimize,
    });
    for ([_][]const u8{ "en_dict", "intonations", "phontab", "phonindex", "phondata" }) |name|
        reo.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("data/{s}", .{name})) });

    const cli = addTool(b, "reo", "tools/reo.zig", reo, target, optimize);
    b.getInstallStep().dependOn(&b.addInstallArtifact(cli, .{}).step);

    // the speech service (reo-speech)
    const service = addTool(b, "reo-speech", "tools/speech.zig", reo, target, optimize);
    b.getInstallStep().dependOn(&b.addInstallArtifact(service, .{}).step);

    const tools = b.step("tools", "Build the checking tools (zig-out/bin)");
    for ([_][2][]const u8{
        .{ "phonemes", "tools/phonemes.zig" },
        .{ "phl", "tools/phl.zig" },
        .{ "reo-bench", "tools/bench.zig" },
    }) |t| {
        const exe = addTool(b, t[0], t[1], reo, target, optimize);
        if (std.mem.eql(u8, t[0], "reo-bench"))
            exe.root_module.addAnonymousImport("corpus", .{ .root_source_file = b.path("test/corpus.txt") });
        tools.dependOn(&b.addInstallArtifact(exe, .{}).step);
    }

    const test_step = b.step("test", "Run the tests against eSpeak NG's output (gold/)");
    for ([_][]const u8{ "test/text_test.zig", "test/synth_test.zig", "test/reo_test.zig" }) |path| {
        const t = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(path),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "reo", .module = reo }},
        }) });
        // other languages' dictionaries, for the tests (the library takes them
        // at run time)
        for ([_][]const u8{ "es_dict", "fr_dict", "cmn_dict" }) |name|
            t.root_module.addAnonymousImport(name, .{ .root_source_file = b.path(b.fmt("data/{s}", .{name})) });
        test_step.dependOn(&b.addRunArtifact(t).step);
    }
}

fn addTool(b: *std.Build, name: []const u8, path: []const u8, reo: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    // Reo's dictionaries, built in (tools/dictionaries.zig): a language is
    // all the tools are told.
    const dictionaries = b.createModule(.{
        .root_source_file = b.path("tools/dictionaries.zig"),
        .imports = &.{.{ .name = "reo", .module = reo }},
    });
    for (dictionary_names) |dict| dictionaries.addAnonymousImport(dict, .{ .root_source_file = b.path(b.fmt("data/{s}", .{dict})) });
    return b.addExecutable(.{ .name = name, .root_module = b.createModule(.{
        .root_source_file = b.path(path),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "reo", .module = reo }, .{ .name = "dictionaries", .module = dictionaries } },
    }) });
}

/// The dictionaries in data/ other than English's (which is built in).
const dictionary_names = [_][]const u8{ "mi_dict", "hi_dict", "mr_dict", "bn_dict", "te_dict", "ta_dict", "ur_dict", "pa_dict", "gu_dict", "ne_dict", "kn_dict", "ml_dict", "or_dict", "ko_dict", "ru_dict", "uk_dict", "tr_dict", "vi_dict", "id_dict", "it_dict", "fa_dict", "sw_dict", "pl_dict", "ms_dict", "nl_dict", "ro_dict", "es_dict", "fr_dict", "de_dict", "pt_dict", "ar_dict", "ja_dict", "cmn_dict" };
