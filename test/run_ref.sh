#!/bin/bash
# Build the private instrumented C reference (ref-c/, gitignored) and regenerate
# test/phlist/NNN.phl plus ref-c/out/pcm/NNN.pcm; checks the PCM against gold/.
set -e
cd "$(dirname "$0")/.."
B=ref-c/b
ninja -C $B >/dev/null
mkdir -p ref-c/out/pcm test/phlist
gcc -O1 -I ref-c/src/include test/golden_phl.c $B/src/libespeak-ng/libespeak-ng.a \
    $B/src/ucd-tools/libucd.a $B/src/speechPlayer/libspeechPlayer.a \
    -lm -lstdc++ -lpthread -o ref-c/out/golden_phl
ref-c/out/golden_phl $B/espeak-ng-data test/corpus.txt ref-c/out/pcm test/phlist
n=0
for f in gold/*.pcm; do
    b=$(basename "$f")
    if cmp -s "$f" "ref-c/out/pcm/$b"; then n=$((n + 1)); fi
done
echo "ref-c pcm identical to gold: $n of $(ls gold/*.pcm | wc -l)"
