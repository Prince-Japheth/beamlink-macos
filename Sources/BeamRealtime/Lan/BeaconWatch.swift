import Foundation

/// Spots a phone that is on this network but can't be talked to.
///
/// A hotspot link can get stuck so that broadcasts still arrive while every direct
/// packet is lost. We then keep hearing the phone's beacons but no connection ever
/// succeeds, and the internet through that hotspot is dead too.
struct BeaconWatch {
    /// Beacons come every 1.5 s; tolerate a few lost ones.
    private static let maxSilence: TimeInterval = 6

    private var unlinkedSince: Date?
    private var lastBeacon: Date?

    mutating func heardBeacon(linked: Bool, at now: Date = Date()) {
        if linked {
            unlinkedSince = nil
        } else if unlinkedSince == nil || isStale(at: now) {
            unlinkedSince = now
        }
        lastBeacon = now
    }

    mutating func linkEstablished() {
        unlinkedSince = nil
    }

    func isPeerStuck(for duration: TimeInterval, at now: Date = Date()) -> Bool {
        guard let unlinkedSince, !isStale(at: now) else { return false }
        return now.timeIntervalSince(unlinkedSince) >= duration
    }

    private func isStale(at now: Date) -> Bool {
        lastBeacon.map { now.timeIntervalSince($0) > Self.maxSilence } ?? true
    }
}
