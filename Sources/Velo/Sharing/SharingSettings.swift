import Foundation
import VeloCore

/// Persists the user's storage configuration (UserDefaults) and secret (Keychain).
@MainActor
final class SharingSettings: ObservableObject {
    private static let key = "storageConfiguration.v1"
    private static let sharePageKey = "uploadSharePage.v1"
    private let defaults: UserDefaults
    let secrets: SecretStore

    @Published private(set) var configuration: StorageConfiguration?
    @Published var uploadSharePage: Bool {
        didSet { defaults.set(uploadSharePage, forKey: Self.sharePageKey) }
    }

    init(defaults: UserDefaults = .standard, secrets: SecretStore = KeychainSecretStore()) {
        self.defaults = defaults
        self.secrets = secrets
        if defaults.object(forKey: Self.sharePageKey) == nil {
            uploadSharePage = true
        } else {
            uploadSharePage = defaults.bool(forKey: Self.sharePageKey)
        }
        if let data = defaults.data(forKey: Self.key) {
            configuration = try? JSONDecoder().decode(StorageConfiguration.self, from: data)
        }
    }

    var isConfigured: Bool {
        guard let configuration else { return false }
        return (try? secrets.secret(for: configuration.secretAccount)) != nil
    }

    func save(_ configuration: StorageConfiguration, secret: String?) throws {
        try configuration.validate()
        if let secret, !secret.isEmpty {
            try secrets.setSecret(secret, for: configuration.secretAccount)
        }
        // Drop the old secret if the account changed.
        if let old = self.configuration, old.secretAccount != configuration.secretAccount {
            try? secrets.removeSecret(for: old.secretAccount)
        }
        defaults.set(try JSONEncoder().encode(configuration), forKey: Self.key)
        self.configuration = configuration
    }

    func remove() {
        if let configuration { try? secrets.removeSecret(for: configuration.secretAccount) }
        defaults.removeObject(forKey: Self.key)
        configuration = nil
    }

    func makeUploader() throws -> S3Uploader {
        guard let configuration else { throw UploadError.missingSecret }
        return try S3Uploader(configuration: configuration, secretStore: secrets)
    }
}

/// Remembers where a recording was shared (`<name>.share.json`) so its link can be
/// copied again or revoked later.
struct ShareRecord: Codable, Equatable {
    var key: String
    var pageKey: String?
    var url: URL
    var sharedAt: Date

    static func sidecarURL(for videoURL: URL) -> URL {
        let base = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent(base + ".share.json")
    }

    static func read(for videoURL: URL) -> ShareRecord? {
        guard let data = try? Data(contentsOf: sidecarURL(for: videoURL)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ShareRecord.self, from: data)
    }

    func write(for videoURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.sidecarURL(for: videoURL), options: .atomic)
    }

    static func remove(for videoURL: URL) {
        try? FileManager.default.removeItem(at: sidecarURL(for: videoURL))
    }
}
