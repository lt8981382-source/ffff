# MobiladorSender (iOS USB ReplayKit Video Sender)

Truyền hình ảnh H.264 phần cứng (`VideoToolbox`, 0 B-frame, 60fps) trực tiếp qua cáp USB (`usbmuxd` → port `7788`, giao thức `MOBV` 24-byte) sang `MobiladorCore.exe` trên Windows mà **không cần Wi-Fi / AirPlay**.

## Cách build file `.ipa` không cần máy Mac (GitHub Actions miễn phí)
1. Tạo 1 repo mới trên GitHub (Private hoặc Public đều được).
2. Đẩy toàn bộ thư mục `ios_sender/` lên repo, copy `.github/workflows/build-ipa.yml` ra thư mục gốc `.github/workflows/build-ipa.yml` của repo (hoặc đẩy cả thư mục này làm root repo).
3. Vào tab **Actions** → chạy workflow **`Build MobiladorSender Unsigned IPA`** (mất ~2 phút trên máy `macos-14` của GitHub).
4. Tải artifact **`MobiladorSender-iOS-IPA`** để lấy file **`MobiladorSender.ipa`**.

## Cách cài lên iPhone
- **Cá nhân (Apple ID miễn phí):** Cài `MobiladorSender.ipa` bằng **Sideloadly** hoặc **AltStore / SideStore**. App + Extension chiếm 2/3 App IDs miễn phí.
- **Thương mại cho khách:** Build signed trên Apple Developer ($99/năm) để phát qua **TestFlight** (90 ngày, cài 1 chạm) hoặc ký P12/Ad-hoc.

## Cách chạy
1. Cắm cáp USB iPhone vào Windows PC và mở `MobiladorCore.exe`.
2. Trên iPhone, mở app **Mobilador USB** → bấm nút tròn giữa màn hình → chọn **Bắt đầu truyền phát**.
3. `MobiladorCore.exe` tự động bắt được luồng USB sau ~1 giây và chuyển HUD sang **`[USB]`** (xanh lá).
