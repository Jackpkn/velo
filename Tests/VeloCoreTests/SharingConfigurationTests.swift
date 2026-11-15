import Foundation
import Testing
@testable import VeloCore

@Suite("StorageConfiguration")
struct StorageConfigurationTests {
    static func r2(_ edit: (inout StorageConfiguration) -> Void = { _ in }) -> StorageConfiguration {
        var config = StorageConfiguration.cloudflareR2(
            accountID: "0123abcd",
            bucket: "my-videos",
            accessKeyID: "AKIDEXAMPLE",
            publicBaseURL: URL(string: "https://videos.example.com")
        )
        edit(&config)
        return config
    }

    @Test func presetsBuildProviderEndpoints() throws {
        let aws = StorageConfiguration.aws(region: "eu-west-1", bucket: "clips", accessKeyID: "AKID")
        #expect(aws.endpoint.absoluteString == "https://s3.eu-west-1.amazonaws.com")
        #expect(aws.addressingStyle == .virtualHosted)
        try aws.validate()

        let r2 = Self.r2()
        #expect(r2.endpoint.absoluteString == "https://0123abcd.r2.cloudflarestorage.com")
        #expect(r2.region == "auto")
        #expect(r2.addressingStyle == .path)
        try r2.validate()

        let b2 = StorageConfiguration.backblazeB2(region: "us-west-004", bucket: "clips", accessKeyID: "AKID")
        #expect(b2.endpoint.absoluteString == "https://s3.us-west-004.backblazeb2.com")
        try b2.validate()

        let dotted = StorageConfiguration.aws(region: "us-east-1", bucket: "videos.example.com", accessKeyID: "AKID")
        #expect(dotted.addressingStyle == .path)
        try dotted.validate()
    }

    @Test func buildsObjectURLsForBothAddressingStyles() throws {
        let key = "velo/2026/11/velo-2026-11-15-120344-abcdefghij.mp4"
        let path = try Self.r2().objectURL(forKey: key)
        #expect(path.absoluteString == "https://0123abcd.r2.cloudflarestorage.com/my-videos/\(key)")

        let virtual = try StorageConfiguration.aws(region: "us-east-1", bucket: "clips", accessKeyID: "A").objectURL(forKey: key)
        #expect(virtual.absoluteString == "https://clips.s3.us-east-1.amazonaws.com/\(key)")

        let minio = StorageConfiguration(
            endpoint: URL(string: "http://localhost:9000")!, region: "us-east-1",
            bucket: "velo", addressingStyle: .path, accessKeyID: "minio"
        )
        #expect(try minio.objectURL(forKey: "a b/c+d.mp4").absoluteString == "http://localhost:9000/velo/a%20b/c%2Bd.mp4")
    }

    @Test func publicURLUsesBaseOrFallsBackToObjectURL() throws {
        let key = "velo/2026/11/x.mp4"
        #expect(try Self.r2().publicURL(forKey: key).absoluteString == "https://videos.example.com/velo/2026/11/x.mp4")

        let withPath = Self.r2 { $0.publicBaseURL = URL(string: "https://cdn.example.com/media/") }
        #expect(try withPath.publicURL(forKey: key).absoluteString == "https://cdn.example.com/media/velo/2026/11/x.mp4")

        let noBase = Self.r2 { $0.publicBaseURL = nil }
        #expect(try noBase.publicURL(forKey: key) == noBase.objectURL(forKey: key))
    }

    @Test func normalizesPrefix() {
        #expect(Self.r2 { $0.keyPrefix = "velo" }.normalizedKeyPrefix == "velo/")
        #expect(Self.r2 { $0.keyPrefix = "/team/velo//" }.normalizedKeyPrefix == "team/velo/")
        #expect(Self.r2 { $0.keyPrefix = "" }.normalizedKeyPrefix == "")
        #expect(Self.r2 { $0.keyPrefix = " / " }.normalizedKeyPrefix == "")
    }

    @Test func secretAccountIncludesHost() {
        #expect(Self.r2().secretAccount == "AKIDEXAMPLE@0123abcd.r2.cloudflarestorage.com")
    }

    @Test(arguments: [
        ("s3.amazonaws.com", "endpoint"),
        ("ftp://s3.amazonaws.com", "endpoint"),
        ("https://0123abcd.r2.cloudflarestorage.com/my-videos", "endpoint"),
        ("https://user:pw@s3.example.com", "endpoint"),
        ("https://s3.example.com?x=1", "endpoint"),
    ])
    func rejectsBadEndpoints(endpoint: String, field: String) {
        let config = Self.r2 { $0.endpoint = URL(string: endpoint)! }
        #expect(throws: StorageConfigurationError.self) { try config.validate() }
    }

    @Test func endpointPathErrorExplainsTheFix() {
        let config = Self.r2 { $0.endpoint = URL(string: "https://0123abcd.r2.cloudflarestorage.com/my-videos")! }
        #expect {
            try config.validate()
        } throws: { error in
            guard case .endpoint(let message) = error as? StorageConfigurationError else { return false }
            return message.contains("/my-videos") && message.contains("bucket")
        }
    }

    @Test(arguments: ["", "ab", "My-Videos", "-videos", "videos-", "vid..eos", "vid_eos", String(repeating: "a", count: 64)])
    func rejectsBadBucketNames(bucket: String) {
        let config = Self.r2 { $0.bucket = bucket }
        #expect(throws: StorageConfigurationError.self) { try config.validate() }
    }

    @Test func rejectsDottedBucketWithVirtualHostsOverHTTPS() {
        let config = Self.r2 { $0.bucket = "a.b.c"; $0.addressingStyle = .virtualHosted }
        #expect(throws: StorageConfigurationError.self) { try config.validate() }
    }

    @Test func rejectsOtherBadFields() {
        let cases: [StorageConfiguration] = [
            Self.r2 { $0.region = "" },
            Self.r2 { $0.region = "US East" },
            Self.r2 { $0.keyPrefix = "velo/../secrets" },
            Self.r2 { $0.keyPrefix = "my videos" },
            Self.r2 { $0.publicBaseURL = URL(string: "videos.example.com") },
            Self.r2 { $0.publicBaseURL = URL(string: "https://videos.example.com/?token=1") },
            Self.r2 { $0.accessKeyID = "" },
            Self.r2 { $0.accessKeyID = "wJalrXUtnFEMI/K7MDENG" },
        ]
        for config in cases {
            #expect(throws: StorageConfigurationError.self) { try config.validate() }
        }
    }

    @Test func errorsHaveReadableDescriptions() {
        let error: Error = StorageConfigurationError.bucket("Enter a bucket name.")
        #expect(error.localizedDescription == "Enter a bucket name.")
    }

    @Test func roundTripsThroughJSONWithoutSecret() throws {
        let config = Self.r2()
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(StorageConfiguration.self, from: data) == config)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.lowercased().contains("secret"))
    }

    @Test func decodesWithMissingOptionalKeys() throws {
        let json = #"{"endpoint": "https://s3.us-east-1.amazonaws.com", "region": "us-east-1", "bucket": "clips", "accessKeyID": "AKID"}"#
        let config = try JSONDecoder().decode(StorageConfiguration.self, from: Data(json.utf8))
        #expect(config.keyPrefix == "velo/")
        #expect(config.addressingStyle == .virtualHosted)
        #expect(config.publicBaseURL == nil)
    }
}

@Suite("ObjectKeyBuilder")
struct ObjectKeyBuilderTests {
    /// Deterministic generator (SplitMix64) so keys are reproducible in tests.
    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// 2026-11-15 12:03:44 UTC
    static let date = Date(timeIntervalSince1970: 1_794_744_224)
    static let utc = TimeZone(identifier: "UTC")!

    @Test func buildsDatedUnguessableKey() throws {
        var generator = SeededGenerator(state: 42)
        let key = ObjectKeyBuilder(timeZone: Self.utc)
            .key(forFileNamed: "Velo 2026-11-15 at 12.03.44.mp4", date: Self.date, using: &generator)

        let prefix = "velo/2026/11/velo-2026-11-15-120344-"
        #expect(key.hasPrefix(prefix))
        #expect(key.hasSuffix(".mp4"))
        let random = key.dropFirst(prefix.count).dropLast(4)
        #expect(random.count == 10)
        #expect(random.allSatisfy { ObjectKeyBuilder.alphabet.contains($0) })
        // The title never appears in the key.
        #expect(!key.contains(" "))
        #expect(!key.contains("at"))
    }

    @Test func isDeterministicForInjectedRandomness() {
        let builder = ObjectKeyBuilder(timeZone: Self.utc)
        var a = SeededGenerator(state: 7)
        var b = SeededGenerator(state: 7)
        var c = SeededGenerator(state: 8)
        let first = builder.key(forFileNamed: "x.mp4", date: Self.date, using: &a)
        #expect(first == builder.key(forFileNamed: "x.mp4", date: Self.date, using: &b))
        #expect(first != builder.key(forFileNamed: "x.mp4", date: Self.date, using: &c))
    }

    @Test func systemRandomKeysDiffer() {
        let builder = ObjectKeyBuilder()
        let keys = Set((0..<50).map { _ in builder.key(forFileNamed: "x.mp4", date: Self.date) })
        #expect(keys.count == 50)
    }

    @Test func respectsTimeZoneAndPrefix() {
        var generator = SeededGenerator(state: 1)
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let key = ObjectKeyBuilder(prefix: "/team/", timeZone: tokyo)
            .key(forFileNamed: "x.mov", date: Self.date, using: &generator)
        #expect(key.hasPrefix("team/2026/11/velo-2026-11-15-210344-"))
        #expect(key.hasSuffix(".mov"))

        let root = ObjectKeyBuilder(prefix: "", timeZone: Self.utc)
            .key(forFileNamed: "x.mp4", date: Self.date, using: &generator)
        #expect(root.hasPrefix("2026/11/velo-"))
    }

    @Test func sanitizesExtension() {
        #expect(ObjectKeyBuilder.fileExtension(of: "a.MP4") == "mp4")
        #expect(ObjectKeyBuilder.fileExtension(of: "noext") == "mp4")
        #expect(ObjectKeyBuilder.fileExtension(of: "weird.m p4") == "mp4")
        #expect(ObjectKeyBuilder.fileExtension(of: "a.verylongextension") == "mp4")
        #expect(ObjectKeyBuilder.contentType(forFileNamed: "a.mp4") == "video/mp4")
        #expect(ObjectKeyBuilder.contentType(forFileNamed: "a.mov") == "video/quicktime")
    }

    @Test func keysNeedNoEscaping() {
        let key = ObjectKeyBuilder().key(forFileNamed: "Ünïcode name.mp4", date: Self.date)
        #expect(SigV4Signer.uriEncode(key, keepSlash: true) == key)
    }
}

@Suite("SecretStore")
struct SecretStoreTests {
    @Test func inMemoryStoreRoundTrips() throws {
        let store = InMemorySecretStore()
        #expect(try store.secret(for: "a") == nil)
        try store.setSecret("one", for: "a")
        try store.setSecret("two", for: "a")
        #expect(try store.secret(for: "a") == "two")
        try store.removeSecret(for: "a")
        try store.removeSecret(for: "a") // removing twice is fine
        #expect(try store.secret(for: "a") == nil)
        #expect(throws: SecretStoreError.emptySecret) { try store.setSecret("", for: "a") }
    }

    @Test func keychainStoreUsesVeloService() {
        #expect(KeychainSecretStore().service == "app.velo.Velo.storage")
    }
}
