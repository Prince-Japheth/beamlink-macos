import XCTest
@testable import BeamRealtime

final class BeaconWatchTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 0)
    private func at(_ s: TimeInterval) -> Date { start.addingTimeInterval(s) }

    func testBeaconsWithoutALinkMeanStuck() {
        var watch = BeaconWatch()
        for s in stride(from: 0.0, through: 12, by: 1.5) { watch.heardBeacon(linked: false, at: at(s)) }
        XCTAssertFalse(watch.isPeerStuck(for: 12, at: at(11)))
        XCTAssertTrue(watch.isPeerStuck(for: 12, at: at(12)))
    }

    func testLinkClearsIt() {
        var watch = BeaconWatch()
        for s in stride(from: 0.0, through: 12, by: 1.5) { watch.heardBeacon(linked: false, at: at(s)) }
        watch.linkEstablished()
        XCTAssertFalse(watch.isPeerStuck(for: 12, at: at(13)))
    }

    func testPhoneThatLeftIsNotStuck() {
        var watch = BeaconWatch()
        for s in stride(from: 0.0, through: 12, by: 1.5) { watch.heardBeacon(linked: false, at: at(s)) }
        XCTAssertFalse(watch.isPeerStuck(for: 12, at: at(19)))
        // Coming back later starts the clock again.
        watch.heardBeacon(linked: false, at: at(60))
        XCTAssertFalse(watch.isPeerStuck(for: 12, at: at(61)))
    }
}
