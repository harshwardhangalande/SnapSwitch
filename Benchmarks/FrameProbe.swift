// Read only an eight-point horizontal strip. Never retain pixels, audio or window titles.
import AppKit
import CoreMedia
@preconcurrency import ScreenCaptureKit
import os

final class FrameProbe: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Frame {
        let time: UInt64
        let marker: Int?
    }

    private let frames = OSAllocatedUnfairLock(initialState: [Frame]())
    private let received = OSAllocatedUnfairLock(initialState: 0)
    var diagnosis: String {
        let count = received.withLock { $0 }
        return frames.withLock { "buffers \(count) complete \($0.count) marker \($0.last?.marker ?? -1)" }
    }
    private var stream: SCStream?
    private let nsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    @MainActor func begin() async throws {
        guard CGPreflightScreenCaptureAccess(), NSScreen.screens.count == 1 else {
            throw Trial.Failure("Frame probe requires screen access and a single display")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let d = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
            throw Trial.Failure("Missing main display")
        }
        let filter = SCContentFilter(display: d, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: 0, y: d.height / 2 - 4, width: d.width, height: 8)
        config.width = d.width
        config.height = 8
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.capturesAudio = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        config.scalesToFit = true
        config.queueDepth = 5
        let capture = SCStream(filter: filter, configuration: config, delegate: nil)
        try capture.addStreamOutput(self, type: .screen,
                                    sampleHandlerQueue: DispatchQueue(label: "benchmark.frames", qos: .userInitiated))
        try await capture.startCapture()
        stream = capture
    }

    @MainActor func stop() {
        stream?.stopCapture(completionHandler: nil)
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        received.withLock { $0 += 1 }
        guard type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first,
              let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let hostTime = info[.displayTime] as? UInt64,
              let buffer = sample.imageBuffer, CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let width = CVPixelBufferGetWidth(buffer)
        let row = base.advanced(by: CVPixelBufferGetBytesPerRow(buffer) * (CVPixelBufferGetHeight(buffer) / 2))
        let marker = Self.classify(width: width) { x in
            let b = row.load(fromByteOffset: x * 4, as: UInt8.self)
            let r = row.load(fromByteOffset: x * 4 + 2, as: UInt8.self)
            return Int(r) - Int(b)
        }
        let frame = Frame(time: UInt64(Double(hostTime) * nsPerTick), marker: marker)
        frames.withLock { $0.append(frame) }
    }

    // Opposing red/blue halves meet at the screen center. Sample both sides of
    // the seam and two distant points to reject partially slid test windows.
    static func classify(width: Int, difference: (Int) -> Int) -> Int? {
        guard width >= 100 else { return nil }
        let center = width / 2
        let sign = difference(center - 3) > 0 ? 1 : -1
        for dx in [3, width / 6, width / 3] {
            guard sign * difference(center - dx) > 75, sign * difference(center + dx) < -75 else { return nil }
        }
        return sign > 0 ? 0 : 1
    }

    func arm(source: Int) -> Bool {
        frames.withLock { frames in
            guard let last = frames.last, last.marker == source else { return false }
            frames = [last]
            return true
        }
    }

    func settled(start: UInt64, target: Int) -> (Double, Int)? {
        let actual = frames.withLock { $0 }.filter { $0.time >= start }
        guard let last = actual.last, last.marker == target else { return nil }
        let first = (actual.lastIndex { $0.marker != target } ?? -1) + 1
        return (Double(actual[first].time - start) / 1e6, actual.count)
    }
}
