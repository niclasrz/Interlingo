#include "Interlingo.h"
#include "whisper.h"
#include <cstring>
#include <memory>
#include <string>

// Serialized by the Swift model actor. No past tokens cross recognition calls.
struct ILModel {
    whisper_context *context = nullptr;
    ~ILModel() { if (context) whisper_free(context); }
};

ILModel *il_model_open(const char *path, int32_t metal) try {
    auto owner = std::make_unique<ILModel>();
    auto params = whisper_context_default_params();
    params.use_gpu = metal != 0;
    owner->context = whisper_init_from_file_with_params(path, params);
    if (!owner->context || !whisper_is_multilingual(owner->context)) return nullptr;
    return owner.release();
} catch (...) { return nullptr; }

void il_model_close(ILModel *model) { delete model; }

int32_t il_recognize(ILModel *model, const ILEngine *engine, const char *language,
                     float *pcm, ILJob *job, char *text) try {
    if (!model || !engine || !language || !pcm || !job || !text) return -1;
    const auto count = il_window(engine, pcm, job);
    if (count <= 0) return count;
    auto p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.language = language;
    p.n_threads = 4;
    p.no_context = true;
    p.translate = false;
    p.no_timestamps = true;
    p.single_segment = true;
    p.suppress_nst = true;
    p.temperature_inc = 0;
    p.print_special = p.print_progress = p.print_realtime = p.print_timestamps = false;
    p.abort_callback = [](void *e) { return il_cancelled(static_cast<ILEngine *>(e)) != 0; };
    p.abort_callback_user_data = const_cast<ILEngine *>(engine);
    auto *ctx = model->context;
    if (whisper_full(ctx, p, pcm, count) != 0) return -3;
    std::string result;
    double confidence = 0;
    int tokens = 0;
    for (int s = 0; s < whisper_full_n_segments(ctx); ++s) {
        if (whisper_full_get_segment_no_speech_prob(ctx, s) > 0.8f) continue;
        result += whisper_full_get_segment_text(ctx, s);
        for (int t = 0; t < whisper_full_n_tokens(ctx, s); ++t) {
            confidence += whisper_full_get_token_p(ctx, s, t);
            ++tokens;
        }
    }
    job->confidence = tokens ? float(confidence / tokens) : -1;
    if (result.empty()) return 0;
    if (result.size() > 4096) return -4;
    std::memcpy(text, result.c_str(), result.size() + 1);
    return 1;
} catch (...) { return -3; }
