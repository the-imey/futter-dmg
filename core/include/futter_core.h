#ifndef FUTTER_CORE_H
#define FUTTER_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*futter_event_callback)(void *user, const char *event_json);

uint32_t futter_core_abi_version(void);
uint32_t futter_tinyasr_version(void);
const char *futter_last_error(void);
const char *futter_catalog_json(void);

int32_t futter_prepare_asset(const char *archive_path,
                             const char *output_path,
                             const char *expected_sha256);

void *futter_asr_create(const char *model_path,
                        const char *vad_path,
                        const char *para_path,
                        const char *language,
                        uint32_t threads,
                        char *error_buffer,
                        size_t error_length);
int32_t futter_asr_start(void *engine);
int32_t futter_asr_push(void *engine,
                        const float *samples,
                        size_t sample_count,
                        futter_event_callback callback,
                        void *user);
int32_t futter_asr_finish(void *engine,
                          futter_event_callback callback,
                          void *user);
void futter_asr_destroy(void *engine);
const char *futter_asr_model_languages(void *engine);
void futter_string_free(char *value);

#ifdef __cplusplus
}
#endif

#endif
