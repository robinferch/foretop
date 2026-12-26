// Turns the MPEG-TS stream Frigate sends for its jsmpeg player into pictures, with pl_mpeg.
#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct mpeg1_stream mpeg1_stream;

mpeg1_stream *_Nullable mpeg1_create(void);
void mpeg1_destroy(mpeg1_stream *_Nonnull stream);
void mpeg1_feed(mpeg1_stream *_Nonnull stream, const uint8_t *_Nonnull bytes, size_t length);
/// Decodes the next complete picture, if there is one.
int mpeg1_next(mpeg1_stream *_Nonnull stream, int *_Nonnull width, int *_Nonnull height);
/// Copies the picture from the last `mpeg1_next` as NV12.
void mpeg1_copy(const mpeg1_stream *_Nonnull stream, uint8_t *_Nonnull luma, size_t lumaStride, uint8_t *_Nonnull chroma, size_t chromaStride);
