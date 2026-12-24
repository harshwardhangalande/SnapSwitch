import Foundation

public struct PreferencesStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = PreferencesStore.defaultConfigURL()) {
        self.fileURL = fileURL
    }

    public static func defaultConfigURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("SnapSwitch", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    public func load() -> SwitcherConfig {
        guard let data = try? Data(contentsOf: fileURL) else {
            return .default
        }
        let decoder = JSONDecoder()
        guard let config = try? decoder.decode(SwitcherConfig.self, from: data) else {
            return .default
        }
        return config
    }

    public func save(_ config: SwitcherConfig) throws {
        let parent = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: fileURL, options: [.atomic])
    }
}
