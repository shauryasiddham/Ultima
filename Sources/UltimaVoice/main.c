// Speaks with the natural voice: text in, sound out. Ultima starts it when it's about to say something and closes it
// soon after, so its 800 MB are only used while it talks. It reads nothing but the voice's own files and has no network.
//
//   UltimaVoice ENGINE_FOLDER VOICE_FOLDER
//   in:  one line per sentence or answer, "SPEAKER SPEED TEXT". An empty line only interrupts the one being spoken.
//   out: for every line with text: blocks of [int32 count][int32 rate][count floats], ended by a block with count 0.
//
// The structs below are the C interface of sherpa-onnx 1.13.8 (Apache 2.0). They must match the engine Ultima downloads.
// Don't move to 2.x: it leaves out every word that isn't in its list ("degrees", names of apps) instead of sounding it out.
#include <dlfcn.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct { const char *model, *lexicon, *tokens, *data_dir; float noise_scale, noise_scale_w, length_scale; const char *dict_dir; } Vits;
typedef struct { const char *acoustic_model, *vocoder, *lexicon, *tokens, *data_dir; float noise_scale, length_scale; const char *dict_dir; } Matcha;
typedef struct { const char *model, *voices, *tokens, *data_dir; float length_scale; const char *dict_dir, *lexicon, *lang; } Kokoro;
typedef struct { const char *model, *voices, *tokens, *data_dir; float length_scale; } Kitten;
typedef struct { const char *tokens, *encoder, *decoder, *vocoder, *data_dir, *lexicon; float feat_scale, t_shift, target_rms, guidance_scale; } Zipvoice;
typedef struct { const char *lm_flow, *lm_main, *encoder, *decoder, *text_conditioner, *vocab_json, *token_scores_json; int32_t cache; } Pocket;
typedef struct { const char *duration_predictor, *text_encoder, *vector_estimator, *vocoder, *tts_json, *unicode_indexer, *voice_style; } Supertonic;
typedef struct {
  Vits vits; int32_t num_threads, debug; const char *provider;
  Matcha matcha; Kokoro kokoro; Kitten kitten; Zipvoice zipvoice; Pocket pocket; Supertonic supertonic;
} Model;
typedef struct { Model model; const char *rule_fsts; int32_t max_num_sentences; const char *rule_fars; float silence_scale; } Config;
typedef struct {
  float silence_scale, speed; int32_t sid; const float *reference_audio; int32_t reference_audio_len, reference_sample_rate;
  const char *reference_text; int32_t num_steps; const char *extra;
} Say;
typedef int32_t (*Heard)(const float *, int32_t, float, void *);

static int32_t rate;

static void put(const void *data, size_t n) {
  const char *p = data;
  while (n > 0) {
    ssize_t k = write(STDOUT_FILENO, p, n);
    if (k <= 0) exit(0);   // Ultima is gone
    p += k; n -= (size_t)k;
  }
}

static void block(const float *samples, int32_t n) {
  int32_t head[2] = {n, rate};
  put(head, sizeof head);
  if (n > 0) put(samples, (size_t)n * sizeof(float));
}

// A sentence is ready. Anything new to read means: stop talking.
static int32_t heard(const float *samples, int32_t n, float progress, void *arg) {
  struct pollfd in = {STDIN_FILENO, POLLIN, 0};
  if (poll(&in, 1, 0) > 0) return 0;
  if (n > 0) block(samples, n);
  return 1;
}

int main(int argc, char **argv) {
  if (argc < 3) return 2;
  char lib[2048], file[6][2048];
  snprintf(lib, sizeof lib, "%s/libsherpa-onnx-c-api.dylib", argv[1]);
  const char *names[6] = {"model.onnx", "voices.bin", "tokens.txt", "espeak-ng-data", "lexicon-us-en.txt", ""};
  for (int i = 0; i < 6; i++) snprintf(file[i], sizeof file[i], "%s/%s", argv[2], names[i]);

  void *h = dlopen(lib, RTLD_NOW | RTLD_LOCAL);
  if (!h) { fprintf(stderr, "voice: %s\n", dlerror()); return 3; }
  const void *(*create)(const Config *) = dlsym(h, "SherpaOnnxCreateOfflineTts");
  int32_t (*sample_rate)(const void *) = dlsym(h, "SherpaOnnxOfflineTtsSampleRate");
  const void *(*generate)(const void *, const char *, const Say *, Heard, void *) = dlsym(h, "SherpaOnnxOfflineTtsGenerateWithConfig");
  void (*destroy)(const void *) = dlsym(h, "SherpaOnnxDestroyOfflineTtsGeneratedAudio");
  if (!create || !sample_rate || !generate || !destroy) return 4;

  Config c;
  memset(&c, 0, sizeof c);
  c.model.num_threads = 4;
  c.model.provider = "cpu";
  c.model.kokoro = (Kokoro){file[0], file[1], file[2], file[3], 1.0f, "", file[4], "en-us"};
  c.max_num_sentences = 1;
  c.silence_scale = 0.2f;
  const void *tts = create(&c);
  if (!tts) return 5;
  rate = sample_rate(tts);

  setvbuf(stdin, NULL, _IONBF, 0);   // so that poll sees everything not yet read
  char *line = NULL;
  size_t room = 0;
  ssize_t n;
  while ((n = getline(&line, &room, stdin)) > 0) {
    if (line[n - 1] == '\n') line[--n] = 0;
    int sid = 0, at = 0;
    float speed = 1;
    if (n == 0 || sscanf(line, "%d %f %n", &sid, &speed, &at) < 2 || at == 0 || line[at] == 0) continue;
    Say s;
    memset(&s, 0, sizeof s);
    s.silence_scale = 0.2f; s.speed = speed; s.sid = sid; s.num_steps = 5;
    const void *all = generate(tts, line + at, &s, heard, NULL);
    if (all) destroy(all);
    block(NULL, 0);
  }
  return 0;
}
