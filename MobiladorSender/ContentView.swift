// language: Swift 5.9, file: ios_sender/MobiladorSender/ContentView.swift, target: iOS 14.0+
// Unified All-in-One Mobilador X UI: USB ReplayKit Video (Port 7788) + 10-Finger USB HID (Port 27184)
import ReplayKit
import SwiftUI
import UIKit

struct BroadcastPickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 72, height: 72))
        // Dynamically derive extension bundle ID so TrollStore / Sideloadly / AltStore re-signing always matches!
        if let mainId = Bundle.main.bundleIdentifier {
            picker.preferredExtension = mainId + ".broadcast"
        }
        picker.showsMicrophoneButton = false
        for subview in picker.subviews {
            if let btn = subview as? UIButton {
                btn.imageView?.tintColor = .white
            }
        }
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}

struct ContentView: View {
    @ObservedObject var hidServer: HIDServer

    @State private var selectedTab: Int = 0
    @State private var maxLongEdge: Int32 = StreamSettings.load().maxLongEdge
    @State private var bitrateMbps: Int32 = StreamSettings.load().bitrateMbps
    @State private var targetFps: Int32 = StreamSettings.load().targetFps

    @State private var lastTouchStatus = "Chưa có chạm nào (bấm nút Test bên dưới)"
    @State private var touchHitCount: Int = 0
    @State private var padCenterNorm = CGPoint(x: 0.5, y: 0.65)

    private var iosMajorVersion: Int {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    }

    private var iosVersionString: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }

    var body: some View {
        GeometryReader { rootGeo in
            ZStack {
                Color(red: 0.04, green: 0.06, blue: 0.10)
                    .edgesIgnoringSafeArea(.all)

                VStack(spacing: 12) {
                    // Header + live status bar
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            Text("MOBILADOR X")
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                                .foregroundColor(Color(red: 0.14, green: 0.94, blue: 0.64))
                            Text("iOS \(iosVersionString)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.10))
                                .foregroundColor(Color(red: 0.16, green: 0.90, blue: 1.0))
                                .cornerRadius(6)
                        }

                        HStack(spacing: 10) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color(red: 0.13, green: 0.90, blue: 0.50))
                                    .frame(width: 8, height: 8)
                                Text("Video :7788")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Color(white: 0.80))
                            }
                            Text("·")
                                .foregroundColor(Color(white: 0.45))
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(hidServer.isConnected ? Color.green : (hidServer.isListening ? Color.yellow : Color.red))
                                    .frame(width: 8, height: 8)
                                Text(hidServer.isConnected ? "HID :27184 ĐÃ NỐI" : "HID :27184")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Color(white: 0.80))
                            }
                        }
                    }
                    .padding(.top, 12)

                    Picker("Chế độ", selection: $selectedTab) {
                        Text("Truyền Hình USB").tag(0)
                        Text("Cảm Ứng HID (iOS 14–17)").tag(1)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .padding(.horizontal, 18)

                    ScrollView {
                        if selectedTab == 0 {
                            videoTabView
                        } else {
                            hidTabView(rootGeo: rootGeo)
                        }
                    }
                }
            }
        }
    }

    private var videoTabView: some View {
        VStack(spacing: 16) {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.08, green: 0.52, blue: 0.28))
                        .frame(width: 88, height: 88)
                    BroadcastPickerView()
                        .frame(width: 72, height: 72)
                }
                Text("Bấm nút tròn ở trên -> Bắt đầu truyền phát")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                Text("Truyền hình H.264 trực tiếp qua cáp USB (Port 7788 — Không cần Wi-Fi)")
                    .font(.system(size: 12))
                    .foregroundColor(Color(white: 0.65))
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 6)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Độ phân giải")
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                    Spacer()
                    Picker("", selection: $maxLongEdge) {
                        Text("720p").tag(Int32(1280))
                        Text("1080p").tag(Int32(1920))
                        Text("Gốc").tag(Int32(0))
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .frame(width: 200)
                }

                HStack {
                    Text("Bitrate (Mbps)")
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                    Spacer()
                    Picker("", selection: $bitrateMbps) {
                        Text("8").tag(Int32(8))
                        Text("12").tag(Int32(12))
                        Text("16").tag(Int32(16))
                        Text("24").tag(Int32(24))
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .frame(width: 200)
                }

                HStack {
                    Text("Khung hình")
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                    Spacer()
                    Picker("", selection: $targetFps) {
                        Text("30 FPS").tag(Int32(30))
                        Text("60 FPS").tag(Int32(60))
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .frame(width: 160)
                }
            }
            .padding(14)
            .background(Color.white.opacity(0.06))
            .cornerRadius(12)
            .onChange(of: maxLongEdge) { _ in saveSettings() }
            .onChange(of: bitrateMbps) { _ in saveSettings() }
            .onChange(of: targetFps) { _ in saveSettings() }

            // Quick HID summary card right on tab 0
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Cảm ứng phím/chuột:")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(white: 0.78))
                    Spacer()
                    if iosMajorVersion >= 18 || (iosMajorVersion == 17 && ProcessInfo.processInfo.operatingSystemVersion.minorVersion >= 4) {
                        Text("PC CoreDevice tự động")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.green)
                    } else {
                        Text(hidServer.isConnected ? "ĐÃ KẾT NỐI (:27184)" : (hidServer.isHidReady ? "Sẵn sàng (:27184)" : "Cần cài qua TrollStore"))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(hidServer.isConnected ? .green : (hidServer.isHidReady ? .yellow : .orange))
                    }
                }
                Text(iosMajorVersion >= 18
                     ? "Máy iOS 17.4–27 tự nhận phím & chuột trực tiếp từ MobiladorCore trên PC — chỉ cần bật Truyền phát ở trên rồi vào game."
                     : "Máy iOS 14–17.0 dùng sẵn cầu cảm ứng 10 ngón tích hợp (Port 27184). Cắm cáp vào PC, bật Truyền phát rồi chuyển sang game chơi.")
                    .font(.system(size: 11))
                    .foregroundColor(Color(white: 0.62))
            }
            .padding(12)
            .background(Color.white.opacity(0.05))
            .cornerRadius(12)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 20)
    }

    private func hidTabView(rootGeo: GeometryProxy) -> some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Circle()
                        .fill(hidServer.isConnected ? Color.green : (hidServer.isListening ? Color.yellow : Color.red))
                        .frame(width: 11, height: 11)
                    Text(hidServer.isConnected ? "ĐÃ KẾT NỐI PC (USB)" : (hidServer.isListening ? "ĐANG CHỜ PC..." : "CHƯA CHẠY"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Text("Port 27184")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(Color(red: 0.16, green: 0.90, blue: 1.0))
                }

                Text(hidServer.statusText)
                    .font(.system(size: 12))
                    .foregroundColor(Color(white: 0.80))

                HStack {
                    Text("Backend đang chạy:")
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.65))
                    Spacer()
                    Text(hidServer.activeBackendName)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(hidServer.isHidReady ? .green : .orange)
                        .lineLimit(1)
                }

                Text(hidServer.diagnosticText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Color(white: 0.62))

                if hidServer.isListening && !hidServer.isUnsandboxed {
                    Text("CẢNH BÁO: App đang chạy trong Sandbox (cài bằng Sideloadly/AltStore)! iOS 14–16 BẮT BUỘC cài file IPA này bằng TrollStore mới gửi được cảm ứng.")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.red)
                }

                HStack {
                    Text("Gói cảm ứng từ PC:")
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.65))
                    Spacer()
                    Text("\(hidServer.packetsReceived)")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                }
            }
            .padding(14)
            .background(Color.white.opacity(0.06))
            .cornerRadius(14)

            VStack(alignment: .leading, spacing: 8) {
                Text("Chế độ gửi cảm ứng (thử đổi nếu game không nhận)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color(white: 0.78))
                Picker("Backend", selection: $hidServer.backendMode) {
                    Text("Tự động").tag(0)
                    Text("Kernel HID").tag(1)
                    Text("EventSystem").tag(2)
                }
                .pickerStyle(SegmentedPickerStyle())
            }
            .padding(12)
            .background(Color.white.opacity(0.06))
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
                hidServer.sendTestTap(normX: Double(padCenterNorm.x), normY: Double(padCenterNorm.y))
            }) {
                Text("Test chạm ảo vào ô kiểm tra")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(red: 0.04, green: 0.54, blue: 0.94))
                    .cornerRadius(10)
            }

            Toggle("Giữ chạy nền khi chuyển sang game", isOn: $hidServer.keepAliveEnabled)
                .foregroundColor(.white)
                .padding(12)
                .background(Color.white.opacity(0.06))
                .cornerRadius(12)

            Text("iOS 14–17.0: Cài file MobiladorX_AllInOne.ipa bằng TrollStore để bật đủ quyền HID.\niOS 17.4–27: Cài bằng Sideloadly/AltStore/TestFlight bình thường (PC tự điều khiển cảm ứng qua CoreDevice).")
                .font(.system(size: 11))
                .foregroundColor(Color(white: 0.60))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 20)
    }

    private func saveSettings() {
        StreamSettings(maxLongEdge: maxLongEdge, bitrateMbps: bitrateMbps, targetFps: targetFps).save()
    }
}
