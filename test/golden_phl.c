// Like golden.c, but linked against the private instrumented C copy (ref-c):
// besides NNN.pcm it writes NNN.phl, the phoneme list consumed by Generate()
// (format: test/phlist/FORMAT.md).
//   golden_phl <espeak-ng-data> <corpus.txt> <pcm-out-dir> <phl-out-dir> [voice, default en-us]
#include <espeak-ng/speak_lib.h>
#include <espeak-ng/espeak_ng.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

void phl_set_file(FILE *f); // from the instrumented synthesize.c

static FILE *pcm;
static int callback(short *wav, int n, espeak_EVENT *e) {
    if (wav && n > 0) fwrite(wav, 2, n, pcm);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 5) return 2;
    espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, argv[1], 0);
    espeak_SetVoiceByName(argc > 5 ? argv[5] : "en-us");
    espeak_SetSynthCallback(callback);
    FILE *in = fopen(argv[2], "r");
    char line[4096], path[4096];
    for (int k = 0; fgets(line, sizeof line, in); k++) {
        line[strcspn(line, "\n")] = 0;
        snprintf(path, sizeof path, "%s/%03d.pcm", argv[3], k);
        pcm = fopen(path, "wb");
        snprintf(path, sizeof path, "%s/%03d.phl", argv[4], k);
        FILE *phl = fopen(path, "w");
        phl_set_file(phl);
        espeak_Synth(line, strlen(line) + 1, 0, POS_CHARACTER, 0, espeakCHARS_UTF8, NULL, NULL);
        espeak_Synchronize();
        phl_set_file(NULL);
        fclose(phl);
        fclose(pcm);
    }
    return 0;
}
