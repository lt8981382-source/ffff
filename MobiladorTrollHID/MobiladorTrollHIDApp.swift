// language: Swift, file: MobiladorTrollHID/MobiladorTrollHIDApp.swift, target: iOS 14.0-17.0 (TrollStore)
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
    @State private var lastTouchStatus = "Chưa có chạm nào (bấm nút Test bên dưới)"
    @State private var touchHitCount: Int = 0
    @State private var padCenterNorm = CGPoint(x: 0.5, y: 0.65)

    var body: some View {
        GeometryReader { rootGeo in
            ZStack {
                Color(red: 0.04, green: 0.05, blue: 0.09)
                    .edgesIgnoringSafeArea(.all)

                ScrollView {
                    VStack(spacing: 14) {
                        VStack(spacing: 4) {
                            Text("MOBILADOR X HID")
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                                .foregroundColor(Color(red: 0.16, green: 0.90, blue: 1.0))
                            Text("Cầu nối cảm ứng 10 ngón cho iOS 14.0 – 17.0 (TrollStore)")
                                .font(.system(size: 12))
                                .foregroundColor(Color(white: 0.72))
                        }
                        .padding(.top, 16)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Circle()
                                    .fill(server.isConnected ? Color.green : (server.isListening ? Color.yellow : Color.red))
                                    .frame(width: 11, height: 11)
                                Text(server.isConnected ? "ĐÃ KẾT NỐI PC (USB)" : (server.isListening ? "ĐANG CHỜ PC..." : "CHƯA CHẠY"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.white)
                                Spacer()
                                Text("Port 27184")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(Color(red: 0.16, green: 0.90, blue: 1.0))
                            }

                            Text(server.statusText)
                                .font(.system(size: 12))
                                .foregroundColor(Color(white: 0.80))

                            HStack {
                                Text("Backend đang chạy:")
                                    .font(.system(size: 12))
                                    .foregroundColor(Color(white: 0.65))
                                Spacer()
                                Text(server.activeBackendName)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(IOHIDBridge.shared().ready ? .green : .red)
                                    .lineLimit(1)
                            }

                            Text(server.diagnosticText)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(Color(white: 0.62))

                            HStack {
                                Text("Gói cảm ứng từ PC:")
                                    .font(.system(size: 12))
                                    .foregroundColor(Color(white: 0.65))
                                Spacer()
                                Text("\(server.packetsReceived)")
                                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                            }
                        }
                        .padding(14)
                        .background(Color(red: 0.08, green: 0.11, blue: 0.18))
                        .cornerRadius(14)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Chế độ gửi cảm ứng (thử đổi nếu game không nhận)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Color(white: 0.78))
                            Picker("Backend", selection: $server.backendMode) {
                                Text("Tự động").tag(0)
                                Text("Kernel HID").tag(1)
                                Text("EventSystem").tag(2)
                            }
                            .pickerStyle(SegmentedPickerStyle())
                        }
                        .padding(12)
                        .background(Color(red: 0.08, green: 0.11, blue: 0.18))
                        .cornerRadius(12)

                        // Interactive verification pad: turns green when synthetic touch ACTUALLY hits UIKit!
                        GeometryReader { padGeo in
                            ZStack {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(touchHitCount > 0 ? Color.green.opacity(0.22) : Color(red: 0.10, green: 0.13, blue: 0.22))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(touchHitCount > 0 ? Color.green : Color(red: 0.16, green: 0.90, blue: 1.0).opacity(0.45), lineWidth: 1.5)
                                    )
                                VStack(spacing: 4) {
                                    Text(touchHitCount > 0 ? "CHẠM ĂN THẬT! (Số lần: \(touchHitCount))" : "Ô KIỂM TRA CẢM ỨNG")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(touchHitCount > 0 ? .green : .white)
                                    Text(lastTouchStatus)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(Color(white: 0.78))
                                }
                                .padding(8)
                            }
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { val in
                                        touchHitCount += 1
                                        lastTouchStatus = String(format: "Nhận chạm tại (%.0f, %.0f)", val.location.x, val.location.y)
                                    }
                            )
                            .onAppear {
                                let f = padGeo.frame(in: .global)
                                let sw = max(1.0, rootGeo.size.width)
                                let sh = max(1.0, rootGeo.size.height)
                                padCenterNorm = CGPoint(x: Double(f.midX / sw), y: Double(f.midY / sh))
                            }
                        }
                        .frame(height: 76)

                        Button(action: {
                            server.sendTestTap(normX: Double(padCenterNorm.x), normY: Double(padCenterNorm.y))
                        }) {
                            Text("Test chạm ảo vào ô kiểm tra")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color(red: 0.04, green: 0.54, blue: 0.94))
                                .cornerRadius(10)
                        }

                        Toggle("Giữ chạy nền khi chuyển sang game", isOn: $server.keepAliveEnabled)
                            .foregroundColor(.white)
                            .padding(12)
                            .background(Color(red: 0.08, green: 0.11, blue: 0.18))
                            .cornerRadius(12)

                        Text("Lưu ý: Phải cài file .tipa bằng TrollStore (không dùng Sideloadly/AltStore). Mở app 1 lần -> cắm cáp USB vào PC -> chuyển sang game chơi.")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.60))
                            .multilineTextAlignment(.center)
                            .padding(.bottom, 16)
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }
}
