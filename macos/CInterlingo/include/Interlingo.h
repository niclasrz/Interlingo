#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct ILEngine ILEngine;
typedef struct {
    uint64_t elapsed_ms, dropped, callbacks, peak_ns, total_ns, lag_ns, skipped;
    uint32_t depth;
    float level;
} ILStats;
typedef struct {
    uint64_t ticket, segment, start_ms, end_ms;
    float confidence;
    uint32_t final_text, provider;
} ILJob;
uint32_t il_version(void);
// 0 = Mandarin, 1 = English, 2 = German. One handle per run and source.
ILEngine *il_create(uint32_t source, uint32_t target, uint32_t previews);
// requested 0 auto, 1 streaming, 2 windowed. Returns provider or error.
int32_t il_prepare(const ILEngine *, uint32_t requested, uint32_t native, uint32_t context);
void il_free(ILEngine *engine); // sole owner, after last concurrent use
// Buffers borrowed only until return. Negative codes are errors.
// The realtime path accepts interleaved input, frames per channel.
int32_t il_push(const ILEngine *, const float *, uint32_t frames, uint32_t channels, uint32_t rate);
void il_timing(const ILEngine *, uint64_t duration_ns, uint64_t lag_ns);
// Single consumer. 0 if empty. Flags 1=data, 2=start, 4=endpoint.
int32_t il_pull(const ILEngine *, int16_t *pcm256, uint64_t *time_ms);
int32_t il_stats(const ILEngine *, ILStats *);
int32_t il_cancel(const ILEngine *);
int32_t il_result(const ILEngine *, const char *utf8, uint64_t start_ms, uint64_t end_ms, float confidence, uint32_t final_text);
// One job at a time. Both output strings must have at least 8192 bytes.
int32_t il_job(const ILEngine *, ILJob *, char *text, char *context);
int32_t il_complete(const ILEngine *, uint64_t ticket, uint32_t success);
// Optional windowed ASR. One consumer instead of il_pull. Returns sample count.
int32_t il_pump(const ILEngine *); // sole producer for windowed ASR
int32_t il_window(const ILEngine *, float *pcm320000, ILJob *);
int32_t il_cancelled(const ILEngine *);
typedef struct ILModel ILModel;
ILModel *il_model_open(const char *path, int32_t metal);
void il_model_close(ILModel *model);
int32_t il_recognize(ILModel *model, const ILEngine *, const char *language, float *pcm320000, ILJob *, char *text8192);
#ifdef __cplusplus
}
#endif
