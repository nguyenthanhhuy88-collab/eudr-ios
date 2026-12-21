# 04 — Checklist build & upload TestFlight

Ký hiệu: **[Harry]** = chỉ Harry làm được (tài khoản Apple/chứng chỉ) · **[Jarvis]** = Jarvis chuẩn bị sẵn · **[Chung]** = phối hợp.

> Nguyên tắc an toàn: **không gửi file .p8/.p12 hay mật khẩu chứng chỉ qua chat**. Mọi bí mật đi thẳng từ máy Harry vào GitHub Actions Secrets. Jarvis không cần và không nhận các file này.

## Bước 1 — Tạo App ID và hồ sơ app trên App Store Connect **[Harry]**

1. Vào https://developer.apple.com/account > Certificates, Identifiers & Profiles > Identifiers > **+** > App IDs > App.
   - Description: `EUDR Lam Dong`
   - Bundle ID (Explicit): `com.harry.eudr`
   - Capabilities: không cần bật gì thêm (app chỉ dùng GPS khi đang mở — không cần entitlement riêng).
2. Vào https://appstoreconnect.apple.com > My Apps > **+** > New App:
   - Platforms: iOS · Name: `EUDR Lâm Đồng` · Primary Language: Vietnamese · Bundle ID: chọn `com.harry.eudr` · SKU: `eudr-lamdong-001`.
3. Điền thông tin theo file `01-thong-tin-app.md`; App Privacy + Age Rating theo file `03`; Privacy Policy URL theo file `02` (đăng GitHub Pages trước).

## Bước 2 — Chuẩn bị ký số cho CI **[Harry]**

Đường build: GitHub Actions (runner macOS) archive bản ký số rồi upload TestFlight. Cần 3 bí mật, Harry tự đưa vào repo `eudr-ios` > Settings > Secrets and variables > Actions:

| Secret | Lấy ở đâu |
|---|---|
| `ASC_KEY_ID` + `ASC_ISSUER_ID` + `ASC_PRIVATE_KEY` (nội dung file .p8) | App Store Connect > Users and Access > Integrations > App Store Connect API > **+** tạo key quyền **App Manager**. File .p8 chỉ tải được **một lần** — lưu kỹ. Dán nội dung .p8 thẳng vào secret, không qua chat. |
| `DIST_CERT_P12_BASE64` + `DIST_CERT_PASSWORD` | Chứng chỉ **Apple Distribution**: tạo tại developer.apple.com > Certificates (cần CSR từ máy Mac: Keychain Access > Certificate Assistant > Request a Certificate). Tải .cer, cài vào Keychain, xuất ra .p12 kèm mật khẩu tự đặt, mã hoá base64 (`base64 -i cert.p12 \| pbcopy`) rồi dán vào secret. |
| `PROVISIONING_PROFILE_BASE64` | developer.apple.com > Profiles > **+** > App Store Connect (Distribution) cho App ID `com.harry.eudr` với chứng chỉ Distribution ở trên. Tải .mobileprovision, base64, dán vào secret. |

> Nếu Harry muốn build/upload thẳng từ máy Mac của mình bằng Xcode (Organizer > Distribute App > TestFlight) thì bỏ qua bước secret này — nhưng máy phải có Xcode + source; đường CI tiện hơn cho các bản sau.

## Bước 3 — Workflow GitHub Actions **[Jarvis viết, Harry duyệt secrets]**

Jarvis tạo `.github/workflows/testflight.yml` trong repo `eudr-ios` (chạy tay bằng workflow_dispatch), nội dung chính:

```yaml
name: TestFlight
on: workflow_dispatch
jobs:
  build-upload:
    runs-on: macos-26
    steps:
      - uses: actions/checkout@v4
      - name: Install XcodeGen + generate project
        run: brew install xcodegen && xcodegen generate
      - name: Import signing certificate
        # tạo keychain tạm, import .p12 từ secret, cài provisioning profile
      - name: Archive
        run: |
          xcodebuild archive -project EUDR.xcodeproj -scheme EUDR \
            -configuration Release -destination 'generic/platform=iOS' \
            -archivePath build/EUDR.xcarchive \
            CODE_SIGN_STYLE=Manual \
            CODE_SIGN_IDENTITY="Apple Distribution" \
            PROVISIONING_PROFILE_SPECIFIER="<tên profile>"
      - name: Export IPA (App Store Connect)
        # ExportOptions.plist: method=app-store-connect, signingStyle=manual
        run: xcodebuild -exportArchive -archivePath build/EUDR.xcarchive \
             -exportOptionsPlist ExportOptions.plist -exportPath build/export
      - name: Upload to TestFlight
        run: |
          xcrun altool --upload-app -f build/export/*.ipa -t ios \
            --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
        # file .p8 ghi ra ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8 từ secret
```

Việc Jarvis làm kèm khi viết workflow thật:
- Thêm `ITSAppUsesNonExemptEncryption=false` vào Info.plist (khỏi hỏi export compliance mỗi bản).
- Tự tăng build number mỗi lần upload (TestFlight không nhận trùng build của cùng version — build hiện tại 10, bản upload đầu tiên giữ 10 hoặc nhảy 11 cho chắc).
- Kiểm tra icon 1024×1024 không kênh alpha (App Store từ chối icon có alpha).

## Bước 4 — Sau khi upload **[Harry + Jarvis]**

1. Chờ Apple xử lý build (thường 5–30 phút), email báo khi xong. Nếu bị từ chối xử lý (icon alpha, thiếu purpose string...), Jarvis sửa code, tăng build, upload lại.
2. App Store Connect > app > **TestFlight**:
   - Điền Test Information: mô tả beta, email phản hồi, ghi chú reviewer + tài khoản demo (file `03`, mục E) nếu đi External.
   - Trả lời Export Compliance nếu bị hỏi (file `03`, mục C).
   - **Internal:** tạo nhóm Internal, thêm thành viên team, gán build — mời được ngay, không duyệt.
   - **External:** tạo nhóm External, gán build, **Submit for Review** (Beta App Review, thường 1–2 ngày), duyệt xong mới gửi link mời/email được.
3. Người nhận cài app **TestFlight** từ App Store, mở link mời, cài EUDR Lâm Đồng. Bản beta hết hạn sau 90 ngày — cần upload bản mới trước hạn nếu còn dùng.

## Bước 5 — Ảnh chụp màn hình **[Jarvis chuẩn bị, Harry duyệt]**

- TestFlight không bắt buộc screenshot. Chỉ cần khi nộp App Store công khai.
- Kích thước bắt buộc hiện nay: iPhone 6.9" — **1320×2868** (iPhone 16/17 Pro Max). Harry đang dùng iPhone 17 Pro Max nên chụp trực tiếp trên máy là đúng chuẩn; Jarvis dựng khung chú thích nếu muốn.
- Gợi ý 5 ảnh: bản đồ ranh thửa vệ tinh · chỉnh sửa ranh · danh sách lô · bước cây trồng/sản lượng · tiến độ khảo sát. **Che mờ tên/CCCD nông dân thật** trong ảnh công khai.

## Tóm tắt phân công

| Việc | Ai |
|---|---|
| Tạo App ID, hồ sơ app, điền metadata | Harry (nội dung Jarvis soạn sẵn ở file 01/03) |
| Đăng privacy policy lên URL công khai | Jarvis tạo file GitHub Pages, Harry bật Pages + duyệt nội dung |
| Tạo API key .p8, chứng chỉ Distribution .p12, provisioning profile, đưa vào GitHub Secrets | **Chỉ Harry** — không qua chat |
| Viết workflow build/upload, sửa code theo lỗi xử lý | Jarvis |
| Xin/cấp tài khoản demo cho reviewer | Harry quyết định/xin dự án |
| Mời tester, gửi link | Harry (Jarvis soạn sẵn nội dung "What to Test") |
