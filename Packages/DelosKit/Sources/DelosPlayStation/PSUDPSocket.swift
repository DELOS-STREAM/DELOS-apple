import Darwin
import DelosCore
import Foundation

/// Android's connected Takion socket and 400 KiB receive buffer. The reader never runs protocol or listener work.
/// The lock protects descriptor lifetime, the waiting datagrams and diagnostics; protocol state remains on the stream queue.
///
/// Datagrams wait for the stream queue in two lanes: control and audio (Takion types 0 and 3, acks, messages, sound and
/// haptics) before video (type 2), each lane in arrival order. Every handoff block takes the most urgent datagram waiting,
/// so a backlog of video never holds back the sound or an ack (Android's receive thread hands its sound to the audio
/// thread, `PsConnection.AudioSource`). The stream queue still runs one datagram per block, between its timers and input.
final class PSUDPSocket: @unchecked Sendable {
    static let requestedReceiveBuffer: Int32 = 0x19000 * 4
    struct Statistics {
        let received: UInt64
        let pending: Int
        let peakPending: Int
        let maxProcessingNs: UInt64
        /// The longest a datagram waited in the stream queue between the reader and its processing: the app's delay, which
        /// a network figure must not include.
        let maxWaitNs: UInt64
        /// The same for control and audio datagrams alone: what the sound and the acks waited.
        let maxPriorityWaitNs: UInt64
        /// The longest silence between two datagrams, and every silence over ``longGapNs`` (when it ended, how long),
        /// at most ``gapCapacity`` per interval: a stall of the radio or the network shows here, not in processing.
        let maxGapNs: UInt64
        let longGaps: [(endedNs: UInt64, gapNs: UInt64)]
        let longGapCount: Int
        /// Datagrams sent to the console (controller state, feedback, acknowledgements).
        let sent: UInt64
    }

    let receiveBuffer: Int32
    private let lock = NSLock()
    private var fd: Int32
    private var stopped = false
    private var started = false
    private var received: UInt64 = 0
    private var pending = 0
    private var peakPending = 0
    private var maxProcessingNs: UInt64 = 0
    private var maxWaitNs: UInt64 = 0
    private var maxPriorityWaitNs: UInt64 = 0
    private var priority = DatagramLane()
    private var video = DatagramLane()
    static let longGapNs: UInt64 = 20_000_000
    static let gapCapacity = 48
    private var lastReceivedNs: UInt64 = 0
    private var maxGapNs: UInt64 = 0
    private var longGaps: [(endedNs: UInt64, gapNs: UInt64)] = []
    private var longGapCount = 0
    private var sent: UInt64 = 0
    /// Whether the socket carries the interactive-video service type (`SO_NET_SERVICE_TYPE`).
    private(set) var serviceTypeSet = false

    init(host: String, port: UInt16 = 9296, dontFragment: Bool = false) throws {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP
        var addresses: UnsafeMutablePointer<addrinfo>?
        let result = getaddrinfo(host, String(port), &hints, &addresses)
        guard result == 0, let addresses else { throw PSStreamError("UDP address lookup failed: \(result)") }
        defer { freeaddrinfo(addresses) }
        var current: UnsafeMutablePointer<addrinfo>? = addresses
        var connected: Int32 = -1
        var effective: Int32 = 0
        while let address = current {
            let info = address.pointee
            let descriptor = Darwin.socket(info.ai_family, SOCK_DGRAM, IPPROTO_UDP)
            if descriptor >= 0 {
                var size = Self.requestedReceiveBuffer
                var length = socklen_t(MemoryLayout<Int32>.size)
                let configured = setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &size, length) == 0
                    && getsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &effective, &length) == 0
                var enabled: Int32 = 1
                let fragmentationConfigured = !dontFragment || (info.ai_family == AF_INET
                    && setsockopt(descriptor, IPPROTO_IP, IP_DONTFRAG, &enabled, length) == 0)
                // Interactive video, as moonlight-common-c marks the PC stream's video socket on Apple
                // (PlatformSockets.c setSocketQos): Wi-Fi then carries it as real-time traffic. Best effort if refused.
                var service = Int32(NET_SERVICE_TYPE_VI)
                serviceTypeSet = setsockopt(descriptor, SOL_SOCKET, SO_NET_SERVICE_TYPE, &service, length) == 0
                if configured, fragmentationConfigured,
                   Darwin.connect(descriptor, info.ai_addr, info.ai_addrlen) == 0 {
                    connected = descriptor
                    break
                }
                Darwin.close(descriptor)
            }
            current = info.ai_next
        }
        guard connected >= 0 else { throw PSStreamError("UDP socket setup failed: \(errno)") }
        fd = connected
        receiveBuffer = effective
    }

    /// Internet play (Remote/): the punched data socket [descriptor], already connected to the console, instead of a new one
    /// to UDP 9296 (PsStream's `connected` of DELOS for Android). This socket closes it when it stops.
    init(connected descriptor: Int32, dontFragment: Bool = false) {
        var size = Self.requestedReceiveBuffer
        var effective: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        _ = setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &size, length)
        _ = getsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &effective, &length)
        // Blocking again: Senkusha may have used it without blocking
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) & ~O_NONBLOCK)
        // Senkusha turned don't-fragment on for its probes: the stream's own choice from now on
        var fragment: Int32 = dontFragment ? 1 : 0
        _ = setsockopt(descriptor, IPPROTO_IP, IP_DONTFRAG, &fragment, length)
        var service = Int32(NET_SERVICE_TYPE_VI)
        serviceTypeSet = setsockopt(descriptor, SOL_SOCKET, SO_NET_SERVICE_TYPE, &service, length) == 0
        fd = descriptor
        receiveBuffer = effective
    }

    deinit { stop() }

    /// [receive] gets the only reference to each datagram, so the stream decrypts it in place without copying it again, and
    /// the time the reader took it from the socket (`DispatchTime` nanoseconds), before any wait in [queue]. Control and
    /// audio datagrams reach it ahead of video that is still waiting. An error does not end the reader, as Android's
    /// `PsStream.receiveLoop`: a connected socket reports an ICMP "unreachable" that an earlier datagram got, and a network that
    /// went away, here. Whether the console is still there is for the silence to tell (``PSStreamWatchdog``).
    func start(on queue: DispatchQueue, receivedAt: @escaping @Sendable (UInt64) -> Void,
               receive: @escaping @Sendable (inout [UInt8], UInt64) -> Void) {
        let descriptor: Int32? = lock.withLock {
            guard !started, !stopped else { return nil }
            started = true
            return fd
        }
        guard let descriptor else { return }
        let thread = Thread { [self] in
            defer {
                lock.withLock {
                    Darwin.close(fd)
                    fd = -1
                    stopped = true
                }
            }
            var buffer = [UInt8](repeating: 0, count: 65_535)
            var toldError: Int32 = 0
            while !lock.withLock({ stopped }) {
                let count = buffer.withUnsafeMutableBytes { Darwin.recv(descriptor, $0.baseAddress, $0.count, 0) }
                let error = errno
                if lock.withLock({ stopped }) { break }
                if count < 0 {
                    if error == EINTR { continue }
                    if error != toldError { DiagLog.w("PlayStation", "UDP receive: error \(error)") }
                    toldError = error
                    // One that stays must not keep a core busy until the silence is noticed
                    usleep(10_000)
                    continue
                }
                toldError = 0
                // Zero-length UDP datagrams are legal but contain no Takion packet.
                guard count > 0 else { continue }
                let now = DispatchTime.now().uptimeNanoseconds
                let datagram = DatagramHandoff(Array(buffer.prefix(count)), arrivedNs: now)
                let isVideo = Self.isVideo(buffer[0])
                lock.withLock {
                    if isVideo { video.append(datagram) } else { priority.append(datagram) }
                    received += 1
                    pending += 1
                    peakPending = max(peakPending, pending)
                    if lastReceivedNs > 0, now > lastReceivedNs {
                        let gap = now - lastReceivedNs
                        maxGapNs = max(maxGapNs, gap)
                        if gap > Self.longGapNs {
                            longGapCount += 1
                            if longGaps.count < Self.gapCapacity { longGaps.append((now, gap)) }
                        }
                    }
                    lastReceivedNs = now
                }
                // One block per datagram, each taking the most urgent one waiting (not necessarily this one)
                queue.async { [self] in
                    let (taken, urgent, closed) = lock.withLock { () -> (DatagramHandoff?, Bool, Bool) in
                        if let datagram = priority.pop() { return (datagram, true, stopped) }
                        return (video.pop(), false, stopped)
                    }
                    guard let next = taken else { return }
                    // This block may take a priority packet newer than the block itself.
                    let begin = DispatchTime.now().uptimeNanoseconds
                    if !closed {
                        var bytes = next.take()
                        receive(&bytes, next.arrivedNs)
                    }
                    let end = DispatchTime.now().uptimeNanoseconds
                    let elapsed = max(end, begin) - begin
                    let waited = max(begin, next.arrivedNs) - next.arrivedNs
                    lock.withLock {
                        pending -= 1
                        maxProcessingNs = max(maxProcessingNs, elapsed)
                        maxWaitNs = max(maxWaitNs, waited)
                        if urgent { maxPriorityWaitNs = max(maxPriorityWaitNs, waited) }
                    }
                }
                receivedAt(now)
            }
        }
        thread.name = "delos.ps.udp.receive"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// A Takion video datagram (type 2); everything else goes ahead of waiting video.
    static func isVideo(_ firstByte: UInt8) -> Bool { firstByte & 0x0F == 2 }

    func send(_ bytes: [UInt8]) {
        lock.withLock {
            guard !stopped else { return }
            // Never let a full send buffer stall protocol processing or socket teardown.
            _ = bytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, MSG_DONTWAIT) }
            sent += 1
        }
    }

    func stop() {
        lock.withLock {
            guard !stopped else { return }
            stopped = true
            if started {
                // Wake recv; only the reader closes, preventing descriptor reuse while recv is in flight.
                _ = Darwin.shutdown(fd, SHUT_RDWR)
            } else {
                Darwin.close(fd)
                fd = -1
            }
        }
    }

    /// Interval counters, with current outstanding work retained across snapshots.
    func takeStatistics() -> Statistics {
        lock.withLock {
            let snapshot = Statistics(received: received, pending: pending, peakPending: peakPending,
                                      maxProcessingNs: maxProcessingNs, maxWaitNs: maxWaitNs,
                                      maxPriorityWaitNs: maxPriorityWaitNs, maxGapNs: maxGapNs,
                                      longGaps: longGaps, longGapCount: longGapCount, sent: sent)
            sent = 0
            received = 0
            peakPending = pending
            maxProcessingNs = 0
            maxWaitNs = 0
            maxPriorityWaitNs = 0
            maxGapNs = 0
            longGaps.removeAll(keepingCapacity: true)
            longGapCount = 0
            return snapshot
        }
    }
}

/// Moves a datagram from the receive thread to the stream queue as its only reference: a captured array would keep a
/// second reference, and the in-place decryption would then copy it.
private final class DatagramHandoff: @unchecked Sendable {
    /// When the reader took it from the socket (`DispatchTime` nanoseconds).
    let arrivedNs: UInt64
    // Written on the receive thread before the queue's block is submitted, taken once on the queue.
    private var bytes: [UInt8]

    init(_ bytes: [UInt8], arrivedNs: UInt64) {
        self.bytes = bytes
        self.arrivedNs = arrivedNs
    }

    func take() -> [UInt8] {
        var taken: [UInt8] = []
        swap(&taken, &bytes)
        return taken
    }
}

/// Datagrams waiting in arrival order; confined to the socket's lock.
private struct DatagramLane {
    private var items: [DatagramHandoff] = []
    private var head = 0

    mutating func append(_ datagram: DatagramHandoff) { items.append(datagram) }

    mutating func pop() -> DatagramHandoff? {
        guard head < items.count else { return nil }
        let next = items[head]
        head += 1
        if head == items.count {
            items.removeAll(keepingCapacity: true)
            head = 0
        } else if head >= 1024 {
            items.removeFirst(head)
            head = 0
        }
        return next
    }
}
