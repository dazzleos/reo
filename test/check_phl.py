#!/usr/bin/env python3
"""Compare the phoneme lists of the phonemes tool (after CalcPitches) with the
`ph` lines of test/phlist/NNN.phl (dumped by the C reference after CalcLengths).
usage: test/check_phl.py zig-out/bin/phonemes [max-diffs]
Columns produced by CalcLengths (length, prepause, amp, std_length, env) are ignored."""
import subprocess, sys, glob, os, collections

COLS = "ix synthflags phcode stresslevel sourceix wordstress tone_ph length env type prepause amp newword pitch1 pitch2 std_length ph_code".split()
IGNORE = {"length", "prepause", "amp", "std_length", "env"}

def parse(text):
    """-> list of clauses, each a list of int tuples (ph lines)"""
    clauses = []
    for line in text.splitlines():
        if line.startswith("clause "):
            clauses.append([])
        elif line.startswith("ph "):
            clauses[-1].append(tuple(int(x) for x in line.split()[1:]))
    return clauses

exe = sys.argv[1]
maxd = int(sys.argv[2]) if len(sys.argv) > 2 else 10
out = subprocess.run([exe, "--phl", "test/corpus.txt"], capture_output=True, text=True).stdout
mine = {}
cur = None
for line in out.splitlines():
    if line.startswith("=== "):
        cur = int(line[4:]); mine[cur] = []
    else:
        mine[cur].append(line)
colbad = collections.Counter()
ok = bad = shown = 0
for f in sorted(glob.glob("test/phlist/*.phl")):
    k = int(os.path.basename(f)[:3])
    exp = parse(open(f).read())
    act = parse("\n".join(mine.get(k, [])))
    problems = []
    if len(exp) != len(act):
        problems.append(f"clause count exp {len(exp)} act {len(act)}")
    for ci, (e, a) in enumerate(zip(exp, act)):
        if len(e) != len(a):
            problems.append(f"clause {ci}: ph rows exp {len(e)} act {len(a)}")
        for er, ar in zip(e, a):
            syl = (er[1] & 4) != 0
            for ci2, name in enumerate(COLS):
                if name in IGNORE: continue
                # CalcLengths sets pitch/env of non-syllable phonemes
                if not syl and name in ("pitch1", "pitch2", "env"): continue
                ev, av = er[ci2], ar[ci2]
                if name == "synthflags":
                    ev &= ~0x2001; av &= ~0x2001  # SEQCONTINUE (CalcLengths), NEXT_PAUSE (synthesis)
                if ev != av:
                    colbad[name] += 1
                    if len(problems) < 6:
                        problems.append(f"clause {ci} ix {er[0]} {name}: exp {er[ci2]} act {ar[ci2]}")
    if problems:
        bad += 1
        if shown < maxd:
            shown += 1
            print(f"--- {k:03d}"); print("\n".join(problems))
    else:
        ok += 1
print(f"phl compare: {ok} ok, {bad} bad; mismatching cells per column: {dict(colbad)}")
