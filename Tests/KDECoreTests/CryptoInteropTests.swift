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

        XCTAssertEqual(keys.channelTopic, "kdeonline-v1-69f350cc8c5abe4d27743166e01f834d")
        XCTAssertEqual(keys.encryptionKeyBytes.hexString, "17b70284d57d9b529ae720568206b4c704c59ab6e7d3b30c44217cf40de3e6dc")
        XCTAssertEqual(keys.authKeyBytes.hexString, "f416b305de59b596863af43ff19236f5970c394f0fab4bc6c7f17f7ddeb71344")
        XCTAssertEqual(keys.fingerprint, "630DCD29")
        XCTAssertEqual(keys.presenceKey(for: "device-a"), "92ba41481535711596c67a96")
        XCTAssertEqual(PairingCode.encode(secret), "KDE1-AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8")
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
