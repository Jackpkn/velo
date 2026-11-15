import Foundation

/// Upload progress for one file.
public struct UploadProgress: Equatable, Sendable {
    public var bytesSent: Int64
    public var totalBytes: Int64

    public init(bytesSent: Int64, totalBytes: Int64) {
        self.bytesSent = bytesSent
        self.totalBytes = totalBytes
    }

    /// 0…1; 0 while the size is unknown.
    public var fractionCompleted: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(bytesSent) / Double(totalBytes)))
    }
}

/// A finished upload.
public struct UploadResult: Equatable, Sendable {
    public var key: String
    /// The S3 API URL (signed requests only, unless the bucket is public).
    public var objectURL: URL
    /// The link to share.
    public var publicURL: URL
    public var byteCount: Int64
}

/// The outcome of `S3Uploader.testConnection()`.
public struct ConnectionTestResult: Equatable, Sendable {
    public var testObjectKey: String
    /// `false` when the key may write but not delete. Uploads still work; the tiny test
    /// object is left behind, and the user may want to grant `DeleteObject`.
    public var deletedTestObject: Bool
}

/// Uploads recordings to an S3-compatible bucket with SigV4-signed PUT requests.
///
/// Files stream from disk with `URLSession.upload(for:fromFile:)` and an
/// `UNSIGNED-PAYLOAD` signature, so a multi-gigabyte recording is never read into memory
/// or hashed up front. Single PUTs are limited to 5 GB by S3; that is hours of Velo video.
/// Cancel by cancelling the Swift `Task` running `upload`.
public struct S3Uploader: Sendable {
    public let configuration: StorageConfiguration
    private let signer: SigV4Signer
    private let session: URLSession
    private let now: @Sendable () -> Date
    private let keyBuilder: ObjectKeyBuilder

    /// Long-lived cache headers are safe because every key is unique and never rewritten.
    static let cacheControl = "public, max-age=31536000, immutable"

    /// - Parameters:
    ///   - session: Inject a session with a stub `URLProtocol` in tests.
    ///   - now: Clock used for signatures and default object keys.
    public init(
        configuration: StorageConfiguration,
        secretAccessKey: String,
        sessionToken: String? = nil,
        session: URLSession = .shared,
        timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        do {
            try configuration.validate()
        } catch let error as StorageConfigurationError {
            throw UploadError.invalidConfiguration(error)
        }
        guard !secretAccessKey.isEmpty else { throw UploadError.missingSecret }
        self.configuration = configuration
        self.signer = SigV4Signer(
            credentials: SigV4Credentials(
                accessKeyID: configuration.accessKeyID,
                secretAccessKey: secretAccessKey,
                sessionToken: sessionToken
            ),
            region: configuration.region,
            service: "s3"
        )
        self.session = session
        self.now = now
        self.keyBuilder = ObjectKeyBuilder(prefix: configuration.keyPrefix, timeZone: timeZone)
    }

    /// Loads the secret from `secretStore` under `configuration.secretAccount`.
    public init(
        configuration: StorageConfiguration,
        secretStore: SecretStore,
        session: URLSession = .shared,
        timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        guard let secret = try secretStore.secret(for: configuration.secretAccount), !secret.isEmpty else {
            throw UploadError.missingSecret
        }
        try self.init(configuration: configuration, secretAccessKey: secret, session: session, timeZone: timeZone, now: now)
    }

    // MARK: Upload

    /// Uploads a local file and returns its shareable link.
    ///
    /// - Parameters:
    ///   - key: Object key; by default an unguessable key from `ObjectKeyBuilder`.
    ///   - recordedAt: Date used in the default key; defaults to now.
    ///   - contentType: Defaults to the type matching the file extension (`video/mp4`).
    ///   - progress: Called on a background queue as bytes are sent, and once at 100% on success.
    public func upload(
        fileAt fileURL: URL,
        key: String? = nil,
        recordedAt: Date? = nil,
        contentType: String? = nil,
        progress: (@Sendable (UploadProgress) -> Void)? = nil
    ) async throws -> UploadResult {
        do {
            try Task.checkCancellation()
            let size = try Self.fileSize(of: fileURL)
            let key = key ?? keyBuilder.key(forFileNamed: fileURL.lastPathComponent, date: recordedAt ?? now())
            let objectURL = try configuration.objectURL(forKey: key)
            let publicURL = try configuration.publicURL(forKey: key)

            var request = URLRequest(url: objectURL)
            request.httpMethod = "PUT"
            request.setValue(contentType ?? ObjectKeyBuilder.contentType(forFileNamed: fileURL.lastPathComponent), forHTTPHeaderField: "Content-Type")
            request.setValue(Self.cacheControl, forHTTPHeaderField: "Cache-Control")
            signer.sign(&request, payload: .unsigned, date: now())

            let delegate = progress.map { UploadProgressDelegate(totalBytes: size, handler: $0) }
            let (data, response) = try await session.upload(for: request, fromFile: fileURL, delegate: delegate)
            try check(response, body: data)
            progress?(UploadProgress(bytesSent: size, totalBytes: size))
            return UploadResult(key: key, objectURL: objectURL, publicURL: publicURL, byteCount: size)
        } catch let error as StorageConfigurationError {
            throw UploadError.invalidConfiguration(error)
        } catch {
            throw UploadError.from(error)
        }
    }

    /// Deletes an uploaded object (e.g. "Stop sharing"). Deleting a missing key succeeds.
    public func delete(key: String) async throws {
        do {
            var request = URLRequest(url: try configuration.objectURL(forKey: key))
            request.httpMethod = "DELETE"
            signer.sign(&request, payload: .empty, date: now())
            let (data, response) = try await session.data(for: request)
            try check(response, body: data)
        } catch let error as StorageConfigurationError {
            throw UploadError.invalidConfiguration(error)
        } catch {
            throw UploadError.from(error)
        }
    }

    /// Verifies endpoint, credentials and write permission by PUTting a tiny object and then
    /// deleting it. Use from the settings screen's "Test Connection" button.
    @discardableResult
    public func testConnection() async throws -> ConnectionTestResult {
        let random = String((0..<12).map { _ in ObjectKeyBuilder.alphabet.randomElement()! })
        let key = configuration.normalizedKeyPrefix + ".velo-connection-test-\(random).txt"
        let body = Data("Velo connection test. Safe to delete.\n".utf8)
        do {
            var request = URLRequest(url: try configuration.objectURL(forKey: key))
            request.httpMethod = "PUT"
            request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
            signer.sign(&request, payload: .data(body), date: now())
            let (data, response) = try await session.upload(for: request, from: body)
            try check(response, body: data)
        } catch let error as StorageConfigurationError {
            throw UploadError.invalidConfiguration(error)
        } catch {
            throw UploadError.from(error)
        }

        do {
            try await delete(key: key)
            return ConnectionTestResult(testObjectKey: key, deletedTestObject: true)
        } catch UploadError.accessDenied {
            return ConnectionTestResult(testObjectKey: key, deletedTestObject: false)
        }
    }

    // MARK: Helpers

    private func check(_ response: URLResponse, body: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw UploadError.network(code: .badServerResponse, message: "The server sent an invalid response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw UploadError.from(statusCode: http.statusCode, body: body, bucket: configuration.bucket)
        }
    }

    private static func fileSize(of url: URL) throws -> Int64 {
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              FileManager.default.isReadableFile(atPath: url.path)
        else { throw UploadError.fileNotReadable(url) }
        return Int64(size)
    }
}

/// Forwards URLSession's per-task send progress to a closure.
private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // Immutable after init, so sharing across URLSession's delegate queue is safe.
    let totalBytes: Int64
    let handler: @Sendable (UploadProgress) -> Void

    init(totalBytes: Int64, handler: @escaping @Sendable (UploadProgress) -> Void) {
        self.totalBytes = totalBytes
        self.handler = handler
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        let total = totalBytesExpectedToSend > 0 ? totalBytesExpectedToSend : totalBytes
        handler(UploadProgress(bytesSent: totalBytesSent, totalBytes: total))
    }
}
