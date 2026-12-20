# EUDR Lâm Đồng — iOS app

Native SwiftUI client (iOS 17+) for the Lâm Đồng EUDR coffee growing-area
database at https://eudr.lamdong.gov.vn. Bundle ID `com.harry.eudr`.
No third-party dependencies, no web views — the map is native MapKit.

API contract: see [API.md](API.md) (mapped from the web system 2026-12-20).

## Features

- **Đăng nhập** — Laravel session login (CSRF + cookie), credentials kept in
  Keychain for silent re-login when the session expires. Logout clears both.
- **Tiến độ** — dashboard totals by status, approved-per-day bar chart
  (Swift Charts), date-range filter, legacy-data toggle, notification count.
- **Khảo sát** — province/commune pickers, status filter, searchable
  paginated lot list with status badges.
- **Bản đồ lô (full-screen, field-first)**
  - Satellite / hybrid / standard base, GeoServer WMS cadastral overlay
    toggle, administrative-boundary overlay toggle, compass, scale.
  - Floating controls: layers menu, GPS locate, GPS follow mode, zoom +/−
    (large targets for one-hand/gloved use).
  - Status-colored lot polygon; selected/editable polygon highlighted green.
  - Editing: large numbered vertex handles (≥44pt hit area), drag with
    snap-to-nearby-vertex + haptics, live area (ha) + perimeter readout,
    tap edge midpoint (+) to insert a vertex, long-press vertex to delete,
    undo stack.
  - Draw mode: crosshair-at-center + "Thêm điểm tại tâm ngắm" (precise with
    GPS) and tap-to-place; live area while drawing.
  - Center-point mode: crosshair confirm, tap-to-place, or current GPS
    position ("lấy vị trí hiện tại làm tâm vườn").
  - Tap-to-identify (find-at-point) → bottom sheet with lot info and
    actions (Xem chi tiết / Bắt đầu khảo sát).
  - Save boundary with overlap check + warning dialog; save center point.
  - Safeguard: survey start (`POST /api/garden/store`) only fires from the
    explicit "Bắt đầu khảo sát lô này" confirmation — never on lot viewing.
- **Bước 2** — owner/farmer pickers with search + add-farmer form, land
  legal status, land type, village, area breakdown with ha/m²/% unit
  conversion, total auto-sum, land-use-change reason. PATCH garden/update.
- **Bước 3** — crops list, add/edit/delete with repeatable age rows
  (planted year, age, tree quantity, seed picker) and yield-by-year rows.
- **Xác nhận & gửi duyệt** — garden summary, crop summary, update history
  log, submit for approval with confirmation. Delete survey draft when the
  server allows it.
- **Duyệt kết quả** — own lots filterable by status (default Chờ duyệt),
  read-only detail. Approve/reject endpoints were not captured from the web
  (likely approver role) — see note in `ReviewView.swift`.
- **Nông dân** — searchable paginated list, detail, add farmer.

## Build

Project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
brew install xcodegen
xcodegen generate
open EUDR.xcodeproj
```

### Unsigned IPA via GitHub Actions

`.github/workflows/build-ipa.yml` runs on tag push `v*` and manual dispatch:
macOS runner → XcodeGen → `xcodebuild` with `CODE_SIGNING_ALLOWED=NO` →
packages `EUDR.app` into `EUDR-unsigned.ipa`, uploaded as artifact
**EUDR-unsigned-ipa**.

### Signing / install (Feather)

The IPA is unsigned. Sign and install with Feather using your Apple
Developer certificate (same flow as the Respring app): import the IPA in
Feather, sign with your certificate, install. Bundle ID `com.harry.eudr`;
location permission is requested for GPS center-point capture.

## Assumptions to verify against the backend

Marked `ASSUMPTION` in code; summary:

1. `overlap_action: "keep"` when saving despite overlap (web value for this
   branch not captured; `"exclude"` for no-overlap is confirmed).
2. `centerPoint` payload `{lat, lon}` (latitude/longitude also sent).
3. Plant store/update + farmer store accept JSON bodies (web posts forms;
   Laravel `input()` reads both).
4. `GET /api/plant/seed/list?plant_id=` returns `[{id, name}]` or `{data: [...]}`.
5. Administrative boundaries: `level=commune&code={commune_c}` mirrors
   `level=province`.
6. Review tab: `task/detail/list` without `commune_c` returns the
   surveyor's lots across the province.
7. Area unit `%` means percent of total area.
8. `garden/show` returns garden fields with the same names as the update
   form, optionally embedding `owner`/`farmer` objects.
9. Login `remember=1`; RSA password encryption not present on the sign-in
   page when mapped (if `#rsa_public_key` appears, login needs updating).

## Not yet captured from the web

- `/admin/survey-review` approve/reject endpoints.
- Farmer update/delete, profile update.
