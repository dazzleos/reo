#!/bin/bash
# Run the phonemes tool over test/corpus.txt, compare with gold/NNN.ph.
# usage: test/check_front.sh [max-diffs-to-show]
cd "$(dirname "$0")/.."
N=${1:-10}
rm -rf zig-out/front_ph; mkdir -p zig-out/front_ph
zig build tools 2>&1 | head -60 || exit 1
[ -x zig-out/bin/phonemes ] || exit 1
zig-out/bin/phonemes test/corpus.txt | awk '/^=== /{f=sprintf("zig-out/front_ph/%s.ph",$2);printf "" > f;next}{print >> f}'
ok=0; bad=0; shown=0
for g in gold/*.ph; do
    b=$(basename "$g")
    if cmp -s "$g" "zig-out/front_ph/$b"; then ok=$((ok+1)); else
        bad=$((bad+1))
        if [ $shown -lt $N ]; then
            shown=$((shown+1)); k=${b%.ph}
            echo "--- $k: $(sed -n "$((10#$k+1))p" test/corpus.txt)"
            echo "expected:"; cat "$g"; echo "actual:"; cat "zig-out/front_ph/$b" 2>&1
        fi
    fi
done
echo "phonemes vs gold: $ok ok, $bad bad"
