// xs_transport on libdatachannel. The library does ICE, DTLS, SRTP and SCTP; packets are taken before its tracks (setMediaHandler on
// the connection), because its tracks only get SSRCs the answer names, and a console's answer may leave them out.
#include "xs_transport.h"

#include "xs_h264.h"

#include <rtc/rtc.hpp>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#ifdef __ANDROID__
#include <sys/resource.h>
#include <unistd.h>
#endif

namespace {

using Lock = std::lock_guard<std::mutex>;

int64_t nowUs() {
    using namespace std::chrono;
    return duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count();
}

int64_t nowMs() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

struct ChannelKind { const char *label; const char *protocol; };
constexpr std::array<ChannelKind, 4> kChannels{{{"message", "messageV1"}, {"control", "controlV1"}, {"input", "1.0"}, {"chat", "chatV1"}}};

constexpr auto kTick = std::chrono::milliseconds(20);
constexpr size_t kMaxSources = 8;
constexpr size_t kMaxRtcp = 1100;
// How long the console may leave our reports unanswered, and how long pairs take to displace the association's older measurements
constexpr uint32_t kPairAfterSeconds = 5, kPairSettlesSeconds = 10;

// Above the interface's threads, as the app's decoder threads (THREAD_PRIORITY_URGENT_DISPLAY)
void raisePriority() {
#ifdef __ANDROID__
    setpriority(PRIO_PROCESS, id_t(gettid()), -8);
#endif
}

size_t copyText(const std::string &text, char *out, size_t capacity) {
    if (text.size() >= capacity) return 0;
    std::memcpy(out, text.c_str(), text.size() + 1);
    return text.size();
}

constexpr size_t kStartCode = 4; // before a parameter set in xs_h264

// Hands whole pictures to the decoder on a thread of its own, so that a slow decoder never holds up the network thread
class PictureQueue {
public:
    PictureQueue(const xs_media &media, void *user, size_t depth) : media(media), user(user), depth(depth), thread([this] { run(); }) {}

    ~PictureQueue() {
        {
            Lock lock(mutex);
            stopped = true;
        }
        wake.notify_all();
        thread.join();
        for (auto &entry : waiting) std::free(entry.data);
        for (auto &entry : free) std::free(entry.data);
    }

    // Takes the picture of [frame] and gives it another buffer. False when the decoder is behind: what waited is gone, a keyframe is needed
    bool offer(xs_h264 &frame, const xs_sps &format, uint32_t number, uint32_t timestamp, int64_t firstUs) {
        {
            Lock lock(mutex);
            // The decoder refused one that this may refer to; a keyframe is what it asked for
            if (frame.idr) refused = false;
            else if (refused) return false;
            // Behind is a decoder whose oldest picture has waited for more than [depth] pictures' time, not one that gets many at once: the
            // pictures behind a repaired packet all come together, and each has the time of those that came with it before it. A keyframe may set up the decoder first, which takes longer than that
            const bool behind = !inKeyframe && waiting.size() >= depth
                                && nowUs() - waiting.front().sinceUs > int64_t(depth + 1 + waiting.front().together) * kPictureUs;
            if (behind || waiting.size() >= kMostWaiting) {
                behindCount++;
                for (auto &entry : waiting) free.push_back(entry);
                waiting.clear();
                return false;
            }
            Entry entry{};
            if (!free.empty()) {
                entry = free.back();
                free.pop_back();
            }
            std::swap(entry.data, frame.picture);
            std::swap(entry.capacity, frame.capacity);
            entry.size = frame.size;
            entry.idr = frame.idr;
            if (frame.idr) {
                entry.sps = frame.sps;
                entry.pps = frame.pps;
            }
            entry.format = format;
            entry.number = number;
            entry.timestamp = timestamp;
            entry.firstUs = firstUs;
            entry.completeUs = nowUs();
            together = entry.completeUs - lastOfferUs < kTogetherUs ? together + 1 : 0;
            lastOfferUs = entry.completeUs;
            entry.sinceUs = entry.completeUs;
            if (waiting.size() < depth) catchingUp = false;
            entry.together = catchingUp ? std::max(together, uint32_t(waiting.size())) : together;
            waiting.push_back(entry);
            queueMost = std::max(queueMost, uint32_t(waiting.size()));
        }
        wake.notify_all();
        return true;
    }

    // Whether the decoder asked for a keyframe since the last call
    bool takeRefusal() { return refused.exchange(false); }

    // The times of the picture the decoder took last; false when there is none since the last call
    bool takeTimes(xs_picture_times &out) {
        Lock lock(mutex);
        if (!hasTimes) return false;
        out = times;
        hasTimes = false;
        return true;
    }

    // Fills [out]'s part of this second
    void second(xs_second &out) {
        Lock lock(mutex);
        out.pictures_total = count;
        out.behind_total = behindCount;
        out.refused_total = refusedCount;
        out.queue_most = queueMost;
        out.submit_most_ms = submitMost;
        queueMost = submitMost = 0;
    }

    void setDecodeTime(uint32_t ms) { decodeMs = ms; }

private:
    static constexpr size_t kMostWaiting = 90;
    static constexpr int64_t kPictureUs = 16667;
    static constexpr int64_t kTogetherUs = 2000;
    // More would make the service lower the picture's size
    static constexpr uint32_t kMostDecodeMs = 10;

    struct Entry {
        uint8_t *data;
        size_t capacity, size;
        bool idr;
        xs_parameter_set sps, pps;
        xs_sps format;
        uint32_t number, timestamp;
        int64_t firstUs, completeUs;
        int64_t sinceUs;   // when its wait for the decoder began
        uint32_t together; // how many came right before it
    };

    void run() {
        raisePriority();
        std::unique_lock<std::mutex> lock(mutex);
        while (true) {
            wake.wait(lock, [this] { return stopped || !waiting.empty(); });
            if (stopped) return;
            Entry entry = waiting.front();
            waiting.pop_front();
            inKeyframe = entry.idr;
            lock.unlock();
            const xs_picture picture = {entry.data, entry.size, entry.idr ? entry.sps.data : nullptr, entry.idr ? entry.pps.data : nullptr,
                                        entry.sps.size, entry.pps.size, entry.format, entry.idr, entry.number, entry.firstUs, entry.completeUs};
            const int64_t submitted = nowUs() / 1000;
            const bool taken = media.picture(user, &picture);
            const auto held = uint32_t(nowUs() / 1000 - submitted);
            lock.lock();
            if (!inKeyframe) submitMost = std::max(submitMost, held);
            else {
                // What gathered while the keyframe set the decoder up is no sign of a slow one: it counts as come together now, and so does
                // what comes until the decoder has caught up
                uint32_t before = 0;
                for (auto &late : waiting) { late.sinceUs = nowUs(); late.together = before++; }
                catchingUp = true;
            }
            inKeyframe = false;
            free.push_back(entry);
            if (taken) {
                count++;
                const uint32_t decoded = uint32_t(submitted) + std::min<uint32_t>(decodeMs, kMostDecodeMs);
                times = {entry.timestamp, uint32_t(entry.firstUs / 1000), uint32_t(submitted), decoded, decoded};
                hasTimes = true;
            } else {
                refused = true;
                refusedCount++;
                for (auto &late : waiting) free.push_back(late);
                waiting.clear();
            }
        }
    }

    const xs_media media;
    void *const user;
    const size_t depth;
    std::mutex mutex;
    std::condition_variable wake;
    std::deque<Entry> waiting;
    std::vector<Entry> free;
    bool stopped = false, inKeyframe = false, hasTimes = false;
    bool catchingUp = false; // with the pictures that waited for a keyframe
    xs_picture_times times{};
    std::atomic<bool> refused{false};
    uint64_t count = 0;
    uint32_t behindCount = 0, refusedCount = 0, queueMost = 0, submitMost = 0, together = 0;
    int64_t lastOfferUs = INT64_MIN / 2;
    std::atomic<uint32_t> decodeMs{0};
    std::thread thread;
};

// Counts the received media and answers it with RTCP. Every member is guarded by [mutex]; packets are built under it and sent outside.
class Receiver final : public rtc::MediaHandler {
public:
    Receiver(const xs_config &config, void *user) : user(user) {
        xs_video_init(&video);
        xs_h264_init(&frame);
        xs_rate_init(&rate, config.bits_per_second, config.automatic_bitrate, config.visible_loss_only);
        bitsAsked = config.bits_per_second;
        video.keyframe_at_gap = config.keyframe_at_gap;
        if (!config.media) return;
        media = *config.media;
        payloads.resize(size_t(XS_VIDEO_WINDOW) * XS_VIDEO_PAYLOAD);
        pictures = std::make_unique<PictureQueue>(media, user, config.video_queue ? config.video_queue : 2);
        video.sink = {
            [](void *self, const uint8_t *payload, size_t size, bool first) {
                auto r = static_cast<Receiver *>(self);
                if (first) xs_h264_begin(&r->frame);
                xs_h264_add(&r->frame, payload, size);
            },
            [](void *self, bool complete, uint32_t number, uint32_t timestamp, int64_t first, int64_t) {
                static_cast<Receiver *>(self)->picture(complete, number, timestamp, first);
            },
            this, payloads.data()};
    }

    ~Receiver() override {
        pictures.reset();
        xs_h264_free(&frame);
    }

    // No media call comes after this returned
    void stop() {
        std::unique_ptr<PictureQueue> last;
        Lock lock(mutex);
        stopped = true;
        video.sink = {};
        last = std::move(pictures);
    }

    bool takeTimes(xs_picture_times &out) {
        Lock lock(mutex);
        return pictures && pictures->takeTimes(out);
    }

    void setDecodeTime(uint32_t ms) {
        Lock lock(mutex);
        if (pictures) pictures->setDecodeTime(ms);
    }

    void channelsTook(std::chrono::milliseconds rtt) {
        Lock lock(mutex);
        xs_round_trip_channels(&trip, std::chrono::microseconds(rtt).count(), nowUs());
        fitRoundTrip();
    }

    void keepAwake() {
        rtc::binary packet(8);
        send(xs_rtcp_receiver_report(reinterpret_cast<uint8_t *>(packet.data()), packet.size(), nullptr, 0, nowMs()) ? packet : rtc::binary{});
    }

    void setAnswer(const rtc::Description &answer) {
        Lock lock(mutex);
        for (int i = 0; i < answer.mediaCount(); i++) {
            auto entry = answer.media(i);
            auto media = std::get_if<const rtc::Description::Media *>(&entry);
            if (!media) continue;
            const bool isVideo = (*media)->type() == "video";
            for (int type : (*media)->payloadTypes()) {
                if (!(*media)->hasPayloadType(type)) continue;
                auto map = (*media)->rtpMap(type);
                if (map->format == "rtx" || map->format == "RTX") {
                    for (const auto &format : map->fmtps) {
                        if (format.rfind("apt=", 0) == 0) retransmitted[uint8_t(type)] = uint8_t(std::atoi(format.c_str() + 4));
                    }
                } else if (isVideo) {
                    if (map->format == "H264") videoTypes.insert(uint8_t(type));
                } else {
                    audioTypes.insert(uint8_t(type));
                }
            }
        }
    }

    void setSender(std::shared_ptr<rtc::Track> newTrack) {
        Lock lock(mutex);
        track = std::move(newTrack);
    }

    void incoming(rtc::message_vector &messages, const rtc::message_callback &) override {
        const int64_t now = nowMs();
        rtc::binary answer;
        {
            Lock lock(mutex);
            for (const auto &message : messages) {
                auto data = reinterpret_cast<const uint8_t *>(message->data());
                if (message->type == rtc::Message::Control) rtcp(data, message->size(), now);
                else rtp(data, message->size(), now);
            }
            fitRoundTrip();
            answer = feedback(now);
        }
        messages.clear(); // nothing goes on to the tracks
        send(answer);
    }

    void tick() {
        const int64_t now = nowMs();
        rtc::binary answer;
        {
            Lock lock(mutex);
            xs_video_tick(&video, now);
            answer = feedback(now);
        }
        send(answer);
    }

    // The once-a-second report and bitrate request; fills [out] with what this second brought
    void second(xs_second &out) {
        const int64_t now = nowMs();
        rtc::binary packet(kMaxRtcp);
        {
            Lock lock(mutex);
            const xs_video_totals &totals = video.totals;
            const uint64_t slow = totals.packets_slow - lastTotals.packets_slow; // the picture stood still for them: visible, like lost ones
            bitsAsked = xs_rate_second(&rate, uint32_t(totals.packets - lastTotals.packets), uint32_t(totals.packets_lost - lastTotals.packets_lost + slow),
                                       uint32_t(totals.packets_recovered - lastTotals.packets_recovered - slow));
            const int32_t rtt = xs_round_trip_ms(&trip, nowUs());
            auto bytes = reinterpret_cast<uint8_t *>(packet.data());
            size_t size = xs_rtcp_receiver_report(bytes, packet.size(), sources.data(), sourceCount, now);
            size += xs_rtcp_sdes(bytes + size, packet.size() - size, "delos");
            if (videoSsrc != 0) size += xs_rtcp_remb(bytes + size, packet.size() - size, videoSsrc, bitsAsked);
            size += xs_rtcp_reference_time(bytes + size, packet.size() - size, nowUs());
            packet.resize(size);

            out = {};
            out.second = ++seconds;
            out.duration_ms = lastSecondMs == 0 ? 1000 : uint32_t(now - lastSecondMs);
            out.frames = uint32_t(totals.frames - lastTotals.frames);
            out.video_bytes = uint32_t(totals.bytes - lastTotals.bytes);
            out.packets_lost = uint32_t(totals.packets_lost - lastTotals.packets_lost);
            out.audio_packets = uint32_t(audioPackets - lastAudioPackets);
            out.audio_packets_total = audioPackets;
            out.unknown_packets_total = unknownPackets;
            out.keyframe_requests_total = keyframeRequests;
            out.nacks_total = nacks;
            out.video = totals;
            out.rtt_ms = rtt;
            out.rtt_source = rtt >= 0 ? trip.source : XS_ROUND_TRIP_NONE;
            out.bits_asked = bitsAsked;
            out.waits_total = waits;
            if (pictures) pictures->second(out);
            out.gap_most_ms = gapMost;
            gapMost = 0;
            lastTotals = totals;
            lastAudioPackets = audioPackets;
            lastSecondMs = now;
        }
        send(packet);
    }

private:
    void rtp(const uint8_t *data, size_t size, int64_t now) {
        xs_rtp_packet packet;
        if (!xs_rtp_parse(data, size, &packet)) return;
        const bool isVideo = videoTypes.count(packet.payload_type) != 0;
        const auto original = retransmitted.find(packet.payload_type);
        if (isVideo && packet.ssrc != videoSsrc) {
            if (videoSsrc != 0) {
                xs_video_restart(&video);
                missPictures(); // the new sender's first ones may refer to what never came
            }
            videoSsrc = packet.ssrc;
        }
        if (auto source = sourceOf(packet.ssrc, audioTypes.count(packet.payload_type) ? 48000 : 90000, now)) xs_source_packet(source, &packet, now);
        if (isVideo) {
            xs_video_packet(&video, &packet, size, now);
        } else if (original != retransmitted.end()) {
            if (videoSsrc != 0 && videoTypes.count(original->second) && xs_rtx_unwrap(&packet, original->second)) {
                xs_round_trip_repair(&trip, xs_video_repair_ms(&video, packet.sequence, now), nowUs());
                xs_video_packet(&video, &packet, size, now);
            }
        } else if (audioTypes.count(packet.payload_type)) {
            audioPackets++;
            if (media.audio && !stopped && packet.payload_size > 0) media.audio(user, packet.payload, packet.payload_size, packet.sequence);
        } else {
            unknownPackets++;
        }
    }

    // A frame ended, under [mutex]. After a lost one nothing goes to the decoder until the next whole keyframe
    void picture(bool complete, uint32_t number, uint32_t timestamp, int64_t firstMs) {
        const bool whole = complete && xs_h264_complete(&frame);
        const uint32_t ticks = timestamp - lastTimestamp;
        if (number > 1 && ticks < 90000 * 60) gapMost = std::max(gapMost, ticks / 90);
        lastTimestamp = timestamp;
        if (whole && frame.idr) waiting = false;
        // Of its own parameter set: a newer one may have come while this picture waited for a repaired packet
        xs_sps format = video.totals.sps;
        if (whole && frame.idr) xs_sps_parse(frame.sps.data + kStartCode, frame.sps.size - kStartCode, &format);
        if (!whole || waiting || !pictures->offer(frame, format, number, timestamp, firstMs * 1000)) missPictures();
    }

    void fitRoundTrip() {
        if (trip.measured_us == fittedUs) return;
        fittedUs = trip.measured_us;
        xs_video_round_trip(&video, (trip.smoothed_us + 999) / 1000, trip.spread_us / 1000);
    }

    void missPictures() {
        if (!waiting) waits++;
        waiting = true;
        video.wants_keyframe = true;
    }

    void rtcp(const uint8_t *data, size_t size, int64_t now) {
        while (size >= 8) { // a compound of packets, each with its length in 32-bit words less one
            const size_t length = 4 * (size_t(data[2] << 8 | data[3]) + 1);
            if (length > size) return;
            if (data[1] == 200 && length >= 28) {
                auto word = [&](size_t at) { return uint32_t(data[at]) << 24 | uint32_t(data[at + 1]) << 16 | uint32_t(data[at + 2]) << 8 | data[at + 3]; };
                for (size_t i = 0; i < sourceCount; i++) {
                    if (sources[i].ssrc == word(4)) xs_source_sender_report(&sources[i], word(8), word(12), now);
                }
            }
            if (data[1] == 207) xs_round_trip_report(&trip, data, length, nowUs());
            data += length;
            size -= length;
        }
    }

    xs_source *sourceOf(uint32_t ssrc, uint32_t clockRate, int64_t now) {
        for (size_t i = 0; i < sourceCount; i++) {
            if (sources[i].ssrc != ssrc) continue;
            heardMs[i] = now;
            return &sources[i];
        }
        // A full table lets the one go that was silent for longest
        const size_t at = sourceCount < sources.size() ? sourceCount++ : size_t(std::min_element(heardMs.begin(), heardMs.end()) - heardMs.begin());
        heardMs[at] = now;
        auto source = &sources[at];
        *source = {};
        source->ssrc = ssrc;
        source->clock_rate = clockRate;
        return source;
    }

    // Requests for missing packets and for a keyframe, when one is due
    rtc::binary feedback(int64_t now) {
        if (videoSsrc == 0) return {};
        if (pictures && pictures->takeRefusal()) missPictures();
        std::array<uint16_t, 128> missing;
        const size_t count = xs_video_nacks(&video, missing.data(), missing.size(), now);
        const bool keyframe = xs_video_keyframe_due(&video, now);
        if (count == 0 && !keyframe) return {};
        rtc::binary packet(kMaxRtcp);
        auto bytes = reinterpret_cast<uint8_t *>(packet.data());
        size_t size = xs_rtcp_receiver_report(bytes, packet.size(), nullptr, 0, now); // a compound starts with a report
        size += xs_rtcp_nack(bytes + size, packet.size() - size, videoSsrc, missing.data(), count);
        nacks += uint32_t(count);
        if (keyframe) {
            size += xs_rtcp_pli(bytes + size, packet.size() - size, videoSsrc);
            size += xs_rtcp_fir(bytes + size, packet.size() - size, videoSsrc, uint8_t(keyframeRequests));
            keyframeRequests++;
        }
        packet.resize(size);
        return packet;
    }

    void send(const rtc::binary &packet) {
        if (packet.empty()) return;
        std::shared_ptr<rtc::Track> sender;
        {
            Lock lock(mutex);
            sender = track;
        }
        try {
            if (sender && sender->isOpen()) sender->send(packet.data(), packet.size());
        } catch (const std::exception &) {
            // The connection is going down; its state event tells
        }
    }

    std::mutex mutex;
    void *const user;
    xs_media media{};
    bool stopped = false;
    xs_rate rate;
    uint32_t bitsAsked;
    std::vector<uint8_t> payloads;
    xs_h264 frame;
    std::unique_ptr<PictureQueue> pictures;
    bool waiting = true; // for a keyframe: at the start, and after a loss
    uint32_t waits = 0;
    std::shared_ptr<rtc::Track> track;
    std::set<uint8_t> videoTypes, audioTypes;
    std::map<uint8_t, uint8_t> retransmitted; // RTX payload type → the one it repeats
    xs_video video;
    uint32_t videoSsrc = 0;
    std::array<xs_source, kMaxSources> sources{};
    std::array<int64_t, kMaxSources> heardMs{};
    size_t sourceCount = 0;
    uint64_t audioPackets = 0, lastAudioPackets = 0, unknownPackets = 0;
    uint32_t keyframeRequests = 0, nacks = 0, seconds = 0;
    int64_t lastSecondMs = 0, fittedUs = 0;
    xs_video_totals lastTotals{};
    xs_round_trip trip{};
    uint32_t lastTimestamp = 0, gapMost = 0;
};

// Runs the input of xs_input.h on a thread of its own: at once after a change, otherwise when the next packet is due
class InputLoop {
public:
    using Send = std::function<bool(const uint8_t *, size_t)>;

    InputLoop(Send send, std::function<void()> revived) : send(std::move(send)), revived(std::move(revived)) { xs_input_init(&input); }
    ~InputLoop() { stop(); }

    void start() {
        Lock lock(mutex);
        if (!thread.joinable() && !stopped) thread = std::thread([this] { run(); });
    }

    // Not from the loop's own thread
    void stop() {
        {
            Lock lock(mutex);
            stopped = true;
        }
        wake.notify_all();
        if (thread.joinable()) thread.join();
    }

    void present(int index, bool value) {
        {
            Lock lock(mutex);
            xs_input_present(&input, index, value);
        }
        wake.notify_all();
    }

    void set(int index, const xs_pad &pad) {
        {
            Lock lock(mutex);
            xs_input_set(&input, index, &pad);
        }
        wake.notify_all();
    }

    void pair(bool on) {
        Lock lock(mutex);
        xs_input_pair(&input, on);
    }

    void shown(const xs_picture_times &times) {
        Lock lock(mutex);
        xs_input_shown(&input, &times); // goes out with one of the next heartbeats
    }

    xs_input_totals totals() {
        Lock lock(mutex);
        return input.totals;
    }

private:
    void run() {
        using namespace std::chrono;
        raisePriority();
        std::unique_lock<std::mutex> lock(mutex);
        while (!stopped) {
            const auto step = xs_input_run(&input, nowUs(), [](void *user, const uint8_t *data, size_t size) {
                return static_cast<InputLoop *>(user)->send(data, size);
            }, this);
            if (step.revived) {
                lock.unlock();
                revived();
                lock.lock();
                continue;
            }
            wake.wait_until(lock, steady_clock::time_point(duration_cast<steady_clock::duration>(microseconds(step.next_us))));
        }
    }

    const Send send;
    const std::function<void()> revived;
    std::mutex mutex;
    std::condition_variable wake;
    bool stopped = false;
    xs_input input;
    std::thread thread;
};

// Hands events to the owner one at a time, and none after [stop]
class Events {
public:
    Events(const xs_events &events, void *user) : events(events), user(user) {}

    template <typename Call> void with(Call call) {
        Lock lock(mutex);
        if (!stopped) call(events, user);
    }

    void stop() {
        Lock lock(mutex);
        stopped = true;
    }

private:
    std::mutex mutex;
    bool stopped = false;
    const xs_events events;
    void *const user;
};

} // namespace

struct xs_transport {
    std::shared_ptr<Events> events;
    std::shared_ptr<Receiver> receiver;
    std::shared_ptr<rtc::PeerConnection> peer;
    std::shared_ptr<rtc::Track> audio, video;
    std::map<std::string, std::shared_ptr<rtc::DataChannel>> channels;
    std::unique_ptr<InputLoop> input;
    std::atomic<uint32_t> rumbles{0};

    std::mutex timerMutex;
    std::condition_variable timerWake;
    bool timerStop = false;
    uint32_t pairedSeconds = 0;
    std::thread timer;

    // A console that does not answer our reports: its acknowledgements tell the round trip, once enough of them were for pairs
    void measurePath(const xs_second &second) {
        const bool answers = second.rtt_source == XS_ROUND_TRIP_REPORT;
        const bool pairs = !answers && second.second >= kPairAfterSeconds;
        pairedSeconds = pairs ? pairedSeconds + 1 : 0;
        input->pair(pairs);
        if (pairedSeconds <= kPairSettlesSeconds) return;
        if (auto rtt = peer->rtt()) receiver->channelsTook(*rtt);
    }

    void runTimer() {
        auto next = std::chrono::steady_clock::now() + std::chrono::seconds(1);
        std::unique_lock<std::mutex> lock(timerMutex);
        while (!timerWake.wait_for(lock, kTick, [this] { return timerStop; })) {
            lock.unlock();
            if (video->isOpen()) {
                receiver->tick();
                xs_picture_times times;
                if (receiver->takeTimes(times)) input->shown(times);
                if (const auto now = std::chrono::steady_clock::now(); now >= next) {
                    // A process that was frozen does not make up for the seconds it missed
                    next = (now - next > std::chrono::seconds(1) ? now : next) + std::chrono::seconds(1);
                    xs_second second;
                    receiver->second(second);
                    measurePath(second);
                    second.input = input->totals();
                    second.rumbles_total = rumbles;
                    events->with([&](const xs_events &e, void *user) { e.second(user, &second); });
                }
            } else {
                next = std::chrono::steady_clock::now() + std::chrono::seconds(1);
            }
            lock.lock();
        }
    }

    ~xs_transport() {
        events->stop();
        {
            Lock lock(timerMutex);
            timerStop = true;
        }
        timerWake.notify_all();
        if (timer.joinable()) timer.join();
        if (input) input->stop();
        if (receiver) {
            receiver->stop();
            receiver->setSender(nullptr);
        }
        for (auto &[label, channel] : channels) channel->resetCallbacks();
        if (video) video->resetCallbacks();
        if (peer) {
            peer->resetCallbacks();
            peer->close();
        }
    }
};

static void connectEvents(xs_transport &t) {
    using Peer = rtc::PeerConnection;
    auto events = t.events;
    auto state = [events](xs_state value) { events->with([&](const xs_events &e, void *user) { e.state(user, value); }); };

    t.peer->onIceStateChange([state](Peer::IceState ice) {
        if (ice == Peer::IceState::Checking) state(XS_CHECKING);
        else if (ice == Peer::IceState::Connected) state(XS_PATH_FOUND);
    });
    t.peer->onStateChange([state](Peer::State value) {
        switch (value) {
            case Peer::State::Connected: state(XS_CONNECTED); break;
            case Peer::State::Disconnected: state(XS_DISCONNECTED); break;
            case Peer::State::Failed: state(XS_FAILED); break;
            case Peer::State::Closed: state(XS_CLOSED); break;
            default: break;
        }
    });
    t.peer->onLocalCandidate([events](rtc::Candidate candidate) {
        const std::string text = candidate.candidate(), mid = candidate.mid();
        events->with([&](const xs_events &e, void *user) { e.local_candidate(user, text.c_str(), mid.c_str()); });
    });
    t.peer->onGatheringStateChange([events](Peer::GatheringState value) {
        if (value != Peer::GatheringState::Complete) return;
        events->with([](const xs_events &e, void *user) { e.local_candidate(user, nullptr, nullptr); });
    });
    t.video->onOpen([state] { state(XS_SECURED); });
    for (auto &[label, channel] : t.channels) {
        channel->onOpen([events, label = label] {
            events->with([&](const xs_events &e, void *user) { e.channel_open(user, label.c_str()); });
        });
        // Without it no button works any more, and nothing else would say so. What the others' end alone means is not known
        if (label == "input") channel->onClosed([state] { state(XS_DISCONNECTED); });
        channel->onMessage([&t, events, isInput = label == "input"](rtc::binary data) {
            xs_input_feedback feedback;
            if (!isInput || !xs_input_read(reinterpret_cast<const uint8_t *>(data.data()), data.size(), &feedback) || !feedback.has_rumble) return;
            t.rumbles++;
            events->with([&](const xs_events &e, void *user) { e.rumble(user, &feedback); });
        }, [events, label = label](std::string text) {
            events->with([&](const xs_events &e, void *user) { e.channel_text(user, label.c_str(), text.data(), text.size()); });
        });
    }
}

xs_transport *xs_create(const xs_config *config, const xs_events *events, void *user) try {
    auto t = std::make_unique<xs_transport>();
    t->events = std::make_shared<Events>(*events, user);
    t->receiver = std::make_shared<Receiver>(*config, user);

    rtc::Configuration settings; // no STUN or TURN server: host candidates only
    settings.disableAutoNegotiation = true;
    if (config->bind_address) settings.bindAddress = config->bind_address;
    t->peer = std::make_shared<rtc::PeerConnection>(settings);
    t->peer->setMediaHandler(t->receiver);
    t->audio = t->peer->addTrack(rtc::Description::Media(std::string(config->audio_section)));
    t->video = t->peer->addTrack(rtc::Description::Media(std::string(config->video_section)));
    t->receiver->setSender(t->video);
    for (const auto &kind : kChannels) {
        rtc::DataChannelInit init; // ordered and reliable; the stream ids follow from this order and the DTLS role
        init.protocol = kind.protocol;
        t->channels[kind.label] = t->peer->createDataChannel(kind.label, init);
    }
    t->input = std::make_unique<InputLoop>([channel = t->channels["input"]](const uint8_t *data, size_t size) {
        // What still waits in the library's queue would only make this state older
        try {
            if (!channel->isOpen() || channel->bufferedAmount() > 0) return false;
            channel->send(reinterpret_cast<const std::byte *>(data), size);
            return true;
        } catch (const std::exception &) {
            return false;
        }
    }, [events = t->events] { events->with([](const xs_events &e, void *user) { e.input_revived(user); }); });
    connectEvents(*t);
    t->timer = std::thread([raw = t.get()] { raw->runTimer(); });
    return t.release();
} catch (const std::exception &) {
    return nullptr;
}

int xs_offer(xs_transport *t, char *out, size_t capacity) try {
    t->peer->setLocalDescription(rtc::Description::Type::Offer);
    auto offer = t->peer->localDescription();
    if (!offer) return -1;
    const size_t size = copyText(std::string(*offer), out, capacity);
    return size == 0 ? -1 : int(size);
} catch (const std::exception &) {
    return -1;
}

bool xs_set_answer(xs_transport *t, const char *sdp) try {
    rtc::Description answer(sdp, rtc::Description::Type::Answer);
    t->receiver->setAnswer(answer);
    t->peer->setRemoteDescription(std::move(answer));
    return true;
} catch (const std::exception &) {
    return false;
}

bool xs_add_remote_candidate(xs_transport *t, const char *candidate, const char *mid) try {
    t->peer->addRemoteCandidate(rtc::Candidate(candidate, mid));
    return true;
} catch (const std::exception &) {
    return false;
}

bool xs_send(xs_transport *t, const char *label, const void *data, size_t size, bool text) try {
    const auto found = t->channels.find(label);
    if (found == t->channels.end() || !found->second->isOpen()) return false;
    auto bytes = static_cast<const std::byte *>(data);
    // False only says that the message waits in the library's queue
    if (text) found->second->send(std::string(static_cast<const char *>(data), size));
    else found->second->send(bytes, size);
    return true;
} catch (const std::exception &) {
    return false;
}

bool xs_start_input(xs_transport *t) {
    if (!t->channels["input"]->isOpen()) return false;
    t->input->start();
    return true;
}

void xs_set_controller_present(xs_transport *t, int index, bool present) { t->input->present(index, present); }

void xs_set_controller(xs_transport *t, int index, const xs_pad *pad) { t->input->set(index, *pad); }

void xs_set_decode_time(xs_transport *t, uint32_t ms) { t->receiver->setDecodeTime(ms); }

void xs_keep_awake(xs_transport *t) { t->receiver->keepAwake(); }

bool xs_selected_path(xs_transport *t, char *local, size_t localSize, char *remote, size_t remoteSize) try {
    rtc::Candidate ours, theirs;
    if (!t->peer->getSelectedCandidatePair(&ours, &theirs)) return false;
    return copyText(ours.candidate(), local, localSize) != 0 && copyText(theirs.candidate(), remote, remoteSize) != 0;
} catch (const std::exception &) {
    return false;
}

void xs_destroy(xs_transport *t) { delete t; }
