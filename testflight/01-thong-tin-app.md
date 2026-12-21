# 01 — Thông tin app (dán vào App Store Connect)

> Chuẩn bị cho TestFlight. Các mục có dấu `[ĐIỀN: ...]` là chỗ Harry phải tự điền/chốt trước khi nộp.

## Thông tin cơ bản

| Mục | Giá trị |
|---|---|
| Tên app (App Name, tối đa 30 ký tự) | `EUDR Lâm Đồng` |
| Phụ đề (Subtitle, tối đa 30 ký tự) | `Khảo sát vùng trồng cà phê` |
| Bundle ID | `com.harry.eudr` |
| SKU (tự đặt, không hiện với người dùng) | `eudr-lamdong-001` |
| Ngôn ngữ chính | Tiếng Việt (Vietnamese) |
| Danh mục chính (Primary Category) | Productivity |
| Danh mục phụ (Secondary Category) | Utilities |
| Phiên bản (Version) | 1.3.2 |
| Build | 10 |
| Yêu cầu hệ điều hành | iOS 17.0 trở lên, iPhone (arm64) |
| Giá | Miễn phí (Free) — app nội bộ, không bán |
| Support URL | `[ĐIỀN: URL trang hỗ trợ — gợi ý GitHub repo https://github.com/nguyenthanhhuy88-collab/eudr-ios]` |
| Marketing URL | `[ĐIỀN: có thể để trống hoặc dùng cùng URL trên]` |
| Privacy Policy URL | `[ĐIỀN: URL chính sách bảo mật công khai — xem file 02]` |

## Mô tả app (Description — dán nguyên khối)

```
EUDR Lâm Đồng là công cụ khảo sát thực địa dành cho cán bộ khảo sát vùng trồng cà phê tuân thủ quy định EUDR tại tỉnh Lâm Đồng, kết nối với hệ thống Cơ sở dữ liệu vùng trồng cà phê tuân thủ EUDR tỉnh Lâm Đồng (eudr.lamdong.gov.vn).

Ứng dụng được thiết kế cho công việc ngoài vườn, nơi sóng mạng yếu:

BẢN ĐỒ THỬA ĐẤT NGOẠI TUYẾN
• Tải lớp ranh thửa của cả xã về máy, xem và tra cứu không cần mạng
• Bản đồ vệ tinh kèm lớp ranh thửa, ranh giới hành chính, định vị GPS
• Chạm vào thửa để xem thông tin lô, chủ thửa, diện tích

CHỈNH SỬA RANH GIỚI TRÊN ĐIỆN THOẠI
• Kéo điểm ranh với nút chạm lớn, dễ thao tác một tay ngoài thực địa
• Thêm/xoá điểm, hoàn tác, diện tích và chu vi cập nhật trực tiếp
• Vẽ ranh mới bằng tâm ngắm kết hợp GPS, đặt tâm vườn

QUY TRÌNH KHẢO SÁT 5 BƯỚC
• Chọn vườn, thông tin người sở hữu/canh tác, cây trồng và sản lượng, hoàn tất gửi duyệt
• Quản lý hồ sơ nông dân: tra cứu, thêm mới ngay tại vườn
• Dữ liệu nông hộ của xã lưu ngoại tuyến, tìm kiếm không dấu

THEO DÕI TIẾN ĐỘ
• Tổng quan số lô theo trạng thái, biểu đồ kết quả duyệt theo ngày
• Danh sách duyệt kết quả của cá nhân

Lưu ý: Ứng dụng chỉ dành cho cán bộ khảo sát được cấp tài khoản bởi dự án. Người dùng không thể tự đăng ký tài khoản trong ứng dụng.
```

## Từ khóa (Keywords, tối đa 100 ký tự, cách nhau bằng dấu phẩy, không khoảng trắng thừa)

```
EUDR,khảo sát,cà phê,Lâm Đồng,thửa đất,bản đồ,vùng trồng,Đam Rông,nông dân,ranh giới
```

## Ghi chú bản dựng — "What to Test" (dán vào TestFlight > bản dựng 1.3.2)

```
Bản 1.3.2 (build 10) — nhờ anh em kiểm tra giúp các mục sau ngoài thực địa:

1. ĐĂNG NHẬP: đăng nhập bằng tài khoản khảo sát viên được cấp; tắt app mở lại xem còn giữ phiên không; đăng xuất rồi đăng nhập lại.
2. BẢN ĐỒ: mở tab Khảo sát, chọn xã Đam Rông 4, mở bản đồ — lớp ranh thửa có tự tải và hiện đủ không; phóng to hết cỡ xem ranh có bị biến mất không; bấm nút GPS xem có nhảy về vị trí hiện tại không.
3. NGOẠI TUYẾN: vào Tài khoản > Dữ liệu offline, đồng bộ thửa đất + nông hộ của xã; bật chế độ máy bay, mở lại danh sách lô và bản đồ xem còn dùng được không.
4. CHỈNH RANH: mở một lô, kéo thử các điểm ranh, thêm điểm ở giữa cạnh, xoá điểm bằng nhấn giữ, hoàn tác; kiểm tra diện tích hiển thị có khớp cảm nhận thực tế không. KHÔNG lưu đè lên lô thật nếu chưa chắc chắn.
5. QUY TRÌNH KHẢO SÁT: đi qua các bước thông tin sở hữu, cây trồng/sản lượng trên một lô được giao; chỉ gửi duyệt khi dữ liệu đã đúng.
6. NÔNG DÂN: tìm kiếm nông dân theo tên (gõ không dấu), xem chi tiết, thử thêm mới (chỉ thêm khi là hồ sơ thật).

Gặp lỗi: chụp màn hình kèm mô tả thao tác vừa làm, gửi lại cho Harry. Cảm ơn anh em!
```

## Ghi chú

- Tên app trên App Store Connect phải duy nhất toàn cầu; "EUDR Lâm Đồng" khả năng trùng thấp. Nếu bị trùng, đổi thành `EUDR Lâm Đồng Survey` (vẫn khớp tên hiển thị trên máy là "EUDR Lâm Đồng" — hai tên này được phép khác nhau).
- Phụ đề và mô tả chỉ bắt buộc khi nộp App Store công khai; với TestFlight nội bộ/ngoại bộ vẫn nên điền sẵn để sau này khỏi làm lại.
- Không dùng logo/tên cơ quan nhà nước trong ảnh chụp màn hình quảng bá nếu chưa được phép; icon hiện tại là logo EUDR COMPLIANT Harry đã chọn — cân nhắc rủi ro thương hiệu khi phát hành rộng (xem README).
