import CryptoKit
import Foundation
import BeamCore

public struct CompletedIncomingTransfer: Sendable {
    public let transferId: String
    public let kind: TransferKind
    public let fileName: String
    public let mimeType: String
    public let totalBytes: Int64
    public let fileURL: URL
    public let putInClipboard: Bool
}

public enum ChunkReceiveResult: Sendable {
    case progress(transferId: String, receivedBytes: Int64, totalBytes: Int64, shouldAck: TransferAckPayload?)
    case completed(CompletedIncomingTransfer, ack: TransferAckPayload)
    case ignored
}

public actor ChunkStreamReceiver {
    private struct IncomingSession {
        let meta: TransferInitPayload
        let tempURL: URL
        var handle: FileHandle?
        var receivedIndices: Set<Int> = []
        var receivedBytes: Int64 = 0
        var completeSignaled = false
        var lastActivity: Date = Date()
        var stallAckAttempts: Int = 0
    }

    private var sessions: [String: IncomingSession] = [:]
    private let stagingDirectory: URL

    public init(stagingDirectory: URL? = nil) {
        self.stagingDirectory = stagingDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("BeamLinkIncoming", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.stagingDirectory, withIntermediateDirectories: true)
    }

    public func beginTransfer(
        _ initPayload: TransferInitPayload,
        maxBytes: Int64
    ) throws -> TransferAckPayload? {
        guard PathSanitizer.isAllowedTransferSize(initPayload.totalBytes, maxBytes: maxBytes) else {
            throw NSError(
                domain: "ChunkStreamReceiver",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Incoming file exceeds size cap."]
            )
        }
        guard initPayload.totalChunks >= 0, initPayload.chunkSize > 0, initPayload.chunkSize <= 200_000 else {
            throw NSError(
                domain: "ChunkStreamReceiver",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Invalid chunk geometry."]
            )
        }

        try? FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let tempURL = stagingDirectory.appendingPathComponent("\(initPayload.transferId).part")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tempURL)
        sessions[initPayload.transferId] = IncomingSession(meta: initPayload, tempURL: tempURL, handle: handle)

        if initPayload.totalChunks == 0 {
            return nil
        }
        return nil
    }

    public func appendChunk(
        transferId: String,
        index: Int,
        total: Int,
        bytes: Data,
        destinationDirectory: URL
    ) throws -> ChunkReceiveResult {
        guard var session = sessions[transferId],
              index >= 0,
              index < session.meta.totalChunks,
              total == session.meta.totalChunks else {
            return .ignored
        }

        if !session.receivedIndices.contains(index) {
            let offset = UInt64(index) * UInt64(session.meta.chunkSize)
            try session.handle?.seek(toOffset: offset)
            try session.handle?.write(contentsOf: bytes)
            session.receivedIndices.insert(index)
            session.receivedBytes += Int64(bytes.count)
            session.lastActivity = Date()
            session.stallAckAttempts = 0
            sessions[transferId] = session
        }

        if session.receivedIndices.count == session.meta.totalChunks {
            let completed = try finalize(transferId: transferId, destinationDirectory: destinationDirectory)
            let ack = TransferAckPayload(transferId: transferId, receivedCount: session.meta.totalChunks, missingIndices: [])
            return .completed(completed, ack: ack)
        }

        let shouldAck: TransferAckPayload?
        if session.receivedIndices.count % ProtocolConstants.ackIntervalChunks == 0 {
            shouldAck = makeAck(session: session)
        } else {
            shouldAck = nil
        }
        return .progress(
            transferId: transferId,
            receivedBytes: min(session.receivedBytes, session.meta.totalBytes),
            totalBytes: session.meta.totalBytes,
            shouldAck: shouldAck
        )
    }

    public func handleCompleteSignal(
        transferId: String,
        destinationDirectory: URL
    ) throws -> (completed: CompletedIncomingTransfer?, ack: TransferAckPayload?) {
        guard var session = sessions[transferId] else { return (nil, nil) }
        session.completeSignaled = true
        sessions[transferId] = session

        if session.receivedIndices.count == session.meta.totalChunks {
            let completed = try finalize(transferId: transferId, destinationDirectory: destinationDirectory)
            let ack = TransferAckPayload(transferId: transferId, receivedCount: session.meta.totalChunks, missingIndices: [])
            return (completed, ack)
        }
        return (nil, makeAck(session: session))
    }

    public func cancel(transferId: String) {
        guard let session = sessions.removeValue(forKey: transferId) else { return }
        try? session.handle?.close()
        try? FileManager.default.removeItem(at: session.tempURL)
    }

    public func missingAck(transferId: String) -> TransferAckPayload? {
        guard let session = sessions[transferId] else { return nil }
        return makeAck(session: session)
    }

    public func pollStalledSessions(
        now: Date = Date(),
        nudgeAfter: TimeInterval = 3.0,
        timeoutAfter: TimeInterval = 18.0
    ) -> (acks: [TransferAckPayload], timedOut: [String]) {
        var acks: [TransferAckPayload] = []
        var timedOut: [String] = []
        for (id, var session) in sessions {
            let idle = now.timeIntervalSince(session.lastActivity)
            if idle >= timeoutAfter {
                try? session.handle?.close()
                try? FileManager.default.removeItem(at: session.tempURL)
                sessions.removeValue(forKey: id)
                timedOut.append(id)
            } else if idle >= nudgeAfter && session.stallAckAttempts < ProtocolConstants.maxRetransmitRounds {
                session.stallAckAttempts += 1
                sessions[id] = session
                acks.append(makeAck(session: session))
            }
        }
        return (acks, timedOut)
    }

    private func makeAck(session: IncomingSession) -> TransferAckPayload {
        var missing: [Int] = []
        missing.reserveCapacity(max(0, session.meta.totalChunks - session.receivedIndices.count))
        for idx in 0..<session.meta.totalChunks where !session.receivedIndices.contains(idx) {
            missing.append(idx)
            if missing.count >= 128 { break }
        }
        return TransferAckPayload(
            transferId: session.meta.transferId,
            receivedCount: session.receivedIndices.count,
            missingIndices: missing
        )
    }

    private func finalize(transferId: String, destinationDirectory: URL) throws -> CompletedIncomingTransfer {
        guard let session = sessions.removeValue(forKey: transferId) else {
            throw NSError(domain: "ChunkStreamReceiver", code: -3, userInfo: [NSLocalizedDescriptionKey: "Missing transfer session."])
        }
        try session.handle?.close()

        let actualHash = try ChunkStreamSender.computeSHA256Streaming(fileURL: session.tempURL)
        guard actualHash.lowercased() == session.meta.sha256.lowercased() else {
            try? FileManager.default.removeItem(at: session.tempURL)
            throw NSError(
                domain: "ChunkStreamReceiver",
                code: -4,
                userInfo: [NSLocalizedDescriptionKey: "SHA-256 verification failed for \(session.meta.fileName)."]
            )
        }

        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let destURL = PathSanitizer.uniqueDestinationURL(in: destinationDirectory, fileName: session.meta.fileName)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.moveItem(at: session.tempURL, to: destURL)

        return CompletedIncomingTransfer(
            transferId: session.meta.transferId,
            kind: session.meta.kind,
            fileName: destURL.lastPathComponent,
            mimeType: session.meta.mimeType,
            totalBytes: session.meta.totalBytes,
            fileURL: destURL,
            putInClipboard: session.meta.putInClipboard
        )
    }
}

