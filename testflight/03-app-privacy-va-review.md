> **Harry chốt 21/12: Internal Testing thôi, không External.** Không cần tài khoản demo, không qua Beta App Review. Tester là thành viên team trên App Store Connect (tối đa 100), mời bằng email Apple ID của đồng nghiệp. Privacy URL vẫn chuẩn bị sẵn nhưng Internal không bắt buộc gắt như External. Icon logo EUDR giữ nguyên được vì Internal.

# 03 — Khai báo App Privacy, xếp hạng tuổi, xuất khẩu mã hoá, ghi chú duyệt Beta

## A. App Privacy (App Store Connect > App Privacy) — đáp án điền sẵn

Nguyên tắc khai: app **không theo dõi (tracking)** người dùng, không quảng cáo, không SDK bên thứ ba. Dữ liệu chỉ đi tới máy chủ hệ thống EUDR Lâm Đồng theo tài khoản được cấp. Tuy vậy Apple vẫn yêu cầu khai các loại dữ liệu app "thu thập" (gửi ra khỏi thiết bị) — khai trung thực như sau:

**Câu hỏi đầu:** "Do you or your third-party partners collect data from this app?" → **Yes** (có gửi dữ liệu khảo sát lên máy chủ hệ thống).

| Loại dữ liệu (Data Type) | Khai? | Liên kết danh tính (Linked to user) | Dùng để theo dõi (Tracking) | Mục đích (Purpose) |
|---|---|---|---|---|
| Contact Info — Name (họ tên nông dân/cán bộ) | Yes | Yes | No | App Functionality |
| Contact Info — Email Address (email đăng nhập) | Yes | Yes | No | App Functionality |
| Contact Info — Phone Number (SĐT nông dân) | Yes | Yes | No | App Functionality |
| Contact Info — Physical Address (thôn/xã của nông hộ) | Yes | Yes | No | App Functionality |
| Identifiers — User ID (mã tài khoản khảo sát viên) | Yes | Yes | No | App Functionality |
| Location — Precise Location (GPS tâm vườn/vị trí cán bộ) | Yes | Yes | No | App Functionality |
| User Content — Other User Content (dữ liệu khảo sát: ranh thửa, cây trồng, sản lượng) | Yes | Yes | No | App Functionality |
| Sensitive Info | **No** | — | — | — (xem lưu ý CCCD bên dưới) |
| Health, Financial, Browsing History, Search History, Purchases, Diagnostics, Usage Data | No | — | — | — |

**Lưu ý số CCCD:** Apple định nghĩa "Sensitive Info" gồm số định danh do chính phủ cấp. App có hiển thị/nhập số CCCD của nông dân và gửi lên máy chủ hệ thống. Khai an toàn nhất: **Sensitive Info → Yes, Linked to user, No tracking, App Functionality**. Khai thừa một mục không sao; khai thiếu bị phát hiện mới bị gỡ. → Chốt: khai **Yes** cho Sensitive Info.

**Tracking:** trả lời **No** cho mọi câu hỏi theo dõi; app không có App Tracking Transparency prompt vì không tracking.

## B. Xếp hạng tuổi (Age Rating)

Trả lời **None/No** cho toàn bộ: bạo lực, nội dung người lớn, cờ bạc, chất kích thích, thi đấu... App là công cụ làm việc, không nội dung nhạy cảm. Kết quả dự kiến: **4+**.
Câu hỏi "Unrestricted Web Access" → **No** (app không có trình duyệt web tự do, không web view).

## C. Xuất khẩu mã hoá (Export Compliance)

- App chỉ dùng HTTPS/TLS chuẩn của iOS, không thuật toán mã hoá riêng.
- Khi App Store Connect hỏi: "Does your app use encryption?" → **Yes**; "Does it qualify for exemption?" → **Yes — chỉ dùng mã hoá chuẩn (HTTPS)**, thuộc diện miễn trừ. Không cần nộp hồ sơ ERN/CCATS.
- Để khỏi bị hỏi mỗi bản dựng: thêm vào Info.plist khoá `ITSAppUsesNonExemptEncryption = false` (Jarvis sửa code khi chốt build TestFlight).

## D. Internal vs External Testing — chọn kênh nào

| | Internal Testing | External Testing |
|---|---|---|
| Người nhận | Tối đa 100 người, phải là thành viên team trên App Store Connect (mời bằng Apple ID, cấp quyền tối thiểu) | Tối đa 10.000 người, mời bằng email hoặc link công khai |
| Duyệt | **Không qua Beta App Review**, build lên là mời được ngay | **Bắt buộc qua Beta App Review** cho bản đầu tiên (và khi thay đổi lớn) |
| Phù hợp khi | Chỉ Harry + vài đồng nghiệp thân | Gửi cho cả nhóm khảo sát viên/đồng nghiệp ngoài team |
| Rủi ro | Thấp nhất | Apple reviewer đăng nhập thử — cần tài khoản demo (mục E) |

**Khuyến nghị:** bắt đầu **Internal** để kiểm tra đường ống build/upload, sau đó mở **External** bằng link mời khi đã có tài khoản demo + privacy URL.

## E. Beta App Review — ghi chú cho reviewer (dán vào TestFlight > Test Information > Review Notes)

> ⚠️ **Tài khoản demo:** reviewer cần đăng nhập được. **TUYỆT ĐỐI không đưa mật khẩu tài khoản thật của Harry.** Cần xin dự án cấp một tài khoản khảo sát viên riêng cho việc duyệt (quyền tối thiểu, dữ liệu mẫu), hoặc Harry quyết định chỉ dùng Internal Testing để tránh yêu cầu này. Điền thông tin vào mẫu dưới đây chỉ khi đã có tài khoản demo.

```
This app is a field-survey tool for the EUDR coffee growing-area database of Lam Dong Province, Vietnam (eudr.lamdong.gov.vn). It is used only by surveyors who are issued accounts by the project. There is no public self-registration in the app or on the website.

Demo account (surveyor role, sample data):
Email: [ĐIỀN TÀI KHOẢN DEMO]
Password: [ĐIỀN MẬT KHẨU DEMO]

After signing in: the "Khảo sát" (Survey) tab lists assigned land plots; tap a plot to open it on the satellite map with cadastral boundaries; the survey flow has 5 steps (plot, owner, crops/yield, review, submit). The "Tài khoản" (Account) tab contains offline data sync for field use without network coverage. Location permission is used only to show the surveyor's position on the map and set the garden center point.

The app contains no ads, no tracking, and no in-app purchases. All data is sent only to the project server over HTTPS.
```

**Thông tin liên hệ cho reviewer:** điền tên, email, số điện thoại của Harry trong mục Contact Information (bắt buộc cho External).

## F. Rủi ro duyệt cần biết trước

1. **Tài khoản demo** — không có thì External gần như chắc chắn bị từ chối (Guideline 2.1, app cần đăng nhập mà reviewer không vào được).
2. **Quyền dùng hệ thống/logo** — app kết nối hệ thống cơ quan nhà nước, icon dùng logo EUDR. Reviewer có thể hỏi giấy phép (Guideline 5.2). Internal Testing tránh được vòng này.
3. **Dữ liệu cá nhân nông dân** — khai App Privacy như mục A và có privacy policy URL (file 02) là điều kiện cần.
