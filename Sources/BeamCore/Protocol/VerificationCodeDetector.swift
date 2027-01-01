import Foundation

/// Finds one-time / verification codes in notification and SMS text.
public enum VerificationCodeDetector {
    private static let keywords = regex(
        #"\b(?:codes?|otp|passcode|password|pin|token|2fa|verif\w*|confirm\w*|authenticat\w*|one[- ]time|log ?in|sign[- ]?in|código|codigo|codice|kode)\b"#
    )

    /// "G-123456", "123-456" / "123 456", or a plain 4–8 digit run. The guards
    /// skip pieces of amounts, dates, times, phone numbers and longer IDs.
    private static let numeric = regex(
        #"(?<![\p{L}\p{N}*+#/$€£₦₹])(?<!\d[.,:\- ])(?:[A-Z]{1,3}-)?(\d{3}[- ]\d{3}|\d{4,8})(?![\p{L}\p{N}*/%])(?![.,:\- ]\d)"#,
        caseInsensitive: false
    )

    /// Mixed codes such as "A7K92Q", only when introduced by "code is" / "code:".
    private static let alphanumeric = regex(
        #"\b(?i:code|otp|passcode|token|password)(?i:\s+is)?\s*[:\-]?\s*((?=[A-Z0-9]*\d)(?=[A-Z0-9]*[A-Z])[A-Z0-9]{4,10})\b"#,
        caseInsensitive: false
    )

    /// Words that mark the number right after them as something other than a code.
    private static let excludedPrefix = regex(
        #"(?:\b(?:ngn|usd|eur|gbp|inr|ghs|kes|zar|rs|n|acct|account|a/c|card|ending(?:\s+(?:in|with))?|order|ref|reference|invoice|ticket|flight|call|jan\w*|feb\w*|mar\w*|apr\w*|may|june?|july?|aug\w*|sep\w*|oct\w*|nov\w*|dec\w*)|[$€£₦₹])[\s.:#,]*(?:(?:no|number)[\s.:#]*)?$"#
    )
    private static let introducer = regex(#"(?:\bis|:)\s*$"#)

    private static let maxKeywordDistance = 80

    /// Returns the code ready to paste (separators removed), or nil.
    public static func detect(in body: String, title: String = "") -> String? {
        let text = body as NSString
        let full = NSRange(location: 0, length: text.length)
        let keywordRanges = keywords.matches(in: body, range: full).map(\.range)
        let titleHasKeyword = keywords.firstMatch(
            in: title, range: NSRange(location: 0, length: (title as NSString).length)
        ) != nil

        var best: (code: String, score: Int)?
        for match in numeric.matches(in: body, range: full) {
            let prefix = NSRange(location: 0, length: match.range.location)
            // Look back over a short window only; the patterns are end-anchored.
            let start = max(0, prefix.length - 30)
            let before = text.substring(with: NSRange(location: start, length: prefix.length - start))
            let beforeRange = NSRange(location: 0, length: (before as NSString).length)
            if excludedPrefix.firstMatch(in: before, range: beforeRange) != nil { continue }

            var distance = keywordRanges.map { gap(between: $0, and: match.range) }.min() ?? Int.max
            if distance > maxKeywordDistance {
                guard titleHasKeyword else { continue }
                distance = maxKeywordDistance
            }
            let introduced = introducer.firstMatch(in: before, range: beforeRange) != nil
            let score = distance - (introduced ? 40 : 0)
            if best == nil || score < best!.score {
                let code = text.substring(with: match.range(at: 1)).filter(\.isNumber)
                best = (code, score)
            }
        }
        if let best { return best.code }

        return alphanumeric.firstMatch(in: body, range: full).map { text.substring(with: $0.range(at: 1)) }
    }

    private static func gap(between a: NSRange, and b: NSRange) -> Int {
        max(0, max(a.location, b.location) - min(NSMaxRange(a), NSMaxRange(b)))
    }

    private static func regex(_ pattern: String, caseInsensitive: Bool = true) -> NSRegularExpression {
        // Patterns are compile-time constants covered by tests.
        try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }
}
