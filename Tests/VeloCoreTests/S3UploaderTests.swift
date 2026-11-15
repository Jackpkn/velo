import Foundation
import Synchronization
import Testing
@testable import VeloCore

/// Routes requests to per-host handlers so tests can run in parallel without sharing state:
/// every test uses its own bucket (virtual-hosted) or endpoint host.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Captured: Sendable {
        var method: String
        var url: URL
        var headers: [String: String]
        var body: Data?
    }

    enum Reply: Sendable {
        case http(status: Int, body: Data = Data())
        case failure(URLError.Code)
        /// Never answers, until the task is cancelled.
        case hang
    }

    typealias Handler = @Sendable (Captured) -> Reply

    private static let handlers = Mutex<[String: Handler]>([:])
    private static let captured = Mutex<[String: [Captured]]>([:])

    static func session(host: String, handler: @escaping Handler) -> URLSession {
        handlers.withLock { $0[host] = handler }
        captured.withLock { $0[host] = [] }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    static func requests(host: String) -> [Captured] {
        captured.withLock { $0[host] ?? [] }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let entry = Captured(
            method: request.httpMethod ?? "GET",
            url: url,
            headers: request.allHTTPHeaderFields ?? [:],
            body: request.httpBody ?? request.httpBodyStream.map(Self.read)
        )
        Self.captured.withLock { $0[host, default: []].append(entry) }
        let reply = Self.handlers.withLock { $0[host] }?(entry) ?? .failure(.cannotFindHost)

        switch reply {
        case .http(let status, let body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .hang:
            break
        }
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

@Suite("S3Uploader")
struct S3UploaderTests {
    /// 2026-11-15 12:03:44 UTC
    static let now = Date(timeIntervalSince1970: 1_794_744_224)

    static func makeUploader(bucket: String, publicBase: String? = "https://videos.example.com", handler: @escaping StubURLProtocol.Handler) throws -> (S3Uploader, host: String) {
        let config = StorageConfiguration.aws(
            region: "us-east-1", bucket: bucket, accessKeyID: "AKIDEXAMPLE",
            publicBaseURL: publicBase.flatMap(URL.init(string:))
        )
        let host = "\(bucket).s3.us-east-1.amazonaws.com"
        let uploader = try S3Uploader(
            configuration: config,
            secretAccessKey: "test-secret",
            session: StubURLProtocol.session(host: host, handler: handler),
            timeZone: TimeZone(identifier: "UTC")!,
            now: { now }
        )
        return (uploader, host)
    }

    static func temporaryVideo(bytes: Int = 4096) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("velo-upload-test-\(UUID().uuidString).mp4")
        try Data((0..<bytes).map { UInt8($0 % 251) }).write(to: url)
        return url
    }

    static func errorXML(_ code: String, _ message: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Error><Code>\(code)</Code><Message>\(message)</Message><RequestId>1</RequestId></Error>
        """.utf8)
    }

    @Test func uploadsFileWithSignedPUTAndReturnsPublicLink() async throws {
        let (uploader, host) = try Self.makeUploader(bucket: "upload-ok") { _ in .http(status: 200) }
        let file = try Self.temporaryVideo()
        defer { try? FileManager.default.removeItem(at: file) }

        let progress = Mutex<[UploadProgress]>([])
        let result = try await uploader.upload(fileAt: file, recordedAt: Self.now) { p in
            progress.withLock { $0.append(p) }
        }

        #expect(result.key.hasPrefix("velo/2026/11/velo-2026-11-15-120344-"))
        #expect(result.publicURL.absoluteString == "https://videos.example.com/\(result.key)")
        #expect(result.objectURL.absoluteString == "https://\(host)/\(result.key)")
        #expect(result.byteCount == 4096)
        #expect(progress.withLock { $0.last } == UploadProgress(bytesSent: 4096, totalBytes: 4096))

        let request = try #require(StubURLProtocol.requests(host: host).first)
        #expect(request.method == "PUT")
        #expect(request.url == result.objectURL)
        #expect(request.headers["Content-Type"] == "video/mp4")
        #expect(request.headers["Cache-Control"] == S3Uploader.cacheControl)
        #expect(request.headers["x-amz-content-sha256"] == "UNSIGNED-PAYLOAD")
        #expect(request.headers["x-amz-date"] == "20261115T120344Z")
        let authorization = try #require(request.headers["Authorization"])
        #expect(authorization.hasPrefix("AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20261115/us-east-1/s3/aws4_request, "))
        #expect(authorization.contains("SignedHeaders=cache-control;content-type;host;x-amz-content-sha256;x-amz-date,"))
        #expect(!authorization.contains("test-secret"))
        if let body = request.body { #expect(body.count == 4096) }

        // The signature in the header is the one the signer computes for this request.
        let signer = SigV4Signer(credentials: .init(accessKeyID: "AKIDEXAMPLE", secretAccessKey: "test-secret"), region: "us-east-1")
        let expected = signer.sign(
            method: "PUT", url: result.objectURL,
            headers: ["Content-Type": "video/mp4", "Cache-Control": S3Uploader.cacheControl],
            payload: .unsigned, date: Self.now
        )
        #expect(authorization == expected.authorization)
    }

    @Test func usesExplicitKeyAndContentType() async throws {
        let (uploader, host) = try Self.makeUploader(bucket: "upload-explicit", publicBase: nil) { _ in .http(status: 200) }
        let file = try Self.temporaryVideo(bytes: 10)
        defer { try? FileManager.default.removeItem(at: file) }

        let result = try await uploader.upload(fileAt: file, key: "custom/clip one.mov", contentType: "video/quicktime")
        #expect(result.publicURL.absoluteString == "https://\(host)/custom/clip%20one.mov")
        let request = try #require(StubURLProtocol.requests(host: host).first)
        #expect(request.headers["Content-Type"] == "video/quicktime")
        #expect(request.url.absoluteString.hasSuffix("/custom/clip%20one.mov"))
    }

    @Test func mapsS3ErrorResponses() async throws {
        let cases: [(String, Int, Data, UploadError)] = [
            ("err-sig", 403, Self.errorXML("SignatureDoesNotMatch", "The request signature we calculated does not match"), .signatureMismatch),
            ("err-denied", 403, Self.errorXML("AccessDenied", "Access Denied"), .accessDenied(message: "Access Denied")),
            ("err-nobucket", 404, Self.errorXML("NoSuchBucket", "The specified bucket does not exist"), .bucketNotFound(bucket: "err-nobucket")),
            ("err-key", 403, Self.errorXML("InvalidAccessKeyId", "nope"), .invalidAccessKeyID),
            ("err-skew", 403, Self.errorXML("RequestTimeTooSkewed", "skewed"), .clockSkew),
            ("err-500", 500, Data("oops".utf8), .server(statusCode: 500, code: nil, message: nil)),
        ]
        let file = try Self.temporaryVideo(bytes: 16)
        defer { try? FileManager.default.removeItem(at: file) }

        for (bucket, status, body, expected) in cases {
            let (uploader, _) = try Self.makeUploader(bucket: bucket) { _ in .http(status: status, body: body) }
            await #expect(throws: expected) { try await uploader.upload(fileAt: file) }
        }
    }

    @Test func mapsNetworkFailures() async throws {
        let (uploader, _) = try Self.makeUploader(bucket: "err-offline") { _ in .failure(.notConnectedToInternet) }
        let file = try Self.temporaryVideo(bytes: 16)
        defer { try? FileManager.default.removeItem(at: file) }

        await #expect {
            try await uploader.upload(fileAt: file)
        } throws: { error in
            guard case .network(let code, _) = error as? UploadError else { return false }
            return code == .notConnectedToInternet && (error as? UploadError)?.isRetryable == true
        }
    }

    @Test func cancellingTheTaskCancelsTheUpload() async throws {
        let (uploader, host) = try Self.makeUploader(bucket: "upload-cancel") { _ in .hang }
        let file = try Self.temporaryVideo()
        defer { try? FileManager.default.removeItem(at: file) }

        let task = Task { try await uploader.upload(fileAt: file) }
        // Wait until the request reaches the stub, then cancel.
        for _ in 0..<200 where StubURLProtocol.requests(host: host).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        await #expect(throws: UploadError.cancelled) { try await task.value }
    }

    @Test func failsFastForMissingFile() async throws {
        let (uploader, host) = try Self.makeUploader(bucket: "upload-missing") { _ in .http(status: 200) }
        let missing = URL(fileURLWithPath: "/nonexistent/velo.mp4")
        await #expect(throws: UploadError.fileNotReadable(missing)) { try await uploader.upload(fileAt: missing) }
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }

    @Test func connectionTestPutsThenDeletes() async throws {
        let (uploader, host) = try Self.makeUploader(bucket: "conn-ok") { request in
            .http(status: request.method == "DELETE" ? 204 : 200)
        }
        let result = try await uploader.testConnection()
        #expect(result.deletedTestObject)
        #expect(result.testObjectKey.hasPrefix("velo/.velo-connection-test-"))

        let requests = StubURLProtocol.requests(host: host)
        #expect(requests.map(\.method) == ["PUT", "DELETE"])
        #expect(requests[0].url == requests[1].url)
        // The small body is hashed rather than sent unsigned.
        let body = Data("Velo connection test. Safe to delete.\n".utf8)
        #expect(requests[0].headers["x-amz-content-sha256"] == SigV4Signer.hexSHA256(body))
        #expect(requests[1].headers["x-amz-content-sha256"] == SigV4Signer.emptyPayloadSHA256)
    }

    @Test func connectionTestToleratesWriteOnlyKeys() async throws {
        let (uploader, _) = try Self.makeUploader(bucket: "conn-writeonly") { request in
            request.method == "DELETE" ? .http(status: 403, body: Self.errorXML("AccessDenied", "Access Denied")) : .http(status: 200)
        }
        let result = try await uploader.testConnection()
        #expect(!result.deletedTestObject)
    }

    @Test func connectionTestReportsBadSecret() async throws {
        let (uploader, host) = try Self.makeUploader(bucket: "conn-badsecret") { _ in
            .http(status: 403, body: Self.errorXML("SignatureDoesNotMatch", "mismatch"))
        }
        await #expect(throws: UploadError.signatureMismatch) { try await uploader.testConnection() }
        #expect(StubURLProtocol.requests(host: host).count == 1) // no DELETE after a failed PUT
    }

    @Test func deleteSignsEmptyPayload() async throws {
        let (uploader, host) = try Self.makeUploader(bucket: "delete-ok") { _ in .http(status: 204) }
        try await uploader.delete(key: "velo/2026/11/x.mp4")
        let request = try #require(StubURLProtocol.requests(host: host).first)
        #expect(request.method == "DELETE")
        #expect(request.url.path() == "/velo/2026/11/x.mp4")
    }

    @Test func initValidatesConfigurationAndSecret() throws {
        let bad = StorageConfiguration.aws(region: "us-east-1", bucket: "X", accessKeyID: "A")
        #expect(throws: UploadError.self) { try S3Uploader(configuration: bad, secretAccessKey: "s") }

        let good = StorageConfiguration.aws(region: "us-east-1", bucket: "clips", accessKeyID: "A")
        #expect(throws: UploadError.missingSecret) { try S3Uploader(configuration: good, secretAccessKey: "") }

        let store = InMemorySecretStore()
        #expect(throws: UploadError.missingSecret) { try S3Uploader(configuration: good, secretStore: store) }
        try store.setSecret("s", for: good.secretAccount)
        _ = try S3Uploader(configuration: good, secretStore: store)
    }
}

@Suite("UploadError mapping")
struct UploadErrorTests {
    @Test func parsesS3ErrorXML() {
        let xml = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Error>
          <Code>AuthorizationHeaderMalformed</Code>
          <Message>the region 'us-east-1' is wrong; expecting 'eu-west-1'</Message>
          <Region>eu-west-1</Region>
        </Error>
        """.utf8)
        let parsed = S3ErrorBody.parse(xml)
        #expect(parsed == S3ErrorBody(code: "AuthorizationHeaderMalformed", message: "the region 'us-east-1' is wrong; expecting 'eu-west-1'"))
        #expect(UploadError.from(statusCode: 400, body: xml, bucket: "b")
            == .wrongRegionOrEndpoint(message: "the region 'us-east-1' is wrong; expecting 'eu-west-1'"))
    }

    @Test func ignoresNonErrorBodies() {
        #expect(S3ErrorBody.parse(Data()) == nil)
        #expect(S3ErrorBody.parse(Data("<html><Code>x</Code></html>".utf8)) == nil)
        #expect(S3ErrorBody.parse(Data("not xml".utf8)) == nil)
    }

    @Test func fallsBackToStatusCodes() {
        #expect(UploadError.from(statusCode: 404, body: Data(), bucket: "b") == .bucketNotFound(bucket: "b"))
        #expect(UploadError.from(statusCode: 403, body: Data(), bucket: "b") == .accessDenied(message: nil))
        #expect(UploadError.from(statusCode: 301, body: Data(), bucket: "b") == .wrongRegionOrEndpoint(message: nil))
        #expect(UploadError.from(statusCode: 503, body: Data(), bucket: "b").isRetryable)
        #expect(!UploadError.signatureMismatch.isRetryable)
    }

    @Test func mapsTransportErrors() {
        #expect(UploadError.from(CancellationError()) == .cancelled)
        #expect(UploadError.from(URLError(.cancelled)) == .cancelled)
        #expect(UploadError.from(UploadError.clockSkew) == .clockSkew)
        guard case .network(let code, _) = UploadError.from(URLError(.timedOut)) else {
            Issue.record("expected network error")
            return
        }
        #expect(code == .timedOut)
    }

    @Test func everyErrorHasAMessage() {
        let errors: [UploadError] = [
            .invalidConfiguration(.bucket("Enter a bucket name.")), .missingSecret,
            .fileNotReadable(URL(fileURLWithPath: "/x.mp4")), .invalidAccessKeyID, .signatureMismatch,
            .accessDenied(message: nil), .bucketNotFound(bucket: "b"), .wrongRegionOrEndpoint(message: nil),
            .clockSkew, .network(code: .timedOut, message: "timed out"), .cancelled,
            .server(statusCode: 500, code: "InternalError", message: "boom"),
        ]
        for error in errors {
            #expect(!(error.errorDescription ?? "").isEmpty)
        }
    }
}
