import CryptoKit
import Foundation

/// Credentials for AWS Signature Version 4.
///
/// `description` is redacted so a stray `print` or log line never leaks the secret.
public struct SigV4Credentials: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var accessKeyID: String
    public var secretAccessKey: String
    /// Only needed for temporary (STS) credentials; sent as `x-amz-security-token`.
    public var sessionToken: String?

    public init(accessKeyID: String, secretAccessKey: String, sessionToken: String? = nil) {
        self.accessKeyID = accessKeyID
        self.secretAccessKey = secretAccessKey
        self.sessionToken = sessionToken
    }

    public var description: String { "SigV4Credentials(accessKeyID: \(accessKeyID), secretAccessKey: <redacted>)" }
    public var debugDescription: String { description }
}

/// The result of signing one request. Every intermediate step is exposed so it can be
/// compared against AWS's published test vectors and so signature mismatches can be debugged.
public struct SigV4Signature: Equatable, Sendable {
    public let canonicalRequest: String
    public let stringToSign: String
    /// Lowercase hex HMAC-SHA256.
    public let signature: String
    /// e.g. `content-type;host;x-amz-date`
    public let signedHeaders: String
    /// The full `Authorization` header value.
    public let authorization: String
    /// Every header that must be sent, keyed by lowercase name, including `authorization`
    /// and `host`.
    public let headers: [String: String]
}

/// AWS Signature Version 4 (`AWS4-HMAC-SHA256`) request signer.
///
/// Pure and deterministic: the signing date is always passed in, so the same input
/// produces the same output and the official AWS test vectors can be checked byte for byte.
/// Works with any S3-compatible service (AWS, Cloudflare R2, Backblaze B2, MinIO, Wasabi).
public struct SigV4Signer: Sendable {
    public static let algorithm = "AWS4-HMAC-SHA256"
    public static let unsignedPayload = "UNSIGNED-PAYLOAD"
    public static let emptyPayloadSHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    /// What the request body contributes to the signature.
    public enum Payload: Sendable, Equatable {
        /// No body (GET, DELETE…).
        case empty
        /// A body held in memory; it is hashed so the server can verify it.
        case data(Data)
        /// A precomputed lowercase hex SHA-256 of the body.
        case sha256(String)
        /// `UNSIGNED-PAYLOAD`: lets large files stream from disk without reading them twice.
        /// TLS still protects the body in transit. Only S3-style services accept it.
        case unsigned

        public var hash: String {
            switch self {
            case .empty: return SigV4Signer.emptyPayloadSHA256
            case .data(let data): return SigV4Signer.hexSHA256(data)
            case .sha256(let hex): return hex.lowercased()
            case .unsigned: return SigV4Signer.unsignedPayload
            }
        }
    }

    public var credentials: SigV4Credentials
    public var region: String
    public var service: String
    /// S3 requires `x-amz-content-sha256` on every request; other services don't use it.
    public var sendsContentSHA256Header: Bool
    /// Non-S3 services expect each path segment to be URI-encoded twice; S3 expects once.
    public var doubleEncodesPath: Bool

    public init(credentials: SigV4Credentials, region: String, service: String = "s3") {
        self.credentials = credentials
        self.region = region
        self.service = service
        let isS3 = service == "s3"
        self.sendsContentSHA256Header = isS3
        self.doubleEncodesPath = !isS3
    }

    // MARK: Signing

    /// Signs a request description and returns all headers to send.
    ///
    /// `x-amz-date` (from `date`), `host` (from `url`), and, where applicable,
    /// `x-amz-content-sha256` and `x-amz-security-token` are added automatically.
    /// Every header in `headers` is signed, so only pass headers that will be sent unchanged.
    public func sign(
        method: String,
        url: URL,
        headers: [String: String] = [:],
        payload: Payload = .empty,
        date: Date
    ) -> SigV4Signature {
        let stamp = SigV4Date(date)
        let payloadHash = payload.hash

        var allHeaders = Self.mergedLowercased(headers)
        allHeaders["x-amz-date"] = stamp.amzDate
        if allHeaders["host"] == nil, let host = Self.hostHeader(for: url) {
            allHeaders["host"] = host
        }
        if sendsContentSHA256Header {
            allHeaders["x-amz-content-sha256"] = payloadHash
        }
        if let token = credentials.sessionToken, !token.isEmpty {
            allHeaders["x-amz-security-token"] = token
        }

        let (canonicalHeaders, signedHeaders) = Self.canonicalHeaders(allHeaders)
        let canonicalRequest = [
            method.uppercased(),
            Self.canonicalURI(for: url, doubleEncode: doubleEncodesPath),
            Self.canonicalQuery(for: url),
            canonicalHeaders,
            signedHeaders,
            payloadHash,
        ].joined(separator: "\n")

        let scope = credentialScope(dateStamp: stamp.dateStamp)
        let stringToSign = [
            Self.algorithm,
            stamp.amzDate,
            scope,
            Self.hexSHA256(Data(canonicalRequest.utf8)),
        ].joined(separator: "\n")

        let key = Self.signingKey(
            secretAccessKey: credentials.secretAccessKey,
            dateStamp: stamp.dateStamp,
            region: region,
            service: service
        )
        let signature = Self.hex(HMAC<SHA256>.authenticationCode(for: Data(stringToSign.utf8), using: key))
        let authorization = "\(Self.algorithm) Credential=\(credentials.accessKeyID)/\(scope), "
            + "SignedHeaders=\(signedHeaders), Signature=\(signature)"

        allHeaders["authorization"] = authorization
        return SigV4Signature(
            canonicalRequest: canonicalRequest,
            stringToSign: stringToSign,
            signature: signature,
            signedHeaders: signedHeaders,
            authorization: authorization,
            headers: allHeaders
        )
    }

    /// Signs `request` in place, using its method, URL and current headers.
    @discardableResult
    public func sign(_ request: inout URLRequest, payload: Payload, date: Date) -> SigV4Signature {
        guard let url = request.url else {
            preconditionFailure("Cannot sign a URLRequest without a URL")
        }
        let result = sign(
            method: request.httpMethod ?? "GET",
            url: url,
            headers: request.allHTTPHeaderFields ?? [:],
            payload: payload,
            date: date
        )
        for (name, value) in result.headers where name != "host" {
            // URLSession owns the Host header and derives it from the URL, which is
            // exactly what was signed.
            request.setValue(value, forHTTPHeaderField: name)
        }
        return result
    }

    public func credentialScope(dateStamp: String) -> String {
        "\(dateStamp)/\(region)/\(service)/aws4_request"
    }

    // MARK: Building blocks

    /// `kSigning = HMAC(HMAC(HMAC(HMAC("AWS4" + secret, date), region), service), "aws4_request")`
    public static func signingKey(secretAccessKey: String, dateStamp: String, region: String, service: String) -> SymmetricKey {
        var key = SymmetricKey(data: Data("AWS4\(secretAccessKey)".utf8))
        for component in [dateStamp, region, service, "aws4_request"] {
            key = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(component.utf8), using: key)))
        }
        return key
    }

    /// The canonical URI: each path segment is percent-decoded and then strictly re-encoded,
    /// so it doesn't matter how leniently `URL` encoded it. Slashes are kept.
    public static func canonicalURI(for url: URL, doubleEncode: Bool) -> String {
        let rawPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        guard !rawPath.isEmpty else { return "/" }
        return rawPath
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { segment -> String in
                let decoded = String(segment).removingPercentEncoding ?? String(segment)
                let once = uriEncode(decoded)
                return doubleEncode ? uriEncode(once) : once
            }
            .joined(separator: "/")
    }

    /// The canonical query string: names and values strictly encoded, sorted by name then value.
    public static func canonicalQuery(for url: URL) -> String {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
              !query.isEmpty
        else { return "" }
        return query
            .split(separator: "&")
            .map { pair -> QueryItem in
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let name = uriEncode(decodePercent(parts[0]))
                let value = parts.count > 1 ? uriEncode(decodePercent(parts[1])) : ""
                return QueryItem(name: name, value: value)
            }
            .sorted()
            .map { item -> String in item.name + "=" + item.value }
            .joined(separator: "&")
    }

    /// An encoded query pair, ordered by name and then value (byte order, as both are ASCII).
    private struct QueryItem: Comparable {
        let name: String
        let value: String

        static func < (lhs: QueryItem, rhs: QueryItem) -> Bool {
            lhs.name == rhs.name ? lhs.value < rhs.value : lhs.name < rhs.name
        }
    }

    private static func decodePercent(_ text: Substring) -> String {
        String(text).removingPercentEncoding ?? String(text)
    }

    /// RFC 3986 encoding as AWS defines it: everything except `A-Z a-z 0-9 - . _ ~` becomes
    /// `%XX` (uppercase hex) over UTF-8 bytes. `/` is kept only when `keepSlash` is true.
    public static func uriEncode(_ string: String, keepSlash: Bool = false) -> String {
        var out = [UInt8]()
        out.reserveCapacity(string.utf8.count)
        for byte in string.utf8 {
            if unreserved[Int(byte)] || (keepSlash && byte == slash) {
                out.append(byte)
            } else {
                out.append(percent)
                out.append(upperHexDigits[Int(byte >> 4)])
                out.append(upperHexDigits[Int(byte & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    public static func hexSHA256(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    // MARK: Private helpers

    private static let upperHexDigits = Array("0123456789ABCDEF".utf8)
    private static let slash = UInt8(ascii: "/")
    private static let percent = UInt8(ascii: "%")
    /// Lookup table of RFC 3986 unreserved bytes: `A-Z a-z 0-9 - . _ ~`.
    private static let unreserved: [Bool] = {
        var table = [Bool](repeating: false, count: 256)
        for byte in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8 {
            table[Int(byte)] = true
        }
        return table
    }()
    private static let lowerHexDigits = Array("0123456789abcdef".utf8)

    static func hex<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        var out = [UInt8]()
        for byte in bytes {
            out.append(lowerHexDigits[Int(byte >> 4)])
            out.append(lowerHexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// `host[:port]`, omitting the port when it is the scheme's default (as HTTP clients do).
    static func hostHeader(for url: URL) -> String? {
        guard let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return nil }
        guard let port = url.port else { return host }
        let scheme = url.scheme?.lowercased()
        let isDefault = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
        return isDefault ? host : "\(host):\(port)"
    }

    /// Lowercases names and joins duplicates (e.g. `Content-Type` and `content-type`) with commas.
    private static func mergedLowercased(_ headers: [String: String]) -> [String: String] {
        var merged: [String: String] = [:]
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            let key = name.trimmingCharacters(in: .whitespaces).lowercased()
            if let existing = merged[key] {
                merged[key] = existing + "," + value
            } else {
                merged[key] = value
            }
        }
        return merged
    }

    private static func canonicalHeaders(_ headers: [String: String]) -> (canonical: String, signed: String) {
        let names = headers.keys.sorted()
        let canonical = names.map { name in
            // Trim and collapse runs of whitespace, as the spec requires.
            let value = headers[name, default: ""].split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return "\(name):\(value)\n"
        }.joined()
        return (canonical, names.joined(separator: ";"))
    }
}

/// The two date renderings SigV4 needs, always in UTC.
struct SigV4Date {
    /// `yyyyMMdd'T'HHmmss'Z'`
    let amzDate: String
    /// `yyyyMMdd`
    let dateStamp: String

    init(_ date: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?, _ width: Int) -> String {
            let s = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        dateStamp = pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2)
        amzDate = dateStamp + "T" + pad(c.hour, 2) + pad(c.minute, 2) + pad(c.second, 2) + "Z"
    }
}
