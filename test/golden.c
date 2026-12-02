// Records what eSpeak NG says for each line of a corpus, as golden data for
// the Zig port: NNN.pcm (16-bit mono 22050 Hz) and NNN.ph (phonemes).
//   golden <espeak-ng-data> <corpus.txt> <out-dir> [voice, default en-us]
#include <espeak-ng/speak_lib.h>
#include <espeak-ng/espeak_ng.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

static FILE *pcm;
static int callback(short *wav, int n, espeak_EVENT *e) {
    if (wav && n > 0) fwrite(wav, 2, n, pcm);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, argv[1], 0);
    espeak_SetVoiceByName(argc > 4 ? argv[4] : "en-us");
    espeak_SetSynthCallback(callback);
    FILE *in = fopen(argv[2], "r");
    char line[4096], path[4096];
    for (int k = 0; fgets(line, sizeof line, in); k++) {
        line[strcspn(line, "\n")] = 0;
        snprintf(path, sizeof path, "%s/%03d.pcm", argv[3], k);
        pcm = fopen(path, "wb");
        espeak_Synth(line, strlen(line) + 1, 0, POS_CHARACTER, 0, espeakCHARS_UTF8, NULL, NULL);
        espeak_Synchronize();
        fclose(pcm);
        snprintf(path, sizeof path, "%s/%03d.ph", argv[3], k);
        FILE *ph = fopen(path, "w");
        const void *text = line;
        while (text) {
            const char *p = espeak_TextToPhonemes(&text, espeakCHARS_UTF8, 0);
            if (p) fputs(p, ph);
            fputc('\n', ph);
        }
        fclose(ph);
    }
    return 0;
}
