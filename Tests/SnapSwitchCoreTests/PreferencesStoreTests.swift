import Foundation
import Testing
@testable import SnapSwitchCore

@Suite("PreferencesStore")
struct PreferencesStoreTests {
    @Test("Round-trips config to disk and recovers gracefully from corrupt JSON")
    func roundTripAndRecovery() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapSwitchTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let configURL = tmpDir.appendingPathComponent("config.json")
        let store = PreferencesStore(fileURL: configURL)

        #expect(store.load() == .default)

        var custom = SwitcherConfig.default
        custom.apparitionDelayMs = 80
        custom.displayMode = .thumbnails
        custom.spaceScope = .currentSpace
        custom.spaceBackendMode = .standardFallback
        try store.save(custom)

        #expect(store.load() == custom)

        try Data("not valid json".utf8).write(to: configURL)
        #expect(store.load() == .default)
    }
}
