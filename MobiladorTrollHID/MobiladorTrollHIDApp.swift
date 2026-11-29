// language: Swift, file: MobiladorTrollHID/MobiladorTrollHIDApp.swift, target: iOS 14.0+ (TrollStore)
import SwiftUI

@main
struct MobiladorTrollHIDApp: App {
    @StateObject private var server = HIDServer()

    var body: some Scene {
        WindowGroup {
            TrollHIDContentView(server: server)
                .onAppear {
                    server.start()
                }
        }
    }
}

struct TrollHIDContentView: View {
    @ObservedObject var server: HIDServer

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.09)
                .edgesIgnoringSafeArea(.all)

            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Text("MOBILADOR TROLL HID")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.16, green: 0.90, blue: 1.0))
                    Text("Cầu nối cảm ứng đa điểm 5 ngón cho iOS 14.0 – 17.0")
                        .font(.system(size: 13))
                        .foregroundColor(Color(white: 0.72))
                }
                .padding(.top, 24)

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Circle()
                            .fill(server.isConnected ? Color.green : (server.isListening ? Color.yellow : Color.red))
                            .frame(width: 12, height: 12)
                        Text(server.isConnected ? "ĐÃ KẾT NỐI PC (USB)" : (server.isListening ? "ĐANG CHỜ PC..." : "CHƯA CHẠY"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                        Spacer()
                        Text("Port 27184")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Color(red: 0.16, green: 0.90, blue: 1.0))
                    }

                    Text(server.statusText)
                        .font(.system(size: 13))
                        .foregroundColor(Color(white: 0.80))

                    HStack {
                        Text("IOHID Entitlement:")
                            .font(.system(size: 13))
                            .foregroundColor(Color(white: 0.65))
                        Spacer()
                        Text(IOHIDBridge.shared().ready ? "SẴN SÀNG" : "THIẾU QUYỀN")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(IOHIDBridge.shared().ready ? .green : .red)
                    }

                    HStack {
                        Text("Touch SenderID:")
                            .font(.system(size: 13))
                            .foregroundColor(Color(white: 0.65))
                        Spacer()
                        Text(String(format: "0x%llX", IOHIDBridge.shared().senderID))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(red: 0.16, green: 0.90, blue: 1.0))
                    }

                    HStack {
                        Text("Gói cảm ứng đã nhận:")
                            .font(.system(size: 13))
                            .foregroundColor(Color(white: 0.65))
                        Spacer()
                        Text("\(server.packetsReceived)")
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                    }
                }
                .padding(16)
                .background(Color(red: 0.08, green: 0.11, blue: 0.18))
                .cornerRadius(14)

                Toggle("Giữ chạy nền khi chuyển sang game", isOn: $server.keepAliveEnabled)
                    .foregroundColor(.white)
                    .padding(14)
                    .background(Color(red: 0.08, green: 0.11, blue: 0.18))
                    .cornerRadius(12)

                Button(action: {
                    server.sendTestTap()
                }) {
                    Text("Test chạm giữa màn hình")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color(red: 0.04, green: 0.54, blue: 0.94))
                        .cornerRadius(10)
                }

                Spacer()

                Text("Mở app này 1 lần, cắm cáp USB vào PC mở MobiladorCore rồi chuyển sang Free Fire / PUBG để chơi.")
                    .font(.system(size: 12))
                    .foregroundColor(Color(white: 0.60))
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 16)
            }
            .padding(.horizontal, 20)
        }
    }
}
