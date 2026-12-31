import AppKit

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
        _ = (targets, maxPixelDimension, onImage)
        cancelCapture()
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
}
