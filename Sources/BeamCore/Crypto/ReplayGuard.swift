import Foundation

public actor ReplayGuard {
    private let maxSkewMs: Int64
    private let capacity: Int
    private var seenOrder: [String] = []
    private var seenSet: Set<String> = []

    public init(
        maxSkewMs: Int64 = ProtocolConstants.replayWindowMs,
        capacity: Int = ProtocolConstants.replayCacheCapacity
    ) {
        self.maxSkewMs = maxSkewMs
        self.capacity = max(16, capacity)
    }

    public func validateAndRecord(
        messageId: String,
        timestampMs: Int64,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        let delta = nowMs >= timestampMs ? (nowMs - timestampMs) : (timestampMs - nowMs)
        guard delta <= maxSkewMs else {
            return false
        }
        guard !seenSet.contains(messageId) else {
            return false
        }
        seenSet.insert(messageId)
        seenOrder.append(messageId)
        if seenOrder.count > capacity {
            let evicted = seenOrder.removeFirst()
            seenSet.remove(evicted)
        }
        return true
    }

    public func isTimestampFresh(
        timestampMs: Int64,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        let delta = nowMs >= timestampMs ? (nowMs - timestampMs) : (timestampMs - nowMs)
        return delta <= maxSkewMs
    }

    public func reset() {
        seenOrder.removeAll()
        seenSet.removeAll()
    }
}

