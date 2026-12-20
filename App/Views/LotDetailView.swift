import SwiftUI
import MapKit
import CoreLocation
import UIKit

/// Lot detail — full-screen native map is the centerpiece.
/// Viewing a lot never writes to the server: starting the survey
/// (POST /api/garden/store) requires the explicit "Bắt đầu khảo sát lô này"
/// confirmation, because the web auto-saves on mere lot selection.
struct LotDetailView: View {
    var item: TaskDetail
    var readOnly: Bool = false

    @StateObject private var location = LocationProvider()
    @ObservedObject private var polygonSync = PolygonSync.shared
    @Environment(\.dismiss) private var dismiss

    @State private var detail: LotDetail?
    @State private var garden: Garden?
    @State private var boundaryRings: [[CLLocationCoordinate2D]] = []
    @State private var referenceRings: [[CLLocationCoordinate2D]] = []
    @State private var vertices: [CLLocationCoordinate2D] = []
    @State private var liveVertices: [CLLocationCoordinate2D]?
    @State private var centerPoint: CLLocationCoordinate2D?
    @State private var mapCenter: CLLocationCoordinate2D?
    @State private var mode: MapMode = .view
    @State private var mapType: MKMapType = .satellite
    /// Master switch for the whole lot-boundary layer (vector offline +
    /// WMS). One-tap quick button on the map; persisted across launches.
    /// Off → satellite + current lot ring only.
    @AppStorage("lotLayerEnabled") private var lotLayerEnabled = true
    /// Source toggles inside the layer menu. Defaults applied once in
    /// applyLayerDefaults(): offline vector ON, WMS OFF when local
    /// polygons exist (ON when they don't, as the online fallback).
    @State private var showOfflinePolygons = true
    @State private var showWMS = true
    @State private var layerDefaultsApplied = false
    @State private var hasLocalPolygons = false
    /// Default to the offline Esri base when a tile pack has been downloaded.
    @State private var useOfflineBase = TilePackManager.hasDownloadedPack
    @State private var showBoundary = true
    @State private var followUser = false
    @State private var centerOnUserSignal = 0
    @State private var zoomInSignal = 0
    @State private var zoomOutSignal = 0
    @State private var selectedVertex: Int?
    @State private var undoStack: [[CLLocationCoordinate2D]] = []
    @State private var suppressUndoPush = false
    @State private var lastVerticesSnapshot: [CLLocationCoordinate2D] = []

    @State private var identifiedLot: LotData?
    @State private var navigateToIdentified = false
    @State private var navigationLot: LotData?
    @State private var showInfoSheet = false

    @State private var isLoading = false
    /// Detail load failed (offline/server): garden state is UNKNOWN, so
    /// starting a survey must stay blocked — the lot may already have a
    /// garden on the server and re-starting could duplicate/reset it.
    @State private var loadFailed = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var showStartConfirm = false
    @State private var showDeleteDraftConfirm = false
    @State private var overlapPrompt: OverlapResult?

    private var tt: Int { item.landUseStatusDataId ?? item.lot?.id ?? item.id }
    private var communeCode: String? {
        detail?.communeCode ?? item.lot?.communeCode
            ?? OfflineStore.shared.meta(OfflineStore.MetaKey.selectedCommune)
    }
    private var lotCode: String { detail?.code ?? item.lot?.code ?? "Lô #\(tt)" }
    private var status: StatusObject? { item.status ?? detail?.taskDetail?.status }
    private var readoutVertices: [CLLocationCoordinate2D] { liveVertices ?? vertices }
    private var verticesKey: String {
        vertices.map { String(format: "%.7f,%.7f", $0.latitude, $0.longitude) }
            .joined(separator: ";")
    }
    private var readoutAreaHa: Double { Geo.areaHectares(of: readoutVertices) }
    private var readoutPerimeter: Double { Geo.perimeterMeters(of: readoutVertices) }

    var body: some View {
        ZStack {
            LotMapView(
                vertices: $vertices,
                boundaryRings: boundaryRings,
                showBoundary: showBoundary,
                referenceRings: referenceRings,
                referenceColor: status?.swiftUIColor ?? .yellow,
                centerPoint: $centerPoint,
                mode: readOnly ? .identify : mode,
                mapType: mapType,
                showWMS: lotLayerEnabled && showWMS,
                showOfflinePolygons: lotLayerEnabled && showOfflinePolygons && hasLocalPolygons,
                polygonCommuneCode: communeCode,
                useOfflineBase: useOfflineBase,
                followUser: followUser,
                regionKey: lotCode,
                initialCenter: initialCenter,
                centerOnUserSignal: centerOnUserSignal,
                userCoordinate: location.coordinate,
                zoomInSignal: zoomInSignal,
                zoomOutSignal: zoomOutSignal,
                onTapIdentify: { coord in Task { await identify(at: coord) } },
                onSelectVertex: { index in selectedVertex = index },
                onLiveVertices: { live in liveVertices = live },
                onCenterChange: { center in mapCenter = center },
                onFollowChanged: { following in followUser = following }
            )
            .ignoresSafeArea(edges: [.top, .bottom])

            if !readOnly && (mode == .draw || mode == .pickCenter) {
                crosshair
            }

            VStack {
                topBar
                polygonSyncPill
                HStack(alignment: .top) {
                    Spacer()
                    floatingControls
                }
                Spacer()
                bottomPanel
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .navigationTitle(lotCode)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await load() }
        .onAppear {
            location.start()
            refreshLocalPolygons()
            applyLayerDefaults()
            autoSyncPolygons()
        }
        .onChange(of: polygonSync.phase) { _, phase in
            guard polygonSync.syncCommune == communeCode else { return }
            switch phase {
            case .done:
                refreshLocalPolygons()
                // Local layer is in: it replaces the slow WMS unless the
                // user explicitly chose to keep WMS on.
                if UserDefaults.standard.object(forKey: "showWMSLayer") == nil {
                    showWMS = false
                }
                if UserDefaults.standard.object(forKey: "showOfflinePolygons") == nil {
                    showOfflinePolygons = true
                }
            case .failed:
                refreshLocalPolygons()
                // Subtle fallback: keep the online WMS layer visible.
                if !hasLocalPolygons,
                   UserDefaults.standard.object(forKey: "showWMSLayer") == nil {
                    showWMS = true
                }
            default:
                break
            }
        }
        .onDisappear { location.stop() }
        .onChange(of: verticesKey) { _, _ in
            // vertices themselves aren't Equatable; track via key + snapshot.
            if suppressUndoPush {
                suppressUndoPush = false
            } else {
                undoStack.append(lastVerticesSnapshot)
                if undoStack.count > 40 { undoStack.removeFirst() }
            }
            lastVerticesSnapshot = vertices
        }
        .sheet(item: $identifiedLot) { lot in
            identifySheet(lot)
                .presentationDetents([.height(240), .medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showInfoSheet) {
            infoSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .navigationDestination(isPresented: $navigateToIdentified) {
            if let lot = navigationLot {
                LotDetailView(item: Self.taskDetail(from: lot), readOnly: readOnly)
            }
        }
        .confirmationDialog(
            "Bắt đầu khảo sát lô \(lotCode)?",
            isPresented: $showStartConfirm,
            titleVisibility: .visible
        ) {
            Button("Bắt đầu khảo sát") { Task { await startSurvey() } }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Hệ thống sẽ tạo hồ sơ khảo sát cho lô này và chuyển trạng thái sang \"Đang khảo sát\" dưới tài khoản của bạn.")
        }
        .confirmationDialog(
            "Xóa bản nháp khảo sát của lô này?",
            isPresented: $showDeleteDraftConfirm,
            titleVisibility: .visible
        ) {
            Button("Xóa bản nháp", role: .destructive) { Task { await deleteDraft() } }
            Button("Hủy", role: .cancel) {}
        }
        .alert("Cảnh báo chồng lấn ranh giới", isPresented: overlapAlertBinding) {
            Button("Vẫn lưu ranh này") { Task { await savePolygon(overlapAction: "keep") } }
            Button("Hủy", role: .cancel) { overlapPrompt = nil }
        } message: {
            Text(overlapMessage)
        }
    }

    private static func taskDetail(from lot: LotData) -> TaskDetail {
        // Minimal TaskDetail for navigating to a lot found via find-at-point.
        let json: [String: Any] = ["id": 0, "land_use_status_data_id": lot.id]
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        var decoded = (try? JSONDecoder().decode(TaskDetail.self, from: data))
            ?? TaskDetail(id: 0)
        decoded.lot = lot
        return decoded
    }

    /// Build the identify-sheet model from a stored offline polygon.
    private static func lotData(from polygon: OfflineStore.CadastralPolygonData) -> LotData {
        var json: [String: Any] = ["id": polygon.tt, "tt": polygon.tt]
        if let code = polygon.code { json["code"] = code }
        if let owner = polygon.owner { json["owner"] = owner }
        if let area = polygon.area { json["area"] = area }
        if let landType = polygon.landType { json["land_type"] = landType }
        if let commune = polygon.communeName { json["commune"] = commune }
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        return (try? JSONDecoder().decode(LotData.self, from: data))
            ?? LotData(id: polygon.tt)
    }

    private var overlapAlertBinding: Binding<Bool> {
        Binding(get: { overlapPrompt != nil },
                set: { if !$0 { overlapPrompt = nil } })
    }

    private var overlapMessage: String {
        guard let overlap = overlapPrompt else { return "" }
        var lines: [String] = []
        if overlap.hasOverlap?.value == true {
            lines.append("Ranh vẽ chồng lấn với vườn đã khảo sát khác.")
        }
        if overlap.hasCadastralOverlap?.value == true {
            let m2 = overlap.cadastralOverlapAreaM2?.value ?? 0
            lines.append("Ranh lô giao với bản đồ địa chính: \(Fmt.number(m2, digits: 0)) m². Bạn có thể tiếp tục khảo sát với ranh đã chọn.")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Floating UI

    private var crosshair: some View {
        ZStack {
            Circle()
                .stroke(Color.white, lineWidth: 2)
                .frame(width: 44, height: 44)
                .shadow(radius: 2)
            Circle()
                .fill(Color.red)
                .frame(width: 6, height: 6)
            Rectangle().fill(Color.white).frame(width: 2, height: 18).offset(y: -32)
            Rectangle().fill(Color.white).frame(width: 2, height: 18).offset(y: 32)
            Rectangle().fill(Color.white).frame(width: 18, height: 2).offset(x: -32)
            Rectangle().fill(Color.white).frame(width: 18, height: 2).offset(x: 32)
        }
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lotCode).font(.headline)
                Text([detail?.commune ?? item.lot?.commune,
                      detail?.province ?? item.lot?.province]
                    .compactMap { $0 }.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusBadge(status: status)
            Button {
                showInfoSheet = true
            } label: {
                Image(systemName: "info.circle.fill")
                    .font(.title3)
            }
            .accessibilityLabel("Thông tin lô")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
    }

    private var floatingControls: some View {
        VStack(spacing: 10) {
            Menu {
                Picker("Nền bản đồ", selection: $mapType) {
                    Label("Vệ tinh", systemImage: "globe.asia.australia.fill").tag(MKMapType.satellite)
                    Label("Vệ tinh + nhãn", systemImage: "map.fill").tag(MKMapType.hybrid)
                    Label("Bản đồ thường", systemImage: "map").tag(MKMapType.standard)
                }
                Toggle(isOn: $useOfflineBase) {
                    Label("Bản đồ offline (Esri)", systemImage: "internaldrive.fill")
                }
                Toggle(isOn: $lotLayerEnabled) {
                    Label("Lớp thửa đất", systemImage: "square.grid.3x3.fill")
                }
                Toggle(isOn: $showOfflinePolygons) {
                    Label("Ranh giới thửa (offline)", systemImage: "internaldrive.fill")
                }
                .disabled(!hasLocalPolygons)
                .onChange(of: showOfflinePolygons) { _, on in
                    UserDefaults.standard.set(on, forKey: "showOfflinePolygons")
                }
                Toggle(isOn: $showWMS) {
                    Label("Lớp địa chính (WMS trực tuyến)", systemImage: "antenna.radiowaves.left.and.right")
                }
                .onChange(of: showWMS) { _, on in
                    UserDefaults.standard.set(on, forKey: "showWMSLayer")
                }
                if !hasLocalPolygons {
                    Text("Lớp ranh giới thửa đất tự tải về máy khi mở bản đồ; trong lúc chờ, lớp địa chính trực tuyến được dùng thay.")
                }
                Toggle(isOn: $showBoundary) {
                    Label("Ranh giới hành chính", systemImage: "square.dashed")
                }
            } label: {
                controlIcon("square.3.layers.3d.fill")
            }
            .accessibilityLabel("Lớp bản đồ")

            // One-tap master switch for the lot-boundary layer.
            Button {
                lotLayerEnabled.toggle()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                controlIcon(lotLayerEnabled ? "square.grid.3x3.fill" : "square.grid.3x3",
                            active: lotLayerEnabled)
            }
            .accessibilityLabel(lotLayerEnabled
                                ? "Tắt lớp thửa đất" : "Bật lớp thửa đất")

            Button {
                location.requestLocation()
                followUser = false
                centerOnUserSignal += 1
            } label: {
                controlIcon("location.fill")
            }
            .accessibilityLabel("Về vị trí của tôi")

            Button {
                location.requestLocation()
                followUser.toggle()
                if followUser { centerOnUserSignal += 1 }
            } label: {
                controlIcon(followUser ? "location.north.line.fill" : "location.north.line",
                            active: followUser)
            }
            .accessibilityLabel("Theo dõi vị trí GPS")

            VStack(spacing: 0) {
                Button {
                    zoomInSignal += 1
                } label: {
                    Image(systemName: "plus")
                        .font(.title3.weight(.bold))
                        .frame(width: 48, height: 48)
                }
                .accessibilityLabel("Phóng to")
                Divider().frame(width: 32)
                Button {
                    zoomOutSignal += 1
                } label: {
                    Image(systemName: "minus")
                        .font(.title3.weight(.bold))
                        .frame(width: 48, height: 48)
                }
                .accessibilityLabel("Thu nhỏ")
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        }
        .padding(.top, 10)
    }

    private func controlIcon(_ systemName: String, active: Bool = false) -> some View {
        Image(systemName: systemName)
            .font(.title3)
            .foregroundStyle(active ? Color.white : Color.primary)
            .frame(width: 48, height: 48)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 14).fill(Color.green)
                } else {
                    RoundedRectangle(cornerRadius: 14).fill(.regularMaterial)
                }
            }
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }

    private var bottomPanel: some View {
        VStack(spacing: 10) {
            if let errorMessage { ErrorBanner(message: errorMessage) }
            if let infoMessage {
                Label(infoMessage, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if location.authorizationDenied {
                Label("Chưa cấp quyền vị trí GPS cho app.", systemImage: "location.slash.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !readOnly {
                Picker("Chế độ", selection: $mode) {
                    Text("Xem").tag(MapMode.view)
                    Text("Chọn lô").tag(MapMode.identify)
                    Text("Vẽ ranh").tag(MapMode.draw)
                    Text("Sửa điểm").tag(MapMode.editVertices)
                    Text("Tâm vườn").tag(MapMode.pickCenter)
                }
                .pickerStyle(.segmented)

                readoutRow
                modeActions
                primaryActions
            } else {
                readoutRow
                Text("Chạm lên bản đồ để xem lô tại điểm đó.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isLoading || isSaving {
                LoadingRow(text: isSaving ? "Đang lưu lên hệ thống…" : "Đang tải chi tiết lô…")
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 3)
    }

    private var readoutRow: some View {
        HStack(spacing: 16) {
            Label("\(readoutVertices.count) điểm",
                  systemImage: "point.3.connected.trianglepath.dotted")
            Label(readoutVertices.count >= 3 ? Fmt.ha(readoutAreaHa) : "— ha",
                  systemImage: "square.dashed")
            Label(readoutVertices.count >= 2
                    ? String(format: "%.0f m", readoutPerimeter) : "— m",
                  systemImage: "ruler")
            Spacer()
            if !readOnly {
                Button {
                    undo()
                } label: {
                    Label("Hoàn tác", systemImage: "arrow.uturn.backward")
                }
                .disabled(undoStack.isEmpty)
            }
        }
        .font(.subheadline.weight(.medium))
    }

    @ViewBuilder
    private var modeActions: some View {
        switch mode {
        case .draw:
            HStack(spacing: 10) {
                Button {
                    if let center = mapCenter {
                        vertices.append(center)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                } label: {
                    Label("Thêm điểm tại tâm ngắm", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    if !vertices.isEmpty { vertices.removeLast() }
                } label: {
                    Label("Bỏ điểm cuối", systemImage: "delete.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(vertices.isEmpty)
            }
            Text("Di chuyển bản đồ đưa tâm ngắm vào góc vườn rồi bấm \"Thêm điểm\", hoặc chạm trực tiếp lên bản đồ. Đủ 3 điểm là khép ranh được.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .editVertices:
            HStack(spacing: 10) {
                Button(role: .destructive) {
                    if let idx = selectedVertex, vertices.indices.contains(idx), vertices.count > 3 {
                        vertices.remove(at: idx)
                        selectedVertex = nil
                    }
                } label: {
                    Label("Xóa điểm đã chọn", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(selectedVertex == nil || vertices.count <= 3)

                Button {
                    vertices = referenceRings.first.map(openRing) ?? []
                    selectedVertex = nil
                } label: {
                    Label("Đặt lại ranh gốc", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Text("Kéo điểm để sửa ranh (tự bắt dính điểm lân cận), chạm dấu + giữa cạnh để chèn điểm, nhấn giữ điểm để xóa.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .pickCenter:
            HStack(spacing: 10) {
                Button {
                    if let center = mapCenter {
                        centerPoint = center
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                } label: {
                    Label("Đặt tâm tại tâm ngắm", systemImage: "scope")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    location.requestLocation()
                    if let coord = location.coordinate, !location.isStaleFix {
                        centerPoint = coord
                        if let accuracy = location.horizontalAccuracy, accuracy > 30 {
                            infoMessage = "Đã lấy GPS làm tâm vườn, nhưng sai số đang ±\(Int(accuracy.rounded())) m — chờ vài giây cho GPS ổn định rồi lấy lại sẽ chính xác hơn."
                        } else if let accuracy = location.horizontalAccuracy {
                            infoMessage = "Đã lấy vị trí GPS hiện tại làm tâm vườn (sai số ±\(Int(accuracy.rounded())) m)."
                        } else {
                            infoMessage = "Đã lấy vị trí GPS hiện tại làm tâm vườn."
                        }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    } else if location.authorizationDenied {
                        errorMessage = "Chưa cấp quyền vị trí GPS cho app. Vào Cài đặt → EUDR Lâm Đồng → Vị trí để bật."
                    } else if location.coordinate != nil {
                        infoMessage = "GPS chưa bắt được vị trí mới (đang là vị trí cũ). Ra chỗ thoáng, chờ vài giây rồi bấm lại."
                    } else {
                        infoMessage = "Đang lấy vị trí GPS… bấm lại sau vài giây."
                    }
                } label: {
                    Label("GPS hiện tại", systemImage: "location.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        case .identify:
            Text("Chạm vào một thửa trên bản đồ để xem thông tin lô tại điểm đó.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .view:
            EmptyView()
        }
    }

    @ViewBuilder
    private var primaryActions: some View {
        if garden == nil && loadFailed {
            VStack(spacing: 8) {
                Text("Chưa tải được chi tiết lô nên chưa biết lô đã có hồ sơ khảo sát hay chưa. Tải lại khi có mạng để tránh tạo trùng hồ sơ.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Task { await load() }
                } label: {
                    Label("Thử tải lại chi tiết lô", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isLoading)
            }
        } else if garden == nil {
            Button {
                showStartConfirm = true
            } label: {
                Label("Bắt đầu khảo sát lô này", systemImage: "play.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isSaving || isLoading)
        } else if let garden {
            HStack(spacing: 10) {
                Button {
                    Task { await checkOverlapThenSave() }
                } label: {
                    Label("Lưu ranh giới", systemImage: "square.dashed.inset.filled")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isSaving || vertices.count < 3)

                Button {
                    Task { await saveCenterPoint() }
                } label: {
                    Label("Lưu tâm vườn", systemImage: "scope")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(isSaving || centerPoint == nil)
            }
            HStack(spacing: 10) {
                NavigationLink {
                    GardenFormView(garden: garden, lotCode: lotCode)
                } label: {
                    Label("Bước 2", systemImage: "person.text.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                NavigationLink {
                    PlantsView(gardenId: garden.id, lotCode: lotCode)
                } label: {
                    Label("Bước 3", systemImage: "leaf.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                NavigationLink {
                    ConfirmView(gardenId: garden.id, lotCode: lotCode)
                } label: {
                    Label("Gửi duyệt", systemImage: "paperplane.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        suppressUndoPush = true
        vertices = previous
        selectedVertex = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: - Sheets

    private func identifySheet(_ lot: LotData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(lot.code ?? "Lô #\(lot.id)")
                    .font(.title3.weight(.bold))
                Spacer()
                if lot.id == tt {
                    Text("Lô đang xem")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.18))
                        .foregroundStyle(.green)
                        .clipShape(Capsule())
                }
            }
            InfoRow(label: "Chủ sở hữu (địa chính)",
                    value: lot.owner?.value ?? "—")
            InfoRow(label: "Diện tích", value: Fmt.ha(lot.area?.value))
            InfoRow(label: "Loại đất", value: lot.landType ?? "—")
            InfoRow(label: "Xã", value: lot.commune ?? "—")
            Spacer()
            HStack(spacing: 10) {
                if lot.id != tt {
                    Button {
                        navigationLot = lot
                        identifiedLot = nil
                        Task {
                            try? await Task.sleep(for: .milliseconds(400))
                            navigateToIdentified = true
                        }
                    } label: {
                        Label("Xem chi tiết", systemImage: "arrow.right.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                if !readOnly && garden == nil && lot.id == tt {
                    Button {
                        identifiedLot = nil
                        showStartConfirm = true
                    } label: {
                        Label("Bắt đầu khảo sát", systemImage: "play.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
        }
        .padding(20)
    }

    private var infoSheet: some View {
        NavigationStack {
            List {
                Section("Thông tin lô") {
                    InfoRow(label: "Mã lô", value: lotCode)
                    InfoRow(label: "Trạng thái", value: status?.label ?? "—")
                    InfoRow(label: "Chủ sở hữu (địa chính)",
                            value: detail?.owner?.value ?? item.lot?.owner?.value ?? "—")
                    InfoRow(label: "Diện tích địa chính",
                            value: Fmt.ha(detail?.area?.value ?? item.lot?.area?.value))
                    InfoRow(label: "Loại đất", value: detail?.landType ?? item.lot?.landType ?? "—")
                    InfoRow(label: "Xã", value: detail?.commune ?? item.lot?.commune ?? "—")
                    InfoRow(label: "Tỉnh", value: detail?.province ?? item.lot?.province ?? "—")
                    if let lat = detail?.lat?.value ?? item.lot?.lat?.value,
                       let lon = detail?.lon?.value ?? item.lot?.lon?.value {
                        InfoRow(label: "Tọa độ lô",
                                value: String(format: "%.6f, %.6f", lat, lon))
                    }
                }
                if let garden {
                    Section("Hồ sơ khảo sát") {
                        InfoRow(label: "Mã vườn", value: garden.code ?? "#\(garden.id)")
                        InfoRow(label: "Trạng thái vườn", value: garden.status?.value ?? "—")
                        InfoRow(label: "Tổng diện tích khảo sát",
                                value: Fmt.ha(garden.totalArea?.value))
                    }
                }
                if let reason = item.rejectionReason, !reason.isEmpty {
                    Section("Lý do từ chối") {
                        Text(reason).foregroundStyle(.red)
                    }
                }
                if !readOnly && item.canDeleteSurveyDraft?.value == true {
                    Section {
                        Button(role: .destructive) {
                            showInfoSheet = false
                            showDeleteDraftConfirm = true
                        } label: {
                            Label("Xóa bản nháp khảo sát", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle(lotCode)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Data

    private var initialCenter: CLLocationCoordinate2D? {
        if let lat = detail?.lat?.value ?? item.lot?.lat?.value,
           let lon = detail?.lon?.value ?? item.lot?.lon?.value {
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        return nil
    }

    private func openRing(_ ring: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        var pts = ring
        if pts.count > 1, let first = pts.first, let last = pts.last,
           first.latitude == last.latitude, first.longitude == last.longitude {
            pts.removeLast()
        }
        return pts
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result: LotDetail = try await APIClient.shared.get(
                "/api/land-use-status-data/show", query: ["id": "\(tt)"]
            )
            detail = result
            garden = result.garden
            if let geom = result.geom {
                referenceRings = Geo.parseWKT(geom)
                if vertices.isEmpty, let outer = referenceRings.first {
                    suppressUndoPush = true
                    vertices = openRing(outer)
                }
            }
            if let lat = result.garden?.lat?.value ?? result.lat?.value,
               let lon = result.garden?.lon?.value ?? result.lon?.value {
                centerPoint = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            }
            loadFailed = false
            refreshLocalPolygons()
            autoSyncPolygons()
            await loadBoundary()
        } catch is CancellationError {
        } catch {
            loadFailed = true
            errorMessage = error.localizedDescription
        }
    }

    private func loadBoundary() async {
        // ASSUMPTION: level=commune&code={commune_c} mirrors level=province.
        let communeCode = detail?.communeCode ?? item.lot?.communeCode
        let provinceCode = detail?.provinceCode ?? item.lot?.provinceCode
        let attempts: [[String: String]] = [
            communeCode.map { ["level": "commune", "code": $0] },
            provinceCode.map { ["level": "province", "code": $0] },
            ["level": "province"],
        ].compactMap { $0 }

        for query in attempts {
            if let geojson: Data = try? await APIClient.shared.getRaw(
                "/api/survey/administrative-boundaries", query: query
            ) {
                let rings = Geo.parseGeoJSON(geojson)
                if !rings.isEmpty {
                    boundaryRings = rings
                    return
                }
            }
        }
    }

    private func filterScope(includeGardenId: Bool) -> [String: Any] {
        var scope: [String: Any] = [
            "province_c": detail?.provinceCode ?? item.lot?.provinceCode ?? "",
            "province": detail?.province ?? item.lot?.province ?? "",
            "commune_c": detail?.communeCode ?? item.lot?.communeCode ?? "",
            "commune": detail?.commune ?? item.lot?.commune ?? "",
            "tt": tt,
            "spatial_mode": "polygon",
        ]
        if includeGardenId, let garden {
            scope["id"] = garden.id
        }
        return scope
    }

    private func startSurvey() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let created: Garden = try await APIClient.shared.send(
                method: "POST",
                path: "/api/garden/store",
                body: ["filterScope": filterScope(includeGardenId: false)]
            )
            garden = created
            infoMessage = "Đã bắt đầu khảo sát lô \(lotCode). Giờ lưu ranh giới, tâm vườn rồi điền bước 2, 3."
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func refreshLocalPolygons() {
        guard let communeCode else {
            hasLocalPolygons = false
            return
        }
        hasLocalPolygons = OfflineStore.shared.hasPolygons(communeCode: communeCode)
    }

    /// First-open defaults: offline vector ON; WMS OFF when local polygons
    /// exist (vector replaces it), ON otherwise. User choices persist.
    private func applyLayerDefaults() {
        guard !layerDefaultsApplied else { return }
        layerDefaultsApplied = true
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "showOfflinePolygons") != nil {
            showOfflinePolygons = defaults.bool(forKey: "showOfflinePolygons")
        } else {
            showOfflinePolygons = true
        }
        if defaults.object(forKey: "showWMSLayer") != nil {
            showWMS = defaults.bool(forKey: "showWMSLayer")
        } else {
            showWMS = !hasLocalPolygons
        }
    }

    /// The lot layer is part of the map base: fetch the commune's
    /// boundaries in the background if missing/stale, no manual step.
    private func autoSyncPolygons() {
        guard let communeCode else { return }
        polygonSync.autoSyncIfNeeded(
            communeCode: communeCode,
            communeName: detail?.commune ?? item.lot?.commune)
    }

    /// Small non-blocking indicator while the lot layer downloads, plus a
    /// subtle notice if it failed and the online layer is the fallback.
    @ViewBuilder
    private var polygonSyncPill: some View {
        if polygonSync.syncCommune == communeCode {
            switch polygonSync.phase {
            case .downloading(let bytes):
                syncPill(text: "Đang tải lớp thửa đất… \(Fmt.megabytes(bytes))",
                         systemImage: nil)
            case .parsing:
                syncPill(text: "Đang xử lý lớp thửa đất…", systemImage: nil)
            case .failed where !hasLocalPolygons:
                syncPill(text: "Chưa tải được lớp thửa đất offline — đang dùng lớp trực tuyến.",
                         systemImage: "exclamationmark.triangle.fill")
            default:
                EmptyView()
            }
        }
    }

    private func syncPill(text: String, systemImage: String?) -> some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(.orange)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .padding(.top, 6)
    }

    private func identify(at coord: CLLocationCoordinate2D) async {
        errorMessage = nil
        infoMessage = nil
        // Local vector layer first: instant + works offline.
        if hasLocalPolygons, let communeCode {
            let found = await Task.detached(priority: .userInitiated) {
                OfflineStore.shared
                    .polygonCandidates(communeCode: communeCode,
                                       latitude: coord.latitude,
                                       longitude: coord.longitude)
                    .first {
                        PolygonGeometry.contains($0.parts,
                                                 latitude: coord.latitude,
                                                 longitude: coord.longitude)
                    }
            }.value
            if let found {
                identifiedLot = Self.lotData(from: found)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                infoMessage = "Không có thửa nào tại điểm này (theo ranh giới offline đã tải)."
            }
            return
        }
        do {
            // data may be null when the tap is outside every lot — that is
            // a normal "no lot here", not a server/decode error.
            let found: LotData? = try await APIClient.shared.getOptional(
                "/api/land-use-status-data/find-at-point",
                query: [
                    "lon": "\(coord.longitude)",
                    "lat": "\(coord.latitude)",
                    "province_c": detail?.provinceCode ?? item.lot?.provinceCode ?? "",
                    "commune_c": detail?.communeCode ?? item.lot?.communeCode ?? "",
                ]
            )
            if let found {
                identifiedLot = found
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                infoMessage = "Không có thửa đất tại điểm này."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func checkOverlapThenSave() async {
        guard vertices.count >= 3, let garden else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let result: OverlapResult = try await APIClient.shared.send(
                method: "POST",
                path: "/api/garden/polygon/check-overlap",
                body: [
                    "geom": Geo.wktPolygon(from: vertices),
                    "commune_c": detail?.communeCode ?? item.lot?.communeCode ?? "",
                    "exclude_garden_id": garden.id,
                ]
            )
            if result.hasOverlap?.value == true || result.hasCadastralOverlap?.value == true {
                overlapPrompt = result
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            } else {
                await savePolygon(overlapAction: "exclude")
            }
        } catch {
            // Web behaviour: warn and let the server re-check on save.
            infoMessage = "Chưa kiểm tra được chồng lấn (\(error.localizedDescription)). Hệ thống sẽ kiểm tra lại khi lưu."
            await savePolygon(overlapAction: "exclude")
        }
    }

    private func savePolygon(overlapAction: String) async {
        guard vertices.count >= 3, garden != nil else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        let centroid = Geo.centroid(of: vertices)
        var scope = filterScope(includeGardenId: true)
        scope["geometry_modified"] = true

        // ASSUMPTION: overlap_action values — web sends "exclude" when there is
        // no overlap; the value for "keep my polygon anyway" was not captured,
        // "keep" is used here. Verify against the backend if saves are rejected.
        let body: [String: Any] = [
            "overlap_action": overlapAction,
            "filterScope": scope,
            "polygonData": [
                "polygons": [[
                    "geom": Geo.wktPolygon(from: vertices),
                    "area": (Geo.areaHectares(of: vertices) * 1000).rounded() / 1000,
                    "centroid_longitude": centroid?.longitude ?? 0,
                    "centroid_latitude": centroid?.latitude ?? 0,
                    "properties": [
                        "originalProperties": [
                            "tt": tt,
                            "geometry_modified": true,
                        ],
                    ],
                ]],
            ],
        ]
        do {
            let message = try await APIClient.shared.sendIgnoringData(
                method: "POST", path: "/api/garden/polygon/save", body: body
            )
            infoMessage = message ?? "Đã lưu thông tin ranh giới vườn."
            referenceRings = [vertices]
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func saveCenterPoint() async {
        guard let centerPoint, garden != nil else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        // ASSUMPTION: centerPoint shape {lat, lon}; latitude/longitude sent too
        // in case the backend expects the long names.
        let body: [String: Any] = [
            "filterScope": filterScope(includeGardenId: true),
            "centerPoint": [
                "lat": centerPoint.latitude,
                "lon": centerPoint.longitude,
                "latitude": centerPoint.latitude,
                "longitude": centerPoint.longitude,
            ],
        ]
        do {
            let message = try await APIClient.shared.sendIgnoringData(
                method: "POST", path: "/api/garden/center-point/save", body: body
            )
            infoMessage = message ?? "Đã lưu tọa độ tâm vườn."
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            errorMessage = error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func deleteDraft() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            _ = try await APIClient.shared.sendIgnoringData(
                method: "DELETE",
                path: "/api/task/detail/survey-draft",
                query: ["id": "\(item.id)"]
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
