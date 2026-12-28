// Tests of xs_input.c on the build computer against a scripted channel: packet bytes, sequence, timing, restart. tools/xbox/test-transport.sh
#include "../xs_input.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;
#define CHECK(name, condition) do { if (!(condition)) { printf("FAILED %s: %s (line %d)\n", name, #condition, __LINE__); failures++; } } while (0)

static bool same(const uint8_t *data, size_t size, const char *hex) {
    char text[2 * XS_INPUT_MAX_PACKET + 1] = "";
    for (size_t i = 0; i < size; i++) snprintf(text + 2 * i, 3, "%02x", data[i]);
    if (!strcmp(text, hex)) return true;
    printf("got      %s\nexpected %s\n", text, hex);
    return false;
}

static void test_bytes(void) {
    uint8_t out[XS_INPUT_MAX_PACKET];
    CHECK("metadata", same(out, xs_input_write_metadata(out, 0, 1.0), "0800" "00000000" "000000000000f03f" "01"));
    xs_pad pads[XS_INPUT_PADS] = {
        {.buttons = XS_BUTTON_A | XS_BUTTON_XBOX | XS_BUTTON_RS, .left_trigger = 65535, .right_trigger = 258, .left_x = 1, .left_y = 32767, .right_x = -32767, .right_y = -2},
        {0}, {.buttons = XS_BUTTON_MENU}, {0}};
    CHECK("one controller", same(out, xs_input_write_pads(out, 0x01020304, 1.0, pads, 1),
        "0200" "04030201" "000000000000f03f" "01" "00" "1280" "0100" "ff7f" "0180" "feff" "ffff" "0201" "01000000" "00000001"));
    size_t size = xs_input_write_pads(out, 7, 1.0, pads, 1 | 4);
    CHECK("two controllers", size == 15 + 2 * 23 && out[14] == 2 && out[15] == 0 && out[38] == 2 && out[39] == 4 && out[40] == 0);
    const xs_picture_times times = {0x11223344, 10, 12, 20, 21};
    CHECK("picture times", same(out, xs_input_write_times(out, 3, 1000.5, &times),
        "0100" "03000000" "0000000000448f40" "01" "44332211" "0a000000" "0c000000" "14000000" "15000000" "e8030000" "e8030000"));
    // 50 days without a restart: the time wraps as the others do
    xs_input_write_times(out, 3, 4294967296.0 + 7, &times);
    CHECK("after 50 days", out[35] == 7 && out[36] == 0 && out[38] == 0);
    CHECK("four controllers fit", xs_input_write_pads(out, 7, 1.0, pads, 15) == 15 + 4 * 23);
}

static void test_feedback(void) {
    // Height before width, then rumble: controller 1, motors 100/50/25/0, 300 ms, pause 20 ms, twice more
    const uint8_t both[] = {0x90, 0, 0xA0, 5, 0, 0, 0, 10, 0, 0, 0, 1, 100, 50, 25, 0, 0x2C, 1, 20, 0, 2};
    xs_input_feedback f;
    CHECK("both", xs_input_read(both, sizeof(both), &f) && f.has_size && f.width == 2560 && f.height == 1440 && f.has_rumble && f.pad == 1 && f.left == 100 &&
          f.right == 50 && f.left_trigger == 25 && f.right_trigger == 0 && f.duration_ms == 300 && f.delay_ms == 20 && f.repeat == 2);
    for (size_t cut = 0; cut < sizeof(both); cut++) {
        uint8_t *exact = malloc(cut ? cut : 1);
        memcpy(exact, both, cut);
        CHECK("cut", !xs_input_read(exact, cut, &f));
        free(exact);
    }
    const uint8_t only[] = {0x80, 0, 0, 0, 1, 2, 3, 4, 0, 0, 0, 0, 0}, other[] = {0x80, 0, 1, 0, 1, 2, 3, 4, 0, 0, 0, 0, 0}, unknown[] = {0, 4, 1, 0, 0, 0};
    CHECK("rumble alone", xs_input_read(only, sizeof(only), &f) && !f.has_size && f.has_rumble && f.left == 1 && f.right_trigger == 4);
    CHECK("another rumble type", !xs_input_read(other, sizeof(other), &f));
    CHECK("other flags", xs_input_read(unknown, sizeof(unknown), &f) && !f.has_size && !f.has_rumble);
}

// The peer: keeps every packet it got, refuses while [refuse]; checks that the numbers have no gap whatever happened
typedef struct { int packets, metadata, pads, times; bool refuse; int attempts; uint8_t last[XS_INPUT_MAX_PACKET]; size_t last_size; } peer;

static bool receive(void *user, const uint8_t *data, size_t size) {
    peer *p = user;
    p->attempts++;
    if (p->refuse) return false;
    uint32_t sequence = data[2] | data[3] << 8 | data[4] << 16 | (uint32_t)data[5] << 24;
    CHECK("sequence", sequence == (uint32_t)p->packets);
    CHECK("metadata first", p->packets > 0 || data[0] == 8);
    p->packets++;
    if (data[0] == 8) p->metadata++; else if (data[0] == 1) p->times++; else p->pads++;
    memcpy(p->last, data, size);
    p->last_size = size;
    return true;
}

// Runs as the owner's thread does, from [now] until [end]; returns how often the input was revived
static int run(xs_input *in, peer *p, int64_t *now, int64_t end) {
    int revived = 0;
    for (;;) {
        xs_input_step step = xs_input_run(in, *now, receive, p);
        revived += step.revived;
        CHECK("goes forward", step.next_us > *now);
        if (step.next_us >= end) break;
        *now = step.next_us;
    }
    *now = end;
    return revived;
}

static void test_timing(void) {
    static xs_input in;
    peer p = {0};
    int64_t now = 1000000;
    xs_input_init(&in);
    run(&in, &p, &now, now + 1000000);
    CHECK("without a controller only the metadata", p.packets == 1 && p.metadata == 1);

    xs_input_present(&in, 0, true);
    run(&in, &p, &now, now + 1);
    CHECK("a new controller reports at once", p.pads == 1);
    run(&in, &p, &now, now + 60 * 1000000LL);
    CHECK("heartbeat every 250 ms", in.totals.heartbeats == 240 && in.totals.reports == 1);

    // A change goes out at once; more of them within 4 ms become one packet with the newest state
    int before = p.pads;
    xs_pad pad = {.buttons = XS_BUTTON_A};
    now += 100000;
    xs_input_set(&in, 0, &pad);
    run(&in, &p, &now, now + 1);
    CHECK("a change goes out at once", p.pads == before + 1);
    for (int i = 1; i <= 3; i++) { pad.left_x = (int16_t)(i * 100); xs_input_set(&in, 0, &pad); run(&in, &p, &now, now + 1000); }
    CHECK("held back for 4 ms", p.pads == before + 1);
    run(&in, &p, &now, now + 2000);
    CHECK("newest state only", p.pads == before + 2 && p.last[18] == 0x2C && p.last[19] == 1);
    xs_input_set(&in, 0, &pad);
    run(&in, &p, &now, now + 10000);
    CHECK("the same state is no change", p.pads == before + 2);

    // One record per changed controller; the heartbeat has all of them
    xs_input_present(&in, 2, true);
    run(&in, &p, &now, now + 10000);
    CHECK("only the changed one", p.last[14] == 1 && p.last[15] == 2);
    run(&in, &p, &now, now + 260000);
    CHECK("all in the heartbeat", p.last[14] == 2);
    xs_input_present(&in, 0, false);
    xs_input_present(&in, 9, true);
    run(&in, &p, &now, now + 260000);
    CHECK("one that left is silent", p.last[14] == 1 && p.last[15] == 2);
}

static void test_times(void) {
    static xs_input in;
    peer p = {0};
    int64_t now = 1000000;
    xs_input_init(&in);
    xs_input_present(&in, 0, true);
    run(&in, &p, &now, now + 500000);
    CHECK("no picture, no times", p.times == 0);
    for (int i = 0; i < 600; i++) { // 10 s at 60 pictures a second
        const xs_picture_times shown = {.picture = (uint32_t)i};
        xs_input_shown(&in, &shown);
        run(&in, &p, &now, now + 16667);
    }
    CHECK("one a second", p.times >= 9 && p.times <= 11 && in.totals.times == (uint32_t)p.times);
    CHECK("beside the heartbeats", in.totals.heartbeats >= 38);
}

static void test_failures(void) {
    static xs_input in;
    peer p = {0};
    int64_t now = 1000000;
    xs_input_init(&in);
    p.refuse = true;
    xs_input_present(&in, 0, true);
    run(&in, &p, &now, now + 350000);
    CHECK("tried again every 4 ms", p.attempts == 88 && p.packets == 0);
    p.refuse = false;
    CHECK("a late start is no restart", run(&in, &p, &now, now + 200000) == 0);
    CHECK("started", p.metadata == 1 && p.pads >= 1);

    // Every third send fails: no gap (receive checks), and no restart
    xs_pad pad = {0};
    for (int i = 0; i < 3000; i++) {
        p.refuse = i % 3 == 0;
        pad.left_x = (int16_t)i;
        xs_input_set(&in, 0, &pad);
        run(&in, &p, &now, now + 4000);
    }
    CHECK("failures are survived", in.totals.failures > 0 && in.totals.restarts == 0 && p.metadata == 1);

    // Dead for 3 s: metadata again, the owner announces the controllers, and the newest state follows
    p.refuse = true;
    pad.left_x = 0x1234;
    xs_input_set(&in, 0, &pad);
    CHECK("nothing to announce while dead", run(&in, &p, &now, now + 3500000) == 0);
    CHECK("restarted once", in.totals.restarts == 1);
    p.refuse = false;
    CHECK("revived", run(&in, &p, &now, now + 100000) == 1);
    CHECK("metadata and state again", p.metadata == 2 && p.last[0] == 2 && p.last[18] == 0x34 && p.last[19] == 0x12);
    CHECK("only once", run(&in, &p, &now, now + 1000000) == 0);

    // A tap while the channel is stuck: the press goes out as soon as it can, then the release
    p.refuse = true;
    pad.buttons = XS_BUTTON_A;
    xs_input_set(&in, 0, &pad);
    run(&in, &p, &now, now + 30000);
    pad.buttons = 0;
    xs_input_set(&in, 0, &pad);
    run(&in, &p, &now, now + 30000);
    p.refuse = false;
    const int before = p.pads;
    run(&in, &p, &now, now + 4000);
    CHECK("the press", p.pads == before + 1 && p.last[16] == XS_BUTTON_A);
    run(&in, &p, &now, now + 5000);
    CHECK("the release", p.pads == before + 2 && p.last[16] == 0);
    run(&in, &p, &now, now + 100000);
    CHECK("and no more", p.pads == before + 2);
}

static void test_pairs(void) {
    xs_input in;
    peer p = {0};
    int64_t now = 1000000;
    xs_input_init(&in);
    xs_input_present(&in, 0, true);
    run(&in, &p, &now, now + 1000000);
    const int alone = p.pads;
    xs_input_pair(&in, true);
    run(&in, &p, &now, now + 1000000);
    CHECK("twice as many when nothing changes", p.pads - alone >= 7 && p.pads - alone <= 9 && alone <= 6);
    // A stick in motion has company already
    const int before = p.pads;
    xs_pad pad = {0};
    for (int i = 1; i <= 250; i++) {
        pad.left_x = (int16_t)i;
        xs_input_set(&in, 0, &pad);
        run(&in, &p, &now, now + 4000);
    }
    CHECK("no more while a stick moves", p.pads - before <= 252);
    CHECK("the newest state last", p.last[18] == 250);
}

int main(void) {
    test_bytes();
    test_feedback();
    test_timing();
    test_times();
    test_failures();
    test_pairs();
    if (failures == 0) printf("input_test: all passed\n");
    return failures != 0;
}
