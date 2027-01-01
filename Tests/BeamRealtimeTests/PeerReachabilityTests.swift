import XCTest
import BeamCore
@testable import BeamRealtime

final class PeerReachabilityTests: XCTestCase {
    private let secret = KeyDerivation.generateMasterSecret()

    private func startEngine() async -> SyncEngine {
        let engine = SyncEngine(deviceId: "test-mac", deviceName: "Test Mac")
        // Unroutable relay: only the simulated phone below can answer.
        let config = SupabaseConfig(supabaseUrl: "https://127.0.0.1:9", publishableKey: "test")
        await engine.start(config: config, masterSecret: secret)
        return engine
    }

    func testNoPhoneIsReportedOfflineImmediately() async {
        let engine = await startEngine()
        let began = Date()
        let reachable = await engine.checkPeerReachable()
        XCTAssertFalse(reachable)
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
        await engine.stop()
    }

    func testAnsweringPhoneIsReachableAndSilentPhoneIsNot() async throws {
        let engine = await startEngine()
        let phone = try FakePhone(port: await engine.lanPort, keys: KeyDerivation.derive(from: secret))
        try await Task.sleep(nanoseconds: 300_000_000)

        let answering = await engine.checkPeerReachable(maxAge: 0, timeout: 1)
        XCTAssertTrue(answering)

        // Socket stays open but nobody answers, like a phone that left the Wi-Fi.
        phone.isAnswering = false
        let silent = await engine.checkPeerReachable(maxAge: 0, timeout: 0.5)
        XCTAssertFalse(silent)
        try await Task.sleep(nanoseconds: 200_000_000)
        let lan = await engine.isLanAvailable
        XCTAssertFalse(lan, "A dead link must be dropped")

        phone.close()
        await engine.stop()
    }
}

/// Minimal LAN peer that answers every encrypted `hello`.
private final class FakePhone: @unchecked Sendable {
    private struct Frame: Codable { let e: String; let p: String }
    private let fd: Int32
    private let keys: DerivedKeys
    private let lock = NSLock()
    private var answering = true
    var isAnswering: Bool {
        get { lock.withLock { answering } }
        set { lock.withLock { answering = newValue } }
    }

    init(port: UInt16, keys: DerivedKeys) throws {
        self.keys = keys
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { throw POSIXError(.ECONNREFUSED) }
        Thread.detachNewThread { [self] in readLoop() }
    }

    func close() { shutdown(fd, SHUT_RDWR) }

    private func readLoop() {
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n <= 0 { return }
            pending.append(contentsOf: buffer[0..<n])
            while let nl = pending.firstIndex(of: 0x0A) {
                let line = pending.subdata(in: pending.startIndex..<nl)
                pending.removeSubrange(pending.startIndex...nl)
                if isAnswering { try? answer(line) }
            }
        }
    }

    private func answer(_ line: Data) throws {
        let frame = try JSONDecoder().decode(Frame.self, from: line)
        let envelope = try JSONDecoder().decode(EncryptedEnvelope.self, from: Data(frame.p.utf8))
        guard case .hello(let hello) = try ControlMessage.decode(
            from: EnvelopeCipher.openEnvelope(envelope, keys: keys)
        ), hello.replyExpected else { return }
        let reply = ControlMessage.hello(HelloPayload(deviceName: "Phone", platform: "android", replyExpected: false))
        let sealed = try EnvelopeCipher.sealEnvelope(plaintext: reply.encode(), keys: keys, senderId: "test-phone")
        let payload = String(decoding: try JSONEncoder().encode(sealed), as: UTF8.self)
        var out = try JSONEncoder().encode(Frame(e: ProtocolConstants.eventMessage, p: payload))
        out.append(0x0A)
        _ = out.withUnsafeBytes { send(fd, $0.baseAddress!, out.count, 0) }
    }
}
