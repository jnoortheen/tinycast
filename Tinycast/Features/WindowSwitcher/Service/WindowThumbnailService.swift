import AppKit
import ScreenCaptureKit

struct AltTabThumbnailCache: Sendable {
    struct Entry: Sendable {
        let image: CGImage
        let title: String
        let size: CGSize
    }

    let capacity: Int
    private var entries: [UInt32: Entry] = [:]
    private var lruOrder: [UInt32] = []

    init(capacity: Int = 24) {
        self.capacity = max(1, capacity)
    }

    var count: Int { entries.count }
    var cachedIDs: [UInt32] { lruOrder }

    mutating func image(for windowID: UInt32) -> CGImage? {
        guard let entry = entries[windowID] else { return nil }
        touch(windowID)
        return entry.image
    }

    func needsCapture(windowID: UInt32, title: String, size: CGSize?) -> Bool {
        guard let entry = entries[windowID] else { return true }
        if entry.title != title { return true }
        if let size, entry.size != .zero {
            return abs(entry.size.width - size.width) > 2 || abs(entry.size.height - size.height) > 2
        }
        return false
    }

    mutating func insert(_ image: CGImage, for windowID: UInt32, title: String = "", size: CGSize = .zero) {
        entries[windowID] = Entry(image: image, title: title, size: size)
        touch(windowID)
        while lruOrder.count > capacity {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }

    mutating func remove(windowID: UInt32) {
        entries.removeValue(forKey: windowID)
        lruOrder.removeAll { $0 == windowID }
    }

    mutating func prune(keeping liveIDs: Set<UInt32>) {
        lruOrder.removeAll { id in
            guard !liveIDs.contains(id) else { return false }
            entries.removeValue(forKey: id)
            return true
        }
    }

    mutating func clear() {
        entries.removeAll()
        lruOrder.removeAll()
    }

    private mutating func touch(_ windowID: UInt32) {
        lruOrder.removeAll { $0 == windowID }
        lruOrder.append(windowID)
    }
}

@MainActor
final class WindowThumbnailService {
    struct CaptureTarget: Sendable {
        let windowID: UInt32
        let title: String
        let size: CGSize
    }

    private var cache = AltTabThumbnailCache(capacity: 24)
    private var captureTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    func cachedImage(for windowID: UInt32) -> NSImage? {
        guard let cgImage = cache.image(for: windowID) else { return nil }
        return Self.nsImage(from: cgImage)
    }

    func needsCapture(windowID: UInt32, title: String, size: CGSize?) -> Bool {
        cache.needsCapture(windowID: windowID, title: title, size: size)
    }

    func captureThumbnails(
        for targets: [CaptureTarget],
        maxPixelDimension: Int = 440,
        onImage: @escaping @MainActor (UInt32, NSImage) -> Void
    ) {
        cancelCapture()
        guard Permissions.hasScreenRecording(), !targets.isEmpty else { return }

        let currentGeneration = generation
        let targetsByID = Dictionary(uniqueKeysWithValues: targets.map { ($0.windowID, $0) })
        let windowIDs = targets.map(\.windowID)
        captureTask = Task { [weak self] in
            await Self.captureBatch(
                windowIDs: windowIDs,
                maxPixelDimension: maxPixelDimension
            ) { windowID, cgImage in
                guard let self, self.generation == currentGeneration else { return }
                let target = targetsByID[windowID]
                self.cache.insert(
                    cgImage, for: windowID, title: target?.title ?? "", size: target?.size ?? .zero)
                onImage(windowID, Self.nsImage(from: cgImage))
            }
        }
    }

    func cancelCapture() {
        generation &+= 1
        captureTask?.cancel()
        captureTask = nil
    }

    func evict(windowID: UInt32) {
        cache.remove(windowID: windowID)
    }

    func prune(keeping liveIDs: Set<UInt32>) {
        cache.prune(keeping: liveIDs)
    }

    func clear() {
        cancelCapture()
        cache.clear()
    }

    private static func nsImage(from cgImage: CGImage) -> NSImage {
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    @concurrent
    private static func captureBatch(
        windowIDs: [UInt32],
        maxPixelDimension: Int,
        onFrame: @escaping @MainActor @Sendable (UInt32, CGImage) -> Void
    ) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false)
        else { return }
        guard !Task.isCancelled else { return }

        var windowsByID: [UInt32: SCWindow] = [:]
        windowsByID.reserveCapacity(content.windows.count)
        for window in content.windows {
            windowsByID[window.windowID] = window
        }

        for windowID in windowIDs {
            if Task.isCancelled { return }
            guard let scWindow = windowsByID[windowID],
                scWindow.frame.width > 1, scWindow.frame.height > 1
            else { continue }

            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            let scale = min(
                1.0,
                Double(maxPixelDimension) / max(scWindow.frame.width, scWindow.frame.height))
            config.width = max(1, Int((scWindow.frame.width * scale).rounded()))
            config.height = max(1, Int((scWindow.frame.height * scale).rounded()))
            config.showsCursor = false
            config.scalesToFit = true

            guard let cgImage = try? await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: config)
            else { continue }
            if Task.isCancelled { return }
            await onFrame(windowID, cgImage)
        }
    }
}
