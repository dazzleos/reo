// Thin build file. Each part of the port adds its own module and steps;
// append new steps below rather than restructuring what is here.
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ---- front end: text -> clauses -> words -> phonemes ----
    const front = b.addModule("front", .{
        .root_source_file = b.path("src/front.zig"),
        .target = target,
        .optimize = optimize,
    });
    front.addAnonymousImport("en_dict", .{ .root_source_file = b.path("data/en_dict") });
    front.addAnonymousImport("intonations", .{ .root_source_file = b.path("data/intonations") });
    front.addAnonymousImport("phontab", .{ .root_source_file = b.path("data/phontab") });
    front.addAnonymousImport("phonindex", .{ .root_source_file = b.path("data/phonindex") });
    front.addAnonymousImport("phondata", .{ .root_source_file = b.path("data/phondata") });

    const front_exe = b.addExecutable(.{
        .name = "front",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/front_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "front", .module = front }},
        }),
    });
    const front_install = b.addInstallArtifact(front_exe, .{});
    b.step("front", "Build the front-end CLI (zig-out/bin/front)").dependOn(&front_install.step);

    const front_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/front_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "front", .module = front }},
        }),
    });
    const run_front_tests = b.addRunArtifact(front_tests);
    b.step("test-front", "Run front-end tests against gold/*.ph").dependOn(&run_front_tests.step);

    // ---- back end: phoneme list (.phl) -> PCM ----
    const back = b.addModule("back", .{
        .root_source_file = b.path("src/back.zig"),
        .target = target,
        .optimize = optimize,
    });
    back.addAnonymousImport("phontab", .{ .root_source_file = b.path("data/phontab") });
    back.addAnonymousImport("phonindex", .{ .root_source_file = b.path("data/phonindex") });
    back.addAnonymousImport("phondata", .{ .root_source_file = b.path("data/phondata") });

    const back_exe = b.addExecutable(.{
        .name = "back",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/back_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "back", .module = back }},
        }),
    });
    const back_install = b.addInstallArtifact(back_exe, .{});
    b.step("back", "Build the back-end CLI (zig-out/bin/back)").dependOn(&back_install.step);

    const back_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/back_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "back", .module = back }},
        }),
    });
    const run_back_tests = b.addRunArtifact(back_tests);
    b.step("test-back", "Run back-end tests against gold/*.pcm").dependOn(&run_back_tests.step);

    // ---- whole chain: text -> PCM ----
    const speak = b.addModule("speak", .{
        .root_source_file = b.path("src/speak.zig"),
        .target = target,
        .optimize = optimize,
    });
    speak.addAnonymousImport("en_dict", .{ .root_source_file = b.path("data/en_dict") });
    speak.addAnonymousImport("intonations", .{ .root_source_file = b.path("data/intonations") });
    speak.addAnonymousImport("phontab", .{ .root_source_file = b.path("data/phontab") });
    speak.addAnonymousImport("phonindex", .{ .root_source_file = b.path("data/phonindex") });
    speak.addAnonymousImport("phondata", .{ .root_source_file = b.path("data/phondata") });
    speak.addAnonymousImport("voice_hdr", .{ .root_source_file = b.path("data/voice_hdr") });

    const speak_exe = b.addExecutable(.{
        .name = "speak",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/speak_main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "speak", .module = speak }},
        }),
    });
    const speak_install = b.addInstallArtifact(speak_exe, .{});
    b.step("speak", "Build the text-to-speech CLI (zig-out/bin/speak)").dependOn(&speak_install.step);

    const bench_module = b.createModule(.{
        .root_source_file = b.path("src/bench_main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "speak", .module = speak }},
    });
    bench_module.addAnonymousImport("corpus", .{ .root_source_file = b.path("test/corpus.txt") });
    const bench_exe = b.addExecutable(.{ .name = "speak-bench", .root_module = bench_module });
    const bench_install = b.addInstallArtifact(bench_exe, .{});
    b.step("bench", "Build the benchmark (zig-out/bin/speak-bench)").dependOn(&bench_install.step);

    const speak_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/speak_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "speak", .module = speak }},
        }),
    });
    const run_speak_tests = b.addRunArtifact(speak_tests);
    b.step("test-speak", "Run text->PCM tests against gold/*.pcm").dependOn(&run_speak_tests.step);
}
