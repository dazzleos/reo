#!/bin/bash
# Every check: zig unit/gold tests, and every language's corpora against
# the C reference.
# Run after each refactoring step; all must pass.
set -e
cd "$(dirname "$0")/.."
zig build test >/dev/null 2>&1 || { zig build test 2>&1 | grep -iE "error|mismatch" | head; exit 1; }
test/check_wide.sh test/corpus.txt 3
python3 test/check_phl.py zig-out/bin/phonemes 3 | tail -1
test/check_wide.sh test/corpus_wide.txt 3
# a long run of ordinary English prose
mkdir -p zig-out && grep -v '^\s*$' LICENSE > zig-out/corpus_license.txt
test/check_wide.sh zig-out/corpus_license.txt 3
VOICE=en test/check_wide.sh test/corpus.txt 3
VOICE=en test/check_wide.sh test/corpus_wide.txt 3
VOICE=mi test/check_wide.sh test/corpus_mi.txt 3
for v in hi ne mr kn ml or bn te ta ur pa gu ko ru uk tr vi id it fa sw pl ms nl ro; do VOICE=$v test/check_wide.sh test/corpus_$v.txt 3; done
VOICE=es test/check_wide.sh test/corpus_es.txt 3
VOICE=es test/check_wide.sh test/corpus_es_wide.txt 3
VOICE=es test/check_wide.sh test/corpus_es_symbols.txt 3
VOICE=fr test/check_wide.sh test/corpus_fr.txt 3
VOICE=fr test/check_wide.sh test/corpus_fr_wide.txt 3
VOICE=fr test/check_wide.sh test/corpus_fr_symbols.txt 3
VOICE=de test/check_wide.sh test/corpus_de.txt 3
VOICE=de test/check_wide.sh test/corpus_de_wide.txt 3
VOICE=pt-br test/check_wide.sh test/corpus_pt.txt 3
VOICE=pt-br test/check_wide.sh test/corpus_pt_wide.txt 3
VOICE=pt test/check_wide.sh test/corpus_pt.txt 3
VOICE=pt test/check_wide.sh test/corpus_pt_wide.txt 3
VOICE=ar test/check_wide.sh test/corpus_ar.txt 3
VOICE=ar test/check_wide.sh test/corpus_ar_wide.txt 3
VOICE=ja test/check_wide.sh test/corpus_ja.txt 3
VOICE=ja test/check_wide.sh test/corpus_ja_wide.txt 3
VOICE=cmn test/check_wide.sh test/corpus_cmn.txt 3
VOICE=cmn test/check_wide.sh test/corpus_cmn_wide.txt 3
VOICE=cmn test/check_wide.sh test/corpus_cmn_hant.txt 3
echo "all checks passed"
