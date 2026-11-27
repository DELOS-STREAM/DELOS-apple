// Fixed-argument wrappers of libopus's variadic control calls for Swift (COpus.h).
#include "include/COpus.h"

int delos_opus_set_cbr(OpusEncoder *encoder, opus_int32 bitrate) {
    int result = opus_encoder_ctl(encoder, OPUS_SET_BITRATE(bitrate));
    if (result != OPUS_OK) return result;
    return opus_encoder_ctl(encoder, OPUS_SET_VBR(0));
}
