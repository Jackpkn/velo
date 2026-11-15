import Foundation
import VeloCore

/// Persists `RecordingOptions` in UserDefaults.
@MainActor
final class OptionsStore: ObservableObject {
    private static let key = "recordingOptions.v1"
    private let defaults: UserDefaults

    @Published var options: RecordingOptions {
        didSet { save() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(RecordingOptions.self, from: data) {
            options = decoded
        } else {
            options = RecordingOptions()
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(options) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
