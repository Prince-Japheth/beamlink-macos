import Foundation
import BeamCore
import BeamRealtime
import XCTest

final class ChunkStreamTests: XCTestCase {
    func testOutOfOrderChunksAndVerification() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KDEChunkTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let payload = Data((0..<(300_000)).map { UInt8($0 % 251) })
        let srcURL = tmpDir.appendingPathComponent("sample.bin")
        try payload.write(to: srcURL)

        let keys = try KeyDerivation.derive(from: KeyDerivation.generateMasterSecret())
        let spec = try ChunkStreamSender.prepareFile(
            fileURL: srcURL,
            kind: .shareMedia,
            fileName: "sample.bin",
            mimeType: "application/octet-stream",
            putInClipboard: false
        )
        XCTAssertEqual(spec.totalChunks, 4)

        let receiver = ChunkStreamReceiver(stagingDirectory: tmpDir.appendingPathComponent("stage"))
        let destDir = tmpDir.appendingPathComponent("dest")
        _ = try await receiver.beginTransfer(
            TransferInitPayload(
                transferId: spec.transferId,
                kind: spec.kind,
                fileName: spec.fileName,
                mimeType: spec.mimeType,
                totalBytes: spec.totalBytes,
                totalChunks: spec.totalChunks,
                chunkSize: spec.chunkSize,
                sha256: spec.sha256,
                putInClipboard: false
            ),
            maxBytes: 10_000_000
        )

        // Deliver chunks out of order: 3, 1, 0, then request missing ACK, then 2
        let handle = try FileHandle(forReadingFrom: srcURL)
        defer { try? handle.close() }

        func readChunk(_ idx: Int) throws -> Data {
            try handle.seek(toOffset: UInt64(idx * spec.chunkSize))
            return try handle.read(upToCount: spec.chunkSize) ?? Data()
        }

        for idx in [3, 1, 0] {
            let sealed = try EnvelopeCipher.sealChunk(
                rawBytes: readChunk(idx),
                keys: keys,
                senderId: "android-1",
                transferId: spec.transferId,
                index: idx,
                total: spec.totalChunks
            )
            let raw = try EnvelopeCipher.openChunk(sealed, keys: keys)
            _ = try await receiver.appendChunk(
                transferId: spec.transferId,
                index: idx,
                total: spec.totalChunks,
                bytes: raw,
                destinationDirectory: destDir
            )
        }

        let completeCheck = try await receiver.handleCompleteSignal(transferId: spec.transferId, destinationDirectory: destDir)
        XCTAssertNil(completeCheck.completed)
        XCTAssertEqual(completeCheck.ack?.missingIndices, [2])

        let sealedLast = try EnvelopeCipher.sealChunk(
            rawBytes: readChunk(2),
            keys: keys,
            senderId: "android-1",
            transferId: spec.transferId,
            index: 2,
            total: spec.totalChunks
        )
        let rawLast = try EnvelopeCipher.openChunk(sealedLast, keys: keys)
        let finalResult = try await receiver.appendChunk(
            transferId: spec.transferId,
            index: 2,
            total: spec.totalChunks,
            bytes: rawLast,
            destinationDirectory: destDir
        )

        if case .completed(let completed, let ack) = finalResult {
            XCTAssertTrue(ack.missingIndices.isEmpty)
            let receivedData = try Data(contentsOf: completed.fileURL)
            XCTAssertEqual(receivedData, payload)
        } else {
            XCTFail("Expected completed transfer")
        }
    }
}

