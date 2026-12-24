#include "Bridge.h"
#if __has_include(<llama/llama.h>)
#include <llama/llama.h>
#else
#include "llama.h"
#endif
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#include <stdbool.h>
static atomic_bool cancelled = false;
void cw_cancel(void) { atomic_store(&cancelled, true); }
void cw_reset_cancel(void) { atomic_store(&cancelled, false); }
void cw_free(char *p) { free(p); }
char *cw_generate(const char *model_path, const char *prompt, int max_tokens, int *status) {
    struct llama_model *model = NULL;
    struct llama_context *ctx = NULL;
    struct llama_sampler *sampler = NULL;
    llama_token *tokens = NULL;
    char *out = calloc(1, 262144);
    if (!out) { *status = 1; return NULL; }
    *status = 1;
    if (max_tokens < 1 || max_tokens > 512) goto done_no_backend;
    llama_backend_init();
    struct llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 0; // CPU first: conservative memory use on iPhone 13.
    model = llama_model_load_from_file(model_path, mp);
    if (!model) goto done;
    const struct llama_vocab *vocab = llama_model_get_vocab(model);
    int n = -llama_tokenize(vocab, prompt, (int32_t)strlen(prompt), NULL, 0, false, true);
    if (n <= 0 || n + max_tokens > 2048) { *status = 2; goto done; }
    tokens = malloc((size_t)n * sizeof(*tokens));
    if (!tokens) goto done;
    if (llama_tokenize(vocab, prompt, (int32_t)strlen(prompt), tokens, n, false, true) != n) goto done;
    struct llama_context_params cp = llama_context_default_params();
    cp.n_ctx = 2048; cp.n_batch = 128; cp.n_ubatch = 128; cp.n_threads = 3; cp.n_threads_batch = 3;
    ctx = llama_init_from_model(model, cp);
    if (!ctx) goto done;
    sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
    if (!sampler) goto done;
    llama_sampler_chain_add(sampler, llama_sampler_init_greedy());
    for (int pos = 0; pos < n; pos += 128) {
        if (atomic_load(&cancelled)) { *status = 3; goto done; }
        int count = n - pos > 128 ? 128 : n - pos;
        struct llama_batch batch = llama_batch_get_one(tokens + pos, count);
        if (llama_decode(ctx, batch) != 0) goto done;
    }
    size_t used = 0;
    for (int i = 0; i < max_tokens; i++) {
        if (atomic_load(&cancelled)) { *status = 3; goto done; }
        llama_token t = llama_sampler_sample(sampler, ctx, -1);
        if (llama_vocab_is_eog(vocab, t)) break;
        char piece[512];
        int len = llama_token_to_piece(vocab, t, piece, sizeof(piece), 0, false);
        if (len < 0 || used + (size_t)len >= 262143) break;
        memcpy(out + used, piece, (size_t)len); used += (size_t)len; out[used] = 0;
        struct llama_batch batch = llama_batch_get_one(&t, 1);
        if (llama_decode(ctx, batch) != 0) goto done;
    }
    *status = 0;
done:
    if (sampler) llama_sampler_free(sampler);
    if (ctx) llama_free(ctx);
    if (model) llama_model_free(model);
    free(tokens);
    llama_backend_free();
done_no_backend:
    return out;
}
