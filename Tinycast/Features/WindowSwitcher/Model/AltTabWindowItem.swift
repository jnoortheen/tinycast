import CoreGraphics
import Foundation

/// One candidate window for the AltTab overlay; holds a sweep handle, never an `AXUIElement`.
struct AltTabWindowItem: Identifiable, Hashable, Sendable {
    let handle: Int
    let windowID: UInt32?
    let pid: Int32
    let bundleID: String
    let appName: String
    let title: String
    let iconURL: URL?
    let iconStamp: Int
    let frame: CGRect?
    var isMinimized: Bool
    var isHidden: Bool
    let isFullScreen: Bool
    let isOnActiveSpace: Bool
    let screenID: UInt32?
    let mruRank: Int

    var id: Int { handle }

    var displayTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? appName : title
    }

    var aspectRatio: CGFloat {
        guard let frame, frame.width > 0, frame.height > 0 else { return 16.0 / 10.0 }
        return min(max(frame.width / frame.height, 0.6), 2.2)
    }
}
