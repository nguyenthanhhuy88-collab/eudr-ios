import SwiftUI

struct LotRow: View {
    var item: TaskDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.lot?.code ?? "Lô #\(item.landUseStatusDataId ?? item.id)")
                    .font(.headline)
                Spacer()
                StatusBadge(status: item.status)
            }
            if let owner = item.lot?.owner?.value, !owner.isEmpty {
                Label(owner, systemImage: "person.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                Label(Fmt.ha(item.lot?.area?.value), systemImage: "square.dashed")
                if let commune = item.lot?.commune {
                    Label(commune, systemImage: "mappin.and.ellipse")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// Lot list: when the selected commune has been synced, lots come from the
/// on-device database instantly (search/status filter locally, works with
/// no signal). Without local data it falls back to the online paged list.
/// Sync is manual via the "Đồng bộ" button — never automatic.
struct SurveyListView: View {
    @ObservedObject private var sync = SyncEngine.shared

    @State private var provinces: [Province] = []
    @State private var selectedProvince: Province?
    @State private var selectedCommune: Commune?
    @State private var statusFilter: SurveyStatus?
    @State private var searchText = ""

    // Online paging state
    @State private var lots: [TaskDetail] = []
    @State private var page = 1
    @State private var lastPage = 1
    @State private var total = 0
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    // Offline state
    @State private var localLots: [TaskDetail] = []
    /// Diacritic-folded search text per lot id, built once at load so
    /// typing in search doesn't re-fold thousands of rows per keystroke.
    @State private var localSearchIndex: [Int: String] = [:]
    @State private var localCommuneCode: String?
    @State private var localSyncedAt: Date?

    private let store = OfflineStore.shared

    private var isLocalMode: Bool {
        localSyncedAt != nil && localCommuneCode == selectedCommune?.code
    }

    private var filteredLocalLots: [TaskDetail] {
        let query = OfflineStore.fold(searchText.trimmingCharacters(in: .whitespaces))
        return localLots.filter { item in
            if let statusFilter, item.status?.original != statusFilter.rawValue {
                return false
            }
            if query.isEmpty { return true }
            return (localSearchIndex[item.id] ?? "").contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                syncBar
                if let errorMessage {
                    ErrorBanner(message: errorMessage).padding(.horizontal)
                }
                lotList
            }
            .navigationTitle("Bắt đầu khảo sát")
            .searchable(text: $searchText, prompt: "Tìm mã lô, chủ vườn…")
            .onSubmit(of: .search) {
                if !isLocalMode { Task { await reload() } }
            }
            .task { await loadProvinces() }
            .onChange(of: sync.lotsPhase) { _, phase in
                if phase == .done, sync.lotsSyncCommune == selectedCommune?.code {
                    Task { await loadLocalLots() }
                }
            }
        }
    }

    private var filterBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Tỉnh", selection: $selectedProvince) {
                    Text("Chọn tỉnh").tag(Province?.none)
                    ForEach(provinces) { province in
                        Text(province.name).tag(Province?.some(province))
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: selectedProvince) { _, _ in
                    selectedCommune = selectedProvince?.communes?.first
                    saveSelection()
                    Task { await communeChanged() }
                }

                Picker("Xã", selection: $selectedCommune) {
                    Text("Chọn xã").tag(Commune?.none)
                    ForEach(selectedProvince?.communes ?? []) { commune in
                        Text(commune.name).tag(Commune?.some(commune))
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: selectedCommune) { _, _ in
                    saveSelection()
                    Task { await communeChanged() }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip(title: "Tất cả", isOn: statusFilter == nil) {
                        statusFilter = nil
                        if !isLocalMode { Task { await reload() } }
                    }
                    ForEach(SurveyStatus.allCases) { status in
                        filterChip(title: status.label, isOn: statusFilter == status) {
                            statusFilter = status
                            if !isLocalMode { Task { await reload() } }
                        }
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private var syncBar: some View {
        HStack(spacing: 8) {
            if case .running(let page, let totalPages, let scanned, _) = sync.lotsPhase,
               sync.lotsSyncCommune == selectedCommune?.code {
                ProgressView()
                Text("Đang đồng bộ trang \(page)/\(totalPages) — \(scanned) lô…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Hủy", role: .destructive) { sync.cancelLotsSync() }
                    .font(.caption.weight(.semibold))
            } else {
                Label(isLocalMode
                      ? "Dữ liệu trên máy · đồng bộ \(Fmt.dateTime(localSyncedAt))"
                      : "Chưa đồng bộ xã này về máy",
                      systemImage: isLocalMode ? "internaldrive.fill" : "icloud.and.arrow.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    guard let province = selectedProvince,
                          let commune = selectedCommune else { return }
                    sync.syncLots(provinceCode: province.code, communeCode: commune.code)
                } label: {
                    Label("Đồng bộ", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                }
                .disabled(selectedCommune == nil || sync.isSyncingLots)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground))
    }

    private func filterChip(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isOn ? .bold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isOn ? Color.green : Color(.tertiarySystemBackground))
                .foregroundStyle(isOn ? .white : .primary)
                .clipShape(Capsule())
        }
    }

    private var lotList: some View {
        List {
            if isLocalMode {
                let filtered = filteredLocalLots
                if filtered.isEmpty {
                    ContentUnavailableView(
                        "Không có lô nào khớp",
                        systemImage: "map",
                        description: Text("Thử bỏ bộ lọc trạng thái hoặc đổi từ khóa tìm kiếm.")
                    )
                } else {
                    Section {
                        ForEach(filtered) { item in
                            NavigationLink {
                                LotDetailView(item: item)
                            } label: {
                                LotRow(item: item)
                            }
                        }
                    } header: {
                        Text("Tổng \(filtered.count)/\(localLots.count) lô trên máy")
                    }
                }
            } else if isLoading && lots.isEmpty {
                LoadingRow(text: "Đang tải danh sách lô…")
            } else if lots.isEmpty {
                ContentUnavailableView(
                    "Chưa có lô nào",
                    systemImage: "map",
                    description: Text(selectedCommune == nil
                        ? "Chọn tỉnh/xã để xem danh sách lô được giao."
                        : "Không có lô nào khớp bộ lọc hiện tại.")
                )
            } else {
                Section {
                    ForEach(lots) { item in
                        NavigationLink {
                            LotDetailView(item: item)
                        } label: {
                            LotRow(item: item)
                        }
                    }
                    if page < lastPage {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            if isLoadingMore {
                                LoadingRow(text: "Đang tải thêm…")
                            } else {
                                Text("Tải thêm (còn \(total - lots.count) lô)")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .disabled(isLoadingMore)
                    }
                } header: {
                    Text("Tổng \(total) lô")
                }
            }
        }
        .listStyle(.plain)
        .refreshable {
            if isLocalMode {
                await loadLocalLots()
            } else {
                await reload()
            }
        }
    }

    // MARK: - Loading

    private func loadProvinces() async {
        // Cached province/commune list first so the screen (and any synced
        // lots) appear instantly, even offline; then refresh online.
        let cached = store.cachedProvinces()
        if !cached.isEmpty && provinces.isEmpty {
            provinces = cached
            applySavedSelection()
            await communeChanged()
        }
        do {
            let data = try await APIClient.shared.getRaw(
                "/api/provinces/list", query: ["survey_access": "1"])
            let fresh = OfflineStore.decodeProvinces(data)
            guard !fresh.isEmpty else { return }
            let firstLoad = provinces.isEmpty
            provinces = fresh
            store.cacheProvinces(rawJSON: data)
            if firstLoad {
                applySavedSelection()
                await communeChanged()
            } else {
                // Keep current selection if it still exists in the fresh list.
                if let current = selectedCommune,
                   let province = fresh.first(where: { $0.code == selectedProvince?.code }),
                   let commune = province.communes?.first(where: { $0.code == current.code }) {
                    selectedProvince = province
                    selectedCommune = commune
                }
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
        selectedProvince = provinces.first(where: { $0.code == savedProvince }) ?? provinces.first
        let communes = selectedProvince?.communes ?? []
        selectedCommune = communes.first(where: { $0.code == savedCommune }) ?? communes.first
        saveSelection()
    }

    private func saveSelection() {
        store.saveSelection(provinceCode: selectedProvince?.code,
                            communeCode: selectedCommune?.code,
                            communeName: selectedCommune?.name)
    }

    private func communeChanged() async {
        await loadLocalLots()
        if !isLocalMode {
            await reload()
        }
    }

    private func loadLocalLots() async {
        guard let commune = selectedCommune else {
            localLots = []
            localCommuneCode = nil
            localSyncedAt = nil
            return
        }
        let syncedAt = store.lotsSyncedAt(communeCode: commune.code)
        guard syncedAt != nil else {
            localLots = []
            localCommuneCode = commune.code
            localSyncedAt = nil
            return
        }
        let code = commune.code
        let store = self.store
        let loaded = await Task.detached(priority: .userInitiated) { [store] in
            store.allLots(communeCode: code)
        }.value
        // Selection may have changed while decoding.
        guard selectedCommune?.code == code else { return }
        localLots = loaded
        localSearchIndex = Dictionary(loaded.map { item in
            (item.id, OfflineStore.fold(
                [item.lot?.code, item.lot?.owner?.value,
                 item.lot?.tt?.value.map(String.init),
                 item.landUseStatusDataId.map(String.init)]
                    .compactMap { $0 }.joined(separator: " ")))
        }, uniquingKeysWith: { first, _ in first })
        localCommuneCode = code
        localSyncedAt = syncedAt
    }

    private func query(page: Int) -> [String: String] {
        var q: [String: String] = [
            "paginate": "1",
            "per_page": "20",
            "page": "\(page)",
            "status": statusFilter?.rawValue ?? "",
        ]
        if let province = selectedProvince { q["province_c"] = province.code }
        if let commune = selectedCommune { q["commune_c"] = commune.code }
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            q["search"] = searchText.trimmingCharacters(in: .whitespaces)
        }
        return q
    }

    private func reload() async {
        guard selectedCommune != nil else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result: Paginator<TaskDetail> = try await APIClient.shared.getPage(
                "/api/task/detail/list", query: query(page: 1)
            )
            lots = result.data
            page = result.currentPage
            lastPage = result.lastPage
            total = result.total
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard page < lastPage, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let result: Paginator<TaskDetail> = try await APIClient.shared.getPage(
                "/api/task/detail/list", query: query(page: page + 1)
            )
            lots.append(contentsOf: result.data)
            page = result.currentPage
            lastPage = result.lastPage
            total = result.total
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
