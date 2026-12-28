#include "xs_rtp.h"

#include <string.h>

static uint16_t read16(const uint8_t *p) { return (uint16_t)(p[0] << 8 | p[1]); }
static uint32_t read32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static void write16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)v; }
static void write32(uint8_t *p, uint32_t v) { write16(p, (uint16_t)(v >> 16)); write16(p + 2, (uint16_t)v); }

bool xs_rtp_parse(const uint8_t *data, size_t size, xs_rtp_packet *out) {
    if (size < 12 || data[0] >> 6 != 2) return false;
    size_t offset = 12 + 4 * (size_t)(data[0] & 0x0F);
    if (data[0] & 0x10) { // header extension: profile, then its length in 32-bit words
        if (offset + 4 > size) return false;
        offset += 4 + 4 * (size_t)read16(data + offset + 2);
    }
    if (offset > size) return false;
    size_t end = size;
    if (data[0] & 0x20) {
        uint8_t padding = data[size - 1];
        if (padding == 0 || padding > size - offset) return false;
        end -= padding;
    }
    out->marker = data[1] & 0x80;
    out->payload_type = data[1] & 0x7F;
    out->sequence = read16(data + 2);
    out->timestamp = read32(data + 4);
    out->ssrc = read32(data + 8);
    out->payload = data + offset;
    out->payload_size = end - offset;
    return true;
}

bool xs_rtx_unwrap(xs_rtp_packet *packet, uint8_t original_payload_type) {
    if (packet->payload_size <= 2) return false;
    packet->sequence = read16(packet->payload);
    packet->payload += 2;
    packet->payload_size -= 2;
    packet->payload_type = original_payload_type;
    return true;
}

// ---- SPS ----

// Bits of a NAL unit without its emulation prevention bytes; reading past the end sets [failed] and gives zeros
typedef struct {
    const uint8_t *data;
    size_t size;
    size_t byte;
    int bit;
    int zeros;
    bool failed;
} bits;

static unsigned bit(bits *b) {
    if (b->byte >= b->size) { b->failed = true; return 0; }
    unsigned value = b->data[b->byte] >> (7 - b->bit) & 1;
    if (++b->bit == 8) {
        b->bit = 0;
        b->zeros = b->data[b->byte] == 0 ? b->zeros + 1 : 0;
        b->byte++;
        if (b->zeros >= 2 && b->byte < b->size && b->data[b->byte] == 3) { b->byte++; b->zeros = 0; }
    }
    return value;
}

static uint32_t fixed(bits *b, int count) {
    uint32_t value = 0;
    while (count-- > 0) value = value << 1 | bit(b);
    return value;
}

static uint32_t ue(bits *b) {
    int zeros = 0;
    while (!bit(b)) {
        if (b->failed || ++zeros > 31) { b->failed = true; return 0; }
    }
    return (1u << zeros) - 1 + fixed(b, zeros);
}

static int32_t se(bits *b) {
    uint32_t v = ue(b);
    return v & 1 ? (int32_t)(v / 2 + 1) : -(int32_t)(v / 2);
}

static void skip_scaling_list(bits *b, int size) {
    int last = 8, next = 8;
    for (int i = 0; i < size && !b->failed; i++) {
        if (next != 0) next = (int)(((int64_t)last + se(b)) & 0xFF);
        if (next != 0) last = next;
    }
}

bool xs_sps_parse(const uint8_t *nal, size_t size, xs_sps *out) {
    if (size < 4 || (nal[0] & 0x1F) != 7) return false;
    bits b = {.data = nal + 1, .size = size - 1};
    int profile = (int)fixed(&b, 8);
    fixed(&b, 8); // constraint flags
    int level = (int)fixed(&b, 8);
    ue(&b); // seq_parameter_set_id
    uint32_t chroma = 1;
    bool separate_planes = false;
    switch (profile) {
        case 100: case 110: case 122: case 244: case 44: case 83: case 86: case 118: case 128: case 138: case 139: case 134: case 135:
            chroma = ue(&b);
            if (chroma > 3) return false;
            if (chroma == 3) separate_planes = bit(&b);
            ue(&b); // bit_depth_luma_minus8
            ue(&b); // bit_depth_chroma_minus8
            bit(&b); // qpprime_y_zero_transform_bypass_flag
            if (bit(&b)) {
                for (int i = 0; i < (chroma == 3 ? 12 : 8) && !b.failed; i++) {
                    if (bit(&b)) skip_scaling_list(&b, i < 6 ? 16 : 64);
                }
            }
            break;
        default:
            break;
    }
    ue(&b); // log2_max_frame_num_minus4
    uint32_t order = ue(&b);
    if (order == 0) {
        ue(&b); // log2_max_pic_order_cnt_lsb_minus4
    } else if (order == 1) {
        bit(&b); // delta_pic_order_always_zero_flag
        se(&b);  // offset_for_non_ref_pic
        se(&b);  // offset_for_top_to_bottom_field
        uint32_t cycle = ue(&b);
        if (cycle > 255) return false;
        for (uint32_t i = 0; i < cycle && !b.failed; i++) se(&b);
    } else if (order != 2) {
        return false;
    }
    ue(&b);  // max_num_ref_frames
    bit(&b); // gaps_in_frame_num_value_allowed_flag
    uint32_t mbs_wide = ue(&b) + 1;
    uint32_t map_units_high = ue(&b) + 1;
    uint32_t frame_mbs_only = bit(&b);
    if (!frame_mbs_only) bit(&b); // mb_adaptive_frame_field_flag
    bit(&b); // direct_8x8_inference_flag
    uint32_t left = 0, right = 0, top = 0, bottom = 0;
    if (bit(&b)) {
        left = ue(&b); right = ue(&b); top = ue(&b); bottom = ue(&b);
    }
    if (b.failed || mbs_wide > 1024 || map_units_high > 1024) return false;

    uint32_t planes = separate_planes ? 0 : chroma; // ChromaArrayType
    uint32_t unit_x = planes == 1 || planes == 2 ? 2 : 1;
    uint32_t unit_y = (planes == 1 ? 2 : 1) * (2 - frame_mbs_only);
    int64_t width = (int64_t)mbs_wide * 16 - (int64_t)unit_x * ((int64_t)left + right);
    int64_t height = (int64_t)map_units_high * 16 * (2 - frame_mbs_only) - (int64_t)unit_y * ((int64_t)top + bottom);
    if (width <= 0 || height <= 0) return false;
    *out = (xs_sps){.width = (int)width, .height = (int)height, .profile_idc = profile, .level_idc = level};
    return true;
}

// ---- Reception statistics ----

void xs_source_packet(xs_source *s, const xs_rtp_packet *packet, int64_t now_ms) {
    double transit = (double)now_ms * s->clock_rate / 1000.0 - packet->timestamp;
    if (!s->started) {
        s->started = true;
        s->base = s->highest = 0x10000u | packet->sequence; // room for packets older than the first
        s->transit = transit;
    } else {
        int16_t ahead = (int16_t)(packet->sequence - (uint16_t)s->highest);
        if (ahead > 0) s->highest += (uint32_t)ahead;
        double change = transit - s->transit;
        s->transit = transit;
        if (change < 0) change = -change;
        // A jump is the timestamp's wrap-around or a new time base, not jitter
        if (change < 10.0 * s->clock_rate) s->jitter += (change - s->jitter) / 16.0;
    }
    s->received++;
}

void xs_source_sender_report(xs_source *s, uint32_t ntp_seconds, uint32_t ntp_fraction, int64_t now_ms) {
    s->last_sr = ntp_seconds << 16 | ntp_fraction >> 16;
    s->last_sr_ms = now_ms;
}

// ---- Video frames ----

enum { SLOT_FREE, SLOT_MISSING, SLOT_ARRIVED, SLOT_LOST };

static xs_video_slot *slot(xs_video *v, uint32_t sequence) { return &v->slots[sequence & (XS_VIDEO_WINDOW - 1)]; }
static uint8_t *payload_of(xs_video *v, uint32_t sequence) {
    return v->sink.payloads ? v->sink.payloads + (size_t)(sequence & (XS_VIDEO_WINDOW - 1)) * XS_VIDEO_PAYLOAD : NULL;
}

void xs_video_init(xs_video *v) {
    memset(v, 0, sizeof(*v));
    v->patience_ms = XS_VIDEO_PATIENCE_MS;
    v->nack_every_ms = XS_VIDEO_NACK_EVERY_MS;
    v->keyframe_asked_ms = INT64_MIN / 2;
}

static int64_t within(int64_t value, int64_t least, int64_t most) { return value < least ? least : value > most ? most : value; }

void xs_video_round_trip(xs_video *v, int64_t rtt_ms, int64_t spread_ms) {
    const int64_t longest = rtt_ms + 4 * spread_ms; // nearly every answer is there by then (RFC 6298)
    v->nack_every_ms = longest > XS_VIDEO_NACK_EVERY_MS ? within(longest, 0, XS_VIDEO_NACK_EVERY_MOST_MS)
                                                        : within(rtt_ms + rtt_ms / 2, 20, XS_VIDEO_NACK_EVERY_MS);
    v->patience_ms = within(2 * longest, XS_VIDEO_PATIENCE_MS, XS_VIDEO_PATIENCE_MOST_MS);
}

static void note_sps(xs_video *v, const uint8_t *nal, size_t size) {
    xs_sps sps;
    if (!xs_sps_parse(nal, size, &sps)) return;
    if (v->totals.first_sps.width == 0) {
        v->totals.first_sps = sps;
    } else if (sps.width != v->totals.sps.width || sps.height != v->totals.sps.height) {
        v->totals.sps_changes++;
    }
    v->totals.sps = sps;
}

// Reads the parameter sets of a payload; true when it holds (the start of) an IDR slice
static bool inspect(xs_video *v, const uint8_t *payload, size_t size) {
    if (size == 0) return false;
    int type = payload[0] & 0x1F;
    if (type == 7) note_sps(v, payload, size);
    if (type == 5) return true;
    if (type == 28) return size > 1 && (payload[1] & 0x80) && (payload[1] & 0x1F) == 5; // FU-A, its first fragment
    if (type != 24) return false;
    bool idr = false;
    for (size_t at = 1; at + 2 < size;) { // STAP-A: a 16-bit size before every NAL unit
        size_t length = read16(payload + at);
        at += 2;
        if (length == 0 || length > size - at) break;
        int inner = payload[at] & 0x1F;
        if (inner == 7) note_sps(v, payload + at, length);
        if (inner == 5) idr = true;
        at += length;
    }
    return idr;
}

// Whether a payload begins with a delimiter or a sequence parameter set, which stand before the first slice of a picture
static bool starts_picture(const uint8_t *payload, size_t size) {
    if (size == 0) return false;
    const int type = (payload[0] & 0x1F) == 24 && size > 3 ? payload[3] & 0x1F : payload[0] & 0x1F;
    return type == 7 || type == 9;
}

static void close_frame(xs_video *v, bool complete) {
    if (complete) v->totals.frames++; else v->totals.frames_damaged++;
    if (complete && v->frame_idr) {
        v->totals.keyframes++;
        v->wants_keyframe = false;
        v->keyframe_came = true;
    }
    if (!complete) v->wants_keyframe = true;
    v->frame_open = false;
    if (v->sink.frame) v->sink.frame(v->sink.user, complete, v->frame_number, v->frame_timestamp, v->frame_first_ms, v->frame_last_ms);
}

static void consume(xs_video *v, const xs_video_slot *s, const uint8_t *payload) {
    if (s->empty) return; // padding only: it follows a frame, it is not part of one
    if (v->frame_open && s->timestamp != v->frame_timestamp) close_frame(v, false); // its marker never came
    if (!v->frame_open) {
        // Whole frames can be gone with the packets in between: their time says how many
        int32_t ticks = (int32_t)(s->timestamp - v->frame_timestamp);
        v->frame_number++;
        if (v->gap && v->frame_number > 1 && ticks > XS_VIDEO_FRAME_TICKS && ticks < 90000 * 60) {
            v->frame_number += (uint32_t)(ticks + XS_VIDEO_FRAME_TICKS / 2) / XS_VIDEO_FRAME_TICKS - 1;
        }
        v->frame_first_ms = s->arrived_ms;
        v->frame_open = true;
        v->frame_timestamp = s->timestamp;
        v->frame_begun = false;
        v->frame_damaged = false;
        v->frame_idr = false;
    }
    // Which frame the lost packets belonged to is not known: the one they may have started counts as damaged too
    if (v->gap && !v->fresh_start) v->frame_damaged = true;
    v->gap = v->fresh_start = false;
    v->frame_idr |= s->idr;
    if (v->frame_last_ms < s->arrived_ms) v->frame_last_ms = s->arrived_ms;
    if (v->sink.payload) v->sink.payload(v->sink.user, payload, s->size, !v->frame_begun);
    v->frame_begun = true;
    if (s->marker) close_frame(v, !v->frame_damaged);
}

static void lose(xs_video *v, uint32_t count) {
    v->totals.packets_lost += count;
    v->gap = true;
    v->frame_damaged = true;
    v->wants_keyframe = true;
}

// Consumes everything up to [end] at once; what has not arrived is lost
static void flush(xs_video *v, uint32_t end) {
    for (; v->next != end; v->next++) {
        xs_video_slot *s = slot(v, v->next);
        const bool arrived = s->state == SLOT_ARRIVED;
        if (arrived) consume(v, s, payload_of(v, v->next)); else lose(v, 1);
        s->state = arrived ? SLOT_FREE : SLOT_LOST;
    }
}

void xs_video_restart(xs_video *v) {
    if (!v->started) return;
    flush(v, v->highest + 1);
    if (v->frame_open) close_frame(v, false);
    v->started = false;
    v->gap = false;
    v->has_idr = false; // its number is one of the old sequence
    v->wants_keyframe = true;
}

// Whether a whole keyframe waits behind the missing packet; [start] is its first one. Only the newest is looked at
static bool find_keyframe(xs_video *v, uint32_t *start) {
    if (!v->has_idr || (int32_t)(v->idr_at - v->next) <= 0) return false;
    const uint32_t timestamp = slot(v, v->idr_at)->timestamp;
    uint32_t first = v->idr_at;
    for (;; first--) { // the packet that is missing at [next] ends this
        const xs_video_slot *before = slot(v, first - 1);
        if (before->state == SLOT_ARRIVED && !before->empty && before->timestamp == timestamp) continue;
        if (before->state != SLOT_ARRIVED && !slot(v, first)->parameters) return false;
        break;
    }
    for (uint32_t at = v->idr_at; (int32_t)(v->highest - at) >= 0; at++) {
        const xs_video_slot *s = slot(v, at);
        if (s->state != SLOT_ARRIVED || s->timestamp != timestamp) return false;
        if (s->marker) { *start = first; return true; }
    }
    return false;
}

static void drain(xs_video *v, int64_t now_ms) {
    v->overdue = false;
    while (v->started && (int32_t)(v->highest - v->next) >= 0) {
        xs_video_slot *s = slot(v, v->next);
        const bool arrived = s->state == SLOT_ARRIVED;
        if (arrived) consume(v, s, payload_of(v, v->next));
        else {
            const int64_t missing_ms = now_ms - s->missing_since_ms;
            v->overdue = missing_ms >= v->patience_ms;
            uint32_t keyframe;
            if ((v->overdue || v->wants_keyframe) && find_keyframe(v, &keyframe)) {
                flush(v, keyframe);
                v->fresh_start = true;
                v->overdue = false;
                continue;
            }
            if (missing_ms < XS_VIDEO_HOLD_MS) return;
            v->overdue = false;
            lose(v, 1);
        }
        s->state = arrived ? SLOT_FREE : SLOT_LOST;
        v->next++;
    }
}

void xs_video_tick(xs_video *v, int64_t now_ms) { drain(v, now_ms); }

void xs_video_packet(xs_video *v, const xs_rtp_packet *packet, size_t wire_size, int64_t now_ms) {
    v->totals.bytes += wire_size;
    if (packet->payload_size > XS_VIDEO_PAYLOAD) return;
    uint32_t sequence;
    if (!v->started) {
        v->started = true;
        sequence = 0x10000u | packet->sequence;
        v->next = sequence;
        v->highest = sequence;
    } else {
        int16_t ahead = (int16_t)(packet->sequence - (uint16_t)v->highest);
        sequence = v->highest + (uint32_t)(int32_t)ahead;
        if (ahead > 0) {
            if (sequence - v->next >= XS_VIDEO_WINDOW) {
                // More is missing than the window holds: what arrived in it is counted, the rest is lost
                flush(v, v->highest + 1);
                if (sequence != v->next) lose(v, sequence - v->next);
                v->next = sequence;
            } else {
                for (uint32_t missing = v->highest + 1; missing != sequence; missing++) {
                    if (v->keyframe_at_gap) v->wants_keyframe = true;
                    *slot(v, missing) = (xs_video_slot){.state = SLOT_MISSING, .missing_since_ms = now_ms, .nacked_ms = INT64_MIN};
                }
            }
            v->highest = sequence;
        } else if ((int32_t)(sequence - v->next) < 0) {
            // The slot is its own as long as nothing a whole window ahead has come
            if (v->next - sequence > XS_VIDEO_WINDOW && ++v->far_behind >= XS_VIDEO_FAR_BEHIND) {
                // More than half of all numbers went by unseen: this is not the past, it is the sequence as it is now
                xs_video_restart(v);
                v->far_behind = 0;
                v->gap = true; // the first picture may have begun before
                v->totals.bytes -= wire_size;
                xs_video_packet(v, packet, wire_size, now_ms);
                return;
            }
            xs_video_slot *s = slot(v, sequence);
            if (v->highest - sequence < XS_VIDEO_WINDOW && s->state == SLOT_LOST) {
                v->totals.packets_late++;
                s->state = SLOT_FREE;
            } else {
                v->totals.packets_twice++;
            }
            return;
        } else if (slot(v, sequence)->state == SLOT_ARRIVED) {
            v->totals.packets_twice++;
            return;
        } else {
            v->totals.packets_recovered++;
            if (now_ms - slot(v, sequence)->missing_since_ms >= v->patience_ms) v->totals.packets_slow++;
        }
    }
    v->far_behind = 0;
    v->totals.packets++;
    bool idr = inspect(v, packet->payload, packet->payload_size);
    if (idr && (!v->has_idr || (int32_t)(sequence - v->idr_at) > 0)) {
        v->has_idr = true;
        v->idr_at = sequence;
    }
    *slot(v, sequence) = (xs_video_slot){.state = SLOT_ARRIVED, .timestamp = packet->timestamp, .marker = packet->marker,
                                         .empty = packet->payload_size == 0, .idr = idr,
                                         .parameters = starts_picture(packet->payload, packet->payload_size), .size = (uint16_t)packet->payload_size, .arrived_ms = now_ms};
    if (v->sink.payloads) memcpy(payload_of(v, sequence), packet->payload, packet->payload_size);
    drain(v, now_ms);
}

size_t xs_video_nacks(xs_video *v, uint16_t *out, size_t capacity, int64_t now_ms) {
    size_t count = 0;
    if (!v->started) return 0;
    for (uint32_t sequence = v->next; (int32_t)(v->highest - sequence) > 0 && count < capacity; sequence++) {
        xs_video_slot *s = slot(v, sequence);
        if (s->state != SLOT_MISSING) continue;
        // Past the patience less and less often: the answer is slow, or there is none
        const int64_t missing_ms = now_ms - s->missing_since_ms;
        const int64_t every = missing_ms > v->patience_ms && missing_ms / 2 > v->nack_every_ms ? missing_ms / 2 : v->nack_every_ms;
        if (s->nacked_ms != INT64_MIN && now_ms - s->nacked_ms < every) continue;
        s->nacked_ms = now_ms;
        if (s->nacks < 2) s->nacks++;
        out[count++] = (uint16_t)sequence;
    }
    return count;
}

bool xs_video_keyframe_due(xs_video *v, int64_t now_ms) {
    if (!v->wants_keyframe && !v->overdue) return false;
    if (now_ms - v->keyframe_asked_ms < (v->keyframe_came ? XS_VIDEO_KEYFRAME_AGAIN_MS : XS_VIDEO_KEYFRAME_EVERY_MS)) return false;
    v->keyframe_asked_ms = now_ms;
    v->keyframe_came = false;
    return true;
}

int32_t xs_video_repair_ms(const xs_video *v, uint16_t number, int64_t now_ms) {
    if (!v->started) return -1;
    const uint32_t sequence = v->highest + (uint32_t)(int32_t)(int16_t)(number - (uint16_t)v->highest);
    if ((int32_t)(sequence - v->next) < 0 || (int32_t)(v->highest - sequence) < 0) return -1;
    const xs_video_slot *s = &v->slots[sequence & (XS_VIDEO_WINDOW - 1)];
    return s->state == SLOT_MISSING && s->nacks == 1 ? (int32_t)(now_ms - s->nacked_ms) : -1;
}

// ---- Round trip ----

// The middle 32 bits of our clock as an NTP time: 16 bits of seconds, 16 of their fraction
static uint32_t middle_time(int64_t now_us) { return (uint32_t)(((uint64_t)now_us << 16) / 1000000); }

static void measured(xs_round_trip *t, xs_round_trip_source source, int64_t us, int64_t now_us) {
    const bool first = t->source != source || now_us - t->measured_us > XS_ROUND_TRIP_FRESH_US;
    const int64_t off = us > t->smoothed_us ? us - t->smoothed_us : t->smoothed_us - us;
    t->spread_us = first ? us / 8 : (3 * t->spread_us + off) / 4;
    t->smoothed_us = first ? us : (3 * t->smoothed_us + us) / 4;
    t->source = source;
    t->measured_us = now_us;
}

bool xs_round_trip_report(xs_round_trip *t, const uint8_t *packet, size_t size, int64_t now_us) {
    bool found = false;
    for (size_t at = 8; at + 4 <= size;) { // report blocks, each with its length in words less one
        const size_t end = at + 4 + 4 * (size_t)read16(packet + at + 2);
        if (end > size) break;
        if (packet[at] == 5) {
            for (size_t b = at + 4; b + 12 <= end; b += 12) {
                const uint32_t reference = read32(packet + b + 4), kept = read32(packet + b + 8);
                if (read32(packet + b) != XS_RTCP_SENDER_SSRC || reference == 0) continue;
                int32_t trip = (int32_t)(middle_time(now_us) - reference - kept);
                if (trip < 0) trip = 0; // the clocks' rates differ a little
                if (trip > 10 << 16) continue;
                measured(t, XS_ROUND_TRIP_REPORT, (int64_t)trip * 1000000 >> 16, now_us);
                found = true;
            }
        }
        at = end;
    }
    return found;
}

// Whether [source] measured a moment ago
static bool fresh(const xs_round_trip *t, xs_round_trip_source source, int64_t now_us) {
    return t->source == source && now_us - t->measured_us <= XS_ROUND_TRIP_FRESH_US;
}

void xs_round_trip_repair(xs_round_trip *t, int32_t repair_ms, int64_t now_us) {
    if (repair_ms < 0 || fresh(t, XS_ROUND_TRIP_REPORT, now_us) || fresh(t, XS_ROUND_TRIP_CHANNELS, now_us)) return;
    measured(t, XS_ROUND_TRIP_REPAIR, (int64_t)repair_ms * 1000, now_us);
}

void xs_round_trip_channels(xs_round_trip *t, int64_t rtt_us, int64_t now_us) {
    if (rtt_us < 0 || fresh(t, XS_ROUND_TRIP_REPORT, now_us)) return;
    measured(t, XS_ROUND_TRIP_CHANNELS, rtt_us, now_us);
}

int32_t xs_round_trip_ms(const xs_round_trip *t, int64_t now_us) {
    if (t->source == XS_ROUND_TRIP_NONE || now_us - t->measured_us > XS_ROUND_TRIP_FRESH_US) return -1;
    return (int32_t)((t->smoothed_us + 999) / 1000);
}

// ---- RTCP ----

static void rtcp_header(uint8_t *out, int count, int type, size_t size) {
    out[0] = (uint8_t)(0x80 | count);
    out[1] = (uint8_t)type;
    write16(out + 2, (uint16_t)(size / 4 - 1));
}

size_t xs_rtcp_receiver_report(uint8_t *out, size_t capacity, xs_source *sources, size_t count, int64_t now_ms) {
    if (count > 31) count = 31;
    size_t size = 8;
    if (capacity < 8 + 24 * count) return 0;
    int blocks = 0;
    for (size_t i = 0; i < count; i++) {
        xs_source *s = &sources[i];
        if (!s->started) continue;
        uint32_t expected = s->highest - s->base + 1;
        int64_t lost = (int64_t)expected - s->received;
        if (lost > 0x7FFFFF) lost = 0x7FFFFF;
        if (lost < -0x800000) lost = -0x800000;
        uint32_t expected_now = expected - s->reported_expected;
        int64_t lost_now = (int64_t)expected_now - (s->received - s->reported_received);
        uint32_t fraction = expected_now == 0 || lost_now <= 0 ? 0 : (uint32_t)(lost_now * 256 / expected_now);
        if (fraction > 255) fraction = 255;
        s->reported_expected = expected;
        s->reported_received = s->received;
        uint8_t *b = out + size;
        write32(b, s->ssrc);
        write32(b + 4, fraction << 24 | ((uint32_t)lost & 0xFFFFFF));
        write32(b + 8, s->highest - 0x10000u); // the first packet's cycle count is 0
        write32(b + 12, (uint32_t)s->jitter);
        write32(b + 16, s->last_sr);
        write32(b + 20, s->last_sr == 0 ? 0 : (uint32_t)((now_ms - s->last_sr_ms) * 65536 / 1000));
        size += 24;
        blocks++;
    }
    write32(out + 4, XS_RTCP_SENDER_SSRC);
    rtcp_header(out, blocks, 201, size);
    return size;
}

size_t xs_rtcp_reference_time(uint8_t *out, size_t capacity, int64_t now_us) {
    if (capacity < 20) return 0;
    write32(out + 4, XS_RTCP_SENDER_SSRC);
    write32(out + 8, 4u << 24 | 2); // receiver reference time, two words
    write32(out + 12, (uint32_t)(now_us / 1000000));
    write32(out + 16, (uint32_t)(((uint64_t)(now_us % 1000000) << 32) / 1000000));
    rtcp_header(out, 0, 207, 20);
    return 20;
}

size_t xs_rtcp_sdes(uint8_t *out, size_t capacity, const char *cname) {
    size_t length = strlen(cname);
    if (length > 255) return 0;
    size_t size = (8 + 2 + length + 1 + 3) & ~(size_t)3; // the item list ends with at least one zero byte
    if (capacity < size) return 0;
    memset(out, 0, size);
    write32(out + 4, XS_RTCP_SENDER_SSRC);
    out[8] = 1; // CNAME
    out[9] = (uint8_t)length;
    memcpy(out + 10, cname, length);
    rtcp_header(out, 1, 202, size);
    return size;
}

size_t xs_rtcp_remb(uint8_t *out, size_t capacity, uint32_t media_ssrc, uint64_t bits_per_second) {
    if (capacity < 24) return 0;
    uint32_t exponent = 0;
    while (bits_per_second > 0x3FFFF) { bits_per_second >>= 1; exponent++; }
    write32(out + 4, XS_RTCP_SENDER_SSRC);
    write32(out + 8, 0); // the media source is in the list below
    memcpy(out + 12, "REMB", 4);
    write32(out + 16, 1u << 24 | exponent << 18 | (uint32_t)bits_per_second);
    write32(out + 20, media_ssrc);
    rtcp_header(out, 15, 206, 24);
    return 24;
}

size_t xs_rtcp_nack(uint8_t *out, size_t capacity, uint32_t media_ssrc, const uint16_t *sequences, size_t count) {
    size_t size = 12;
    if (count == 0 || capacity < 16) return 0;
    for (size_t i = 0; i < count && size + 4 <= capacity;) {
        uint16_t first = sequences[i++], mask = 0;
        for (; i < count; i++) {
            uint16_t distance = (uint16_t)(sequences[i] - first);
            if (distance == 0 || distance > 16) break;
            mask |= (uint16_t)(1u << (distance - 1));
        }
        write16(out + size, first);
        write16(out + size + 2, mask);
        size += 4;
    }
    write32(out + 4, XS_RTCP_SENDER_SSRC);
    write32(out + 8, media_ssrc);
    rtcp_header(out, 1, 205, size);
    return size;
}

size_t xs_rtcp_pli(uint8_t *out, size_t capacity, uint32_t media_ssrc) {
    if (capacity < 12) return 0;
    write32(out + 4, XS_RTCP_SENDER_SSRC);
    write32(out + 8, media_ssrc);
    rtcp_header(out, 1, 206, 12);
    return 12;
}

size_t xs_rtcp_fir(uint8_t *out, size_t capacity, uint32_t media_ssrc, uint8_t request) {
    if (capacity < 20) return 0;
    write32(out + 4, XS_RTCP_SENDER_SSRC);
    write32(out + 8, 0);
    write32(out + 12, media_ssrc);
    write32(out + 16, (uint32_t)request << 24);
    rtcp_header(out, 4, 206, 20);
    return 20;
}
