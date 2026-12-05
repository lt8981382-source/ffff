# Mobilador X — All-in-One iOS IPA (iOS 14.0 – 27.x)

1 file IPA duy nhất (**`MobiladorX_AllInOne.ipa`**) tích hợp cả 2 chức năng:
1. **Truyền hình USB siêu mượt (Port `7788`, ReplayKit + VideoToolbox H.264, 60fps, 0 Wi-Fi)** — dùng cho **tất cả iOS 14.0 – 27.x**.
2. **Cầu cảm ứng đa điểm 10 ngón (Port `27184`, Dual-Backend Kernel `IOHIDUserDevice` + `IOHIDEventSystemClient`)** — tự động chạy nền ngay khi mở app cho **iOS 14.0 – 17.0 (TrollStore)** (và tùy chọn trên iOS 17.0–17.3).

---

## Cách build file `MobiladorX_AllInOne.ipa` bằng GitHub Actions (không cần máy Mac)
1. Push thư mục `ios_sender/` lên GitHub repo.
2. Vào tab **Actions** → chạy workflow **`Build Mobilador X All-in-One IPA`**.
3. Tải artifact **`MobiladorX-AllInOne-IPA`** để lấy 1 file duy nhất: **`MobiladorX_AllInOne.ipa`**.

---

## Cách cài lên iPhone (chỉ 1 file duy nhất!)
- **iOS 14.0 – 17.0 (cần cả Truyền hình USB + Cảm ứng HID 10 ngón):**
  - Cài **`MobiladorX_AllInOne.ipa`** bằng **TrollStore** (TrollStore cài thẳng file `.ipa` và giữ nguyên toàn bộ quyền HID).
  - Mở app **Mobilador X** → có thể qua tab **Cảm Ứng HID** bấm **"Test chạm ảo vào ô kiểm tra"** để xác nhận ô chuyển xanh → quay về tab **Truyền Hình USB** bấm nút tròn **Bắt đầu truyền phát** → vào game chơi.
- **iOS 17.4 – 27.x (PC CoreDevice tự điều khiển cảm ứng USB):**
  - Cài **`MobiladorX_AllInOne.ipa`** bằng **Sideloadly / AltStore / SideStore / TestFlight** (tự ký lại bằng Apple ID, giữ nguyên Truyền hình USB ReplayKit).
  - Cắm cáp USB vào Windows mở `MobiladorCore.exe`, mở app **Mobilador X** bấm nút tròn **Bắt đầu truyền phát** → vào game chơi ngay.
