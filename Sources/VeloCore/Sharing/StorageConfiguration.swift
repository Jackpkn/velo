import Foundation

/// Where Velo uploads recordings: the user's own S3-compatible bucket.
///
/// Holds everything needed to address the bucket *except* the secret access key, which
/// lives in the Keychain (see `SecretStore`). That keeps this struct safe to persist in
/// `UserDefaults` or JSON and to show in logs.
public struct StorageConfiguration: Codable, Equatable, Sendable {
    /// How the bucket name is placed in request URLs.
    public enum AddressingStyle: String, Codable, Sendable, CaseIterable {
        /// `https://<bucket>.<endpoint-host>/<key>`, AWS's default.
        case virtualHosted
        /// `https://<endpoint-host>/<bucket>/<key>`, the safest choice for R2, MinIO and
        /// buckets whose names contain dots.
        case path
    }

    public static let defaultKeyPrefix = "velo/"

    /// The S3 API endpoint without the bucket, e.g. `https://s3.us-east-1.amazonaws.com`
    /// or `https://<account>.r2.cloudflarestorage.com`.
    public var endpoint: URL
    /// Signing region, e.g. `us-east-1`. Cloudflare R2 uses `auto`.
    public var region: String
    public var bucket: String
    public var addressingStyle: AddressingStyle
    /// Prepended to every object key; normalized to end with `/` (or empty for the bucket root).
    public var keyPrefix: String
    /// Base of the link people receive, e.g. `https://videos.example.com` or an R2
    /// `https://pub-xxxx.r2.dev` URL. It must map to the bucket root. When `nil`, the S3
    /// object URL itself is shared, which only works if the bucket allows public reads.
    public var publicBaseURL: URL?
    public var accessKeyID: String

    public init(
        endpoint: URL,
        region: String,
        bucket: String,
        addressingStyle: AddressingStyle = .virtualHosted,
        keyPrefix: String = StorageConfiguration.defaultKeyPrefix,
        publicBaseURL: URL? = nil,
        accessKeyID: String
    ) {
        self.endpoint = endpoint
        self.region = region
        self.bucket = bucket
        self.addressingStyle = addressingStyle
        self.keyPrefix = keyPrefix
        self.publicBaseURL = publicBaseURL
        self.accessKeyID = accessKeyID
    }

    // MARK: Presets

    /// Amazon S3 in `region`, e.g. `us-east-1`.
    public static func aws(region: String, bucket: String, accessKeyID: String, publicBaseURL: URL? = nil) -> StorageConfiguration {
        StorageConfiguration(
            endpoint: URL(string: "https://s3.\(region).amazonaws.com")!,
            region: region,
            bucket: bucket,
            // Bucket names with dots break TLS for virtual-hosted URLs.
            addressingStyle: bucket.contains(".") ? .path : .virtualHosted,
            publicBaseURL: publicBaseURL,
            accessKeyID: accessKeyID
        )
    }

    /// Cloudflare R2. `accountID` is the hex ID in the dashboard URL. R2 objects are served
    /// publicly via a custom domain or the bucket's `r2.dev` URL, so pass it as `publicBaseURL`.
    public static func cloudflareR2(accountID: String, bucket: String, accessKeyID: String, publicBaseURL: URL? = nil) -> StorageConfiguration {
        StorageConfiguration(
            endpoint: URL(string: "https://\(accountID).r2.cloudflarestorage.com")!,
            region: "auto",
            bucket: bucket,
            addressingStyle: .path,
            publicBaseURL: publicBaseURL,
            accessKeyID: accessKeyID
        )
    }

    /// Backblaze B2's S3-compatible API. `region` is the cluster in the bucket's endpoint,
    /// e.g. `us-west-004`.
    public static func backblazeB2(region: String, bucket: String, accessKeyID: String, publicBaseURL: URL? = nil) -> StorageConfiguration {
        StorageConfiguration(
            endpoint: URL(string: "https://s3.\(region).backblazeb2.com")!,
            region: region,
            bucket: bucket,
            addressingStyle: bucket.contains(".") ? .path : .virtualHosted,
            publicBaseURL: publicBaseURL,
            accessKeyID: accessKeyID
        )
    }

    // MARK: Derived values

    /// The prefix with surrounding slashes/whitespace removed and exactly one trailing `/`.
    public var normalizedKeyPrefix: String {
        Self.normalize(prefix: keyPrefix)
    }

    /// The Keychain account the secret is stored under. It includes the endpoint host so
    /// the same key ID on two providers can't collide.
    public var secretAccount: String {
        "\(accessKeyID)@\(endpoint.host(percentEncoded: false)?.lowercased() ?? "")"
    }

    /// The S3 API URL for an object, used for PUT/DELETE.
    public func objectURL(forKey key: String) throws -> URL {
        try validateEndpoint()
        var components = URLComponents()
        components.scheme = endpoint.scheme?.lowercased()
        components.port = endpoint.port
        let encodedKey = SigV4Signer.uriEncode(key, keepSlash: true)
        let host = endpoint.host(percentEncoded: false)?.lowercased() ?? ""
        switch addressingStyle {
        case .virtualHosted:
            components.host = "\(bucket).\(host)"
            components.percentEncodedPath = "/" + encodedKey
        case .path:
            components.host = host
            components.percentEncodedPath = "/" + SigV4Signer.uriEncode(bucket) + "/" + encodedKey
        }
        guard let url = components.url else {
            throw StorageConfigurationError.endpoint("The endpoint URL could not be combined with the bucket name.")
        }
        return url
    }

    /// The shareable link for an object: `publicBaseURL/<key>` or, without a public base,
    /// the object URL.
    public func publicURL(forKey key: String) throws -> URL {
        guard let base = publicBaseURL else { return try objectURL(forKey: key) }
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw StorageConfigurationError.publicBaseURL("The public link URL is not a valid URL.")
        }
        var basePath = components.percentEncodedPath
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.percentEncodedPath = basePath + "/" + SigV4Signer.uriEncode(key, keepSlash: true)
        components.query = nil
        components.fragment = nil
        guard let url = components.url else {
            throw StorageConfigurationError.publicBaseURL("The public link URL is not a valid URL.")
        }
        return url
    }

    // MARK: Validation

    /// Checks every field and throws the first problem as a message the user can act on.
    public func validate() throws {
        try validateEndpoint()
        try Self.validate(region: region)
        try Self.validate(bucket: bucket)
        if addressingStyle == .virtualHosted, bucket.contains("."), endpoint.scheme?.lowercased() == "https" {
            throw StorageConfigurationError.bucket(
                "Bucket names containing dots don't work with virtual-hosted addressing over HTTPS. Switch to path-style addressing."
            )
        }
        try Self.validate(prefix: keyPrefix)
        if let publicBaseURL { try Self.validate(publicBaseURL: publicBaseURL) }
        try Self.validate(accessKeyID: accessKeyID)
    }

    private func validateEndpoint() throws {
        guard let scheme = endpoint.scheme?.lowercased(), let host = endpoint.host(percentEncoded: false), !host.isEmpty else {
            throw StorageConfigurationError.endpoint("Enter the full endpoint, including https:// (for example https://s3.us-east-1.amazonaws.com).")
        }
        guard scheme == "https" || scheme == "http" else {
            throw StorageConfigurationError.endpoint("The endpoint must start with https:// or http://.")
        }
        guard endpoint.user == nil, endpoint.password == nil else {
            throw StorageConfigurationError.endpoint("Remove the user name and password from the endpoint. Credentials are entered separately.")
        }
        let path = endpoint.path(percentEncoded: false)
        guard path.isEmpty || path == "/" else {
            throw StorageConfigurationError.endpoint(
                "Remove \"\(path)\" from the endpoint. Enter only the server address; the bucket name goes in its own field."
            )
        }
        guard endpoint.query == nil, endpoint.fragment == nil else {
            throw StorageConfigurationError.endpoint("The endpoint must not contain a query (?…) or fragment (#…).")
        }
    }

    private static func validate(region: String) throws {
        guard !region.isEmpty else {
            throw StorageConfigurationError.region("Enter a region, such as us-east-1. Cloudflare R2 uses \"auto\".")
        }
        let allowed = CharacterSet.lowercaseLetters.union(.decimalDigits).union(CharacterSet(charactersIn: "-_"))
        guard region.unicodeScalars.allSatisfy({ $0.isASCII && allowed.contains($0) }) else {
            throw StorageConfigurationError.region("The region \"\(region)\" should contain only lowercase letters, digits and dashes (for example us-east-1).")
        }
    }

    /// Follows the S3 naming rules shared by R2, B2, MinIO and Wasabi.
    private static func validate(bucket: String) throws {
        guard !bucket.isEmpty else { throw StorageConfigurationError.bucket("Enter a bucket name.") }
        guard (3...63).contains(bucket.count) else {
            throw StorageConfigurationError.bucket("Bucket names must be 3 to 63 characters long.")
        }
        let scalars = Array(bucket.unicodeScalars)
        let isLowerAlnum: (Unicode.Scalar) -> Bool = { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        guard scalars.allSatisfy({ isLowerAlnum($0) || $0 == "-" || $0 == "." }) else {
            throw StorageConfigurationError.bucket("Bucket names may contain only lowercase letters, digits, dots and dashes.")
        }
        guard isLowerAlnum(scalars.first!), isLowerAlnum(scalars.last!) else {
            throw StorageConfigurationError.bucket("Bucket names must start and end with a letter or digit.")
        }
        guard !bucket.contains("..") else {
            throw StorageConfigurationError.bucket("Bucket names can't contain two dots in a row.")
        }
    }

    private static func validate(prefix: String) throws {
        let normalized = normalize(prefix: prefix)
        guard normalized.utf8.count <= 512 else {
            throw StorageConfigurationError.keyPrefix("The folder prefix is too long.")
        }
        let segments = normalized.split(separator: "/", omittingEmptySubsequences: false).dropLast()
        guard !segments.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            throw StorageConfigurationError.keyPrefix("The folder prefix can't contain empty, \".\" or \"..\" folders.")
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./"))
        guard normalized.unicodeScalars.allSatisfy({ $0.isASCII && allowed.contains($0) }) else {
            throw StorageConfigurationError.keyPrefix("The folder prefix may contain only letters, digits, dashes, underscores, dots and slashes.")
        }
    }

    private static func validate(publicBaseURL url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host(percentEncoded: false), !host.isEmpty
        else {
            throw StorageConfigurationError.publicBaseURL("The public link URL must be a full address starting with https://.")
        }
        guard url.query == nil, url.fragment == nil else {
            throw StorageConfigurationError.publicBaseURL("The public link URL must not contain a query (?…) or fragment (#…).")
        }
    }

    private static func validate(accessKeyID: String) throws {
        guard !accessKeyID.isEmpty else { throw StorageConfigurationError.accessKeyID("Enter an access key ID.") }
        guard !accessKeyID.contains(where: { $0.isWhitespace || $0 == "/" }) else {
            throw StorageConfigurationError.accessKeyID("The access key ID contains spaces or slashes. Check that you copied the key ID, not the secret.")
        }
    }

    static func normalize(prefix: String) -> String {
        let trimmed = prefix.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/")))
        return trimmed.isEmpty ? "" : trimmed + "/"
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case endpoint, region, bucket, addressingStyle, keyPrefix, publicBaseURL, accessKeyID
    }

    /// Tolerates missing optional keys so settings saved by older versions keep loading.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        endpoint = try c.decode(URL.self, forKey: .endpoint)
        region = try c.decodeIfPresent(String.self, forKey: .region) ?? "us-east-1"
        bucket = try c.decode(String.self, forKey: .bucket)
        addressingStyle = (try? c.decodeIfPresent(AddressingStyle.self, forKey: .addressingStyle)) ?? .virtualHosted
        keyPrefix = try c.decodeIfPresent(String.self, forKey: .keyPrefix) ?? Self.defaultKeyPrefix
        publicBaseURL = try c.decodeIfPresent(URL.self, forKey: .publicBaseURL)
        accessKeyID = try c.decodeIfPresent(String.self, forKey: .accessKeyID) ?? ""
    }
}

/// A configuration problem, phrased for the settings screen. Each case names the field at fault.
public enum StorageConfigurationError: Error, Equatable, Sendable, LocalizedError {
    case endpoint(String)
    case region(String)
    case bucket(String)
    case keyPrefix(String)
    case publicBaseURL(String)
    case accessKeyID(String)

    public var errorDescription: String? {
        switch self {
        case .endpoint(let m), .region(let m), .bucket(let m),
             .keyPrefix(let m), .publicBaseURL(let m), .accessKeyID(let m):
            return m
        }
    }
}
