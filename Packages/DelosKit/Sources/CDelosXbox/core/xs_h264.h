// H.264 out of RTP (RFC 6184, packetization mode 1): the payloads of one frame, in order, become one Annex B picture with its parameter
// sets apart, as a decoder takes them. No transport library, no locks; the only allocation is the picture's buffer, which grows and stays.
#ifndef XS_H264_H
#define XS_H264_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "xs_rtp.h"

#ifdef __cplusplus
extern "C" {
#endif

#define XS_PARAMETER_SET 256

typedef struct {
    uint8_t data[XS_PARAMETER_SET]; // with its start code
    size_t size;                    // 0: none yet
} xs_parameter_set;

typedef struct {
    uint8_t *picture; // every NAL unit but the parameter sets and delimiters, each with its start code
    size_t size, capacity;
    bool idr;
    bool broken;     // a payload that does not fit together: the frame is no picture
    bool fragmented; // inside a fragmented unit
    xs_parameter_set sps, pps; // the newest ones, kept from frame to frame
} xs_h264;

void xs_h264_init(xs_h264 *frame);
void xs_h264_free(xs_h264 *frame);
// Starts the next frame; the parameter sets stay.
void xs_h264_begin(xs_h264 *frame);
void xs_h264_add(xs_h264 *frame, const uint8_t *payload, size_t size);
// Whether what was added since [xs_h264_begin] is a picture a decoder can take; an IDR picture needs its parameter sets.
bool xs_h264_complete(const xs_h264 *frame);

#ifdef __cplusplus
}
#endif

#endif
