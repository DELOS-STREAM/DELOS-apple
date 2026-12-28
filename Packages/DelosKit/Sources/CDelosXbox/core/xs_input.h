// The binary `input` channel, protocol 1.0 (versions up to 8): what DELOS sends (client metadata, controller reports, picture times) and
// reads (rumble, picture size). Plain C without the transport library, allocation, locks or a clock: the owner serialises the calls and
// gives the time. All fields are little-endian.
#ifndef XS_INPUT_H
#define XS_INPUT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define XS_INPUT_PADS 4
#define XS_INPUT_SEND_EVERY_US 4000         // changes, at most 250 a second
#define XS_INPUT_HEARTBEAT_US 250000        // the unchanged state again
#define XS_INPUT_RETRY_US 4000              // after a send that failed, mostly because earlier bytes still wait
#define XS_INPUT_ALONE_US 8000              // a packet this long after the last one travels alone
#define XS_INPUT_DEAD_US 3000000            // of failed sends only: input starts again
#define XS_INPUT_TIMES_EVERY_US 1000000     // the times of one shown picture
#define XS_INPUT_MAX_PACKET 160

typedef struct {
    uint16_t buttons; // XS_BUTTON_…
    uint16_t left_trigger, right_trigger;
    int16_t left_x, left_y, right_x, right_y; // up is positive
} xs_pad;

enum {
    XS_BUTTON_XBOX = 0x0002, XS_BUTTON_MENU = 0x0004, XS_BUTTON_VIEW = 0x0008, XS_BUTTON_A = 0x0010, XS_BUTTON_B = 0x0020, XS_BUTTON_X = 0x0040,
    XS_BUTTON_Y = 0x0080, XS_BUTTON_UP = 0x0100, XS_BUTTON_DOWN = 0x0200, XS_BUTTON_LEFT = 0x0400, XS_BUTTON_RIGHT = 0x0800,
    XS_BUTTON_LB = 0x1000, XS_BUTTON_RB = 0x2000, XS_BUTTON_LS = 0x4000, XS_BUTTON_RS = 0x8000
};

// When one picture came and was shown, in milliseconds on the clock of the packets. The service watches these: a session whose times stop,
// or are on another clock, counts as idle.
typedef struct {
    uint32_t picture; // its RTP timestamp
    uint32_t first_packet_ms, submitted_ms, decoded_ms, shown_ms;
} xs_picture_times;

typedef struct {
    uint32_t metadata;   // client metadata packets
    uint32_t reports;    // packets with a changed controller
    uint32_t heartbeats; // packets that repeat the state
    uint32_t failures;   // sends that failed
    uint32_t restarts;   // how often dead input was started again
    uint32_t times;      // packets with a picture's times
} xs_input_totals;

typedef struct {
    xs_input_totals totals;
    uint32_t sequence;   // of the next packet; moves only when a send succeeded: one gap ends the input of a session
    bool greeted;        // client metadata sent
    bool restarting;
    bool present[XS_INPUT_PADS], changed[XS_INPUT_PADS];
    xs_pad pads[XS_INPUT_PADS];
    uint16_t pressed[XS_INPUT_PADS]; // since the last packet of the controller, also when let go of again
    int64_t sent_us;     // the last controller packet
    bool pair;           // xs_input_pair
    int64_t any_us;      // the last packet of any kind
    bool has_times;
    xs_picture_times times;
    int64_t times_us;    // the last packet with times
    int64_t retry_us;
    int64_t failing_since_us; // 0 while sends succeed
} xs_input;

// Sends one packet on the channel; false when it could not, or when earlier ones still wait there.
typedef bool (*xs_input_send)(void *user, const uint8_t *data, size_t size);

void xs_input_init(xs_input *input);
// A controller came or went; one that comes starts with nothing pressed.
void xs_input_present(xs_input *input, int index, bool present);
// The newest state of a controller; replaces one that was not sent yet, but a button pressed in that one still goes out before its release.
void xs_input_set(xs_input *input, int index, const xs_pad *pad);

// While on, no packet travels alone: the state goes out once more right behind it. A receiver acknowledges every second packet at once
// (RFC 9260, 6.2), so the association's own round trip becomes the real one (xs_rtp.h).
void xs_input_pair(xs_input *input, bool on);

// The newest shown picture; one goes out a second.
void xs_input_shown(xs_input *input, const xs_picture_times *times);

typedef struct {
    int64_t next_us; // call again at this time at the latest
    bool revived;    // the input had been dead and its metadata is sent anew: announce the controllers again
} xs_input_step;

// Sends what is due at [now_us] (a monotonic clock, above 0). Call it after every change and at the time it returned.
xs_input_step xs_input_run(xs_input *input, int64_t now_us, xs_input_send send, void *user);

// ---- Packets ----

size_t xs_input_write_metadata(uint8_t *out, uint32_t sequence, double now_ms);
size_t xs_input_write_times(uint8_t *out, uint32_t sequence, double now_ms, const xs_picture_times *times);
// One record per controller in [mask].
size_t xs_input_write_pads(uint8_t *out, uint32_t sequence, double now_ms, const xs_pad *pads, unsigned mask);

typedef struct {
    bool has_size;
    uint32_t width, height;
    bool has_rumble;
    uint8_t pad;
    uint8_t left, right, left_trigger, right_trigger; // 0..100
    uint16_t duration_ms, delay_ms;
    uint8_t repeat;
} xs_input_feedback;

// Reads a packet of the server; false when it is shorter than its flags promise or not a four-motor rumble.
bool xs_input_read(const uint8_t *data, size_t size, xs_input_feedback *out);

#ifdef __cplusplus
}
#endif

#endif
