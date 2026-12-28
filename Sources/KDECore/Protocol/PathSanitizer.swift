import Foundation

public enum PathSanitizer {
    public static let maxFileNameLength = 120

    public static func sanitizeFileName(_ raw: String, fallback: String = "shared_file") -> String {
        // Strip null bytes and normalize separators to take basename only.
        let stripped = raw
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "\\", with: "/")
        let baseComponent = stripped
            .split(separator: "/", omittingEmptySubsequences: true)
            .last
            .map(String.init) ?? ""

        // Remove ASCII control characters and reserved filesystem characters.
        let forbidden: Set<Character> = ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]
        var cleaned = ""
        cleaned.reserveCapacity(min(baseComponent.count, maxFileNameLength))
        for scalar in baseComponent.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                continue
            }
            let ch = Character(scalar)
            if forbidden.contains(ch) {
                cleaned.append("_")
            } else {
                cleaned.append(ch)
            }
        }

        // Collapse traversal sequences and strip leading dots/spaces.
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: "_")
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "._ "))

        if cleaned.isEmpty {
            return fallback
        }

        if cleaned.count > maxFileNameLength {
            let ext = (cleaned as NSString).pathExtension
            if !ext.isEmpty && ext.count <= 12 {
                let suffix = ".\(ext)"
                let stemLimit = max(1, maxFileNameLength - suffix.count)
                cleaned = String(cleaned.prefix(stemLimit)) + suffix
            } else {
                cleaned = String(cleaned.prefix(maxFileNameLength))
            }
        }

        return cleaned
    }

    public static func uniqueDestinationURL(in directory: URL, fileName: String) -> URL {
        let safe = sanitizeFileName(fileName)
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(safe)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let nsName = safe as NSString
        let stem = nsName.deletingPathExtension
        let ext = nsName.pathExtension
        for counter in 1...999 {
            let numbered = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            candidate = directory.appendingPathComponent(numbered)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let stamp = Int(Date().timeIntervalSince1970)
        return directory.appendingPathComponent("\(stamp)-\(safe)")
    }

    public static func isAllowedTransferSize(_ totalBytes: Int64, maxBytes: Int64) -> Bool {
        totalBytes >= 0 && totalBytes <= maxBytes
    }
}
