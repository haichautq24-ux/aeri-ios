# Aeri for iOS 26+ (Port từ `grapedjuice/ytm-rs`)

Ứng dụng nghe nhạc YouTube Music viết thuần **SwiftUI cho iOS 26+** (không phụ thuộc thư viện ngoài), chuyển thể kiến trúc lõi từ [grapedjuice/ytm-rs](https://github.com/grapedjuice/ytm-rs) (GPL-3.0).

## Tính năng chính
- **Giao diện gốc iOS 26 (Liquid Glass):** `TabView` chuẩn iOS 26 với `tabBarMinimizeBehavior(.onScrollDown)`, `tabViewBottomAccessory` (Mini Player tự co giãn theo trạng thái cuộn) và hiệu ứng `.glassEffect()`.
- **Phát nhạc không cần giải mã cipher / PO token:** Dùng InnerTube client `VISIONOS` (HLS AAC-LC itag 234 & AAC itag 140/139) + fallback `IOS_PRODUCER`, phát trực tiếp qua `AVPlayer` hỗ trợ chạy nền, Lock Screen, Control Center, Dynamic Island và AirPlay.
- **Duyệt & Tìm kiếm đầy đủ:** Home feed (có Mood chips), Search (All / Songs / Albums / Artists / Playlists), trang chi tiết Album, Playlist và Artist, Radio tự động phát tiếp.
- **Lời bài hát Karaoke đồng bộ:** Tích hợp proxy Better Lyrics (`lyrics.aerimusic.app`), Unison, LRCLib và YouTube Music plain lyrics; hỗ trợ đồng bộ theo từng chữ (TTML) và từng dòng (LRC), chạm để tua.
- **Đăng nhập Google an toàn:** Dùng `WKWebView` lấy cookie `SAPISID` và lưu mã hóa trong iOS Keychain để xem Liked Songs, Saved Playlists, Saved Albums, Subscribed Artists và Thích bài hát.
- **Tải nghe offline `.m4a`:** Lưu trực tiếp trong ứng dụng, tự động ưu tiên phát file cục bộ khi không có mạng.

---

## Cách build file `.ipa` từ Windows (không cần máy Mac)

Vì Windows không chạy được trực tiếp Xcode 26, dự án đã cấu hình sẵn **GitHub Actions chạy trên `macos-26` (Xcode 26 + iOS 26 SDK)** — miễn phí trên repository public của bạn.

### Bước 1: Đẩy mã nguồn lên GitHub từ Windows
Tạo một repository mới trên GitHub (ví dụ `aeri-ios`), sau đó mở PowerShell trong thư mục dự án:

```powershell
git init -b main
git add .
git commit -m "Initial Aeri iOS 26 app"
git remote add origin https://github.com/haichautq24-ux/aeri-ios.git
git push -u origin main
```

### Bước 2: Chọn cách ký chứng chỉ (Certificate) để cài lên iPhone

#### Cách A — Tự động ký ra file `Aeri-iOS26-signed.ipa` (khi bạn đã có chứng chỉ `.p12` + `.mobileprovision`)
1. Chạy script trên Windows để mã hóa Base64 an toàn (không bao giờ commit chứng chỉ lên Git):
   ```powershell
   .\scripts\build-ipa-windows.ps1 -P12Path "C:\path\to\cert.p12" -ProvisionPath "C:\path\to\profile.mobileprovision" -EncodeSecretsOnly
   ```
2. Mở GitHub Repo → **Settings** → **Secrets and variables** → **Actions** → **New repository secret**, thêm 3 secret sau:
   - `IOS_P12_BASE64`: dán nội dung file `IOS_P12_BASE64.txt`
   - `IOS_P12_PASSWORD`: mật khẩu file `.p12`
   - `IOS_PROVISION_BASE64`: dán nội dung file `IOS_PROVISION_BASE64.txt`
3. Xóa 2 file `.txt` tạm trên máy, sau đó vào tab **Actions** → **Build Aeri iOS 26 IPA** → **Run workflow** (hoặc chạy `.\scripts\build-ipa-windows.ps1`).
4. Tải artifact **`Aeri-iOS26-signed-ipa`** về và cài lên iPhone (qua Apple Configurator / 3uTools / iMazing / OTA / ESign).

#### Cách B — Dùng Apple ID miễn phí trên Windows (không cần tài khoản Apple Developer \$99/năm)
1. Không cần thêm bất kỳ GitHub Secret nào. Ngay sau khi bạn `git push`, GitHub Actions `macos-26` sẽ tự động chạy unit test và xuất ra **`Aeri-iOS26-unsigned.ipa`**.
2. Tải file `Aeri-iOS26-unsigned.ipa` từ tab **Actions** → **Artifacts** về máy Windows.
3. Cài lên iPhone bằng **[Sideloadly](https://sideloadly.io/)** hoặc **AltServer / SideStore** trên Windows:
   - Cắm cáp iPhone vào PC Windows, mở **Sideloadly**, kéo thả file `Aeri-iOS26-unsigned.ipa` vào.
   - Nhập Apple ID của bạn → nhấn **Start** (Sideloadly tự ký chứng chỉ 7 ngày và cài thẳng lên iPhone).
   - Trên iPhone vào **Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị** → Tin cậy chứng chỉ Apple ID của bạn và bật **Chế độ nhà phát triển (Developer Mode)** trong **Quyền riêng tư & Bảo mật** nếu được yêu cầu.

#### Cách C — Ký cục bộ trên Windows bằng `zsign` (tùy chọn)
Nếu đã tải `Aeri-iOS26-unsigned.ipa` và có sẵn `.p12` + `.mobileprovision` trên Windows:
```powershell
.\scripts\sign-ipa-windows.ps1 -IpaPath .\dist\Aeri-iOS26-unsigned.ipa -P12Path .\cert.p12 -Password "matkhau" -ProvisionPath .\profile.mobileprovision
```

---

## Giấy phép
Mã nguồn phát hành theo **GNU General Public License v3.0 (GPL-3.0)**, tuân thủ giấy phép của dự án gốc `grapedjuice/ytm-rs`.
