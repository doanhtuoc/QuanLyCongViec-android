# Quản Lý Công Việc Mobile — Android (Phiên bản 2.1 • 31/12/2026)

Ứng dụng **Android gốc (Flutter Material 3)** đồng bộ 2 chiều trực tiếp với bản Windows **Quản Lý Công Việc v2.1** thông qua Supabase (dùng chung 100% cơ sở dữ liệu và tài khoản RLS).

## Cách tạo file cài đặt `.apk` miễn phí (KHÔNG cần cài Android Studio)
Dự án đã tích hợp sẵn **GitHub Actions** (`.github/workflows/build_apk.yml`) tự động biên dịch file `.apk` trên máy chủ miễn phí của GitHub trong ~3 phút:

1. Đăng nhập [GitHub](https://github.com/) → bấm dấu **`+`** góc trên bên phải → **New repository**.
   - Đặt tên bất kỳ (VD: `qlcv-android`), chọn **Private** (riêng tư) → bấm **Create repository**.
2. Giải nén file **`QuanLyCongViec_Android_v2.1.zip`** trên máy tính, sau đó tải toàn bộ các file & thư mục bên trong `QuanLyCongViec_Android/` (gồm `pubspec.yaml`, `lib/`, `assets/`, `.github/`) lên repository vừa tạo (bấm **uploading an existing file** hoặc push bằng Git).
   - *Lưu ý:* nếu tải qua trình duyệt web, hãy đảm bảo thư mục `.github/workflows/build_apk.yml` cũng được tải lên.
3. Vào tab **Actions** trên GitHub → chọn workflow **Build Android APK (Quản Lý Công Việc v2.1)** → chờ khoảng 3–4 phút cho đến khi hiện dấu tích xanh ✔.
4. Bấm vào lượt chạy thành công → cuộn xuống mục **Artifacts** → tải **`QuanLyCongViec_Mobile_v2.1_APK`** (giải nén ra file **`QuanLyCongViec_Mobile_v2.1.apk`**).
5. Gửi file `.apk` sang điện thoại Android (qua Zalo / Google Drive / cáp USB) → chạm mở file → cho phép *"Cài đặt ứng dụng từ nguồn này"* → **Cài đặt** là dùng vĩnh viễn như app thật!

## Đăng nhập trên điện thoại
Mở app **Quản Lý Công Việc** trên Android và nhập đúng 4 thông tin đã dùng ở bản Windows:
- **Supabase Project URL** (`https://xxxxxxxx.supabase.co`)
- **Supabase Anon Key**
- **Email** & **Mật khẩu** (tài khoản trong *Supabase → Authentication → Users*)
