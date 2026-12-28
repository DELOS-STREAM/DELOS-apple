// Table tests of xs_rtp.c on the build computer: packet headers, picture sizes, frame counting, feedback bytes. tools/xbox/test-transport.sh
#include "../xs_rtp.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;
#define CHECK(name, condition) do { if (!(condition)) { printf("FAILED %s: %s (line %d)\n", name, #condition, __LINE__); failures++; } } while (0)

// ---- SPS: a writer independent of the reader, with emulation prevention ----

typedef struct { uint8_t raw[256]; int bits; } writer;
static void put(writer *w, uint32_t value, int count) {
    while (count-- > 0) { if (value >> count & 1) w->raw[w->bits / 8] |= (uint8_t)(0x80 >> w->bits % 8); w->bits++; }
}
static void put_ue(writer *w, uint32_t value) {
    int length = 0;
    while ((value + 1) >> (length + 1)) length++;
    put(w, 0, length);
    put(w, value + 1, length + 1);
}

typedef struct { const char *name; int profile, level, order, chroma, lists; int mbs, units, frame_only; int crop[4]; int width, height; } sps_row;

static size_t write_sps(const sps_row *r, uint8_t *out) {
    writer w = {0};
    put(&w, (uint32_t)r->profile, 8); put(&w, 0, 8); put(&w, (uint32_t)r->level, 8); put_ue(&w, 0);
    if (r->profile == 100) {
        put_ue(&w, (uint32_t)r->chroma);
        if (r->chroma == 3) put(&w, 0, 1);
        put_ue(&w, 0); put_ue(&w, 0); put(&w, 0, 1); put(&w, (uint32_t)r->lists, 1);
        if (r->lists) for (int i = 0; i < (r->chroma == 3 ? 12 : 8); i++) {
            put(&w, i % 2, 1); // every other list is there, all deltas 0 (se 0 = one bit)
            if (i % 2) for (int k = 0; k < (i < 6 ? 16 : 64); k++) put_ue(&w, 0);
        }
    }
    put_ue(&w, 4); put_ue(&w, (uint32_t)r->order);
    if (r->order == 0) put_ue(&w, 4);
    if (r->order == 1) { put(&w, 0, 1); put_ue(&w, 3); put_ue(&w, 2); put_ue(&w, 2); put_ue(&w, 1); put_ue(&w, 5); }
    put_ue(&w, 1); put(&w, 0, 1); put_ue(&w, (uint32_t)r->mbs - 1); put_ue(&w, (uint32_t)r->units - 1); put(&w, (uint32_t)r->frame_only, 1);
    if (!r->frame_only) put(&w, 0, 1);
    put(&w, 1, 1);
    int cropped = r->crop[0] | r->crop[1] | r->crop[2] | r->crop[3];
    put(&w, cropped != 0, 1);
    if (cropped) for (int i = 0; i < 4; i++) put_ue(&w, (uint32_t)r->crop[i]);
    put(&w, 0, 1); put(&w, 1, 1);
    size_t size = 0; int zeros = 0;
    out[size++] = 0x67;
    for (int i = 0; i < (w.bits + 7) / 8; i++) {
        if (zeros == 2 && w.raw[i] <= 3) { out[size++] = 3; zeros = 0; }
        out[size++] = w.raw[i];
        zeros = w.raw[i] ? 0 : zeros + 1;
    }
    return size;
}

static void test_sps(void) {
    const sps_row rows[] = {
        {"1080p main", 77, 42, 0, 1, 0, 120, 68, 1, {0, 0, 0, 4}, 1920, 1080},
        {"720p baseline", 66, 31, 2, 1, 0, 80, 45, 1, {0}, 1280, 720},
        {"1440p high, scaling lists", 100, 51, 0, 1, 1, 160, 90, 1, {0}, 2560, 1440},
        {"interlaced 1080", 77, 40, 1, 1, 0, 120, 34, 0, {0, 0, 0, 2}, 1920, 1080},
        {"4:4:4, one-pixel crop", 100, 40, 0, 3, 1, 120, 68, 1, {1, 1, 0, 8}, 1918, 1080},
        {"4:2:2", 100, 40, 0, 2, 0, 120, 68, 1, {0, 0, 0, 8}, 1920, 1080},
    };
    for (size_t i = 0; i < sizeof(rows) / sizeof(rows[0]); i++) {
        uint8_t nal[300]; xs_sps sps = {0};
        size_t size = write_sps(&rows[i], nal);
        CHECK(rows[i].name, xs_sps_parse(nal, size, &sps));
        CHECK(rows[i].name, sps.width == rows[i].width && sps.height == rows[i].height);
        CHECK(rows[i].name, sps.profile_idc == rows[i].profile && sps.level_idc == rows[i].level);
        // Cut anywhere before the size is known, it is refused, never read past its end (the sanitizers watch)
        for (size_t cut = 0; cut < 8 && cut < size; cut++) {
            uint8_t *exact = malloc(cut ? cut : 1);
            memcpy(exact, nal, cut);
            CHECK(rows[i].name, !xs_sps_parse(exact, cut, &sps));
            free(exact);
        }
    }
    // Made by x264 and by an Android encoder, with emulation prevention bytes
    const uint8_t x264[] = {0x67, 0x64, 0x00, 0x28, 0xac, 0xd9, 0x40, 0x78, 0x02, 0x27, 0xe5, 0xc0, 0x44, 0x00, 0x00, 0x03, 0x00, 0x04, 0x00, 0x00, 0x03, 0x00, 0xf0, 0x3c, 0x60, 0xc6, 0x58};
    const uint8_t android[] = {0x67, 0x42, 0x80, 0x1f, 0xda, 0x01, 0x40, 0x16, 0xe8, 0x06, 0xd0, 0xa1, 0x35};
    xs_sps sps = {0};
    CHECK("x264", xs_sps_parse(x264, sizeof(x264), &sps) && sps.width == 1920 && sps.height == 1080);
    CHECK("android", xs_sps_parse(android, sizeof(android), &sps) && sps.width == 1280 && sps.height == 720);
    // Noise is refused or read, never out of bounds
    srand(7);
    for (int i = 0; i < 200000; i++) {
        size_t size = (size_t)(rand() % 40);
        uint8_t *noise = malloc(size ? size : 1);
        for (size_t k = 0; k < size; k++) noise[k] = (uint8_t)(rand() % 4 ? rand() : 0);
        if (size) noise[0] = 0x67;
        xs_sps_parse(noise, size, &sps);
        xs_rtp_packet p;
        if (size) noise[0] = (uint8_t)(0x80 | rand() % 64);
        xs_rtp_parse(noise, size, &p);
        free(noise);
    }
}

static void test_header(void) {
    // Version 2, one CSRC, an extension of one word, padding of 2; payload "AB"
    const uint8_t data[] = {0xB1, 0xE6, 0x12, 0x34, 0, 0, 0, 9, 0, 0, 0, 42, 1, 1, 1, 1, 0xBE, 0xDE, 0, 1, 9, 9, 9, 9, 'A', 'B', 0, 2};
    xs_rtp_packet p;
    CHECK("header", xs_rtp_parse(data, sizeof(data), &p));
    CHECK("header", p.marker && p.payload_type == 102 && p.sequence == 0x1234 && p.timestamp == 9 && p.ssrc == 42);
    CHECK("header", p.payload_size == 2 && p.payload[0] == 'A');
    for (size_t cut = 0; cut < 24; cut++) CHECK("cut header", !xs_rtp_parse(data, cut, &p));
    const uint8_t rtx[] = {0x80, 103, 0, 1, 0, 0, 0, 9, 0, 0, 0, 43, 0x12, 0x35, 'C'};
    CHECK("rtx", xs_rtp_parse(rtx, sizeof(rtx), &p) && xs_rtx_unwrap(&p, 102) && p.sequence == 0x1235 && p.payload_type == 102 && p.payload[0] == 'C');
    CHECK("rtx probe", xs_rtp_parse(rtx, 14, &p) && !xs_rtx_unwrap(&p, 102));
}

// ---- Frames: each row is a script of packets "sequence:timestamp[m][e][i]" (m marker, e empty, i IDR) or "+ms" (time passes) ----

typedef struct { const char *name, *script; int frames, damaged, lost, recovered; } frame_row;

static void test_frames(void) {
    const frame_row rows[] = {
        {"in order", "10:1 11:1 12:1m 13:2 14:2m", 2, 0, 0, 0},
        {"one packet each", "10:1m 11:2m 12:3m", 3, 0, 0, 0},
        {"reordered", "10:1 12:1m 11:1 14:2m 13:2", 2, 0, 0, 2},
        {"repeated", "10:1 10:1 11:1m 11:1m 10:1", 1, 0, 0, 0},
        {"lost in the middle", "10:1 12:1m +1000 13:2m", 1, 1, 1, 0},
        {"repaired in time", "10:1 12:1m +90 11:1 13:2m", 2, 0, 0, 1},
        {"repaired late, with nothing better in between", "10:1 12:1m +990 11:1 13:2m", 2, 0, 0, 1},
        {"repaired too late", "10:1 12:1m +1000 11:1 13:2m", 1, 1, 1, 0},
        {"a whole keyframe ends the wait", "10:1 12:1m +100 13:2i 14:2m", 1, 1, 1, 0},
        {"not before the patience is over", "10:1 12:1m +90 13:2i 14:2m", 0, 0, 0, 0},
        {"nor with a hole", "10:1 12:1m +100 13:2i 15:2m", 0, 0, 0, 0},
        {"nor without its end", "10:1 12:1m +100 13:2i 14:2", 0, 0, 0, 0},
        {"nor when its start may be missing", "10:1m 12:2i 13:2m +100", 1, 0, 0, 0},
        {"a repair completes the keyframe before the older hole", "10:1 12:1m +100 13:2i 15:2m +10 14:2", 1, 1, 1, 1},
        {"marker lost: both sides of the gap are in doubt", "10:1 11:1 13:2 14:2m +1000 15:3m", 1, 2, 1, 0},
        {"start of a frame lost", "10:1m 12:2 13:2m +1000 14:3m", 2, 1, 1, 0},
        {"no marker, no gap", "10:1 11:2 12:2m", 1, 1, 0, 0},
        {"padding between frames", "10:1m 11:1e 12:2m", 2, 0, 0, 0},
        {"wrap-around", "65534:1 65535:1m 0:2 1:2m", 2, 0, 0, 0},
        {"reordered over the wrap-around", "65535:1 1:2m 0:1m", 2, 0, 0, 1},
        {"a jump beyond the window", "10:1m 5010:2 5011:2m 5012:3m", 2, 1, 4999, 0},
        {"unfinished", "10:1 11:1", 0, 0, 0, 0},
    };
    for (size_t i = 0; i < sizeof(rows) / sizeof(rows[0]); i++) {
        static xs_video v;
        xs_video_init(&v);
        int64_t now = 1000;
        for (const char *at = rows[i].script; *at;) {
            char *end;
            if (*at == '+') { now += strtol(at + 1, &end, 10); xs_video_tick(&v, now); }
            else {
                const uint8_t slice[] = {0x41, 1}, idr[] = {0x65, 1};
                xs_rtp_packet p = {.payload = slice, .payload_size = 2};
                p.sequence = (uint16_t)strtol(at, &end, 10);
                p.timestamp = (uint32_t)strtol(end + 1, &end, 10);
                for (; *end && *end != ' '; end++) {
                    if (*end == 'm') p.marker = true;
                    if (*end == 'e') p.payload_size = 0;
                    if (*end == 'i') p.payload = idr;
                }
                xs_video_packet(&v, &p, 100, now);
            }
            at = *end ? end + 1 : end;
        }
        const xs_video_totals *t = &v.totals;
        bool right = t->frames == (uint64_t)rows[i].frames && t->frames_damaged == (uint64_t)rows[i].damaged &&
                     t->packets_lost == (uint64_t)rows[i].lost && t->packets_recovered == (uint64_t)rows[i].recovered;
        if (!right) printf("%s: frames %llu damaged %llu lost %llu recovered %llu\n", rows[i].name, (unsigned long long)t->frames,
                           (unsigned long long)t->frames_damaged, (unsigned long long)t->packets_lost, (unsigned long long)t->packets_recovered);
        CHECK(rows[i].name, right);
    }
}

static xs_rtp_packet packet(uint16_t sequence, uint32_t timestamp, bool marker, const uint8_t *payload, size_t size) {
    return (xs_rtp_packet){.marker = marker, .sequence = sequence, .timestamp = timestamp, .ssrc = 42, .payload = payload, .payload_size = size};
}

static void test_requests(void) {
    static xs_video v;
    xs_video_init(&v);
    const uint8_t slice[] = {0x41, 1}, fu_idr[] = {0x7C, 0x85, 1}, fu_end[] = {0x7C, 0x45, 1};
    xs_rtp_packet p = packet(100, 1, false, slice, 2);
    xs_video_packet(&v, &p, 100, 0);
    p = packet(104, 1, true, slice, 2);
    xs_video_packet(&v, &p, 100, 0);
    uint16_t asked[8];
    CHECK("nack", xs_video_nacks(&v, asked, 8, 0) == 3 && asked[0] == 101 && asked[2] == 103);
    CHECK("nack once per round trip", xs_video_nacks(&v, asked, 8, 49) == 0);
    CHECK("nack again", xs_video_nacks(&v, asked, 8, 50) == 3);
    xs_video_tick(&v, 99);
    CHECK("no keyframe wanted yet", !xs_video_keyframe_due(&v, 99));
    xs_video_tick(&v, 100);
    CHECK("keyframe wanted after the patience", xs_video_keyframe_due(&v, 100) && !xs_video_keyframe_due(&v, 1099));
    CHECK("the packets still are", xs_video_nacks(&v, asked, 8, 100) == 3);
    CHECK("less and less often", xs_video_nacks(&v, asked, 8, 198) == 0 && xs_video_nacks(&v, asked, 8, 200) == 3 && xs_video_nacks(&v, asked, 8, 398) == 0 && xs_video_nacks(&v, asked, 8, 400) == 3);
    xs_video_tick(&v, 1000);
    CHECK("given up in the end", v.wants_keyframe && v.totals.packets_lost == 3 && xs_video_nacks(&v, asked, 8, 2000) == 0);
    p = packet(102, 1, false, slice, 2);
    xs_video_packet(&v, &p, 100, 1050);
    CHECK("a given up packet is late once", v.totals.packets_late == 1 && v.totals.packets_twice == 0);
    xs_video_packet(&v, &p, 100, 1051);
    p = packet(104, 1, true, slice, 2);
    xs_video_packet(&v, &p, 100, 1052);
    CHECK("then, like one that was there, it came twice", v.totals.packets_late == 1 && v.totals.packets_twice == 2);
    p = packet(105, 2, true, slice, 2);
    xs_video_packet(&v, &p, 100, 200);
    CHECK("a picture that refers to a lost one does not help", v.wants_keyframe);
    p = packet(106, 3, false, fu_idr, 3);
    xs_video_packet(&v, &p, 100, 200);
    p = packet(107, 3, true, fu_end, 3);
    xs_video_packet(&v, &p, 100, 200);
    CHECK("an IDR picture does", !v.wants_keyframe && v.totals.keyframes == 1);
    v.wants_keyframe = true;
    CHECK("after one that came the next may be asked for sooner", !xs_video_keyframe_due(&v, 599) && xs_video_keyframe_due(&v, 600));

    // SPS alone and inside a STAP-A; the first size stays, the change is counted
    const sps_row big = {"", 77, 42, 0, 1, 0, 120, 68, 1, {0, 0, 0, 4}, 0, 0}, small = {"", 66, 31, 2, 1, 0, 80, 45, 1, {0}, 0, 0};
    uint8_t nal[300], stap[310];
    size_t size = write_sps(&small, nal);
    p = packet(108, 4, false, nal, size);
    xs_video_packet(&v, &p, 100, 200);
    size = write_sps(&big, nal);
    stap[0] = 24; stap[1] = 0; stap[2] = (uint8_t)size;
    memcpy(stap + 3, nal, size);
    p = packet(109, 4, true, stap, size + 3);
    xs_video_packet(&v, &p, 100, 200);
    CHECK("sizes", v.totals.first_sps.width == 1280 && v.totals.sps.height == 1080 && v.totals.sps_changes == 1);

    // A new sender: its numbers have nothing to do with the old ones
    xs_video_restart(&v);
    uint64_t lost = v.totals.packets_lost;
    p = packet(5, 9, true, slice, 2);
    xs_video_packet(&v, &p, 100, 200);
    CHECK("restart", v.totals.packets_lost == lost && v.totals.frames == 4);
}

// A stream of one packet per picture, its first a keyframe; shown counts the whole pictures
static int64_t stream(xs_video *v, uint16_t *number, uint32_t *time, int count, int64_t now) {
    const uint8_t slice[] = {0x41, 1};
    for (int i = 0; i < count; i++) {
        xs_rtp_packet p = packet((*number)++, *time += 1500, true, slice, 2);
        xs_video_packet(v, &p, 100, now += 16);
    }
    return now;
}

static void test_new_numbers(void) {
    static xs_video v;
    const uint8_t key[] = {0x65, 1}, parameters[] = {0x09, 1};
    // A keyframe of the old sender says nothing of the new one's packets, although its number lies among theirs
    xs_video_init(&v);
    uint16_t number = 1000;
    uint32_t time = 0;
    int64_t now = stream(&v, &number, &time, 10, 0);
    xs_rtp_packet p = packet(number++, time += 1500, true, key, 2);
    xs_video_packet(&v, &p, 100, now);
    xs_video_restart(&v);
    CHECK("a restart needs a keyframe", !v.has_idr && v.wants_keyframe);
    number = 990;
    now = stream(&v, &number, &time, 5, now);
    number += 5; // lost
    const uint64_t frames = v.totals.frames;
    p = packet(number++, time += 1500, false, parameters, 2);
    xs_video_packet(&v, &p, 100, now);
    p = packet(number++, time, true, key, 2);
    xs_video_packet(&v, &p, 100, now);
    xs_video_tick(&v, now + 120);
    CHECK("the new one's keyframe is found behind a hole", v.totals.frames == frames + 1);

    // 45000 packets nobody saw: their successors look 20536 old
    xs_video_init(&v);
    number = 0;
    now = stream(&v, &number, &time, 100, 0);
    number = (uint16_t)(number + 45000);
    now = stream(&v, &number, &time, XS_VIDEO_FAR_BEHIND + 20, now + 9000);
    CHECK("goes on after a long outage", v.totals.frames >= 100 + 20 && v.wants_keyframe);
    // Old packets now and then are only old
    const uint32_t next = v.next;
    for (int i = 0; i < 100; i++) {
        const uint8_t slice[] = {0x41, 1};
        p = packet((uint16_t)(number - 9000), 7, true, slice, 2);
        xs_video_packet(&v, &p, 100, now);
        now = stream(&v, &number, &time, 1, now);
    }
    CHECK("no restart for strays", v.next == next + 100);
}

static bool same(const uint8_t *data, size_t size, const char *hex) {
    char text[400];
    for (size_t i = 0; i < size; i++) snprintf(text + 2 * i, 3, "%02x", data[i]);
    if (size == strlen(hex) / 2 && (size == 0 || !strncmp(text, hex, 2 * size))) return true;
    printf("got      %.*s\nexpected %s\n", (int)(2 * size), text, hex);
    return false;
}

static void test_rtcp(void) {
    uint8_t out[200];
    // 20 Mbit/s = 156250 (0x2625A) << 7; 30 Mbit/s = 234375 (0x39387) << 7
    CHECK("remb 20", same(out, xs_rtcp_remb(out, 200, 42, 20000000), "8fce0005000000010000000052454d42011e625a0000002a"));
    CHECK("remb 30", same(out, xs_rtcp_remb(out, 200, 42, 30000000), "8fce0005000000010000000052454d42011f93870000002a"));
    const uint16_t gaps[] = {10, 11, 26, 27, 65535, 0};
    CHECK("nack", same(out, xs_rtcp_nack(out, 200, 42, gaps, 6), "81cd0005000000010000002a000a8001001b0000ffff0001"));
    CHECK("nack none", xs_rtcp_nack(out, 200, 42, gaps, 0) == 0);
    CHECK("pli", same(out, xs_rtcp_pli(out, 200, 42), "81ce0002000000010000002a"));
    CHECK("fir", same(out, xs_rtcp_fir(out, 200, 42, 3), "84ce000400000001000000000000002a03000000"));
    CHECK("sdes", same(out, xs_rtcp_sdes(out, 200, "delos"), "81ca0003000000010105" "64656c6f73" "00"));
    CHECK("no room", xs_rtcp_remb(out, 23, 42, 1) == 0 && xs_rtcp_pli(out, 11, 42) == 0 && xs_rtcp_fir(out, 19, 42, 0) == 0 && xs_rtcp_sdes(out, 15, "delos") == 0);

    // 10 expected, 8 received: a fifth lost = 51/256; the sender report 500 ms ago = 0x8000
    xs_source s = {.ssrc = 42, .clock_rate = 90000};
    for (uint16_t n = 65530; n != 4; n++) {
        if (n == 65532 || n == 1) continue;
        xs_rtp_packet p = packet(n, 1000, false, NULL, 0);
        xs_source_packet(&s, &p, 100);
    }
    xs_source_sender_report(&s, 0x11112222, 0x33334444, 1000);
    CHECK("report", same(out, xs_rtcp_receiver_report(out, 200, &s, 1, 1500),
                         "81c90007000000010000002a33000002" "00010003" "00000000" "22223333" "00008000"));
    xs_rtcp_receiver_report(out, 200, &s, 1, 1500);
    CHECK("nothing new is no loss", out[12] == 0);
}

// The patience and the time between two requests, by the round trip and its spread
static void test_long_ways(void) {
    const struct { const char *name; int rtt, spread, every, patience; } rows[] = {
        {"a console next door", 1, 0, 20, 100},
        {"the owner's console", 8, 1, 20, 100},
        {"a console over busy Wi-Fi", 20, 5, 30, 100},
        {"the cloud on a good day", 32, 2, 48, 100},
        {"the cloud on a bad one", 86, 12, 134, 268},
        {"the ceilings", 300, 100, 200, 300},
    };
    for (size_t i = 0; i < sizeof(rows) / sizeof(rows[0]); i++) {
        static xs_video v;
        xs_video_init(&v);
        xs_video_round_trip(&v, rows[i].rtt, rows[i].spread);
        CHECK(rows[i].name, v.nack_every_ms == rows[i].every && v.patience_ms == rows[i].patience);
    }
    xs_round_trip trip = {0};
    for (int i = 0; i < 20; i++) xs_round_trip_channels(&trip, 32000, i * 1000000);
    CHECK("steady", trip.spread_us < 100);
    xs_round_trip_channels(&trip, 86000, 20000000);
    CHECK("a jump shows in the spread at once", trip.spread_us > 13000 && xs_round_trip_ms(&trip, 20000000) == 46);
}

static void test_round_trip(void) {
    uint8_t out[40];
    // 70000.5 s: the seconds, then half of 2^32
    CHECK("reference time", same(out, xs_rtcp_reference_time(out, 40, 70000500000), "80cf000400000001" "04000002" "00011170" "80000000"));
    CHECK("reference time, no room", xs_rtcp_reference_time(out, 19, 0) == 0);

    // The console kept our time (0x11708000) for 250 ms (0x4000) and its answer is here after 262 ms: 12 ms on the way. Another receiver's line is not ours
    const uint8_t answer[] = {0x80, 207, 0, 10, 0, 0, 0, 42, 7, 0, 0, 0, 5, 0, 0, 6, 0, 0, 0, 9, 1, 2, 3, 4, 0, 0, 0, 0, 0, 0, 0, 1, 0x11, 0x70, 0x80, 0, 0, 0, 0x40, 0};
    xs_round_trip trip = {0};
    CHECK("unknown at first", xs_round_trip_ms(&trip, 0) == -1);
    CHECK("report", xs_round_trip_report(&trip, answer, sizeof(answer), 70000762000) && trip.source == XS_ROUND_TRIP_REPORT);
    CHECK("report time", xs_round_trip_ms(&trip, 70000762000) >= 12 && xs_round_trip_ms(&trip, 70000762000) <= 13);
    xs_round_trip_repair(&trip, 80, 70001000000);
    CHECK("a repair does not replace a report", xs_round_trip_ms(&trip, 70001000000) <= 13);
    CHECK("an old one is unknown", xs_round_trip_ms(&trip, 70011000000) == -1);
    xs_round_trip_channels(&trip, 5000, 70000900000);
    CHECK("but not before", trip.source == XS_ROUND_TRIP_REPORT);
    xs_round_trip_repair(&trip, 20, 70011000000);
    xs_round_trip_repair(&trip, 40, 70012000000);
    CHECK("repairs when there are no reports", trip.source == XS_ROUND_TRIP_REPAIR && xs_round_trip_ms(&trip, 70012000000) == 25);
    xs_round_trip_channels(&trip, 5000, 70013000000);
    xs_round_trip_repair(&trip, 40, 70014000000);
    CHECK("the data channels in pairs before repairs", trip.source == XS_ROUND_TRIP_CHANNELS && xs_round_trip_ms(&trip, 70014000000) == 5);
    for (size_t size = 0; size < sizeof(answer); size++) {
        xs_round_trip none = {0};
        CHECK("cut off", !xs_round_trip_report(&none, answer, size, 70000762000));
    }

    // Packet 11 is asked for once, 12 twice
    static xs_video v;
    xs_video_init(&v);
    const uint8_t slice[] = {0x41, 1};
    uint16_t asked[8];
    xs_rtp_packet p = packet(10, 1, false, slice, 2);
    xs_video_packet(&v, &p, 100, 0);
    p = packet(13, 1, true, slice, 2);
    xs_video_packet(&v, &p, 100, 0);
    CHECK("not asked yet", xs_video_repair_ms(&v, 11, 5) == -1);
    xs_video_nacks(&v, asked, 8, 5);
    CHECK("asked once", xs_video_repair_ms(&v, 11, 17) == 12 && xs_video_repair_ms(&v, 13, 17) == -1 && xs_video_repair_ms(&v, 9, 17) == -1 && xs_video_repair_ms(&v, 14, 17) == -1);
    p = packet(11, 1, false, slice, 2);
    xs_video_packet(&v, &p, 100, 17);
    CHECK("is there", xs_video_repair_ms(&v, 11, 18) == -1);
    xs_video_packet(&v, &p, 100, 19);
    CHECK("out of order and repeated: repaired, not late", v.totals.packets_recovered == 1 && v.totals.packets_twice == 1 && v.totals.packets_late == 0);
    xs_video_nacks(&v, asked, 8, 60);
    CHECK("asked twice: which request it answers is not known", xs_video_repair_ms(&v, 12, 70) == -1);
}

int main(void) {
    test_round_trip();
    test_new_numbers();
    test_long_ways();
    test_header();
    test_sps();
    test_frames();
    test_requests();
    test_rtcp();
    if (failures == 0) printf("rtp_test: all passed\n");
    return failures != 0;
}
