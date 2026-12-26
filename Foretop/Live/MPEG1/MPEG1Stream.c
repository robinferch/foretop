#include "MPEG1Stream.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#define PL_MPEG_IMPLEMENTATION
#include "pl_mpeg.h"
#pragma clang diagnostic pop

enum { packet_size = 188 };

struct mpeg1_stream {
    plm_buffer_t *buffer;
    plm_video_t *video;
    plm_frame_t *frame;
    uint8_t partial[packet_size];
    size_t held;
    int pid;
};

mpeg1_stream *mpeg1_create(void) {
    mpeg1_stream *stream = calloc(1, sizeof(mpeg1_stream));
    if (!stream) return NULL;
    stream->pid = -1;
    stream->buffer = plm_buffer_create_for_appending(256 * 1024);
    stream->video = plm_video_create_with_buffer(stream->buffer, 1);
    // Frigate never sends B-frames, so nothing has to be held back.
    plm_video_set_no_delay(stream->video, 1);
    return stream;
}

void mpeg1_destroy(mpeg1_stream *stream) {
    plm_video_destroy(stream->video);
    free(stream);
}

static void take_packet(mpeg1_stream *stream, const uint8_t *packet) {
    int pid = (packet[1] & 0x1f) << 8 | packet[2];
    int starts = packet[1] & 0x40;
    int control = packet[3] >> 4 & 3;
    size_t at = 4;
    if (control & 2) at += 1 + (size_t)packet[4];
    if (!(control & 1) || at >= packet_size) return;

    if (starts && packet_size - at >= 9 && packet[at] == 0 && packet[at + 1] == 0 && packet[at + 2] == 1) {
        if ((packet[at + 3] & 0xf0) == 0xe0) stream->pid = pid;
        at += 9 + (size_t)packet[at + 8];
        if (at >= packet_size) return;
    }
    if (pid == stream->pid) plm_buffer_write(stream->buffer, (uint8_t *)packet + at, packet_size - at);
}

void mpeg1_feed(mpeg1_stream *stream, const uint8_t *bytes, size_t length) {
    while (length > 0) {
        if (stream->held == 0 && *bytes != 0x47) { // find the next packet
            bytes++;
            length--;
            continue;
        }
        size_t part = packet_size - stream->held;
        if (part > length) part = length;
        memcpy(stream->partial + stream->held, bytes, part);
        stream->held += part;
        bytes += part;
        length -= part;
        if (stream->held == packet_size) {
            take_packet(stream, stream->partial);
            stream->held = 0;
        }
    }
}

int mpeg1_next(mpeg1_stream *stream, int *width, int *height) {
    if (!plm_video_has_header(stream->video)) return 0;
    stream->frame = plm_video_decode(stream->video);
    if (!stream->frame) return 0;
    *width = (int)stream->frame->width;
    *height = (int)stream->frame->height;
    return 1;
}

void mpeg1_copy(const mpeg1_stream *stream, uint8_t *luma, size_t lumaStride, uint8_t *chroma, size_t chromaStride) {
    const plm_frame_t *frame = stream->frame;
    for (size_t row = 0; row < frame->height; row++) memcpy(luma + row * lumaStride, frame->y.data + row * frame->y.width, frame->width);
    for (size_t row = 0; row < frame->height / 2; row++) {
        const uint8_t *cb = frame->cb.data + row * frame->cb.width, *cr = frame->cr.data + row * frame->cr.width;
        uint8_t *out = chroma + row * chromaStride;
        for (size_t column = 0; column < frame->width / 2; column++) {
            out[column * 2] = cb[column];
            out[column * 2 + 1] = cr[column];
        }
    }
}
