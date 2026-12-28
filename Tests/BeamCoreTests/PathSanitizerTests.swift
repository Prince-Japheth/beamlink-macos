import BeamCore
import XCTest

final class PathSanitizerTests: XCTestCase {
    func testTraversalAndSpecialCharsAreStripped() {
        XCTAssertEqual(PathSanitizer.sanitizeFileName("../../etc/passwd"), "passwd")
        XCTAssertEqual(PathSanitizer.sanitizeFileName("..\\..\\secret.txt"), "secret.txt")
        XCTAssertEqual(PathSanitizer.sanitizeFileName("..."), "shared_file")
        XCTAssertEqual(PathSanitizer.sanitizeFileName("a\0b:c*d?e.png"), "ab_c_d_e.png")
    }

    func testLongNamesKeepExtension() {
        let raw = String(repeating: "a", count: 200) + ".mp4"
        let clean = PathSanitizer.sanitizeFileName(raw)
        XCTAssertLessThanOrEqual(clean.count, PathSanitizer.maxFileNameLength)
        XCTAssertTrue(clean.hasSuffix(".mp4"))
    }
}

