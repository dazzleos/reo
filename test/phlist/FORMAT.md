# `.phl` — phoneme list consumed by `Generate()`

`NNN.phl` is the exact input of the back end (`synthesize.c: Generate()`) for
line `NNN` of `test/corpus.txt` (default `en-us` voice).  It is produced by a
private, instrumented copy of the C source (`ref-c/`, gitignored): see
`test/golden_phl.c` and `test/run_ref.sh` (rebuilds the C reference, rewrites
`test/phlist/*.phl`, and checks the C PCM equals `gold/*.pcm`).

The dump is taken in `SpeakNextClause()` after `TranslateClause()`,
`CalcPitches()` and `CalcLengths()`, i.e. **after** `MakePhonemeList`, pitch
and length calculation, just before `Generate()`.  The front end can therefore
diff its own final phoneme list against the `ph` lines (see "Comparing").

Plain text, one record per line, whitespace separated.  Each line is
`key v1 v2 ...`, all values being decimal integers unless said otherwise.

## Header (once per file, before the first `clause`)

```
espeak-phl 1                       format version
samplerate 22050
voice.name <text>                  (empty for en-us)
voice.phoneme_tab_ix N             phoneme table number (en-us = 80)
voice.pitch_base N                 voice_t fields, same names as voice.h
voice.pitch_range N
voice.speedf a b c                 speedf1 speedf2 speedf3
voice.speed_percent N
voice.flutter N
voice.roughness N
voice.echo delay amp
voice.n_harmonic_peaks N
voice.peak_shape N
voice.voicing N
voice.formant_factor N
voice.consonant_amp amp ampv
voice.samplerate N
voice.klattv v0 .. v7
voice.freq / height / width / freqadd / freq2 / height2 / breath / breathw   9 values each (N_PEAKS)
voice.tone_adjust v0 .. v999       N_TONE_ADJUST unsigned bytes
tr.word_gap N                      translator->langopts.*
tr.vowel_pause N
tr.stress_rule N
tr.stress_flags N
tr.param p0 .. p17                 langopts.param[N_LOPTS] (LOPT_* order)
tr.long_stop N
tr.max_lengthmod N
tr.lengthen_tonic N
tr.tone_language N
tr.stress_amps a0 .. a7            translator->stress_amps
tr.stress_lengths l0 .. l7         translator->stress_lengths
tr.length_mods m0 .. m99           langopts.length_mods (10x10), used by CalcLengths
tr.length_mods0 m0 .. m99          langopts.length_mods0
```

## One block per clause

```
clause K                           K = 0, 1, ... within the file
speed pause_factor clause_pause_factor min_pause wav_factor lenmod_factor lenmod2_factor min_sample_len fast_settings
embedded_value v0 .. v14           embedded_value[N_EMBEDDED_VALUES] when Generate() starts
nph N                              n_phoneme_list
ph IX synthflags phcode stresslevel sourceix wordstress tone_ph length env type prepause amp newword pitch1 pitch2 std_length ph_code
  ... (IX = 0 .. N+2)
embedded_list e0 .. e63            first 64 words of embedded_list[]
endclause
```

* `ph` lines cover indices `0 .. N+2` (`phoneme_list[0]` is the "previous"
  entry Generate() starts from; entries `N+1`, `N+2` are the look-ahead
  entries Generate() reads past the end).  Real phonemes are `1 .. N`.
* The `ph` columns are the `PHONEME_LIST` fields of the same names
  (`synthesize.h`); `ph_code` is `phoneme_list[IX].ph->code` (0 if `ph` is
  NULL) and should equal `phcode` for a single-table voice.  `type` is
  `ph->type`; `length` is `length_mod` as set by `CalcLengths`.
* `phontab_addr`, `sound_param`, `tone_ph_data` are not dumped:
  `InterpretPhoneme()` computes them while `Generate()` runs.
* `newword` bits: 1 = start of word, 2 = end of clause, 4 = start of sentence,
  8 = start of clause (`PHLIST_*`).

## Comparing

All of `ph` columns `synthflags .. std_length` are meaningful after
`CalcLengths`.  If your front end stops earlier (e.g. before `CalcLengths`),
compare only the columns it has produced (`phcode`, `stresslevel`, `sourceix`,
`wordstress`, `synthflags`, `tone_ph`, `newword`, ...) and ignore the rest.

Note for the PCM tests: wavegen state persists from one corpus line to the
next in the reference run (`gold/*.pcm` were made by a single process running
the whole corpus in order), so the back-end test synthesises all `.phl` files
in order in one process.
