# Multitab cho iPhone

Bản iPhone của Multitab PC. Kế hoạch: `PLAN-iOS.md`. Tài liệu bàn giao: `HANDOFF-iOS.md`.

## Build

Mỗi lần push lên nhánh `main`, GitHub Actions (máy macOS) sẽ:
1. tạo project bằng XcodeGen từ `project.yml`;
2. chạy unit test trên máy ảo iPhone;
3. chụp màn hình app trên máy ảo (`screenshots/home.png`);
4. build bản iPhone không ký, đóng gói `Multitab.ipa`;
5. đăng lên mục **Releases** của repo.

Số phiên bản sửa ở `MARKETING_VERSION` trong `project.yml`. Số build và ngày build tự điền, xem trong app ở **Cài đặt**.

## Cài lên iPhone bằng Sideloadly (Windows)

1. Vào mục **Releases** của repo, tải `Multitab.ipa` của bản mới nhất.
2. Cắm iPhone vào máy, mở Sideloadly, kéo `Multitab.ipa` vào.
3. Chọn iPhone, nhập Apple ID của bạn vào Sideloadly, bấm **Start**.
4. Lần đầu: trên iPhone vào **Cài đặt → Cài đặt chung → VPN & Quản lý thiết bị**, tin cậy Apple ID của bạn.
   iOS 16 trở lên cần bật **Chế độ nhà phát triển** (Cài đặt → Quyền riêng tư & Bảo mật).

Apple ID miễn phí: app hết hạn sau 7 ngày, cần ký lại bằng Sideloadly (dữ liệu trong app vẫn giữ).
