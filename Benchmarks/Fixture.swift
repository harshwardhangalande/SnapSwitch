// Disposable, unprivileged AppKit target. Only report our own key-window events.
import AppKit

let app = NSApplication.shared
let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as! String
let directory = Bundle.main.bundleURL.deletingLastPathComponent()
let args = CommandLine.arguments
let count = min(60, max(1, Int(args.last ?? "") ?? 1))
var targets: [NSWindow] = []
final class ReopenDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        targets.last?.makeKeyAndOrderFront(nil)
        return false
    }
}
let delegate = ReopenDelegate()
if args.contains("windowless") { app.delegate = delegate }
app.setActivationPolicy(.regular)
app.finishLaunching()
for n in (1...count).reversed() {
    let w = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 440,height: 240),
                     styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    w.tabbingMode = .disallowed
    w.isReleasedWhenClosed = false
    w.title = "\(name) \(n)"
    w.collectionBehavior = [.fullScreenPrimary]
    w.center()
    let label = NSTextField(labelWithString: "Window switching test  ·  \(name.suffix(1))\(n)")
    label.alignment = .center
    label.frame = NSRect(x: 0, y: 112, width: 440, height: 24)
    label.autoresizingMask = [.width, .minYMargin, .maxYMargin]
    if args.contains("markers"), let screen = NSScreen.screens.first {
        let frame = screen.frame
        let width = floor(frame.width * 0.40) * 2
        w.setFrame(NSRect(x: frame.midX - width / 2, y: frame.midY - 160, width: width, height: 320), display: false)
        let markers = MarkerView(frame: w.contentView!.bounds)
        markers.reversed = name.hasSuffix("B")
        markers.autoresizingMask = [.width, .height]
        w.contentView?.addSubview(markers)
    } else {
        w.contentView?.addSubview(label)
    }
    let stamp = directory.appendingPathComponent("\(name).key")
    _ = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                           object: w, queue: .main) { _ in
        let time = DispatchTime.now().uptimeNanoseconds
        try? Data("\(n) \(time)".utf8).write(to: stamp, options: .atomic)
    }
    if !args.contains("windowless") { w.orderFront(nil) }
    targets.append(w)
}
if args.contains("windowless") {
    app.run()
    exit(0)
}
app.activate()
if count > 1 {
    targets[count - 2].makeKeyAndOrderFront(nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
        targets.last!.makeKeyAndOrderFront(nil)
    }
} else {
    targets.last!.makeKeyAndOrderFront(nil)
}
if args.contains("fullscreen") { targets.last!.toggleFullScreen(nil) }
app.run()

final class MarkerView: NSView {
    var reversed = false
    override func draw(_ dirtyRect: NSRect) {
        let left = NSColor(srgbRed: 0.79, green: 0.19, blue: 0.12, alpha: 1)
        let right = NSColor(srgbRed: 0.09, green: 0.22, blue: 0.81, alpha: 1)
        (reversed ? right : left).setFill()
        NSRect(x: 0, y: 0, width: bounds.midX, height: bounds.height).fill()
        (reversed ? left : right).setFill()
        NSRect(x: bounds.midX, y: 0, width: bounds.midX, height: bounds.height).fill()
    }
}
