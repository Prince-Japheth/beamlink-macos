import CryptoKit
import Foundation
import BeamCore

public struct OutgoingChunkSpec: Sendable {
    public let transferId: String
    public let fileURL: URL
    public let kind: TransferKind
    public let fileName: String
    public let mimeType: String
    public let totalBytes: Int64
    public let totalChunks: Int
    public let chunkSize: Int
    public let sha256: String
    public let putInClipboard: Bool
    public let deleteFileWhenFinished: Bool
}

public actor ChunkStreamSender {
    public typealias SendMessageHandler = @Sendable (ControlMessage) async throws -> Void
    public typealias SendChunkHandler = @Sendable (EncryptedChunkFrame) async throws -> Void
    public typealias ProgressHandler = @Sendable (String, Int64, Int64) -> Void

    private struct ActiveSend {
        let spec: OutgoingChunkSpec
        var cancelled = false
        var completed = false
        var retransmitRounds = 0
        var lastAckTime = Date()
        var pendingMissing: [Int] = []
    }

    private var active: [String: ActiveSend] = [:]

    public init() {}

    public static func prepareFile(
        fileURL: URL,
        kind: TransferKind,
        fileName: String? = nil,
        mimeType: String,
        putInClipboard: Bool,
        chunkSize: Int = ProtocolConstants.chunkSizeBytes,
        deleteFileWhenFinished: Bool = false,
        maxBytes: Int64 = 250 * 1_048_576
    ) throws -> OutgoingChunkSpec {
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let totalBytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard PathSanitizer.isAllowedTransferSize(totalBytes, maxBytes: maxBytes) else {
            throw NSError(
                domain: "ChunkStreamSender",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "File exceeds maximum allowed transfer size."]
            )
        }
        let sha256 = try computeSHA256Streaming(fileURL: fileURL)
        let totalChunks = totalBytes == 0 ? 0 : Int((totalBytes + Int64(chunkSize) - 1) / Int64(chunkSize))
        let safeName = PathSanitizer.sanitizeFileName(fileName ?? fileURL.lastPathComponent)
        return OutgoingChunkSpec(
            transferId: UUID().uuidString.lowercased(),
            fileURL: fileURL,
            kind: kind,
            fileName: safeName,
            mimeType: mimeType,
            totalBytes: totalBytes,
            totalChunks: totalChunks,
            chunkSize: chunkSize,
            sha256: sha256,
            putInClipboard: putInClipboard,
            deleteFileWhenFinished: deleteFileWhenFinished
        )
    }

    public func send(
        spec: OutgoingChunkSpec,
        keys: DerivedKeys,
        senderId: String,
        paceMs: UInt64 = ProtocolConstants.chunkPaceMilliseconds,
        sendMessage: SendMessageHandler,
        sendChunk: SendChunkHandler,
        onProgress: ProgressHandler
    ) async throws {
        active[spec.transferId] = ActiveSend(spec: spec)
        defer {
            active.removeValue(forKey: spec.transferId)
            if spec.deleteFileWhenFinished {
                try? FileManager.default.removeItem(at: spec.fileURL)
            }
        }

        let initMsg = TransferInitPayload(
            transferId: spec.transferId,
            kind: spec.kind,
            fileName: spec.fileName,
            mimeType: spec.mimeType,
            totalBytes: spec.totalBytes,
            totalChunks: spec.totalChunks,
            chunkSize: spec.chunkSize,
            sha256: spec.sha256,
            putInClipboard: spec.putInClipboard
        )
        try await sendMessage(.transferInit(initMsg))

        let handle = try FileHandle(forReadingFrom: spec.fileURL)
        defer { try? handle.close() }

        var sentBytes: Int64 = 0
        for index in 0..<spec.totalChunks {
            if isCancelled(spec.transferId) {
                throw CancellationError()
            }
            let chunkData = try readChunk(handle: handle, index: index, chunkSize: spec.chunkSize)
            let frame = try EnvelopeCipher.sealChunk(
                rawBytes: chunkData,
                keys: keys,
                senderId: senderId,
                transferId: spec.transferId,
                index: index,
                total: spec.totalChunks
            )
            try await sendChunk(frame)
            sentBytes += Int64(chunkData.count)
            onProgress(spec.transferId, min(sentBytes, spec.totalBytes), spec.totalBytes)
            if paceMs > 0 && index + 1 < spec.totalChunks {
                try await Task.sleep(nanoseconds: paceMs * 1_000_000)
            }
        }

        try await sendMessage(.transferComplete(
            TransferCompletePayload(transferId: spec.transferId, sha256: spec.sha256)
        ))

        // Wait briefly for any missing-chunk retransmission requests.
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            guard var state = active[spec.transferId] else { break }
            if state.cancelled { throw CancellationError() }
            if state.completed { break }
            if !state.pendingMissing.isEmpty && state.retransmitRounds < ProtocolConstants.maxRetransmitRounds {
                let missing = state.pendingMissing
                state.pendingMissing = []
                state.retransmitRounds += 1
                active[spec.transferId] = state
                for idx in missing where idx >= 0 && idx < spec.totalChunks {
                    let data = try readChunk(handle: handle, index: idx, chunkSize: spec.chunkSize)
                    let frame = try EnvelopeCipher.sealChunk(
                        rawBytes: data,
                        keys: keys,
                        senderId: senderId,
                        transferId: spec.transferId,
                        index: idx,
                        total: spec.totalChunks
                    )
                    try await sendChunk(frame)
                    if paceMs > 0 {
                        try await Task.sleep(nanoseconds: paceMs * 1_000_000)
                    }
                }
                try await sendMessage(.transferComplete(
                    TransferCompletePayload(transferId: spec.transferId, sha256: spec.sha256)
                ))
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        onProgress(spec.transferId, spec.totalBytes, spec.totalBytes)
    }

    public func handleAck(_ ack: TransferAckPayload) {
        guard var state = active[ack.transferId] else { return }
        state.lastAckTime = Date()
        if ack.missingIndices.isEmpty && ack.receivedCount >= state.spec.totalChunks {
            state.completed = true
        } else {
            state.pendingMissing = ack.missingIndices
        }
        active[ack.transferId] = state
    }

    public func handleCancel(_ cancel: TransferCancelPayload) {
        if var state = active[cancel.transferId] {
            state.cancelled = true
            active[cancel.transferId] = state
        }
    }

    public func cancelLocal(transferId: String) {
        if var state = active[transferId] {
            state.cancelled = true
            active[transferId] = state
        }
    }

    private func isCancelled(_ transferId: String) -> Bool {
        active[transferId]?.cancelled ?? true
    }

    private func readChunk(handle: FileHandle, index: Int, chunkSize: Int) throws -> Data {
        try handle.seek(toOffset: UInt64(index) * UInt64(chunkSize))
        return try handle.read(upToCount: chunkSize) ?? Data()
    }

    public static func computeSHA256Streaming(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 65_536), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().hexString
    }
}

