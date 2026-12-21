# EUDR Lâm Đồng — iOS app

Native SwiftUI client (iOS 17+) for the Lâm Đồng EUDR coffee growing-area
database at https://eudr.lamdong.gov.vn. Bundle ID `com.harry.eudr`.
No third-party dependencies, no web views — the map is native MapKit.

API contract: see [API.md](API.md) (mapped from the web system 2026-12-20).

- **v1.0 (build 13) — bản chính thức đầu tiên (21/12/2026)** — đặt lại số phiên bản; Duyệt kết quả hiện Xoá bài cho lô Đang khảo sát / Chờ duyệt / Từ chối như web.
- **v1.3.3 (build 12)** — Duyệt kết quả: Chỉnh sửa / Xoá bài như web (swipe + nhấn giữ), theo cờ can_edit_survey_result / can_delete_survey_draft.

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
- **Dữ liệu offline** (tab Tài khoản → Dữ liệu offline) — on-device SQLite
  database (system SQLite3, no packages) for fast field use:
  - **Thửa đất**: manual sync downloads every lot of the selected commune
    (`task/detail/list`, 100/page, 600ms throttle, HTTP 429 → wait 5s and
    retry the same page). The commune's lots are swapped into SQLite in one
    transaction, so a failed sync keeps the previous data. The Khảo sát list
    then reads from the device instantly — search (diacritic-insensitive)
    and status filter run locally, no signal needed; tapping a lot opens
    the same detail flow. Without synced data the list pages online as before.
  - **Nông hộ**: the server has no commune filter for `farmer/list`
    (verified), so sync scans the whole ~49,918-record list (~500 pages,
    same throttle/backoff) and keeps only the selected commune. It writes
    page by page and persists the next page, so cancel/429/app-kill resumes
    where it stopped. Best run once on Wi-Fi. The Nông dân tab then lists
    the commune's farmers from the device (name/phone/CCCD search) with a
    toggle back to the online system-wide list.
  - **Lớp ranh giới thửa đất (tích hợp vào nền bản đồ)**: the commune's
    cadastral boundaries download automatically in the background when
    the lot map opens (public GeoServer WFS `land_use_status_data`
    GeoJSON, EPSG:4326; Đam Rông 4 ≈ 4,824 lots / 5.3 MB) into SQLite
    (`lot_polygons`, bbox-indexed, rings simplified when >200 points) —
    no manual step; re-downloads only when missing or older than 30 days,
    with a small progress pill on the map and WMS as fallback while
    waiting/on failure. Boundaries are rasterized on-device into cached
    map tiles (`CadastralTileOverlay`, zoom 12–19, 512px retina tiles in
    `Application Support/CadastralTiles/{commune}/{z}/{x}/{y}.png`,
    status-tinted when lots are synced, invalidated on re-sync/delete),
    so pan/zoom never waits on the slow WMS or on overlay rebuilds.
    Tap-identify is point-in-polygon on device, instant and offline.
    One-tap grid button on the map toggles the whole lot layer
    (offline tiles + WMS, persisted); the layers menu has the master
    switch plus per-source toggles (offline default ON, WMS default OFF
    once local polygons exist, still available as online fallback).
    Manual re-sync/delete lives in Dữ liệu offline. Only one commune's
    polygons are kept at a time.
  - **Bản đồ vệ tinh offline**: Esri World Imagery tile pack, zoom 13–17,
    radius 3/5/10/15 km around the commune center (or current GPS), with
    size estimate (~25 KB/tile), progress, cancel/resume (existing tiles
    are skipped) and delete. Tiles live in
    `Application Support/OfflineTiles/{z}/{x}/{y}.jpg`. The lot map uses
    this base by default once a pack exists (toggle "Bản đồ offline (Esri)"
    in the layers menu); missing tiles fall back to online Esri, and the
    WMS cadastral overlay stays on top. Esri imagery date may differ from
    the web's Google base.
  - Sync is read-only (GETs only). Lot/farmer sync runs only when the
    user taps sync; the cadastral boundary layer is the one exception —
    it auto-downloads in the background when the lot map opens (above).
    Storage usage and delete-all live in the same
    screen. Province/commune list + last selection are cached too, so the
    Khảo sát screen opens instantly offline.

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
