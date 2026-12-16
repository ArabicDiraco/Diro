import Foundation

/// Which files DWP/1 transfers. Both ends apply the same rules (the website's `src/lib/wave/policy.ts`): a sender
/// refuses to offer anything else, a receiver refuses offers and contents that break them.
public enum WaveFilePolicy {
    public struct Kind: Equatable, Sendable {
        public let ext: [String]
        public let mime: String
        public let label: String
        let sniff: @Sendable ([UInt8]) -> Bool

        public static func == (a: Kind, b: Kind) -> Bool { a.mime == b.mime }

        /// Checks the first bytes of the file (up to 4 KiB).
        public func matches(head: Data) -> Bool { sniff([UInt8](head)) }
    }

    static func startsWith(_ head: [UInt8], _ bytes: [UInt8], at offset: Int = 0) -> Bool {
        head.count >= offset + bytes.count && Array(head[offset..<(offset + bytes.count)]) == bytes
    }

    static let heifBrands: Set<String> = ["heic", "heix", "hevc", "hevx", "heim", "heis", "hevm", "hevs", "mif1", "msf1"]

    public static let kinds: [Kind] = [
        Kind(ext: ["pdf"], mime: "application/pdf", label: "PDF") { startsWith($0, [0x25, 0x50, 0x44, 0x46, 0x2D]) },
        Kind(ext: ["png"], mime: "image/png", label: "PNG image") { startsWith($0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) },
        Kind(ext: ["jpg", "jpeg"], mime: "image/jpeg", label: "JPEG image") { startsWith($0, [0xFF, 0xD8, 0xFF]) },
        Kind(ext: ["heic", "heif"], mime: "image/heic", label: "HEIC image") { h in
            guard startsWith(h, [0x66, 0x74, 0x79, 0x70], at: 4), h.count >= 12 else { return false }
            return heifBrands.contains(String(decoding: h[8..<12], as: UTF8.self))
        },
        // Text without NUL bytes or other binary control characters (tab, CR, LF are fine).
        Kind(ext: ["csv"], mime: "text/csv", label: "CSV") { h in h.allSatisfy { $0 == 0x09 || $0 == 0x0A || $0 == 0x0D || $0 >= 0x20 } },
    ]

    public static func kind(forName name: String) -> Kind? {
        guard let dot = name.lastIndex(of: ".") else { return nil }
        let ext = name[name.index(after: dot)...].lowercased()
        return kinds.first { $0.ext.contains(ext) }
    }

    public static func kind(forMime mime: String) -> Kind? { kinds.first { $0.mime == mime } }

    /// The document types the iPhone's document picker should offer (uniform type identifiers).
    public static let typeIdentifiers = ["com.adobe.pdf", "public.png", "public.jpeg", "public.heic", "public.heif",
                                         "public.comma-separated-values-text"]

    /// Keeps only a safe base name: no folders, control or direction characters, or leading dots, at most 120
    /// UTF-16 units, extension kept. Nil when nothing usable is left.
    public static func sanitizeFileName(_ raw: String) -> String? {
        let base = raw.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        var scalars = String.UnicodeScalarView()
        var lastWasSpace = false
        for s in base.precomposedStringWithCanonicalMapping.unicodeScalars {
            let v = s.value
            if v <= 0x1F || (0x7F...0x9F).contains(v) || (0x200B...0x200F).contains(v) || (0x202A...0x202E).contains(v)
                || (0x2066...0x2069).contains(v) {
                continue
            }
            if CharacterSet.whitespacesAndNewlines.contains(s) || v == 0xFEFF {
                if !lastWasSpace { scalars.append(" ") }
                lastWasSpace = true
                continue
            }
            lastWasSpace = false
            scalars.append("<>:\"|?*".unicodeScalars.contains(s) ? "_" : s)
        }
        var name = String(scalars).trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        guard !name.isEmpty else { return nil }
        let limit = WaveProtocol.Limits.maxNameLength
        if name.utf16.count > limit {
            var ext = ""
            if let dot = name.lastIndex(of: "."), dot != name.startIndex { ext = String(name[dot...]) }
            let stem = WaveProtocol.truncateUTF16(String(name.dropLast(ext.count)), max(0, limit - ext.utf16.count))
            name = WaveProtocol.truncateUTF16(stem + ext, limit)
        }
        return name
    }

    public enum Problem: String, Sendable {
        case name, type, tooLarge = "too_large", empty, quota
    }

    public struct Check {
        public let problem: Problem?
        public let name: String?
        public let kind: Kind?
        public var ok: Bool { problem == nil }
    }

    public static func checkOffer(name raw: String, size: Int64, mime: String, quotaLeft: Int64) -> Check {
        guard let name = sanitizeFileName(raw) else { return Check(problem: .name, name: nil, kind: nil) }
        guard let kind = kind(forName: name), kind.mime == mime else { return Check(problem: .type, name: nil, kind: nil) }
        guard size > 0 else { return Check(problem: .empty, name: nil, kind: nil) }
        guard size <= Int64(WaveProtocol.Limits.maxFileBytes) else { return Check(problem: .tooLarge, name: nil, kind: nil) }
        guard size <= quotaLeft else { return Check(problem: .quota, name: nil, kind: nil) }
        return Check(problem: nil, name: name, kind: kind)
    }
}
