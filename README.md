# Reo

Reo is a speech synthesiser: it turns text into speech. It is the voice of
[Dazzle](https://github.com/dazzleos/dazzle)'s screen reader, and is small
and fast enough for a Raspberry Pi Zero.

Reo is derived from [eSpeak NG](https://github.com/espeak-ng/espeak-ng) and
designed to be compatible with it: it uses eSpeak NG's dictionaries and
voice data, and says exactly what eSpeak NG says. English is built in;
other languages need their dictionary from eSpeak NG (in `data/`).

## Using Reo

Build it with [Zig](https://ziglang.org), then speak some text into a WAV
file:

    zig build
    zig-out/bin/reo "Hello world." hello.wav
    zig-out/bin/reo --language es --dictionary data/es_dict "Hola, mundo." hola.wav

In a Zig program, use the `reo` module that `build.zig` provides:

```zig
const reo = @import("reo");

const speaker = try reo.Speaker.create(gpa, .{});
defer speaker.destroy(gpa);

// 16 bit mono samples at reo.sample_rate (22050 Hz)
const samples = try speaker.say(gpa, "Hello world.");
defer gpa.free(samples);
```

Speech can also be streamed a buffer at a time, or made step by step (text
to phonemes, phonemes to sound); see `src/reo.zig`.

## Licence

GPL-3.0-or-later (see LICENSE), like eSpeak NG, as Reo is derived from it:
Copyright (C) 2005 to 2015 Jonathan Duddington and Copyright (C) 2013-2017,
2020 Reece H. Dunn.
