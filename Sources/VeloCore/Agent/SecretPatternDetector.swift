import Foundation

/// High-confidence detector for API keys, tokens, credentials, and sensitive PII strings.
public struct SecretMatch: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case apiKey = "API Key"
        case accessToken = "Access Token"
        case awsCredential = "AWS Key"
        case privateKey = "Private Key"
        case envSecret = "Env Secret"
        case email = "Email"
    }

    public let kind: Kind
    public let value: String

    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }
}

public enum SecretPatternDetector {
    private struct Rule {
        let kind: SecretMatch.Kind
        let regex: NSRegularExpression
    }

    private static let rules: [Rule] = {
        let specs: [(SecretMatch.Kind, String)] = [
            // OpenAI, Anthropic, Stripe, GitHub, Slack, Google, AWS prefixes
            (.apiKey, #"\bsk-(?:proj-|ant-|live-|test-)?[A-Za-z0-9_-]{16,}\b"#),
            (.apiKey, #"\bpk_(?:live|test)_[A-Za-z0-9]{16,}\b"#),
            (.apiKey, #"\bAIza[0-9A-Za-z_-]{20,}\b"#),
            (.accessToken, #"\bgh[pousr]_[A-Za-z0-9]{20,}\b"#),
            (.accessToken, #"\bgithub_pat_[A-Za-z0-9_]{20,}\b"#),
            (.accessToken, #"\bxox[baprs]-[A-Za-z0-9-]{14,}\b"#),
            (.accessToken, #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#),
            (.accessToken, #"(?i)\bBearer\s+[A-Za-z0-9._-]{16,}"#),
            (.awsCredential, #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#),
            (.privateKey, #"-----BEGIN (?:[A-Z ]+)?PRIVATE KEY-----"#),
            (.envSecret, #"(?i)\b[A-Z0-9_]*(?:API_KEY|SECRET_KEY|ACCESS_TOKEN|PASSWORD|PRIVATE_KEY|CLIENT_SECRET)\s*=\s*[^\s]{6,}"#),
            (.email, #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#),
        ]
        return specs.compactMap { kind, pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return Rule(kind: kind, regex: regex)
        }
    }()

    /// Scans arbitrary recognized text and returns matched secrets in appearance order.
    public static func matches(in text: String) -> [SecretMatch] {
        guard !text.isEmpty else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var found: [SecretMatch] = []
        var seenRanges: [Range<String.Index>] = []

        for rule in rules {
            for match in rule.regex.matches(in: text, range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                if seenRanges.contains(where: { $0.overlaps(range) }) { continue }
                seenRanges.append(range)
                found.append(SecretMatch(kind: rule.kind, value: String(text[range])))
            }
        }
        return found
    }

    public static func containsSecret(_ text: String) -> Bool {
        !matches(in: text).isEmpty
    }
}
