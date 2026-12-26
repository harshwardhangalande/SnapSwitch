import CoreGraphics
import Testing
@testable import SnapSwitchCore

@Suite("PrivacyBlur")
struct PrivacyBlurTests {
    private func makeWindow(
        id: WindowID = 1,
        appName: String,
        bundleID: String? = nil,
        title: String = ""
    ) -> WindowItem {
        WindowItem(
            id: id,
            pid: 100,
            appName: appName,
            bundleIdentifier: bundleID,
            title: title,
            bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
            spaceIDs: [1]
        )
    }

    @Test("Matches built-in Messages, Mail, 1Password, WhatsApp, and Banking presets without false positives")
    func matchesDefaultPresets() {
        let config = PrivacyBlurConfig.default

        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Messages", bundleID: "com.apple.MobileSMS", title: "Mom"),
            config: config
        ))
        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Mail", bundleID: "com.apple.mail", title: "Invoice"),
            config: config
        ))
        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Brave", bundleID: "com.brave.Browser", title: "Inbox (3) - Gmail"),
            config: config
        ))
        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "1Password", bundleID: "com.1password.1password", title: "Personal Vault"),
            config: config
        ))
        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", title: "Family Group"),
            config: config
        ))
        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Brave", bundleID: "com.brave.Browser", title: "HDFC NetBanking"),
            config: config
        ))

        // Unrelated dev/productivity windows stay crisp.
        #expect(!PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Zed", bundleID: "dev.zed.Zed", title: "email_parser.swift"),
            config: config
        ))
        #expect(!PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Zed", bundleID: "dev.zed.Zed", title: "StripeWebhook.swift"),
            config: config
        ))
        #expect(!PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "iTerm2", bundleID: "com.googlecode.iterm2", title: "zsh — SnapSwitch"),
            config: config
        ))
    }

    @Test("Respects disabled preset categories and custom rules")
    func respectsCategoryTogglesAndCustomRules() {
        var config = PrivacyBlurConfig(
            enabled: true,
            autoDetectScreenSharing: false,
            enabledCategories: [.passwords],
            customRules: PrivacyBlurConfig.parseCustomRules(from: "Slack, com.notion, SecretDoc, slack")
        )
        #expect(config.customRules == ["Slack", "com.notion", "SecretDoc"])

        #expect(!PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Messages", bundleID: "com.apple.MobileSMS", title: "Chat"),
            config: config
        ))
        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "1Password", bundleID: "com.1password.1password", title: "Vault"),
            config: config
        ))
        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Notion", bundleID: "com.notion.id", title: "Roadmap"),
            config: config
        ))
        #expect(PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "Brave", bundleID: "com.brave.Browser", title: "SecretDoc - Google Docs"),
            config: config
        ))

        config.enabledCategories = []
        #expect(!PrivacyBlurMatcher.shouldBlur(
            makeWindow(appName: "1Password", bundleID: "com.1password.1password", title: "Vault"),
            config: config
        ))
    }

    @Test("ScreenShareDetector ignores idle screencaptureui and flags active sharing indicators")
    func screenShareDetectionAccuracy() {
        let idleApps = [
            RunningAppDescriptor(pid: 10, bundleIdentifier: "com.apple.ScreenTimeWidgetApplication.ScreenTimeWidgetExtension", name: "Screen Time"),
            RunningAppDescriptor(pid: 20, bundleIdentifier: "com.apple.screencaptureui", name: "Screenshot"),
            RunningAppDescriptor(pid: 30, bundleIdentifier: "us.zoom.xos", name: "zoom.us")
        ]
        let idleWindows = [
            OnScreenWindowDescriptor(pid: 30, ownerName: "zoom.us", title: "Zoom Workplace", layer: 0, bounds: CGRect(x: 0, y: 0, width: 1000, height: 700))
        ]
        #expect(!ScreenShareDetector.evaluate(runningApps: idleApps, onScreenWindows: idleWindows, selfPID: 999))

        // Active macOS ScreensharingAgent
        let agentApps = idleApps + [
            RunningAppDescriptor(pid: 40, bundleIdentifier: "com.apple.ScreensharingAgent", name: "Screen Sharing")
        ]
        #expect(ScreenShareDetector.evaluate(runningApps: agentApps, onScreenWindows: idleWindows, selfPID: 999))

        // Active browser sharing banner
        let sharingWindows = idleWindows + [
            OnScreenWindowDescriptor(pid: 50, ownerName: "Brave", title: "Brave is sharing your screen", layer: 3, bounds: CGRect(x: 400, y: 800, width: 320, height: 36))
        ]
        #expect(ScreenShareDetector.evaluate(runningApps: idleApps, onScreenWindows: sharingWindows, selfPID: 999))

        // Active Zoom share toolbar overlay
        let zoomShareWindows = idleWindows + [
            OnScreenWindowDescriptor(pid: 30, ownerName: "zoom.us", title: "Zoom Share Toolbar", layer: 25, bounds: CGRect(x: 300, y: 20, width: 400, height: 42))
        ]
        #expect(ScreenShareDetector.evaluate(runningApps: idleApps, onScreenWindows: zoomShareWindows, selfPID: 999))

        // Active screencaptureui recording bar
        let recordingWindows = idleWindows + [
            OnScreenWindowDescriptor(pid: 20, ownerName: "Screenshot", title: "Screen Recording Control Bar", layer: 25, bounds: CGRect(x: 500, y: 100, width: 200, height: 40))
        ]
        #expect(ScreenShareDetector.evaluate(runningApps: idleApps, onScreenWindows: recordingWindows, selfPID: 999))
    }
}
