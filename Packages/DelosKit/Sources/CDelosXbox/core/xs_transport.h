// The secured transport of an Xbox stream (WebRTC: ICE, DTLS, SRTP, SCTP data channels), behind one header, so that the library under it
// (libdatachannel, xs_transport_ldc.cpp, the only file that includes it) can be replaced. Video leaves it as whole H.264
// pictures, sound as Opus packets; without [xs_media] both are only counted.
//
// Order of use: create, offer, answer, remote candidates, then the events tell the rest. The functions may be called from any thread;
// events come from the transport's threads, one at a time, under a lock that xs_destroy takes as well. An event or a media call must therefore
// neither call a function here nor wait for a thread that may be in one: hand it on to a queue. Nothing here logs: descriptions, candidates
// and channel texts hold credentials and addresses.
#ifndef XS_TRANSPORT_H
#define XS_TRANSPORT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "xs_input.h"
#include "xs_rate.h"
#include "xs_rtp.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct xs_transport xs_transport;

typedef enum {
    XS_CHECKING = 1,       // ICE looks for a path
    XS_PATH_FOUND = 2,     // ICE connected, the DTLS handshake runs
    XS_SECURED = 3,        // DTLS finished: media can flow
    XS_CONNECTED = 4,      // the data channels' association is up as well
    XS_DISCONNECTED = 5,
    XS_FAILED = 6,
    XS_CLOSED = 7
} xs_state;

// What arrived in the last second and since the start. Sent once a second from XS_SECURED on.
typedef struct {
    uint32_t second;         // 1, 2, 3 …
    uint32_t duration_ms;    // the real length of this second
    uint32_t frames;         // complete video frames in it
    uint32_t video_bytes;    // video RTP bytes in it
    uint32_t packets_lost;   // video packets given up in it
    uint32_t audio_packets;
    uint64_t audio_packets_total;
    uint64_t unknown_packets_total; // RTP of a payload type the answer did not name
    uint32_t keyframe_requests_total;
    uint32_t nacks_total;    // packets asked for again
    xs_video_totals video;
    xs_input_totals input;
    uint32_t rumbles_total;
    int32_t rtt_ms;          // to the console and back; -1 while unknown
    uint32_t rtt_source;     // xs_round_trip_source
    uint32_t bits_asked;     // the bitrate asked for in this second
    uint32_t waits_total;    // how often pictures were left out until the next keyframe
    uint64_t pictures_total; // the decoder took
    // Where pictures can wait or go missing on our side, and the pace of the sender's own clock
    uint32_t behind_total;   // how often the queue was thrown away because the decoder was behind
    uint32_t refused_total;  // how often the decoder asked for a keyframe
    uint32_t queue_most;     // pictures waiting at once, in this second
    uint32_t submit_most_ms; // the longest the decoder held a picture's submission, in this second
    uint32_t gap_most_ms;    // the longest time between two pictures by the sender's clock, in this second
} xs_second;

// One whole picture; valid during the call.
typedef struct {
    const uint8_t *data; // Annex B, without the parameter sets
    size_t size;
    const uint8_t *sps, *pps; // an IDR picture's, each with its start code; otherwise NULL
    size_t sps_size, pps_size;
    xs_sps format;       // of its parameter set; of a picture between keyframes, the newest
    bool idr;
    uint32_t number;     // from 1; the numbers left out were lost
    int64_t first_us, complete_us; // std::chrono::steady_clock: on Android the same as System.nanoTime, elsewhere not every clock of the platform is
} xs_picture;

typedef struct {
    // From a thread of its own, one at a time; false when the decoder needs a keyframe. Nothing that depends on a lost picture comes here.
    bool (*picture)(void *user, const xs_picture *picture);
    // One Opus packet in the order of arrival, from the network thread and under the receiver's lock: it must not block.
    void (*audio)(void *user, const uint8_t *packet, size_t size, uint16_t sequence);
} xs_media;

typedef struct {
    void (*state)(void *user, xs_state state);
    // [candidate] is the text after "a="; NULL when all local candidates are known.
    void (*local_candidate)(void *user, const char *candidate, const char *mid);
    void (*channel_open)(void *user, const char *label);
    void (*channel_text)(void *user, const char *label, const char *text, size_t size);
    void (*second)(void *user, const xs_second *second);
    void (*rumble)(void *user, const xs_input_feedback *rumble);
    // The input had been dead and runs again: take the controllers away on `control` and announce them anew.
    void (*input_revived)(void *user);
} xs_events;

typedef struct {
    // Media sections of the offer (from "m=" on, with a=mid, without transport attributes): audio, then video
    const char *audio_section;
    const char *video_section;
    uint32_t bits_per_second; // asked for with REMB every second
    const char *bind_address; // NULL: every interface; the loop test binds to 127.0.0.1
    const xs_media *media;    // NULL: count only
    bool automatic_bitrate;   // [bits_per_second] is the most, loss lowers it (xs_rate.h)
    bool visible_loss_only;
    bool keyframe_at_gap;     // ask for a keyframe as soon as a packet is missing, not only when it is given up
    uint32_t video_queue;     // pictures the decoder may be behind, in 1/60 s; more wait only for a moment, after a repair. 0: 2
} xs_config;

// Creates the peer and its four data channels: message, control, input and chat, in that order. NULL when that fails.
xs_transport *xs_create(const xs_config *config, const xs_events *events, void *user);

// Makes the offer and starts looking for local candidates. The text's size, or -1; only that much of [out] is written.
int xs_offer(xs_transport *transport, char *out, size_t capacity);

bool xs_set_answer(xs_transport *transport, const char *sdp);
bool xs_add_remote_candidate(xs_transport *transport, const char *candidate, const char *mid);

// Sends on an open data channel; false when it is not open or the send failed.
bool xs_send(xs_transport *transport, const char *label, const void *data, size_t size, bool text);

// Starts the input: client metadata, then the controllers' states from a thread of its own (xs_input.h). Call it once `input` is open and
// the authorization is sent; false when the channel is not open. The controllers and their states may be set before.
bool xs_start_input(xs_transport *transport);
void xs_set_controller_present(xs_transport *transport, int index, bool present);
// The newest state of a controller; sent at once, or 4 ms after the last packet.
void xs_set_controller(xs_transport *transport, int index, const xs_pad *pad);

// How long the decoder takes on average, for the times the service watches (xs_input.h).
void xs_set_decode_time(xs_transport *transport, uint32_t ms);

// One small packet to the console: called often, it keeps a sleepy Wi-Fi radio awake.
void xs_keep_awake(xs_transport *transport);

// The candidates of the path in use, as candidate texts; false before there is one.
bool xs_selected_path(xs_transport *transport, char *local, size_t local_size, char *remote, size_t remote_size);

// Closes the connection and frees everything; no event comes after it returned.
void xs_destroy(xs_transport *transport);

#ifdef __cplusplus
}
#endif

#endif
