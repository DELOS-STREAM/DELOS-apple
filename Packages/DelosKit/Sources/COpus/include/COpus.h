// The public API of libopus (ThirdParty/opus) as the Clang module COpus.
#include "../opus/include/opus_multistream.h"

/// Constant bitrate `bitrate` (bit/s) on an encoder: opus_encoder_ctl is variadic, which Swift cannot call (delos_opus_ctl.c).
int delos_opus_set_cbr(OpusEncoder *encoder, opus_int32 bitrate);
