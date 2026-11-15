import SwiftUI
import VeloCore

/// Settings → Sharing: connect your own S3-compatible bucket.
struct SharingSettingsView: View {
    enum Provider: String, CaseIterable, Identifiable {
        case cloudflareR2 = "Cloudflare R2"
        case aws = "Amazon S3"
        case backblaze = "Backblaze B2"
        case custom = "Other (S3-compatible)"
        var id: String { rawValue }
    }

    @ObservedObject var settings: SharingSettings

    @ViewState private var provider: Provider = .cloudflareR2
    @ViewState private var accountID = ""
    @ViewState private var region = ""
    @ViewState private var endpoint = ""
    @ViewState private var bucket = ""
    @ViewState private var accessKeyID = ""
    @ViewState private var secret = ""
    @ViewState private var publicURL = ""
    @ViewState private var pathStyle = true
    @ViewState private var status: Status? = nil
    @ViewState private var isTesting = false

    enum Status: Equatable {
        case success(String)
        case failure(String)
    }

    var body: some View {
        Form {
            Section {
                Text("Share links upload to storage **you** own. Velo never sends your videos anywhere else.")
                    .foregroundStyle(.secondary)
                Picker("Provider", selection: $provider) {
                    ForEach(Provider.allCases) { Text($0.rawValue).tag($0) }
                }
            }

            Section("Bucket") {
                switch provider {
                case .cloudflareR2:
                    TextField("Account ID", text: $accountID, prompt: Text("From the R2 dashboard"))
                case .aws:
                    TextField("Region", text: $region, prompt: Text("us-east-1"))
                case .backblaze:
                    TextField("Region", text: $region, prompt: Text("us-west-004"))
                case .custom:
                    TextField("Endpoint", text: $endpoint, prompt: Text("https://s3.example.com"))
                    TextField("Region", text: $region, prompt: Text("us-east-1"))
                    Toggle("Path-style URLs", isOn: $pathStyle)
                }
                TextField("Bucket", text: $bucket)
                TextField("Public URL", text: $publicURL, prompt: Text("https://videos.example.com"))
                    .help("Where the bucket is publicly readable (custom domain or r2.dev URL). Links are built from this.")
            }

            Section("Credentials") {
                TextField("Access key ID", text: $accessKeyID)
                SecureField("Secret access key", text: $secret, prompt: Text(settings.isConfigured ? "Saved in Keychain" : ""))
                Toggle("Include interactive HTML player page", isOn: $settings.uploadSharePage)
                    .help("Uploads an index.html player with clickable transcript next to your video, and copies that page link.")
            }

            Section {
                HStack {
                    if let status {
                        switch status {
                        case .success(let message): Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        case .failure(let message): Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        }
                    }
                    Spacer()
                    if settings.configuration != nil {
                        Button("Disconnect", role: .destructive) {
                            settings.remove()
                            status = nil
                        }
                    }
                    Button {
                        Task { await saveAndTest() }
                    } label: {
                        if isTesting { ProgressView().controlSize(.small) } else { Text("Save & Test") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting || bucket.isEmpty || accessKeyID.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        // A grouped Form scrolls, so it reports no ideal height of its own;
        // without an explicit height the window collapses to its title bar.
        .frame(width: 480, height: 600)
        .onAppear(perform: populate)
    }

    private func makeConfiguration() throws -> StorageConfiguration {
        let base = publicURL.isEmpty ? nil : URL(string: publicURL)
        let trimmedRegion = region.trimmingCharacters(in: .whitespaces)
        switch provider {
        case .cloudflareR2:
            return .cloudflareR2(accountID: accountID.trimmingCharacters(in: .whitespaces), bucket: bucket, accessKeyID: accessKeyID, publicBaseURL: base)
        case .aws:
            return .aws(region: trimmedRegion.isEmpty ? "us-east-1" : trimmedRegion, bucket: bucket, accessKeyID: accessKeyID, publicBaseURL: base)
        case .backblaze:
            return .backblazeB2(region: trimmedRegion, bucket: bucket, accessKeyID: accessKeyID, publicBaseURL: base)
        case .custom:
            guard let url = URL(string: endpoint) else { throw StorageConfigurationError.endpoint("Enter a valid endpoint URL.") }
            return StorageConfiguration(
                endpoint: url, region: trimmedRegion.isEmpty ? "us-east-1" : trimmedRegion, bucket: bucket,
                addressingStyle: pathStyle ? .path : .virtualHosted, publicBaseURL: base, accessKeyID: accessKeyID
            )
        }
    }

    private func saveAndTest() async {
        isTesting = true
        defer { isTesting = false }
        do {
            try settings.save(try makeConfiguration(), secret: secret)
            secret = ""
            let result = try await settings.makeUploader().testConnection()
            status = .success(result.deletedTestObject ? "Connected" : "Connected (can upload, can't delete)")
        } catch {
            let suggestion = (error as? UploadError)?.recoverySuggestion.map { " \($0)" } ?? ""
            status = .failure(error.localizedDescription + suggestion)
        }
    }

    private func populate() {
        guard let config = settings.configuration else { return }
        bucket = config.bucket
        accessKeyID = config.accessKeyID
        publicURL = config.publicBaseURL?.absoluteString ?? ""
        region = config.region
        let host = config.endpoint.host ?? ""
        if host.hasSuffix("r2.cloudflarestorage.com") {
            provider = .cloudflareR2
            accountID = String(host.prefix { $0 != "." })
        } else if host.hasSuffix("amazonaws.com") {
            provider = .aws
        } else if host.hasSuffix("backblazeb2.com") {
            provider = .backblaze
        } else {
            provider = .custom
            endpoint = config.endpoint.absoluteString
            pathStyle = config.addressingStyle == .path
        }
    }
}
