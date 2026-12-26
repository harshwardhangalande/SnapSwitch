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
        custom.overrideCommandTab = false
        custom.apparitionDelayMs = 80
        custom.displayMode = .iconsAndTitles
        custom.spaceScope = .currentSpace
        custom.spaceBackendMode = .standardFallback
        custom.appIconStyle = .light
        custom.privacyBlur = PrivacyBlurConfig(
            enabled: true,
            autoDetectScreenSharing: false,
            enabledCategories: [.messages, .passwords],
            customRules: ["Slack", "Linear"]
        )
        try store.save(custom)

        #expect(store.load() == custom)

        // Legacy config JSON without `overrideCommandTab`, `appIconStyle`, or `privacyBlur` uses defaults.
        let legacyJSON = """
        {
          "hotkey": {
            "displayLabel": "⌥Tab",
            "keyCode": 48,
            "modifierFlagsRawValue": 524288
          },
          "apparitionDelayMs": 120,
          "displayMode": "thumbnails"
        }
        """
        try Data(legacyJSON.utf8).write(to: configURL)
        let migrated = store.load()
        #expect(migrated.hotkey == .optionTab)
        #expect(migrated.overrideCommandTab == true)
        #expect(migrated.appIconStyle == .auto)
        #expect(migrated.privacyBlur == .default)
        #expect(migrated.activeHotkeys == [.optionTab, .commandTab])
        #expect(migrated.hotkeySummaryLabel == "⌥Tab + ⌘Tab")

        try Data("not valid json".utf8).write(to: configURL)
        #expect(store.load() == .default)
    }
}
