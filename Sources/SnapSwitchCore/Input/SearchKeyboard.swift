import Carbon.HIToolbox
import Foundation

@MainActor
enum SearchKeyboard {
    // Translate the physical key using the current layout without the switcher's
    // held modifiers. This is only called inside explicit search mode.
    static func text(key: UInt16, shift: Bool) -> String {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return "" }
        var state: UInt32 = 0
        var count = 0
        var chars = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self),
                                    key, UInt16(kUCKeyActionDown), shift ? 2 : 0, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, chars.count, &count, &chars)
        guard status == noErr else { return "" }
        return String(decoding: chars.prefix(count), as: UTF16.self)
            .filter { !$0.isNewline && !$0.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.generalCategory == .privateUse }) }
    }
}
