#include "xs_h264.h"

#include <stdlib.h>
#include <string.h>

enum { NAL_IDR = 5, NAL_SPS = 7, NAL_PPS = 8, NAL_DELIMITER = 9, NAL_STAP_A = 24, NAL_FU_A = 28, MAX_PICTURE = 16 * 1024 * 1024 };

static const uint8_t START[4] = {0, 0, 0, 1};

void xs_h264_init(xs_h264 *f) { memset(f, 0, sizeof(*f)); }

void xs_h264_free(xs_h264 *f) {
    free(f->picture);
    f->picture = NULL;
    f->capacity = 0;
}

void xs_h264_begin(xs_h264 *f) {
    f->size = 0;
    f->idr = f->broken = f->fragmented = false;
}

static void append(xs_h264 *f, const uint8_t *data, size_t size) {
    if (f->size + size > f->capacity) {
        size_t capacity = f->capacity ? f->capacity : 256 * 1024;
        while (capacity < f->size + size) capacity *= 2;
        uint8_t *grown = capacity > MAX_PICTURE ? NULL : realloc(f->picture, capacity);
        if (!grown) {
            f->broken = true;
            return;
        }
        f->picture = grown;
        f->capacity = capacity;
    }
    memcpy(f->picture + f->size, data, size);
    f->size += size;
}

static void unit(xs_h264 *f, const uint8_t *nal, size_t size) {
    int type = nal[0] & 0x1F;
    if (type == NAL_SPS || type == NAL_PPS) {
        xs_parameter_set *set = type == NAL_SPS ? &f->sps : &f->pps;
        if (size + sizeof(START) > sizeof(set->data)) {
            f->broken = true;
            return;
        }
        memcpy(set->data, START, sizeof(START));
        memcpy(set->data + sizeof(START), nal, size);
        set->size = size + sizeof(START);
        return;
    }
    if (type == NAL_DELIMITER) return;
    if (type == NAL_IDR) f->idr = true;
    append(f, START, sizeof(START));
    append(f, nal, size);
}

void xs_h264_add(xs_h264 *f, const uint8_t *payload, size_t size) {
    if (size == 0 || f->broken) return;
    int type = payload[0] & 0x1F;
    if (type == NAL_FU_A) {
        if (size < 3) {
            f->broken = true;
            return;
        }
        bool first = payload[1] & 0x80, last = payload[1] & 0x40;
        if (first == f->fragmented) { // a start inside a unit, or a middle without one
            f->broken = true;
            return;
        }
        if (first) {
            uint8_t header = (uint8_t)((payload[0] & 0xE0) | (payload[1] & 0x1F));
            if ((header & 0x1F) == NAL_IDR) f->idr = true;
            append(f, START, sizeof(START));
            append(f, &header, 1);
        }
        append(f, payload + 2, size - 2);
        f->fragmented = !last;
        return;
    }
    if (f->fragmented || type == 0 || type > NAL_STAP_A) { // the other aggregation types belong to other packetization modes
        f->broken = true;
        return;
    }
    if (type != NAL_STAP_A) {
        unit(f, payload, size);
        return;
    }
    for (size_t at = 1; at < size;) {
        size_t length = at + 2 <= size ? (size_t)(payload[at] << 8 | payload[at + 1]) : 0;
        at += 2;
        if (length == 0 || at + length > size) {
            f->broken = true;
            return;
        }
        unit(f, payload + at, length);
        at += length;
    }
}

bool xs_h264_complete(const xs_h264 *f) {
    return !f->broken && !f->fragmented && f->size > 0 && (!f->idr || (f->sps.size > 0 && f->pps.size > 0));
}
