# speak

A Zig port of [eSpeak NG](https://github.com/espeak-ng/espeak-ng), for Dazzle.
GPL-3.0-or-later, like the original: this is a derivative work, and the
original copyright notices are kept in each file ported from it.

Goal: the same sound as eSpeak NG (en-us), bit for bit, with simpler code
and nothing we don't need. `test/golden.c` records what the C library says
for `test/corpus.txt` (`gold/NNN.pcm`, `gold/NNN.ph`); the Zig port is
tested against that. Reference build: eSpeak NG at `ee9fa7c`
(`~/git/dazzleos/espeak-ng-src/build`).

## Status

`speak "text" out.wav` (en-us) is **byte-identical** to eSpeak NG on all
109 sentences of `test/corpus.txt` (`zig build test-speak`). Front end
(text to phonemes and pitch) is checked by `test/check_front.sh` and
`test/check_phl.py`; back end (phonemes to PCM) by `zig build test-back`.
The port so far is faithful, not yet simplified. Release-small binary 1.2 MB
(including 830 KB of eSpeak data); about 1.4 ms per "Hello World." process on
x86-64 against 4.4 ms for `espeak-ng`.
