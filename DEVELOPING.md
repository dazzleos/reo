# Developing Reo

Reo is a Zig port of eSpeak NG. Its output must stay byte-identical to
eSpeak NG's, so every change is checked against eSpeak NG itself.

## Layout

- `src/speak.zig`: the API.
- `src/text/`: text to phonemes: reading text into clauses, translating
  words with the dictionary, numbers, and each language's settings
  (`languages.zig`).
- `src/phonemes/`: a clause's phonemes: the phoneme tables, pitch and
  lengths.
- `src/synth/`: phonemes to sound: the formant synthesiser and the voice.
- `tools/`: the `speak` command line and tools for checking against eSpeak
  NG (`zig build tools`).
- `data/`: eSpeak NG's compiled data.

## Testing

    zig build test        # the tests, against eSpeak NG's output in gold/
    test/check_all.sh     # every check, against a build of eSpeak NG

`test/check_all.sh` needs an eSpeak NG build in `ref-c/` (see
`test/run_ref.sh`). It compares phonemes and sound on the test texts in
`test/corpus*.txt`. To compare any text file, in any language:

    VOICE=fr test/check_wide.sh my-text.txt

eSpeak NG carries a little state from one text to the next, so once a line
differs, the lines after it may too.

## Adding a language

Port the language's settings from eSpeak NG (its translator settings and
voice file) to `src/text/languages.zig`, port anything else it needs, and
compare a varied text in that language until it matches.

A speaker can switch to English for words and letters its dictionary leaves
to English, as eSpeak NG does. Switching to any other language needs that
language's dictionary, which a speaker doesn't have, so those letters are
named instead (for example Greek letters in French text).
