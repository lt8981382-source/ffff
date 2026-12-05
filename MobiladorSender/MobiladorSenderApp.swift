// language: Swift 5.9, file: ios_sender/MobiladorSender/MobiladorSenderApp.swift, target: iOS 14.0+
import SwiftUI

@main
struct MobiladorSenderApp: App {
    @StateObject private var hidServer = HIDServer()

    var body: some Scene {
        WindowGroup {
            ContentView(hidServer: hidServer)
                .onAppear {
                    hidServer.start()
                }
        }
    }
}
