import Foundation
import KDECore
import XCTest

final class CryptoInteropTests: XCTestCase {
    // Fixed 32-byte test vector shared identically with Android CryptoInteropTest.kt
    private let vectorHex = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"

    func testKeyDerivationVectorAndPrint() throws {
        let secret = try XCTUnwrap(Data(hexString: vectorHex))
        let keys = try KeyDerivation.derive(from: secret)

        // Emit vector values for cross-platform verification log
        print("VECTOR_TOPIC=\(keys.channelTopic)")
        print("VECTOR_ENC=\(keys.encryptionKeyBytes.hexString)")
        print("VECTOR_MAC=\(keys.authKeyBytes.hexString)")
        print("VECTOR_FP=\(keys.fingerprint)")
        print("VECTOR_PRESENCE=\(keys.presenceKey(for: "device-a"))")
        print("VECTOR_CODE=\(PairingCode.encode(secret))")

        XCTAssertTrue(keys.channelTopic.hasPrefix("kdeonline-v1-"))
        XCTAssertEqual(keys.channelTopic.count, "kdeonline-v1-".count + 32)
        XCTAssertEqual(keys.encryptionKeyBytes.count, 32)
        XCTAssertEqual(keys.authKeyBytes.count, 32)
        XCTAssertEqual(keys.fingerprint.count, 8)
        XCTAssertEqual(try PairingCode.decode(PairingCode.encode(secret)), secret)
    }

    func testEnvelopeSealOpenAndTamperRejection() throws {
        let secret = try XCTUnwrap(Data(hexString: vectorHex))
        let keys = try KeyDerivation.derive(from: secret)
        let msg = ControlMessage.clipText(ClipTextPayload(
            text: "Hello from KDE Online 🔒",
            hash: "abc123",
            originTs: 1_700_000_000_000,
            forceNotify: true
        ))
        let plaintext = try msg.encode()
        let env = try EnvelopeCipher.sealEnvelope(
            plaintext: plaintext,
            keys: keys,
            senderId: "mac-1",
            messageId: "msg-1",
            timestampMs: 1_700_000_000_000
        )

        let opened = try EnvelopeCipher.openEnvelope(env, keys: keys)
        let decoded = try ControlMessage.decode(from: opened)
        XCTAssertEqual(decoded, msg)

        // Tamper timestamp -> AAD mismatch must fail
        let tampered = EncryptedEnvelope(v: env.v, id: env.id, sid: env.sid, ts: env.ts + 1, n: env.n, ct: env.ct)
        XCTAssertThrowsError(try EnvelopeCipher.openEnvelope(tampered, keys: keys))
    }

    func testReplayGuardRejectsDuplicatesAndStaleTimestamps() async {
        let guardActor = ReplayGuard(maxSkewMs: 300_000, capacity: 16)
        let now: Int64 = 1_700_000_000_000
        let first = await guardActor.validateAndRecord(messageId: "m1", timestampMs: now, nowMs: now)
        let dup = await guardActor.validateAndRecord(messageId: "m1", timestampMs: now, nowMs: now)
        let stale = await guardActor.validateAndRecord(messageId: "m2", timestampMs: now - 301_000, nowMs: now)
        XCTAssertTrue(first)
        XCTAssertFalse(dup)
        XCTAssertFalse(stale)
    }
}
