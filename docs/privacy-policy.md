# Chính sách bảo mật — Ứng dụng EUDR Lâm Đồng

**Ngày hiệu lực:** 21/12/2026
**Đơn vị phát triển ứng dụng:** nhóm phát triển ứng dụng EUDR Lâm Đồng *(Harry có thể sửa tên đơn vị tại đây)*
**Liên hệ:** https://github.com/nguyenthanhhuy88-collab/eudr-ios/issues

## 1. Ứng dụng này là gì

EUDR Lâm Đồng là ứng dụng di động hỗ trợ cán bộ khảo sát thực địa, kết nối với hệ thống Cơ sở dữ liệu vùng trồng cà phê tuân thủ EUDR tỉnh Lâm Đồng tại địa chỉ eudr.lamdong.gov.vn. Ứng dụng chỉ dành cho cán bộ khảo sát được cấp tài khoản bởi dự án; người dùng không thể tự đăng ký tài khoản trong ứng dụng.

## 2. Dữ liệu ứng dụng truy cập và xử lý

Ứng dụng chỉ xử lý các dữ liệu cần thiết cho công việc khảo sát:

- **Thông tin đăng nhập:** tên đăng nhập (email) và mật khẩu tài khoản khảo sát viên do dự án cấp. Mật khẩu được lưu trong vùng lưu trữ an toàn Keychain của iOS trên thiết bị để duy trì phiên đăng nhập, và bị xoá khi đăng xuất.
- **Dữ liệu khảo sát:** thông tin lô/thửa đất (mã lô, ranh giới, diện tích, tâm vườn), thông tin người sở hữu và người canh tác (họ tên, số điện thoại, số căn cước công dân, địa chỉ/thôn buôn), thông tin cây trồng và sản lượng. Đây là dữ liệu của hệ thống EUDR Lâm Đồng mà cán bộ khảo sát có thẩm quyền truy cập.
- **Vị trí GPS:** vị trí hiện tại của thiết bị khi ứng dụng đang mở, dùng để hiển thị vị trí cán bộ trên bản đồ và đặt tâm vườn khảo sát. Ứng dụng không theo dõi vị trí ở chế độ nền.
- **Dữ liệu bản đồ đệm:** ảnh vệ tinh và lớp ranh thửa được tải về lưu trên thiết bị để sử dụng ngoại tuyến.

Ứng dụng **không** truy cập danh bạ, ảnh, micro, camera hay dữ liệu sức khoẻ; **không** chứa quảng cáo; **không** dùng công cụ theo dõi (tracking) hay phân tích hành vi của bên thứ ba.

## 3. Dữ liệu được lưu ở đâu và gửi đi đâu

- Dữ liệu khảo sát và bản đồ đệm được lưu **trên chính thiết bị** (cơ sở dữ liệu nội bộ của ứng dụng) để phục vụ công việc ngoại tuyến.
- Khi có kết nối mạng, dữ liệu khảo sát chỉ được gửi tới **máy chủ của hệ thống EUDR Lâm Đồng** (eudr.lamdong.gov.vn và máy chủ bản đồ eudrlamdong.vn) qua kết nối mã hoá HTTPS, đúng phạm vi tài khoản được cấp quyền.
- Nhà phát triển ứng dụng **không** thu thập, không lưu trữ trên máy chủ riêng, và **không chia sẻ** dữ liệu cá nhân của nông dân hay cán bộ khảo sát cho bất kỳ bên thứ ba nào.

## 4. Quyền của người dùng và chủ thể dữ liệu

- Cán bộ khảo sát có thể xoá dữ liệu ngoại tuyến trên thiết bị trong mục Tài khoản > Dữ liệu offline, và đăng xuất để xoá thông tin đăng nhập đã lưu.
- Việc chỉnh sửa, xoá dữ liệu khảo sát trên hệ thống EUDR Lâm Đồng thực hiện theo quy trình của dự án; yêu cầu liên quan đến dữ liệu cá nhân của nông dân gửi về đầu mối quản trị hệ thống EUDR Lâm Đồng.

## 5. Bảo mật

Mọi kết nối tới hệ thống đều qua HTTPS. Thông tin đăng nhập lưu trong Keychain của iOS. Cán bộ khảo sát có trách nhiệm bảo vệ thiết bị và tài khoản được cấp theo quy định của dự án.

## 6. Trẻ em

Ứng dụng là công cụ làm việc cho cán bộ khảo sát, không hướng tới trẻ em.

## 7. Thay đổi chính sách

Khi chính sách thay đổi, bản cập nhật sẽ được đăng tại địa chỉ này kèm ngày hiệu lực mới.

## 8. Liên hệ

Mọi câu hỏi về chính sách này gửi về: https://github.com/nguyenthanhhuy88-collab/eudr-ios/issues.
