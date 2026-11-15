import Foundation

/// Builds object keys for uploaded recordings, e.g.
///
///     velo/2026/11/velo-2026-11-15-120344-k3j9x2m4qa.mp4
///
/// Why this shape:
/// - **Unguessable.** Anyone with the link can watch, so the key ends in 10 random base32
///   characters (50 bits). Links can't be enumerated by guessing timestamps.
/// - **No title.** The recording's file name never appears in the public URL, so renaming a
///   recording to something private ("Layoffs plan") can't leak through the link.
/// - **Year/month folders** keep bucket listings manageable and make lifecycle rules easy.
/// - **URL-safe.** Only `a-z 0-9 - /` and a short extension, so links never need escaping.
public struct ObjectKeyBuilder: Sendable {
    /// RFC 4648 base32 alphabet, lowercased: no `0/1/8/9`, which avoids look-alikes.
    public static let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
    public static let randomLength = 10

    public var prefix: String
    public var timeZone: TimeZone

    public init(prefix: String = StorageConfiguration.defaultKeyPrefix, timeZone: TimeZone = .current) {
        self.prefix = prefix
        self.timeZone = timeZone
    }

    /// A key for a recording named `fileName` (only its extension is used) made at `date`.
    public func key<G: RandomNumberGenerator>(forFileNamed fileName: String, date: Date, using generator: inout G) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?) -> String {
            let v = value ?? 0
            return v < 10 ? "0\(v)" : "\(v)"
        }
        let year = String(c.year ?? 1970)
        let month = pad(c.month)
        let stamp = "\(year)-\(month)-\(pad(c.day))-\(pad(c.hour))\(pad(c.minute))\(pad(c.second))"
        let random = String((0..<Self.randomLength).map { _ in
            Self.alphabet[Int(generator.next(upperBound: UInt32(Self.alphabet.count)))]
        })
        let folder = StorageConfiguration.normalize(prefix: prefix)
        return "\(folder)\(year)/\(month)/velo-\(stamp)-\(random).\(Self.fileExtension(of: fileName))"
    }

    /// Same as above, using the system's cryptographically secure generator.
    public func key(forFileNamed fileName: String, date: Date) -> String {
        var generator = SystemRandomNumberGenerator()
        return key(forFileNamed: fileName, date: date, using: &generator)
    }

    /// Lowercased ASCII-alphanumeric extension (max 8 chars); `mp4` when absent or odd.
    static func fileExtension(of fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let isClean = !ext.isEmpty && ext.count <= 8
            && ext.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        return isClean ? ext : "mp4"
    }

    /// The MIME type matching a recording's extension.
    public static func contentType(forFileNamed fileName: String) -> String {
        switch fileExtension(of: fileName) {
        case "mov": return "video/quicktime"
        case "m4v": return "video/x-m4v"
        case "webm": return "video/webm"
        case "gif": return "image/gif"
        case "m4a": return "audio/mp4"
        case "html": return "text/html; charset=utf-8"
        default: return "video/mp4"
        }
    }
}
