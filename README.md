# Reo

Reo is a speech synthesiser: it turns text into speech. It is the voice of
[Dazzle](https://github.com/dazzleos/dazzle)'s screen reader, and is small
and fast enough for a Raspberry Pi Zero.

Reo is derived from [eSpeak NG](https://github.com/espeak-ng/espeak-ng) and
designed to be compatible with it: it uses eSpeak NG's dictionaries and
voice data, and says exactly what eSpeak NG says. English is built in;
other languages need their dictionary from eSpeak NG (in `data/`).

Reo goes a little further in one way: English says the words of other
languages in them. Spanish words (señor, jalapeño) are said in Spanish, and
in New Zealand English, Māori words (kia ora, Whangārei) are said in Māori.

## Using Reo

Build it with [Zig](https://ziglang.org), then speak some text into a WAV
file:

    zig build
    zig-out/bin/reo "Hello world." hello.wav
    zig-out/bin/reo --language es "Hola, mundo." hola.wav
    zig-out/bin/reo --language en_nz "Kia ora, welcome to Aotearoa." kia_ora.wav

In a Zig program, use the `reo` module that `build.zig` provides:

```zig
const reo = @import("reo");

const speaker = try reo.Speaker.create(gpa, .{});
defer speaker.destroy(gpa);

// 16 bit mono samples at reo.sample_rate (22050 Hz)
const samples = try speaker.say(gpa, "Hello world.");
defer gpa.free(samples);

// Another language, with its dictionary, and those of the languages it
// says words in (New Zealand English says Māori and Spanish words).
const kiwi = try reo.Speaker.create(gpa, .{ .language = .en_nz, .dictionaries = &.{
    .{ .language = .mi, .data = mi_dict },
    .{ .language = .es, .data = es_dict },
} });
```

Speech can also be streamed a buffer at a time, or made step by step (text
to phonemes, phonemes to sound); see `src/reo.zig`.
