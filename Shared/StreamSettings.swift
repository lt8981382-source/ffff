// language: Swift 5.9, file: ios_sender/Shared/StreamSettings.swift, target: iOS 16+
import Foundation

struct StreamSettings {
    static let appGroupId = "group.com.mobilador.sender"
    static let defaultPort: UInt16 = 7788

    var maxLongEdge: Int32   // 0 = native, 1280 = 720p, 1920 = 1080p
    var bitrateMbps: Int32   // 8..24 Mbps
    var targetFps: Int32     // 30 or 60 (ReplayKit system broadcast caps at 60fps on iOS)

    static let `default` = StreamSettings(maxLongEdge: 1920, bitrateMbps: 16, targetFps: 60)

    private static func store() -> UserDefaults {
        UserDefaults(suiteName: appGroupId) ?? UserDefaults.standard
    }

    static func load() -> StreamSettings {
        let ud = store()
        let edge = ud.object(forKey: "mobv_max_long_edge") as? Int ?? 1920
        let mbps = ud.object(forKey: "mobv_bitrate_mbps") as? Int ?? 16
        let fps = ud.object(forKey: "mobv_target_fps") as? Int ?? 60
        return StreamSettings(
            maxLongEdge: Int32(edge),
            bitrateMbps: Int32(min(max(mbps, 4), 35)),
            targetFps: Int32(min(max(fps, 30), 60))
        )
    }

    func save() {
        let ud = Self.store()
        ud.set(Int(maxLongEdge), forKey: "mobv_max_long_edge")
        ud.set(Int(bitrateMbps), forKey: "mobv_bitrate_mbps")
        ud.set(Int(targetFps), forKey: "mobv_target_fps")
    }
}
