import Darwin
import Foundation

public enum LocalLanEvent: Sendable {
    case peerConnected(remoteId: String)
    case peerDisconnected(remoteId: String)
    case frame(event: String, payloadJSON: Data)
}

/// Zero-dependency E2EE-ready local LAN discovery (UDP broadcast) + direct TCP framing
/// transport so BeamLink flips seamlessly to local Wi-Fi/hotspot when internet is unavailable.
public final class LocalLanTransport: @unchecked Sendable {
    public static let discoveryPort: UInt16 = 47821
    public static let defaultTcpPort: UInt16 = 47822

    private struct Beacon: Codable {
        let v: Int
        let t: String
        let sid: String
        let port: UInt16
    }

    private struct WireFrame: Codable {
        let e: String
        let p: String
    }

    private let deviceId: String
    private let stateQueue = DispatchQueue(label: "com.beamlink.lan.state")
    private let ioQueue = DispatchQueue(label: "com.beamlink.lan.io", attributes: .concurrent)

    private var channelTopic: String?
    private var running = false
    private var udpSocket: Int32 = -1
    private var tcpServerSocket: Int32 = -1
    private var tcpPort: UInt16 = LocalLanTransport.defaultTcpPort
    private var activeClientSocket: Int32 = -1
    private var activeRemoteId: String?
    private var isDialing = false
    private var beaconWatch = BeaconWatch()
    private var beaconTimer: DispatchSourceTimer?

    private let continuation: AsyncStream<LocalLanEvent>.Continuation
    public let events: AsyncStream<LocalLanEvent>

    public init(deviceId: String) {
        self.deviceId = deviceId
        let (stream, cont) = AsyncStream.makeStream(of: LocalLanEvent.self)
        self.events = stream
        self.continuation = cont
    }

    public var isConnected: Bool {
        stateQueue.sync { activeClientSocket >= 0 }
    }

    /// True when the phone's broadcasts keep arriving but no connection to it works.
    func isPeerStuck(for duration: TimeInterval) -> Bool {
        stateQueue.sync { activeClientSocket < 0 && beaconWatch.isPeerStuck(for: duration) }
    }

    var listeningPort: UInt16 {
        stateQueue.sync { tcpPort }
    }

    /// Hangs up a link whose peer stopped answering (e.g. it left the Wi-Fi without
    /// closing the socket) so traffic can fall back to the relay. The read loop then
    /// closes the socket and reports the disconnect.
    func dropConnection() {
        stateQueue.sync {
            if activeClientSocket >= 0 { shutdown(activeClientSocket, SHUT_RDWR) }
        }
    }

    public func start(channelTopic: String) {
        stateQueue.sync {
            if running && self.channelTopic == channelTopic { return }
            stopLocked()
            self.channelTopic = channelTopic
            self.running = true
            startTcpServerLocked()
            startUdpDiscoveryLocked()
            startBeaconTimerLocked()
        }
    }

    public func stop() {
        stateQueue.sync { stopLocked() }
    }

    public func send(event: String, payloadJSON: Data) -> Bool {
        guard let payloadString = String(data: payloadJSON, encoding: .utf8) else { return false }
        let frame = WireFrame(e: event, p: payloadString)
        guard var encoded = try? JSONEncoder().encode(frame) else { return false }
        encoded.append(0x0A) // '\n' delimiter

        let fd: Int32 = stateQueue.sync { activeClientSocket }
        guard fd >= 0 else { return false }

        let sentAll = encoded.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var totalSent = 0
            while totalSent < encoded.count {
                let n = Darwin.send(fd, base.advanced(by: totalSent), encoded.count - totalSent, 0)
                if n <= 0 { return false }
                totalSent += n
            }
            return true
        }
        if !sentAll {
            closeClient(matching: fd)
        }
        return sentAll
    }

    private func stopLocked() {
        running = false
        beaconTimer?.cancel()
        beaconTimer = nil
        if udpSocket >= 0 {
            Darwin.close(udpSocket)
            udpSocket = -1
        }
        if tcpServerSocket >= 0 {
            Darwin.close(tcpServerSocket)
            tcpServerSocket = -1
        }
        if activeClientSocket >= 0 {
            let oldId = activeRemoteId
            Darwin.close(activeClientSocket)
            activeClientSocket = -1
            activeRemoteId = nil
            if let oldId {
                continuation.yield(.peerDisconnected(remoteId: oldId))
            }
        }
        isDialing = false
    }

    private func startTcpServerLocked() {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var bound = bindTcp(fd: fd, port: Self.defaultTcpPort)
        if bound {
            tcpPort = Self.defaultTcpPort
        } else {
            bound = bindTcp(fd: fd, port: 0)
            if bound {
                var sin = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                if withUnsafeMutablePointer(to: &sin, {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.getsockname(fd, $0, &len)
                    }
                }) == 0 {
                    tcpPort = UInt16(bigEndian: sin.sin_port)
                }
            }
        }
        guard bound, Darwin.listen(fd, 4) == 0 else {
            Darwin.close(fd)
            return
        }
        tcpServerSocket = fd

        ioQueue.async { [weak self] in
            self?.acceptLoop(serverFd: fd)
        }
    }

    private func bindTcp(fd: Int32, port: UInt16) -> Bool {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        } == 0
    }

    private func acceptLoop(serverFd: Int32) {
        while true {
            var addr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFd = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(serverFd, $0, &len)
                }
            }
            if clientFd < 0 {
                let stillRunning = stateQueue.sync { running && tcpServerSocket == serverFd }
                if !stillRunning { break }
                continue
            }
            configureTcpSocket(clientFd)
            attachClient(fd: clientFd, remoteId: "lan-peer")
        }
    }

    private func startUdpDiscoveryLocked() {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.discoveryPort.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard ok == 0 else {
            Darwin.close(fd)
            return
        }
        udpSocket = fd

        ioQueue.async { [weak self] in
            self?.udpReceiveLoop(fd: fd)
        }
    }

    private func startBeaconTimerLocked() {
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + 0.15, repeating: .milliseconds(1500))
        timer.setEventHandler { [weak self] in
            self?.sendBeacon()
        }
        beaconTimer = timer
        timer.resume()
    }

    private func sendBeacon() {
        let snapshot: (Int32, String, UInt16)? = stateQueue.sync {
            guard running, udpSocket >= 0, let topic = channelTopic else { return nil }
            return (udpSocket, topic, tcpPort)
        }
        guard let (fd, topic, port) = snapshot else { return }
        let beacon = Beacon(v: 1, t: topic, sid: deviceId, port: port)
        guard let data = try? JSONEncoder().encode(beacon) else { return }

        var targets = broadcastAddresses()
        targets.insert(in_addr(s_addr: INADDR_BROADCAST))
        for ip in targets {
            var dest = sockaddr_in()
            dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            dest.sin_family = sa_family_t(AF_INET)
            dest.sin_port = Self.discoveryPort.bigEndian
            dest.sin_addr = ip
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                _ = withUnsafePointer(to: &dest) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.sendto(fd, base, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }

    private func udpReceiveLoop(fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            var sender = sockaddr_in()
            var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.recvfrom(fd, &buffer, buffer.count, 0, $0, &senderLen)
                }
            }
            if count <= 0 {
                let stillRunning = stateQueue.sync { running && udpSocket == fd }
                if !stillRunning { break }
                continue
            }
            let data = Data(buffer[0..<count])
            guard let beacon = try? JSONDecoder().decode(Beacon.self, from: data),
                  beacon.v == 1,
                  beacon.sid != deviceId,
                  beacon.port > 0 else {
                continue
            }
            let shouldDial: Bool = stateQueue.sync {
                guard running, beacon.t == channelTopic else { return false }
                beaconWatch.heardBeacon(linked: activeClientSocket >= 0)
                // Deterministic tie-breaker so only one side dials (prevents simultaneous connect/clobber race).
                guard deviceId < beacon.sid else { return false }
                if activeClientSocket >= 0 || isDialing { return false }
                isDialing = true
                return true
            }
            if shouldDial {
                let targetAddr = sender.sin_addr
                let targetPort = beacon.port
                let remoteId = beacon.sid
                ioQueue.async { [weak self] in
                    self?.dialPeer(addr: targetAddr, port: targetPort, remoteId: remoteId)
                }
            }
        }
    }

    private func dialPeer(addr: in_addr, port: UInt16, remoteId: String) {
        defer { stateQueue.sync { isDialing = false } }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        configureTcpSocket(fd)

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = port.bigEndian
        dest.sin_addr = addr

        let res = withUnsafePointer(to: &dest) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard res == 0 else {
            Darwin.close(fd)
            return
        }
        attachClient(fd: fd, remoteId: remoteId)
    }

    private func attachClient(fd: Int32, remoteId: String) {
        stateQueue.sync {
            guard running else {
                Darwin.close(fd)
                return
            }
            if activeClientSocket >= 0 {
                Darwin.close(activeClientSocket)
            }
            activeClientSocket = fd
            activeRemoteId = remoteId
            beaconWatch.linkEstablished()
        }
        continuation.yield(.peerConnected(remoteId: remoteId))
        ioQueue.async { [weak self] in
            self?.readLoop(fd: fd, remoteId: remoteId)
        }
    }

    private func readLoop(fd: Int32, remoteId: String) {
        var buffer = [UInt8](repeating: 0, count: 65536)
        var pending = Data()
        while true {
            let n = Darwin.recv(fd, &buffer, buffer.count, 0)
            if n <= 0 { break }
            pending.append(contentsOf: buffer[0..<n])
            while let nl = pending.firstIndex(of: 0x0A) {
                let line = pending.subdata(in: pending.startIndex..<nl)
                pending.removeSubrange(pending.startIndex...nl)
                guard !line.isEmpty,
                      let frame = try? JSONDecoder().decode(WireFrame.self, from: line),
                      let payloadData = frame.p.data(using: .utf8) else {
                    continue
                }
                continuation.yield(.frame(event: frame.e, payloadJSON: payloadData))
            }
            // Guard against unbounded memory growth if a malformed peer omits newlines
            if pending.count > 2_000_000 {
                break
            }
        }
        closeClient(matching: fd)
    }

    private func closeClient(matching fd: Int32) {
        let disconnectedId: String? = stateQueue.sync {
            guard activeClientSocket == fd else { return nil }
            let id = activeRemoteId
            Darwin.close(fd)
            activeClientSocket = -1
            activeRemoteId = nil
            return id
        }
        if let disconnectedId {
            continuation.yield(.peerDisconnected(remoteId: disconnectedId))
        }
    }

    private func configureTcpSocket(_ fd: Int32) {
        var one: Int32 = 1
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    private func broadcastAddresses() -> Set<in_addr> {
        var result = Set<in_addr>()
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard Darwin.getifaddrs(&ifaddrPtr) == 0, let head = ifaddrPtr else { return result }
        defer { Darwin.freeifaddrs(head) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = head
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            let flags = Int32(cur.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0, (flags & IFF_BROADCAST) != 0 else { continue }
            guard let bcast = cur.pointee.ifa_dstaddr, bcast.pointee.sa_family == UInt8(AF_INET) else { continue }
            let sin = bcast.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            result.insert(sin.sin_addr)
        }
        return result
    }
}

extension in_addr: @retroactive Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(s_addr) }
    public static func == (lhs: in_addr, rhs: in_addr) -> Bool { lhs.s_addr == rhs.s_addr }
}

