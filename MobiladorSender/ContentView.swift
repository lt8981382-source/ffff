// language: Swift 5.9, file: ios_sender/MobiladorSender/ContentView.swift, target: iOS 16+
import ReplayKit
import SwiftUI

struct BroadcastPickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 72, height: 72))
        // Dynamically derive extension bundle ID so Sideloadly/AltStore re-signing keeps matching!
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
    @State private var maxLongEdge: Int32 = StreamSettings.load().maxLongEdge
    @State private var bitrateMbps: Int32 = StreamSettings.load().bitrateMbps
    @State private var targetFps: Int32 = StreamSettings.load().targetFps

    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.07, blue: 0.11).ignoresSafeArea()

            VStack(spacing: 22) {
                VStack(spacing: 6) {
                    Text("Mobilador USB Video")
                        .font(.title2.bold())
                        .foregroundColor(Color(red: 0.13, green: 1.0, blue: 0.53))
                    Text("Truyền hình trực tiếp qua cáp USB (Port 7788 — Không Wi-Fi)")
                        .font(.footnote)
                        .foregroundColor(.gray)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color(red: 0.08, green: 0.52, blue: 0.28))
                            .frame(width: 88, height: 88)
                        BroadcastPickerView()
                            .frame(width: 72, height: 72)
                    }
                    Text("Bấm nút tròn ở trên -> Bắt đầu truyền phát")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                }
                .padding(.vertical, 8)

                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Độ phân giải tối đa")
                            .foregroundColor(.white)
                        Spacer()
                        Picker("", selection: $maxLongEdge) {
                            Text("720p (1280)").tag(Int32(1280))
                            Text("1080p (1920)").tag(Int32(1920))
                            Text("Gốc").tag(Int32(0))
                        }
                        .pickerStyle(SegmentedPickerStyle())
                        .frame(width: 210)
                    }

                    HStack {
                        Text("Bitrate (Mbps)")
                            .foregroundColor(.white)
                        Spacer()
                        Picker("", selection: $bitrateMbps) {
                            Text("8").tag(Int32(8))
                            Text("12").tag(Int32(12))
                            Text("16").tag(Int32(16))
                            Text("24").tag(Int32(24))
                        }
                        .pickerStyle(SegmentedPickerStyle())
                        .frame(width: 210)
                    }

                    HStack {
                        Text("Tốc độ khung hình")
                            .foregroundColor(.white)
                        Spacer()
                        Picker("", selection: $targetFps) {
                            Text("30 FPS").tag(Int32(30))
                            Text("60 FPS").tag(Int32(60))
                        }
                        .pickerStyle(SegmentedPickerStyle())
                        .frame(width: 150)
                    }
                }
                .padding(16)
                .background(Color.white.opacity(0.06))
                .cornerRadius(12)
                .onChange(of: maxLongEdge) { _ in saveSettings() }
                .onChange(of: bitrateMbps) { _ in saveSettings() }
                .onChange(of: targetFps) { _ in saveSettings() }

                Text("Mở MobiladorCore.exe trên Windows và cắm cáp USB — hình sẽ tự chuyển sang chế độ [USB] siêu mượt.")
                    .font(.caption)
                    .foregroundColor(Color.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            .padding(20)
        }
    }

    private func saveSettings() {
        StreamSettings(maxLongEdge: maxLongEdge, bitrateMbps: bitrateMbps, targetFps: targetFps).save()
    }
}
