# Hồ sơ TestFlight — EUDR Lâm Đồng (v1.3.2, build 11)

**Harry chốt 21/12/2026: Internal Testing thôi, không External.** Không cần tài khoản demo, không qua Beta App Review. Tester là thành viên team trên App Store Connect (tối đa 100), mời bằng email Apple ID của đồng nghiệp. Icon logo EUDR giữ nguyên được vì Internal. Privacy URL vẫn chuẩn bị sẵn nhưng Internal không bắt buộc gắt như External.

## Đã làm xong

- [x] `ITSAppUsesNonExemptEncryption=false` trong `project.yml` (info properties) và `App/Info.plist`.
- [x] Build number tăng 10 → 11, version giữ 1.3.2.
- [x] Icon 1024×1024 kiểm tra: RGB, không kênh alpha — đạt yêu cầu, giữ nguyên logo EUDR.
- [x] Workflow ký số + upload TestFlight: [testflight.yml](testflight.yml) (đặt vào repo `respring-2721`, thư mục `.github/workflows/`).
- [x] Trang chính sách bảo mật `docs/privacy-policy.md` + `docs/index.md` sẵn sàng cho GitHub Pages (liên hệ tạm bằng GitHub Issues của repo; Harry sửa tên đơn vị/liên hệ khi muốn).
- [x] Danh sách ảnh chụp: [05-screenshots.md](05-screenshots.md).
- [x] Nội dung hồ sơ: [01-thong-tin-app.md](01-thong-tin-app.md), [02-chinh-sach-bao-mat.md](02-chinh-sach-bao-mat.md), [03-app-privacy-va-review.md](03-app-privacy-va-review.md), [04-checklist-build-upload.md](04-checklist-build-upload.md).

## Phần chỉ Harry làm được (theo thứ tự)

1. Tạo App ID `com.harry.eudr` tại https://developer.apple.com/account/resources/identifiers — Identifiers → + → App IDs → App, bật capability mặc định.
2. Tạo hồ sơ app tại https://appstoreconnect.apple.com — Apps → + → New App, chọn bundle ID `com.harry.eudr`, tên "EUDR Lâm Đồng", dán nội dung file 01/03.
3. Tạo chứng chỉ Apple Distribution + provisioning profile App Store cho `com.harry.eudr` tại https://developer.apple.com/account/resources/certificates/list và https://developer.apple.com/account/resources/profiles/list — xuất .p12, **không gửi qua chat**.
4. Tạo App Store Connect API key tại https://appstoreconnect.apple.com/access/integrations/api (role App Manager), tải .p8 một lần duy nhất, **không gửi qua chat**.
5. Đưa secrets vào repo `respring-2721`: https://github.com/nguyenthanhhuy88-collab/respring-2721/settings/secrets/actions — `CERT_P12_BASE64`, `CERT_PASSWORD`, `PROFILE_BASE64`, `KEYCHAIN_PASSWORD` (tự đặt), `TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64`. File nhị phân đổi sang base64 bằng lệnh `base64 -i file.p12 | pbcopy` trên Mac rồi dán.
6. Đặt workflow: mở https://github.com/nguyenthanhhuy88-collab/respring-2721/new/main/.github/workflows — tên file `testflight.yml`, dán nội dung [testflight.yml](testflight.yml), commit. (Muse GitHub App không ghi được file workflow nên bước này qua web.)
7. Bật GitHub Pages cho privacy URL: https://github.com/nguyenthanhhuy88-collab/eudr-ios/settings/pages — Deploy from a branch → `main` → `/docs` → Save. URL: https://nguyenthanhhuy88-collab.github.io/eudr-ios/privacy-policy
8. Chạy workflow: https://github.com/nguyenthanhhuy88-collab/respring-2721/actions — chọn "EUDR TestFlight" → Run workflow. Build lên App Store Connect sau vài phút xử lý.
9. Mời tester Internal: App Store Connect → app EUDR Lâm Đồng → TestFlight → Internal Testing → thêm thành viên team bằng email Apple ID của đồng nghiệp (tối đa 100). Đồng nghiệp cài app TestFlight, nhận lời mời là cài được.
