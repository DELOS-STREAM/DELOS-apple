// Pictures out of packets (xs_rtp.c with xs_h264.c) against a sender that loses, repeats, reorders and repairs packets, and the automatic
// bitrate (xs_rate.c). tools/xbox/test-transport.sh
#include "../xs_h264.h"
#include "../xs_rate.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;
#define CHECK(name, condition) do { if (!(condition)) { printf("FAILED %s: %s (line %d)\n", name, #condition, __LINE__); failures++; } } while (0)

// 1280 x 720, made by an Android encoder
static const uint8_t SPS[] = {0x67, 0x42, 0x80, 0x1f, 0xda, 0x01, 0x40, 0x16, 0xe8, 0x06, 0xd0, 0xa1, 0x35}, PPS[] = {0x68, 0xce, 0x3c, 0x80};

typedef struct { uint8_t data[1200]; size_t size; bool marker; uint32_t timestamp; } packet;
typedef struct { uint8_t *picture; size_t size; bool idr; } source;

enum { FRAMES = 1200, MOST = 20000 };
static source sources[FRAMES];
static packet packets[MOST];
static int count;

static void push(const uint8_t *data, size_t size, int frame) {
    packet *p = &packets[count++];
    memcpy(p->data, data, size);
    p->size = size;
    p->marker = false;
    p->timestamp = (uint32_t)frame * XS_VIDEO_FRAME_TICKS;
}

// Each frame: every 50th an IDR behind a STAP-A with its parameter sets, two slices, in single units or fragments by their size
static void make(void) {
    srand(11);
    for (int f = 0; f < FRAMES; f++) {
        source *s = &sources[f];
        s->idr = f % 50 == 0;
        s->picture = malloc(20000);
        if (s->idr) {
            uint8_t stap[64] = {24, 0, sizeof(SPS)};
            memcpy(stap + 3, SPS, sizeof(SPS));
            stap[3 + sizeof(SPS)] = 0;
            stap[4 + sizeof(SPS)] = sizeof(PPS);
            memcpy(stap + 5 + sizeof(SPS), PPS, sizeof(PPS));
            push(stap, 5 + sizeof(SPS) + sizeof(PPS), f);
        }
        for (int slice = 0; slice < 2; slice++) {
            size_t size = 2 + (size_t)rand() % (s->idr ? 9000 : 3000);
            uint8_t *nal = s->picture + s->size + 4;
            memcpy(s->picture + s->size, "\0\0\0\1", 4);
            nal[0] = s->idr ? 0x65 : 0x41;
            for (size_t i = 1; i < size; i++) nal[i] = (uint8_t)rand();
            s->size += size + 4;
            if (size <= 1100) {
                push(nal, size, f);
            } else {
                for (size_t at = 1; at < size; at += 1100) {
                    uint8_t part[1200] = {(uint8_t)((nal[0] & 0xE0) | 28), (uint8_t)(nal[0] & 0x1F)};
                    size_t length = size - at < 1100 ? size - at : 1100;
                    if (at == 1) part[1] |= 0x80;
                    if (at + length == size) part[1] |= 0x40;
                    memcpy(part + 2, nal + at, length);
                    push(part, length + 2, f);
                }
            }
        }
        packets[count - 1].marker = true;
    }
}

typedef struct { xs_h264 frame; int whole, broken, wrong; uint32_t last; } receiver;

static void on_payload(void *user, const uint8_t *payload, size_t size, bool first) {
    receiver *r = user;
    if (first) xs_h264_begin(&r->frame);
    xs_h264_add(&r->frame, payload, size);
}

static void on_frame(void *user, bool complete, uint32_t number, uint32_t timestamp, int64_t first, int64_t last) {
    receiver *r = user;
    (void)first; (void)last;
    if (!complete || !xs_h264_complete(&r->frame)) { r->broken++; return; }
    r->whole++;
    const source *s = &sources[timestamp / XS_VIDEO_FRAME_TICKS];
    // The number names the frame even when others are gone, unless the first ones were
    if (r->frame.size != s->size || memcmp(r->frame.picture, s->picture, s->size) || r->frame.idr != s->idr || number != timestamp / XS_VIDEO_FRAME_TICKS + 1) r->wrong++;
    if (r->last >= number) r->wrong++;
    r->last = number;
}

// Sends everything, one packet a millisecond, with [loss] of a thousand packets lost; a request brings one back after [rtt] ms, or never
static void run(const char *name, int loss, int rtt, bool repairs, int gap_from, int gap_to, receiver *r, xs_video *v) {
    static int64_t due[MOST];
    static uint8_t *payloads;
    if (!payloads) payloads = malloc((size_t)XS_VIDEO_WINDOW * XS_VIDEO_PAYLOAD);
    memset(r, 0, sizeof(*r));
    xs_video_init(v);
    xs_video_round_trip(v, rtt, 0);
    v->sink = (xs_video_sink){on_payload, on_frame, r, payloads};
    memset(due, 0, sizeof(due));
    int64_t now = 1000;
    for (int i = 0; i < count + 300; i++, now++) {
        xs_rtp_packet p;
        #define SEND(n) do { const packet *k = &packets[n]; p = (xs_rtp_packet){.marker = k->marker, .sequence = (uint16_t)(65000 + (n)), .timestamp = k->timestamp, \
            .ssrc = 1, .payload = k->data, .payload_size = k->size}; xs_video_packet(v, &p, k->size + 12, now); } while (0)
        if (i < count) {
            bool lost = rand() % 1000 < loss || (i >= gap_from && i < gap_to);
            if (!lost) SEND(i);
            if (!lost && rand() % 50 == 0) SEND(i); // twice
        }
        for (int n = i > 2000 ? i - 2000 : 0; n < i && n < count; n++) if (due[n] == now) SEND(n);
        uint16_t asked[64];
        size_t n = xs_video_nacks(v, asked, 64, now);
        for (size_t k = 0; k < n; k++) {
            int index = (uint16_t)(asked[k] - 65000);
            while (index + 65536 <= i) index += 65536;
            if (repairs && rand() % 1000 >= loss) due[index] = now + rtt;
        }
        xs_video_tick(v, now);
    }
    printf("media_test: %s: %d whole, %d broken, %llu packets lost, %llu repaired\n", name, r->whole, r->broken,
           (unsigned long long)v->totals.packets_lost, (unsigned long long)v->totals.packets_recovered);
    CHECK(name, r->wrong == 0);
    xs_h264_free(&r->frame);
}

static void test_pictures(void) {
    static xs_video v;
    receiver r;
    make();
    run("clean", 0, 5, true, 0, 0, &r, &v);
    CHECK("clean", r.whole == FRAMES && r.broken == 0 && v.totals.sps.width == 1280);
    run("3 % lost and repaired", 30, 8, true, 0, 0, &r, &v);
    CHECK("repaired", r.whole >= FRAMES - 6 && v.totals.packets_recovered > 20);
    run("3 % lost for good", 30, 8, false, 0, 0, &r, &v);
    CHECK("not repaired", r.broken > 20 && r.whole > 100 && r.whole + r.broken <= FRAMES);
    run("a long outage", 0, 8, false, 600, 600 + 700, &r, &v);
    CHECK("outage", r.whole > 100 && v.totals.packets_lost == 700 && v.wants_keyframe == false);
    run("an outage beyond the window", 0, 8, false, 100, 100 + XS_VIDEO_WINDOW + 200, &r, &v);
    CHECK("long outage", r.whole > 100 && v.totals.packets_lost == XS_VIDEO_WINDOW + 200);
}

static void test_units(void) {
    xs_h264 f;
    xs_h264_init(&f);
    const struct { const char *name; uint8_t data[8]; size_t size; bool whole; } rows[] = {
        {"slice", {0x41, 1, 2}, 3, true},
        {"delimiter alone", {0x09, 0x10}, 2, false},
        {"IDR without parameter sets", {0x65, 1}, 2, false},
        {"fragment without its start", {0x7C, 0x01, 1}, 3, false},
        {"fragment without its end", {0x7C, 0x81, 1}, 3, false},
        {"fragment cut short", {0x7C, 0x81}, 2, false},
        {"aggregate with a wrong length", {24, 0, 9, 0x41, 1}, 5, false},
        {"aggregate cut in the length", {24, 0, 2, 0x41, 1, 0}, 6, false},
        {"aggregate", {24, 0, 2, 0x41, 1}, 5, true},
        {"interleaved mode", {25, 0, 2, 0x41, 1}, 5, false},
    };
    for (size_t i = 0; i < sizeof(rows) / sizeof(rows[0]); i++) {
        uint8_t *exact = malloc(rows[i].size);
        memcpy(exact, rows[i].data, rows[i].size);
        xs_h264_begin(&f);
        xs_h264_add(&f, exact, rows[i].size);
        CHECK(rows[i].name, xs_h264_complete(&f) == rows[i].whole);
        free(exact);
    }
    // Noise never writes or reads past an end (the sanitizers watch)
    for (int i = 0; i < 200000; i++) {
        size_t size = (size_t)(rand() % 60);
        uint8_t *noise = malloc(size ? size : 1);
        for (size_t k = 0; k < size; k++) noise[k] = (uint8_t)rand();
        if (size && i % 2) noise[0] = i % 4 == 1 ? 24 : 28;
        if (i % 5 == 0) xs_h264_begin(&f);
        xs_h264_add(&f, noise, size);
        free(noise);
    }
    xs_h264_free(&f);
}

static void test_rate(void) {
    xs_rate r;
    xs_rate_init(&r, 20000000, false, true);
    CHECK("fixed", xs_rate_second(&r, 1000, 500, 0) == 20000000);
    xs_rate_init(&r, 20000000, true, true);
    CHECK("clean", xs_rate_second(&r, 1000, 0, 0) == 20000000);
    CHECK("repaired loss does not count", xs_rate_second(&r, 1000, 0, 200) == 20000000);
    CHECK("gives way", xs_rate_second(&r, 1000, 100, 0) == 16000000);
    CHECK("holds", xs_rate_second(&r, 1000, 30, 0) == 16000000);
    CHECK("an outage without a packet says nothing", xs_rate_second(&r, 0, 0, 0) == 16000000);
    CHECK("comes back", xs_rate_second(&r, 1000, 0, 0) == 17000000);
    for (int i = 0; i < 50; i++) xs_rate_second(&r, 100, 100, 0);
    CHECK("never below the least", r.current == XS_RATE_LEAST);
    for (int i = 0; i < 50; i++) xs_rate_second(&r, 1000, 0, 0);
    CHECK("never above the player's", r.current == 20000000);
    xs_rate_init(&r, 20000000, true, false);
    CHECK("all loss counts", xs_rate_second(&r, 1000, 0, 200) == 16000000);
    xs_rate_init(&r, 1000000, true, true);
    CHECK("a ceiling under the least", xs_rate_second(&r, 100, 100, 0) == 1000000);
}

// ---- A way that turns long and loses packets, after the cloud stream of 2026-12-28 ----

enum { SIM_MS = 30000, SIM_PACKETS = 60000, SIM_FRAMES = SIM_MS * 60 / 1000 + 60 };

typedef struct {
    int fps, rtt, bad_rtt;     // the way, and what it grows to between [bad_from] and [bad_to]
    int jitter;                // up to this much more on the way to us
    int bad_from, bad_to;
    int burst_every, burst;    // so many packets gone in a row, every so many ms of the bad time
} way;

typedef struct { uint32_t timestamp; bool idr, marker; int64_t arrives, repeated; } sim_packet;

typedef struct {
    int decoded, decoded_bad, asked, waits, longest_gap, most_delay;
    uint64_t lost, repaired, nacks;
    bool wrong;
} outcome;

typedef struct {
    const way *w;
    outcome *out;
    int64_t now, last_decoded;
    int64_t whole_at[SIM_FRAMES]; // when the last packet of the picture came first
    int last_frame, frame_from_keyframe;
    bool waiting, idr;
    xs_video *v;
} sim_receiver;

static void sim_payload(void *user, const uint8_t *payload, size_t size, bool first) {
    sim_receiver *r = user;
    if (first) r->idr = false;
    if (size > 1 && payload[0] == 0x65) r->idr = true;
}

// As the receiver of xs_transport_ldc.cpp: after a broken picture nothing until a whole keyframe
static void sim_frame(void *user, bool complete, uint32_t number, uint32_t timestamp, int64_t first, int64_t last) {
    sim_receiver *r = user;
    (void)number; (void)first; (void)last;
    const int frame = (int)(timestamp / (90000 / (uint32_t)r->w->fps));
    if (complete && r->idr) r->waiting = false;
    if (!complete || r->waiting) {
        if (!r->waiting) r->out->waits++;
        r->waiting = true;
        r->v->wants_keyframe = true;
        return;
    }
    // Every picture needs the one before it, but for a keyframe
    if (!r->idr && frame != r->last_frame + 1) r->out->wrong = true;
    r->last_frame = frame;
    r->out->decoded++;
    if (r->now >= r->w->bad_from && r->now < r->w->bad_to) r->out->decoded_bad++;
    if (r->last_decoded && r->now - r->last_decoded > r->out->longest_gap) r->out->longest_gap = (int)(r->now - r->last_decoded);
    r->last_decoded = r->now;
    if (r->now - r->whole_at[frame] > r->out->most_delay) r->out->most_delay = (int)(r->now - r->whole_at[frame]);
}

static int64_t way_ms(const way *w, int64_t at) { return at >= w->bad_from && at < w->bad_to ? w->bad_rtt : w->rtt; }

static outcome simulate(const char *name, const way *w) {
    static sim_packet sent[SIM_PACKETS];
    static xs_video v;
    static sim_receiver r;
    static uint8_t *payloads;
    outcome out = {0};
    if (!payloads) payloads = malloc((size_t)XS_VIDEO_WINDOW * XS_VIDEO_PAYLOAD);
    r = (sim_receiver){.w = w, .out = &out, .waiting = true, .v = &v};
    xs_video_init(&v);
    v.sink = (xs_video_sink){sim_payload, sim_frame, &r, payloads};
    xs_round_trip trip = {0};
    srand(7);
    uint8_t data[1200] = {0};
    int total = 0, frame = 0;
    int64_t keyframe_at = 0, newest = 0, next_burst = w->bad_from;
#ifdef OLD_RULES
    int64_t asked_ms = INT64_MIN / 2;
#endif
    for (int64_t now = 0; now < SIM_MS; now++) {
        r.now = now;
        // The sender: a picture of 20 packets, or a keyframe of 100 as soon as a request has reached it
        while ((int64_t)frame * 1000 / w->fps <= now) {
            const bool idr = keyframe_at >= 0 && now >= keyframe_at;
            if (idr) keyframe_at = -1;
            const int size = idr ? 100 : 20;
            const bool burst = w->burst && now >= next_burst && now < w->bad_to;
            const int from = burst ? rand() % size : size;
            if (burst) next_burst = now + w->burst_every / 2 + rand() % w->burst_every;
            for (int i = 0; i < size; i++) {
                int64_t arrives = now + way_ms(w, now) / 2 + (w->jitter ? rand() % (w->jitter + 1) : 0);
                if (arrives < newest) arrives = newest; // nothing overtakes
                newest = arrives;
                const bool gone = i >= from && i < from + w->burst;
                sent[total++] = (sim_packet){.timestamp = (uint32_t)frame * (90000 / (uint32_t)w->fps), .idr = idr, .marker = i == size - 1, .arrives = gone ? -1 : arrives};
            }
            r.whole_at[frame++] = newest;
        }
        for (int i = total > 6000 ? total - 6000 : 0; i < total; i++) {
            if (sent[i].arrives != now && sent[i].repeated != now) continue;
            if (sent[i].arrives != now && now == 0) continue;
            data[0] = sent[i].idr ? 0x65 : 0x41;
            xs_rtp_packet p = {.marker = sent[i].marker, .sequence = (uint16_t)(65000 + i), .timestamp = sent[i].timestamp, .ssrc = 1, .payload = data, .payload_size = 1200};
            xs_video_packet(&v, &p, 1212, now);
        }
        if (now % 1000 == 999) {
            xs_round_trip_channels(&trip, (way_ms(w, now) + (w->jitter ? rand() % (w->jitter + 1) : 0)) * 1000, now * 1000);
#ifdef OLD_RULES
            xs_video_round_trip(&v, xs_round_trip_ms(&trip, now * 1000));
#else
            xs_video_round_trip(&v, xs_round_trip_ms(&trip, now * 1000), trip.spread_us / 1000);
#endif
        }
        if (now % 20 == 0) xs_video_tick(&v, now);
        uint16_t asked[128];
        const size_t n = xs_video_nacks(&v, asked, 128, now);
        out.nacks += n;
        for (size_t k = 0; k < n; k++) {
            int index = (uint16_t)(asked[k] - 65000);
            while (index + 65536 < total) index += 65536;
            // One in ten is gone again, and what is on its way stays so
            if (rand() % 10 && sent[index].repeated <= now) sent[index].repeated = now + way_ms(w, now) + (w->jitter ? rand() % (w->jitter + 1) : 0);
        }
#ifdef OLD_RULES
        const bool ask = v.wants_keyframe && now - asked_ms >= 1000;
        if (ask) asked_ms = now;
#else
        const bool ask = xs_video_keyframe_due(&v, now);
#endif
        if (ask) {
            out.asked++;
            keyframe_at = now + way_ms(w, now) / 2;
        }
    }
    out.lost = v.totals.packets_lost;
    out.repaired = v.totals.packets_recovered;
    const double bad = (w->bad_to - w->bad_from) / 1000.0;
    printf("media_test: %s: %d decoded, %.1f a second in the bad time, longest gap %d ms, most delay %d ms, %d keyframes asked, %d waits, "
           "%llu packets lost, %llu repaired, %llu requests\n", name, out.decoded, bad > 0 ? out.decoded_bad / bad : 0, out.longest_gap, out.most_delay,
           out.asked, out.waits, (unsigned long long)out.lost, (unsigned long long)out.repaired, (unsigned long long)out.nacks);
    CHECK(name, !out.wrong);
    return out;
}

static void test_long_way(void) {
    const way home = {.fps = 60, .rtt = 8, .bad_rtt = 8};
    outcome o = simulate("home, no loss", &home);
    CHECK("home, no loss", o.most_delay == 0 && o.decoded == 1800 && o.asked == 0);
    const way home_loss = {.fps = 60, .rtt = 8, .bad_rtt = 8, .jitter = 3, .bad_from = 5000, .bad_to = 22000, .burst_every = 800, .burst = 6};
    o = simulate("home, bursts of loss", &home_loss);
    CHECK("home, bursts of loss", o.lost == 0 && o.asked == 0 && o.most_delay <= 70);
    const way cloud = {.fps = 30, .rtt = 32, .bad_rtt = 32};
    o = simulate("cloud, no loss", &cloud);
    CHECK("cloud, no loss", o.most_delay == 0 && o.asked == 0);
    const way cloud_32 = {.fps = 30, .rtt = 32, .bad_rtt = 32, .jitter = 10, .bad_from = 5000, .bad_to = 22000, .burst_every = 800, .burst = 8};
    o = simulate("cloud, bursts at 32 ms", &cloud_32);
    CHECK("cloud, bursts at 32 ms", o.lost == 0 && o.decoded_bad >= 17 * 29);
    const way cloud_86 = {.fps = 30, .rtt = 32, .bad_rtt = 86, .jitter = 40, .bad_from = 5000, .bad_to = 22000, .burst_every = 800, .burst = 8};
    o = simulate("cloud, bursts at 86 ms", &cloud_86);
    CHECK("cloud, bursts at 86 ms", o.decoded_bad >= 17 * 28 && o.longest_gap < 500 && o.asked <= 6);
    const way cloud_150 = {.fps = 30, .rtt = 32, .bad_rtt = 150, .jitter = 60, .bad_from = 5000, .bad_to = 22000, .burst_every = 800, .burst = 8};
    o = simulate("cloud, bursts at 150 ms", &cloud_150);
    CHECK("cloud, bursts at 150 ms", o.decoded_bad >= 17 * 25 && o.longest_gap < 900);
}

int main(void) {
    test_pictures();
    test_long_way();
    test_units();
    test_rate();
    for (int i = 0; i < FRAMES; i++) free(sources[i].picture);
    if (failures == 0) printf("media_test: all passed\n");
    return failures != 0;
}
