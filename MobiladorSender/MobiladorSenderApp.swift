// language: Swift 5.9, file: ios_sender/MobiladorSender/MobiladorSenderApp.swift, target: iOS 14.0+
import SwiftUI

@main
struct MobiladorSenderApp: App {
    @StateObject private var hidServer = HIDServer()

    var body: some Scene {
        WindowGroup {
            ContentView(hidServer: hidServer)
                .onAppear {
                    // Only start local TrollStore HID server (Port 27184 + IOKit + Audio KeepAlive) on iOS < 17.4!
                    // On iOS 17.4-27.x, PC CoreDevice drives HID natively; skipping IOKit/Audio avoids ReplayKit conflicts & resprings.
                    let v = ProcessInfo.processInfo.operatingSystemVersion
                    if v.majorVersion < 17 || (v.majorVersion == 17 && v.minorVersion < 4) {
                        hidServer.start()
                    }
                }
        }
    }
}
