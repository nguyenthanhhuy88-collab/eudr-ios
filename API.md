# EUDR Lâm Đồng — API map (extracted 2026-12-20 from Harry's HAR + public JS)

Base: https://eudr.lamdong.gov.vn — Laravel + session cookie auth.
Login: GET /sign-in (parse CSRF meta/input), POST /login FormData {_token, email, password, remember}
  via http.post pattern; response `true` or redirect URL string; errors JSON {message}.
  If #rsa_public_key element exists, password RSA PKCS#1 v1.5 encrypted (JSEncrypt) — not present 20/12.
API calls: headers Accept: application/json, X-Requested-With: XMLHttpRequest, session cookie.
CSRF: `_token` in JSON body, or X-CSRF-TOKEN header. PATCH/DELETE via http wrapper (_method override).
Responses: {data: ..., message: ...}; errors {message, errors{field:[...]}}; 403 password_confirm_required possible.
Pagination: Laravel paginator {data:{current_page, data:[...], last_page, per_page, total, ...}}.

## Dashboard
GET /personal-task-details?include_legacy=0|1&start_date=YYYY-MM-DD&end_date=&surveyor_id=&group_ids[0]=
  -> data{totals{total,accepted,pending,pendingApproval,rejected,notStarted,acceptedPercentage,legacy},
          details{accepted[],pending[],pendingApproval[],rejected[],notStarted[]}, chart{labels[7],data[7]}}
GET /admin/application-notifications -> data{items[],count,generated_at}

## Reference data
GET /api/provinces/list?survey_access=1 -> [{code,name,lat,lon,communes:[{code,name,lat,lon,province_c}]}]
  (survey_access=1: only Lâm Đồng code 26; address_lookup param also exists)
GET /api/survey/administrative-boundaries?level=province|commune&code= -> GeoJSON FeatureCollection
GET /api/plant/seed/list (params TBD from step-3/captuoi.js — plant_id filter likely)

## Lots / tasks (survey step 1)
GET /api/task/detail/list?province_c=26&commune_c=24853&status=&paginate=1&per_page=20&page=1&search=
  item: {id, task_id, land_use_status_data_id, requester_id, approver_id, completed_at, rejection_reason,
         status:{converted,color,original}, submitted_at, reviewed_at,
         can_delete_survey_draft, can_edit_survey_result,
         task:{id,code,province_c,province,commune_c,commune,total_plot,total_plot_done,...},
         land_use_status_data:{id,tt,code,land_type,area,province_c,commune_c,province,commune,lat,lon,owner,risk_level,spatial_mode,garden},
         requester, approver}
  status.original: assigned=Đã giao, pending=Đang khảo sát, pending_approval=Chờ duyệt,
                   accepted=Hoàn thành, rejected=Từ chối
GET /api/land-use-status-data/show?id={tt} -> data{..., geom:"POLYGON WKT", task_detail{...}, garden}
GET /api/land-use-status-data/find-at-point?lon=&lat=&province_c=&commune_c= -> data{lot summary}
DELETE /api/task/detail/survey-draft?id={task_detail_id} (form _method pattern)

## Garden (survey steps 1-2, 5)
POST /api/garden/store {_token, filterScope:{province_c,province,commune_c,commune,tt,spatial_mode:"polygon"}}
  -> data{garden..., status:"pending", code:"C24853_xxxxx"}, message "Đã lưu thông tin ranh giới vườn"
  NOTE: fires on lot selection — auto-creates/starts survey. tt = land_use_status_data_id.
POST /api/garden/polygon/save {_token, overlap_action, filterScope:{...,id,tt,geometry_modified},
  polygonData:{polygons:[{geom:"WKT", area:ha(3dp), centroid_longitude, centroid_latitude,
                          properties:{originalProperties:{tt,geometry_modified}}}]}}
POST /api/garden/polygon/check-overlap {geom:"WKT", commune_c, exclude_garden_id}
  -> data{has_overlap, has_cadastral_overlap, cadastral_overlap_area_m2, ...}
POST /api/garden/center-point/save {_token, filterScope:{...,id,tt}, centerPoint:{...}}
GET  /api/garden/center-point-on-surface?id={garden_id}
PATCH /api/garden/update  gardenForm = {id, land_use_status_data_id, spatial_mode, owner_id, farmer_id,
  lat, lon, land_type, village, total_area, perennial_crop_land_area, annual_crop_area,
  land_area_and_construction, pond_surface_area, rice_cultivation_area, other_land_area, area_note,
  land_legal_status, is_change_land_use_area, reason_change_land_use_area}
  land_legal_status: certified|extract_pending|not_certified
  reason_change_land_use_area: "Mua thêm đất ngoài sổ"|"Chuyển nhượng một phần"|"Cho tặng/Thừa kế"|"Khác (Nhập lý do)"
  area units in UI: ha|m2|% (converted before save — verify in thongtin-dientich.js)
GET  /api/garden/show?id={garden_id} -> full garden for confirm step
POST /api/garden/request-approval {_token, id}  (submit for review, step 5)
GET  /api/garden/log/list?garden_id=&paginate=1&page=1&per_page=10
  item {id,garden_id,updater_id,descriptions,updater,created_at,updated_at}

## Plants (survey step 3)
GET  /api/garden/plant/list?garden_id=
POST /api/garden/plant/store (form fields: garden_id?, plant_id, pure_planting_area, intercropping_area,
  ages[i][planted_year|age|tree_quantity|plant_seed_id], total_plant, density,
  outputs[i][year|total_fresh_fruit_weight|total_particle_mass|note|latex_mass|impure_latex_mass|total_weight])
POST /api/garden/plant/update?id={id} (same fields)
DELETE /api/garden/plant/delete?id={id}
plant_id: 1 cafe-robusta, 2 cafe-arabica, 3 cao-su, 4 bo, 5 sau-rieng, 6 ho-tieu, 7 macca, 8 dau, 9 boi-loi

## Farmers
GET  /api/farmer/list?search=&paginate=1&per_page=20
  item {id,name,phone,address,province_c,commune_c,code,citizen_identification_number,note,
        creator_id,citizen_identification_lookup,province,commune,can_edit,created_at,updated_at}
POST /api/farmer/store (form: name, phone, province_c, commune_c, address,
  citizen_identification_number, note, _token, _method)
  (farmer update/delete endpoints NOT captured — farmer page not in HAR)

## Map layers (GeoServer, public tiles)
WMS https://eudrlamdong.vn/geoserver/_2025_EUDR/wms?service=WMS&request=GetMap
  &layers=_2025_EUDR:land_use_status_data&styles=eudr_cadastral_survey&format=image/png
  &transparent=true&version=1.1.1&width=256&height=256&srs=EPSG:3857&bbox={bbox}
WFS https://eudrlamdong.vn/geoserver/_2025_EUDR/ows?service=WFS&version=1.1.0&request=GetFeature
  &typeName=_2025_EUDR:land_use_status_data&outputFormat=application/json&srsName=EPSG:4326
  &maxFeatures=100&CQL_FILTER=tt={tt}
WFS bulk per commune VERIFIED 20/12/2026 (public, no auth):
  GET /geoserver/_2025_EUDR/ows?service=WFS&version=1.1.0&request=GetFeature
  &typeName=_2025_EUDR:land_use_status_data&outputFormat=application/json
  &srsName=EPSG:4326&CQL_FILTER=commune_c={code}
  Đam Rông 4 (24853): 4,824 features, ~5.3 MB, ~4 s. Feature geometry
  MultiPolygon (lon/lat), properties {tt, code, land_type, area,
  province_c, commune_c, province, commune, lat, lon, owner, risk_level,
  spatial_mode}. App stores these in SQLite lot_polygons as the offline
  vector cadastral layer (replaces slow WMS tiles when present).
Satellite base on web: Google mt0-3 tiles. App: MapKit satellite + WMS overlay + WKT polygon.
GET /admin/survey/garden-points?commune_c&east&north&south&west&zoom -> 403 for surveyor role. DO NOT USE.

## NOT captured (pages not in HAR 20/12)
- /admin/survey-review endpoints (approve/reject/list) — likely approver role; surveyor may only view own.
  Export: GET /admin/survey-review/export-pending
- /admin/farmer/index page actions (farmer update/delete/detail)
- Profile update endpoint

## Bổ sung 20/12/2026 — từ nhật ký đồng nghiệp (app Android vn.alang.eudr, đã verify máy thật)
- Login verify: POST /login multipart + X-CSRF-Token + X-Requested-With; thành công JSON `true` hoặc chuỗi URL; kiểm chứng bằng mở dashboard (app iOS v1.0.2 đã làm vậy).
- GET /admin/rsa-key: khóa RSA công khai + key_id. GET /admin/session-heartbeat: trạng thái phiên.
- Duyệt kết quả dùng chính /api/task/detail/list với is_survey_review=true, review_tab=pending|draft|history; lọc thêm group_id, surveyor_search, status. Xuất Excel: GET /admin/survey-review/export.
- task/detail/list thiếu paginate đúng kiểu -> HTTP 422 (app đã gửi paginate=1).
- farmer/list: KHÔNG có bộ lọc theo xã (đã thử province_c/commune_c, *_id, *_code, filter[commune_c], search tên/mã xã đều không thu hẹp 49.918). Tải 100/trang liên tục bị 429 ở ~5.700 bản ghi; giãn 600ms/trang.
- Dashboard web lọc surveyor_id, start_date, end_date; số liệu render sẵn trong HTML.
- Wizard bước 2 giàu hơn form app hiện tại: ảnh CCCD, giới tính, ngày sinh, nghề nghiệp, lý do/ngày thay đổi sở hữu, bảng diện tích đất 10 mục (ha), bảng lịch sử thay đổi. Bước 3-4 khóa tuần tự trên web.
- Tham chiếu Đam Rông 4: 8 thôn Đạ Kao, Đạ Long, Đạ Nhinh, Đạ Tông, Đưng K'Nớ, Lán Tranh, Mê Ka, Suối Nóng.
- App đồng nghiệp cố ý KHÔNG gọi endpoint ghi; nộp chính thức qua wizard web. Có gói bản đồ vệ tinh offline (Esri, zoom 13-17), nháp SQLite, nhập/xuất GeoJSON/KML, VN-2000 TM-3 107-45.
