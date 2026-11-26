# speak

A Zig port of [eSpeak NG](https://github.com/espeak-ng/espeak-ng), for Dazzle.
GPL-3.0-or-later, like the original: this is a derivative work, and the
original copyright notices are kept in each file ported from it.

Goal: the same sound as eSpeak NG (en-us), bit for bit, with simpler code
and nothing we don't need. `test/golden.c` records what the C library says
for `test/corpus.txt` (`gold/NNN.pcm`, `gold/NNN.ph`); the Zig port is
tested against that. Reference build: eSpeak NG at `ee9fa7c`
(`~/git/dazzleos/espeak-ng-src/build`).
