#!/bin/bash
# Compare the Zig port with the C reference (ref-c/, see run_ref.sh) on any
# corpus, phonemes and PCM, without needing committed gold files.
# usage: [VOICE=es] test/check_wide.sh [corpus.txt] [max-diffs-to-show]
set -e
cd "$(dirname "$0")/.."
C=${1:-test/corpus_wide.txt}
N=${2:-5}
B=ref-c/b
O=zig-out/wide
VOICE=${VOICE:-en-us}
# as eSpeak NG: English says no other languages' words in them
LANG_ARGS=(--like-espeak)
if [ "$VOICE" != en-us ]; then
    # the voice's name in the port
    case "$VOICE" in
        pt) LANGUAGE=pt_pt ;;
        en) LANGUAGE=en_gb ;;
        *) LANGUAGE=${VOICE//-/_} ;;
    esac
    LANG_ARGS+=(--language "$LANGUAGE")
fi
rm -rf $O; mkdir -p $O/ref $O/zig
if [ ! -x ref-c/out/golden ] || [ test/golden.c -nt ref-c/out/golden ]; then
    ninja -C $B >/dev/null
    mkdir -p ref-c/out
    gcc -O1 -I ref-c/src/include test/golden.c $B/src/libespeak-ng/libespeak-ng.a \
        $B/src/ucd-tools/libucd.a $B/src/speechPlayer/libspeechPlayer.a \
        -lm -lstdc++ -lpthread -o ref-c/out/golden
fi
ref-c/out/golden $B/espeak-ng-data "$C" $O/ref "$VOICE" >/dev/null 2>&1
zig build install tools >/dev/null
zig-out/bin/phonemes "${LANG_ARGS[@]}" "$C" | awk -v d=$O/zig '/^=== /{f=sprintf("%s/%s.ph",d,$2);printf "" > f;next}{print >> f}'
zig-out/bin/reo "${LANG_ARGS[@]}" --corpus "$C" $O/zig
k=0; ok=0; bad=0; shown=0
while IFS= read -r line || [ -n "$line" ]; do
    n=$(printf %03d $k)
    if cmp -s $O/ref/$n.ph $O/zig/$n.ph && cmp -s $O/ref/$n.pcm $O/zig/$n.pcm; then
        ok=$((ok+1))
    else
        bad=$((bad+1))
        if [ $shown -lt $N ]; then
            shown=$((shown+1))
            echo "--- $n: $line"
            cmp -s $O/ref/$n.ph $O/zig/$n.ph || diff $O/ref/$n.ph $O/zig/$n.ph | head -6 || true
            cmp -s $O/ref/$n.pcm $O/zig/$n.pcm || echo "  pcm differs"
        fi
    fi
    k=$((k+1))
done < "$C"
echo "$C: $ok ok, $bad bad"
[ $bad -eq 0 ]
