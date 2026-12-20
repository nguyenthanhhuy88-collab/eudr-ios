import SwiftUI
import CoreLocation

/// "Dữ liệu offline" — sync lots/farmers into the on-device database and
/// manage the offline satellite tile pack, so field work stays fast (and
/// the map keeps working) with weak or no signal.
struct OfflineDataView: View {
    @ObservedObject private var sync = SyncEngine.shared
    @ObservedObject private var polygonSync = PolygonSync.shared
    @ObservedObject private var tilePack = TilePackManager.shared
    @StateObject private var location = LocationProvider()

    @State private var provinces: [Province] = []
    @State private var selectedProvince: Province?
    @State private var selectedCommune: Commune?
    @State private var radiusKm: Double = 5
    @State private var useGPSCenter = false
    @State private var errorMessage: String?
    @State private var showDeleteConfirm = false
    @State private var refreshTick = 0
    /// Cached tile-pack estimate: estimate() enumerates every tile in the
    /// radius (15 km ≈ tens of thousands) — too heavy to redo per render.
    @State private var estimateCache: (key: String, tiles: Int, bytes: Int64)?

    private let store = OfflineStore.shared

    var body: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            communeSection
            lotsSection
            polygonsSection
            farmersSection
            mapSection
            storageSection
        }
        .navigationTitle("Dữ liệu offline")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadProvinces() }
        .onAppear { tilePack.refreshDiskStats() }
        .onChange(of: sync.lotsPhase) { _, phase in
            if phase == .done { refreshTick += 1 }
        }
        .onChange(of: sync.farmersPhase) { _, phase in
            if phase == .done { refreshTick += 1 }
        }
        .onChange(of: polygonSync.phase) { _, phase in
            if phase == .done { refreshTick += 1 }
        }
        .confirmationDialog("Xóa toàn bộ dữ liệu offline?",
                            isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("Xóa dữ liệu offline", role: .destructive) { deleteAll() }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Xóa lô đất, nông hộ đã đồng bộ và gói bản đồ trên máy. Dữ liệu trên hệ thống không bị ảnh hưởng.")
        }
    }

    // MARK: - Commune picker

    private var communeSection: some View {
        Section {
            Picker("Tỉnh", selection: $selectedProvince) {
                Text("Chọn tỉnh").tag(Province?.none)
                ForEach(provinces) { province in
                    Text(province.name).tag(Province?.some(province))
                }
            }
            .onChange(of: selectedProvince) { _, province in
                if selectedCommune == nil
                    || !(province?.communes ?? []).contains(where: { $0.code == selectedCommune?.code }) {
                    selectedCommune = province?.communes?.first
                }
                saveSelection()
            }
            Picker("Xã", selection: $selectedCommune) {
                Text("Chọn xã").tag(Commune?.none)
                ForEach(selectedProvince?.communes ?? []) { commune in
                    Text(commune.name).tag(Commune?.some(commune))
                }
            }
            .onChange(of: selectedCommune) { _, _ in saveSelection() }
        } header: {
            Text("Khu vực làm việc")
        } footer: {
            Text("Đồng bộ lô đất và nông hộ của xã này về máy. Danh sách trong app sẽ đọc từ dữ liệu trên máy, mở tức thì kể cả khi mất sóng.")
        }
    }

    // MARK: - Lots

    private var lotsSection: some View {
        Section("Thửa đất") {
            if let commune = selectedCommune {
                let count = store.lotCount(communeCode: commune.code)
                InfoRow(label: "Lô trên máy", value: count > 0 ? "\(count) lô" : "Chưa đồng bộ")
                InfoRow(label: "Đồng bộ lần cuối",
                        value: Fmt.dateTime(store.lotsSyncedAt(communeCode: commune.code)))
                switch sync.lotsPhase {
                case .running(let page, let totalPages, let scanned, _) where sync.lotsSyncCommune == commune.code:
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: totalPages > 0 ? Double(page) / Double(totalPages) : 0)
                        Text("Đang đồng bộ trang \(page)/\(totalPages) — \(scanned) lô…")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button(role: .destructive) { sync.cancelLotsSync() } label: {
                            Text("Hủy đồng bộ")
                        }
                    }
                case .failed(let message) where sync.lotsSyncCommune == commune.code:
                    ErrorBanner(message: message)
                    syncLotsButton(commune: commune)
                default:
                    syncLotsButton(commune: commune)
                }
            } else {
                Text("Chọn xã để đồng bộ thửa đất.").foregroundStyle(.secondary)
            }
        }
    }

    private func syncLotsButton(commune: Commune) -> some View {
        Button {
            guard let province = selectedProvince else { return }
            sync.syncLots(provinceCode: province.code, communeCode: commune.code)
        } label: {
            Label("Đồng bộ thửa đất", systemImage: "arrow.triangle.2.circlepath")
        }
        .disabled(sync.isSyncingLots || selectedProvince == nil)
    }

    // MARK: - Cadastral polygons (offline vector layer)

    private var polygonsSection: some View {
        Section {
            if let commune = selectedCommune {
                let count = store.polygonCount(communeCode: commune.code)
                InfoRow(label: "Ranh giới trên máy",
                        value: count > 0 ? "\(count) thửa" : "Chưa tải")
                if count > 0 {
                    InfoRow(label: "Tải lần cuối",
                            value: Fmt.dateTime(store.metaDate(OfflineStore.MetaKey.polygonsSyncedAt)))
                    InfoRow(label: "Dung lượng lớp ranh giới",
                            value: Fmt.megabytes(store.polygonsSizeBytes()))
                }
                switch polygonSync.phase {
                case .downloading(let bytes) where polygonSync.syncCommune == commune.code:
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView()
                        Text("Đang tải ranh giới thửa đất… \(Fmt.megabytes(bytes))")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button(role: .destructive) { polygonSync.cancel() } label: {
                            Text("Hủy tải")
                        }
                    }
                case .parsing where polygonSync.syncCommune == commune.code:
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Đang xử lý và lưu vào máy…")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                case .failed(let message) where polygonSync.syncCommune == commune.code:
                    ErrorBanner(message: message)
                    syncPolygonsButton(commune: commune)
                default:
                    syncPolygonsButton(commune: commune)
                }
                if count > 0 {
                    Button(role: .destructive) {
                        store.deletePolygons()
                        CadastralTileOverlay.invalidateCache(communeCode: commune.code)
                        refreshTick += 1
                    } label: {
                        Label("Xóa lớp ranh giới offline", systemImage: "trash")
                    }
                    .disabled(polygonSync.isSyncing)
                }
            } else {
                Text("Chọn xã để tải lớp ranh giới thửa đất.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Lớp ranh giới thửa đất")
        } footer: {
            Text("Lớp ranh giới thửa đất tự tải về máy khi mở bản đồ lô (khoảng 5 MB/xã) và được vẽ sẵn thành ảnh đệm trong app, nên kéo/zoom tức thì, không phụ thuộc lớp địa chính trực tuyến chậm và dùng được khi mất sóng. Chạm chọn lô trên bản đồ cũng tra ngay trên máy. Mục này để tải lại thủ công hoặc xóa khi cần. Trên bản đồ, bấm nút lưới để tắt/mở nhanh lớp thửa đất.")
        }
    }

    private func syncPolygonsButton(commune: Commune) -> some View {
        Button {
            polygonSync.sync(communeCode: commune.code, communeName: commune.name)
        } label: {
            Label(store.polygonCount(communeCode: commune.code) > 0
                  ? "Tải lại lớp ranh giới" : "Tải lớp ranh giới thửa đất",
                  systemImage: "square.grid.3x3.fill")
        }
        .disabled(polygonSync.isSyncing)
    }

    // MARK: - Farmers

    private var farmersSection: some View {
        Section {
            if let commune = selectedCommune {
                let syncedCommune = store.meta(OfflineStore.MetaKey.farmersCommune)
                let count = store.farmerCount(communeCode: commune.code)
                InfoRow(label: "Nông hộ trên máy",
                        value: count > 0 ? "\(count) hộ" : "Chưa đồng bộ")
                if syncedCommune == commune.code {
                    InfoRow(label: "Đồng bộ lần cuối",
                            value: Fmt.dateTime(store.metaDate(OfflineStore.MetaKey.farmersSyncedAt)))
                }
                if let resume = sync.farmerResume, !sync.isSyncingFarmers {
                    Label("Đồng bộ dở dang xã \(resume.communeName ?? resume.communeCode): "
                          + "đã tới trang \(resume.nextPage - 1)/\(resume.totalPages). Bấm đồng bộ để chạy tiếp.",
                          systemImage: "pause.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
                switch sync.farmersPhase {
                case .running(let page, let totalPages, let scanned, let kept):
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: totalPages > 0 ? Double(page) / Double(totalPages) : 0)
                        Text("Đang quét trang \(page)/\(totalPages) — đã xem \(scanned) hồ sơ, giữ \(kept) hộ của xã…")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button(role: .destructive) { sync.cancelFarmersSync() } label: {
                            Text("Tạm dừng (chạy tiếp được sau)")
                        }
                    }
                case .failed(let message):
                    ErrorBanner(message: message)
                    syncFarmersButton(commune: commune)
                default:
                    syncFarmersButton(commune: commune)
                }
            } else {
                Text("Chọn xã để đồng bộ nông hộ.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Nông hộ")
        } footer: {
            Text("Hệ thống không lọc nông hộ theo xã nên app phải quét toàn bộ ~49.918 hồ sơ rồi chỉ giữ hộ của xã đã chọn. Đây là lần đồng bộ dài (khoảng 500 trang), nên chạy khi có Wi-Fi; tạm dừng rồi chạy tiếp được, không phải quét lại từ đầu.")
        }
    }

    private func syncFarmersButton(commune: Commune) -> some View {
        Button {
            sync.syncFarmers(communeCode: commune.code, communeName: commune.name)
        } label: {
            Label(sync.farmerResume?.communeCode == commune.code
                  ? "Chạy tiếp đồng bộ nông hộ" : "Đồng bộ nông hộ",
                  systemImage: "person.2.badge.gearshape.fill")
        }
        .disabled(sync.isSyncingFarmers)
    }

    // MARK: - Offline map

    private func cachedEstimate(center: CLLocationCoordinate2D)
        -> (tiles: Int, bytes: Int64)? {
        let key = String(format: "%.4f|%.4f|%.0f",
                         center.latitude, center.longitude, radiusKm)
        if let cache = estimateCache, cache.key == key {
            return (cache.tiles, cache.bytes)
        }
        Task { @MainActor in
            let value = tilePack.estimate(center: center, radiusKm: radiusKm)
            estimateCache = (key, value.tiles, value.bytes)
        }
        return nil
    }

    private var mapCenter: (coordinate: CLLocationCoordinate2D, label: String)? {
        if useGPSCenter, let coord = location.coordinate {
            return (coord, "Vị trí GPS hiện tại")
        }
        if let commune = selectedCommune,
           let lat = commune.lat?.value, let lon = commune.lon?.value,
           lat != 0, lon != 0 {
            return (CLLocationCoordinate2D(latitude: lat, longitude: lon),
                    "Tâm xã \(commune.name)")
        }
        if let coord = location.coordinate {
            return (coord, "Vị trí GPS hiện tại")
        }
        return nil
    }

    private var mapSection: some View {
        Section {
            if let pack = tilePack.pack {
                InfoRow(label: "Gói hiện tại",
                        value: "\(pack.centerLabel), bán kính \(Int(pack.radiusKm)) km")
                InfoRow(label: "Số ô ảnh", value: "\(tilePack.diskTileCount) ô (zoom \(pack.minZoom)–\(pack.maxZoom))")
                InfoRow(label: "Tải ngày", value: Fmt.dateTime(pack.downloadedAt))
            } else {
                Text("Chưa có gói bản đồ offline.").foregroundStyle(.secondary)
            }

            Toggle("Lấy vị trí GPS làm tâm", isOn: $useGPSCenter)
                .onChange(of: useGPSCenter) { _, on in
                    if on { location.requestLocation() }
                }
            if useGPSCenter && location.coordinate == nil {
                Text(location.authorizationDenied
                     ? "Chưa được cấp quyền vị trí."
                     : "Đang lấy vị trí GPS…")
                    .font(.subheadline).foregroundStyle(.secondary)
            }

            Picker("Bán kính", selection: $radiusKm) {
                ForEach([3.0, 5.0, 10.0, 15.0], id: \.self) { radius in
                    Text("\(Int(radius)) km").tag(radius)
                }
            }
            .pickerStyle(.segmented)

            if let center = mapCenter {
                InfoRow(label: "Tâm gói", value: center.label)
                if let estimate = cachedEstimate(center: center.coordinate) {
                    InfoRow(label: "Ước lượng",
                            value: "\(estimate.tiles) ô · ~\(Fmt.megabytes(estimate.bytes))")
                } else {
                    InfoRow(label: "Ước lượng", value: "Đang tính…")
                }
            } else {
                Text("Chưa xác định được tâm gói (xã không có tọa độ tâm). Bật \"Lấy vị trí GPS làm tâm\" khi đang ở khu vực làm việc.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }

            switch tilePack.phase {
            case .downloading(let done, let total):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: total > 0 ? Double(done) / Double(total) : 0)
                    Text("Đang tải \(done)/\(total) ô ảnh vệ tinh…")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(role: .destructive) { tilePack.cancelDownload() } label: {
                        Text("Hủy tải (ô đã tải vẫn giữ, tải lại sẽ chạy tiếp)")
                    }
                }
            case .failed(let message):
                ErrorBanner(message: message)
                downloadMapButton
            default:
                downloadMapButton
            }

            if tilePack.pack != nil {
                Button(role: .destructive) { tilePack.deletePack() } label: {
                    Label("Xóa gói bản đồ", systemImage: "trash")
                }
                .disabled(tilePack.isDownloading)
            }
        } header: {
            Text("Bản đồ vệ tinh offline")
        } footer: {
            Text("Ảnh vệ tinh Esri zoom 13–17 quanh tâm xã. Khi có gói, bản đồ trong chi tiết lô dùng nền offline này (bật/tắt trong menu lớp bản đồ); ngoài vùng gói hoặc zoom sâu hơn sẽ tải trực tuyến nếu có mạng. Ngày chụp ảnh Esri có thể khác ảnh Google trên web.")
        }
    }

    private var downloadMapButton: some View {
        Button {
            guard let center = mapCenter else { return }
            tilePack.download(center: center.coordinate,
                              centerLabel: center.label,
                              radiusKm: radiusKm)
        } label: {
            Label(tilePack.pack == nil ? "Tải gói bản đồ" : "Tải / cập nhật gói bản đồ",
                  systemImage: "arrow.down.circle.fill")
        }
        .disabled(mapCenter == nil || tilePack.isDownloading)
    }

    // MARK: - Storage

    private var storageSection: some View {
        Section("Dung lượng trên máy") {
            InfoRow(label: "Cơ sở dữ liệu (lô + nông hộ + ranh giới)",
                    value: Fmt.megabytes(store.databaseSizeBytes()))
            InfoRow(label: "Ảnh bản đồ offline",
                    value: Fmt.megabytes(tilePack.diskSizeBytes))
            Button(role: .destructive) { showDeleteConfirm = true } label: {
                Label("Xóa toàn bộ dữ liệu offline", systemImage: "trash.fill")
            }
        }
    }

    private func deleteAll() {
        sync.cancelLotsSync()
        sync.cancelFarmersSync()
        polygonSync.cancel()
        tilePack.deletePack()
        store.deleteAllOfflineData()
        CadastralTileOverlay.invalidateAllCaches()
        refreshTick += 1
    }

    // MARK: - Loading

    private func loadProvinces() async {
        // Cached list first (works offline), then refresh online.
        let cached = store.cachedProvinces()
        if !cached.isEmpty {
            provinces = cached
            applySavedSelection()
        }
        do {
            let data = try await APIClient.shared.getRaw(
                "/api/provinces/list", query: ["survey_access": "1"])
            let fresh = OfflineStore.decodeProvinces(data)
            if !fresh.isEmpty {
                provinces = fresh
                store.cacheProvinces(rawJSON: data)
                applySavedSelection()
            }
        } catch {
            if provinces.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func applySavedSelection() {
        let savedProvince = store.meta(OfflineStore.MetaKey.selectedProvince)
        let savedCommune = store.meta(OfflineStore.MetaKey.selectedCommune)
        if selectedProvince == nil || !provinces.contains(where: { $0.code == selectedProvince?.code }) {
            selectedProvince = provinces.first(where: { $0.code == savedProvince }) ?? provinces.first
        }
        let communes = selectedProvince?.communes ?? []
        if selectedCommune == nil || !communes.contains(where: { $0.code == selectedCommune?.code }) {
            selectedCommune = communes.first(where: { $0.code == savedCommune }) ?? communes.first
        }
        saveSelection()
    }

    private func saveSelection() {
        store.saveSelection(provinceCode: selectedProvince?.code,
                            communeCode: selectedCommune?.code,
                            communeName: selectedCommune?.name)
    }
}
