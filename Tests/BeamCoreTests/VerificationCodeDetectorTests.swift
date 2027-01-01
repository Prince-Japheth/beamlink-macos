import XCTest
@testable import BeamCore

final class VerificationCodeDetectorTests: XCTestCase {
    func testDetectsCodes() {
        let cases: [(String, String)] = [
            ("Example confirm code: 12345", "12345"),
            ("G-482913 is your Google verification code.", "482913"),
            ("Your WhatsApp code: 123-456. Don't share this code", "123456"),
            ("Use 9041 to verify your account.", "9041"),
            ("Your OTP for a payment of NGN 25000 to card ending 4412 is 730184. Valid for 10 mins.", "730184"),
            ("Your code for order 88213 is 4471", "4471"),
            ("Your login code is A7K92Q", "A7K92Q"),
            ("<#> 55012345 is your one-time password", "55012345"),
        ]
        for (body, code) in cases {
            XCTAssertEqual(VerificationCodeDetector.detect(in: body), code, body)
        }
    }

    func testUsesTitleAsContext() {
        XCTAssertEqual(VerificationCodeDetector.detect(in: "604219", title: "Your verification code"), "604219")
    }

    func testIgnoresOtherNumbers() {
        let bodies = [
            "See you at 1430 tomorrow",
            "Acct 1234 debited NGN 5,000.00 on 31/12/2026. Never disclose your PIN",
            "Debit: ₦25000. Never share your PIN or password.",
            "Please confirm: call 08000000000",
            "Your booking is confirmed for 31 Dec 2026",
            "Never share your code with anyone",
            "",
        ]
        for body in bodies {
            XCTAssertNil(VerificationCodeDetector.detect(in: body), body)
        }
    }
}
