#include "xs_input.h"

#include <string.h>

enum { FLAG_METADATA = 1, FLAG_GAMEPAD = 2, FLAG_CLIENT_METADATA = 8, FLAG_SERVER_METADATA = 16, FLAG_VIBRATION = 128 };

static uint8_t *put16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); return p + 2; }
static uint8_t *put32(uint8_t *p, uint32_t v) { return put16(put16(p, (uint16_t)v), (uint16_t)(v >> 16)); }
static uint16_t get16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
static uint32_t get32(const uint8_t *p) { return get16(p) | (uint32_t)get16(p + 2) << 16; }

static uint8_t *header(uint8_t *p, uint16_t flags, uint32_t sequence, double now_ms) {
    uint64_t bits;
    memcpy(&bits, &now_ms, sizeof(bits));
    p = put32(put16(p, flags), sequence);
    return put32(put32(p, (uint32_t)bits), (uint32_t)(bits >> 32));
}

size_t xs_input_write_metadata(uint8_t *out, uint32_t sequence, double now_ms) {
    uint8_t *p = header(out, FLAG_CLIENT_METADATA, sequence, now_ms);
    *p++ = 1; // touch points
    return (size_t)(p - out);
}

size_t xs_input_write_times(uint8_t *out, uint32_t sequence, double now_ms, const xs_picture_times *times) {
    uint8_t *p = header(out, FLAG_METADATA, sequence, now_ms);
    *p++ = 1;
    p = put32(p, times->picture);
    p = put32(p, times->first_packet_ms);
    p = put32(p, times->submitted_ms);
    p = put32(p, times->decoded_ms);
    p = put32(p, times->shown_ms);
    const uint32_t now = (uint32_t)(uint64_t)now_ms; // wraps after 49.7 days like the times above; straight from a double that is undefined
    p = put32(p, now);
    p = put32(p, now);
    return (size_t)(p - out);
}

size_t xs_input_write_pads(uint8_t *out, uint32_t sequence, double now_ms, const xs_pad *pads, unsigned mask) {
    uint8_t *p = header(out, FLAG_GAMEPAD, sequence, now_ms), *count = p++;
    *count = 0;
    for (int i = 0; i < XS_INPUT_PADS; i++) {
        if (!(mask >> i & 1)) continue;
        const xs_pad *s = &pads[i];
        ++*count;
        *p++ = (uint8_t)i;
        p = put16(p, s->buttons);
        p = put16(p, (uint16_t)s->left_x);
        p = put16(p, (uint16_t)s->left_y);
        p = put16(p, (uint16_t)s->right_x);
        p = put16(p, (uint16_t)s->right_y);
        p = put16(p, s->left_trigger);
        p = put16(p, s->right_trigger);
        // Physicality: 1 twice, the second one in the other byte order, as the most widely used clients send it
        p = put32(p, 1);
        p = put32(p, 0x01000000);
    }
    return (size_t)(p - out);
}

bool xs_input_read(const uint8_t *data, size_t size, xs_input_feedback *out) {
    memset(out, 0, sizeof(*out));
    if (size < 2) return false;
    uint16_t flags = get16(data);
    size_t at = 2;
    if (flags & FLAG_SERVER_METADATA) {
        if (size - at < 8) return false;
        out->has_size = true;
        out->height = get32(data + at);
        out->width = get32(data + at + 4);
        at += 8;
    }
    if (flags & FLAG_VIBRATION) {
        if (size - at < 11 || data[at] != 0) return false;
        const uint8_t *r = data + at;
        out->has_rumble = true;
        out->pad = r[1];
        out->left = r[2];
        out->right = r[3];
        out->left_trigger = r[4];
        out->right_trigger = r[5];
        out->duration_ms = get16(r + 6);
        out->delay_ms = get16(r + 8);
        out->repeat = r[10];
    }
    return true;
}

// ---- When to send ----

void xs_input_init(xs_input *in) { memset(in, 0, sizeof(*in)); }

void xs_input_present(xs_input *in, int index, bool present) {
    if (index < 0 || index >= XS_INPUT_PADS || in->present[index] == present) return;
    in->present[index] = present;
    in->pads[index] = (xs_pad){0};
    in->pressed[index] = 0;
    in->changed[index] = present;
}

void xs_input_set(xs_input *in, int index, const xs_pad *pad) {
    if (index < 0 || index >= XS_INPUT_PADS || !in->present[index]) return;
    const xs_pad *old = &in->pads[index];
    if (old->buttons == pad->buttons && old->left_trigger == pad->left_trigger && old->right_trigger == pad->right_trigger && old->left_x == pad->left_x &&
        old->left_y == pad->left_y && old->right_x == pad->right_x && old->right_y == pad->right_y) return;
    in->pressed[index] |= (uint16_t)(pad->buttons & ~old->buttons);
    in->pads[index] = *pad;
    in->changed[index] = true;
}

void xs_input_pair(xs_input *in, bool on) { in->pair = on; }

void xs_input_shown(xs_input *in, const xs_picture_times *times) {
    in->times = *times;
    in->has_times = true;
}

static bool failed(xs_input *in, int64_t now) {
    in->totals.failures++;
    in->retry_us = now + XS_INPUT_RETRY_US;
    if (in->failing_since_us == 0) in->failing_since_us = now;
    if (now - in->failing_since_us >= XS_INPUT_DEAD_US) {
        in->failing_since_us = now; // the next attempt gets as long again
        in->greeted = false;
        in->restarting = true;
        in->totals.restarts++;
    }
    return false;
}

static bool deliver(xs_input *in, int64_t now, const uint8_t *packet, size_t size, xs_input_send send, void *user) {
    if (!send(user, packet, size)) return failed(in, now);
    in->sequence++;
    in->any_us = now;
    in->failing_since_us = 0;
    return true;
}

static xs_input_step run(xs_input *in, int64_t now, xs_input_send send, void *user) {
    xs_input_step step = {0};
    uint8_t packet[XS_INPUT_MAX_PACKET];
    if (now < in->retry_us) {
        step.next_us = in->retry_us;
        return step;
    }
    if (!in->greeted) {
        size_t size = xs_input_write_metadata(packet, in->sequence, (double)now / 1000.0);
        if (!deliver(in, now, packet, size, send, user)) {
            step.next_us = in->retry_us;
            return step;
        }
        in->greeted = true;
        in->totals.metadata++;
        step.revived = in->restarting;
        in->restarting = false;
        for (int i = 0; i < XS_INPUT_PADS; i++) in->changed[i] = in->present[i];
    }
    int64_t times_due = in->times_us == 0 ? now : in->times_us + XS_INPUT_TIMES_EVERY_US;
    if (in->has_times && now >= times_due) {
        size_t size = xs_input_write_times(packet, in->sequence, (double)now / 1000.0, &in->times);
        if (!deliver(in, now, packet, size, send, user)) {
            step.next_us = in->retry_us;
            return step;
        }
        in->has_times = false;
        in->times_us = now;
        in->totals.times++;
    }
    unsigned present = 0, changed = 0;
    for (int i = 0; i < XS_INPUT_PADS; i++) {
        present |= (unsigned)in->present[i] << i;
        changed |= (unsigned)(in->present[i] && in->changed[i]) << i;
    }
    int64_t due = in->sent_us + (changed ? XS_INPUT_SEND_EVERY_US : XS_INPUT_HEARTBEAT_US);
    if (!present) {
        step.next_us = now + XS_INPUT_HEARTBEAT_US;
        return step;
    }
    if (in->sent_us != 0 && now < due) {
        step.next_us = due;
        return step;
    }
    xs_pad pads[XS_INPUT_PADS];
    memcpy(pads, in->pads, sizeof(pads));
    for (int i = 0; i < XS_INPUT_PADS; i++) pads[i].buttons |= in->pressed[i];
    size_t size = xs_input_write_pads(packet, in->sequence, (double)now / 1000.0, pads, changed ? changed : present);
    if (!deliver(in, now, packet, size, send, user)) {
        step.next_us = in->retry_us;
        return step;
    }
    if (changed) in->totals.reports++; else in->totals.heartbeats++;
    bool released = false; // a press that is over already: its release is the next report
    for (int i = 0; i < XS_INPUT_PADS; i++) {
        in->changed[i] = (in->pressed[i] & ~in->pads[i].buttons) != 0;
        in->pressed[i] = 0;
        released |= in->changed[i];
    }
    in->sent_us = now;
    step.next_us = now + (released ? XS_INPUT_SEND_EVERY_US : XS_INPUT_HEARTBEAT_US);
    return step;
}

xs_input_step xs_input_run(xs_input *in, int64_t now, xs_input_send send, void *user) {
    const int64_t before = in->any_us;
    const uint32_t sequence = in->sequence;
    xs_input_step step = run(in, now, send, user);
    if (!in->pair || in->sequence != sequence + 1 || now - before < XS_INPUT_ALONE_US) return step;
    unsigned present = 0;
    for (int i = 0; i < XS_INPUT_PADS; i++) present |= (unsigned)(in->present[i] && !in->changed[i]) << i;
    if (!present) return step;
    uint8_t packet[XS_INPUT_MAX_PACKET];
    size_t size = xs_input_write_pads(packet, in->sequence, (double)now / 1000.0, in->pads, present);
    // Not a failure when it cannot go: it only repeats
    if (!send(user, packet, size)) return step;
    in->sequence++;
    in->totals.heartbeats++;
    return step;
}
