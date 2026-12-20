import SwiftUI

/// Farmers tab: searchable paginated list + detail + add.
/// (Farmer update/delete endpoints were not captured from the web.)
///
/// When a commune's farmers have been synced to the device, the list reads
/// from the local database instantly (search by name/phone/CCCD, no signal
/// needed) with a toggle back to the online system-wide list. Sync is
/// manual: the server has no commune filter, so it scans the whole list
/// and keeps only the selected commune — resumable, see SyncEngine.
struct FarmersView: View {
    @ObservedObject private var sync = SyncEngine.shared

    @State private var searchText = ""
    @State private var farmers: [Farmer] = []
    @State private var page = 1
    @State private var lastPage = 1
    @State private var total = 0
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var showAddForm = false

    // Offline state
    @State private var localFarmers: [Farmer] = []
    @State private var localSearchIndex: [Int: String] = [:]
    @State private var localCommuneCode: String?
    @State private var localCommuneName: String?
    @State private var localSyncedAt: Date?
    @State private var useLocal = true

    private let store = OfflineStore.shared

    private var hasLocalData: Bool { localSyncedAt != nil && localCommuneCode != nil }
    private var isLocalMode: Bool { hasLocalData && useLocal }

    private var filteredLocalFarmers: [Farmer] {
        let query = OfflineStore.fold(searchText.trimmingCharacters(in: .whitespaces))
        guard !query.isEmpty else { return localFarmers }
        return localFarmers.filter {
            (localSearchIndex[$0.id] ?? "").contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                syncBar
                farmerList
            }
            .navigationTitle("Quản lý nông dân")
            .searchable(text: $searchText, prompt: "Tên, SĐT hoặc CCCD…")
            .onSubmit(of: .search) {
                if !isLocalMode { Task { await reload() } }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddForm = true
                    } label: {
                        Label("Thêm nông hộ", systemImage: "person.badge.plus")
                    }
                }
            }
            .sheet(isPresented: $showAddForm) {
                NavigationStack {
                    FarmerFormView { _ in
                        if !isLocalMode { Task { await reload() } }
                    }
                }
            }
            .task {
                await loadLocalFarmers()
                if !isLocalMode { await reload() }
            }
            .onChange(of: sync.farmersPhase) { _, phase in
                if phase == .done {
                    Task { await loadLocalFarmers() }
                }
            }
        }
    }

    private var syncBar: some View {
        VStack(spacing: 6) {
            if case .running(let page, let totalPages, let scanned, let kept) = sync.farmersPhase {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Đang đồng bộ nông hộ: trang \(page)/\(totalPages), đã xem \(scanned), giữ \(kept) hộ…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Tạm dừng", role: .destructive) { sync.cancelFarmersSync() }
                        .font(.caption.weight(.semibold))
                }
            } else {
                HStack(spacing: 8) {
                    Label(hasLocalData
                          ? "\(localFarmers.count) hộ xã \(localCommuneName ?? "") trên máy · \(Fmt.dateTime(localSyncedAt))"
                          : "Chưa đồng bộ nông hộ về máy",
                          systemImage: hasLocalData ? "internaldrive.fill" : "icloud.and.arrow.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        startSync()
                    } label: {
                        Label(sync.farmerResume != nil ? "Chạy tiếp" : "Đồng bộ",
                              systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                    }
                    .disabled(sync.isSyncingFarmers || syncTarget == nil)
                }
                if hasLocalData {
                    Picker("Nguồn dữ liệu", selection: $useLocal) {
                        Text("Trên máy").tag(true)
                        Text("Trực tuyến").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: useLocal) { _, local in
                        if !local { Task { await reload() } }
                    }
                }
                if syncTarget == nil {
                    Text("Chọn xã ở tab Khảo sát (hoặc mục Dữ liệu offline) trước khi đồng bộ nông hộ.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if !hasLocalData {
                    Text("Đồng bộ nông hộ phải quét toàn bộ ~49.918 hồ sơ (hệ thống không lọc theo xã) — nên chạy khi có Wi-Fi, tạm dừng/chạy tiếp được.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground))
    }

    /// Commune to sync: the one selected in Khảo sát / Dữ liệu offline,
    /// else the commune of an interrupted sync.
    private var syncTarget: (code: String, name: String?)? {
        if let code = store.meta(OfflineStore.MetaKey.selectedCommune) {
            return (code, store.meta(OfflineStore.MetaKey.selectedCommuneName))
        }
        if let resume = sync.farmerResume {
            return (resume.communeCode, resume.communeName)
        }
        return nil
    }

    private func startSync() {
        guard let target = syncTarget else { return }
        sync.syncFarmers(communeCode: target.code, communeName: target.name)
    }

    private var farmerList: some View {
        List {
            if let errorMessage, !isLocalMode {
                ErrorBanner(message: errorMessage)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if isLocalMode {
                let filtered = filteredLocalFarmers
                if filtered.isEmpty {
                    ContentUnavailableView(
                        "Không có nông hộ nào khớp",
                        systemImage: "person.2",
                        description: Text("Danh sách trên máy chỉ gồm hộ xã \(localCommuneName ?? ""). Thử đổi từ khóa hoặc chuyển sang Trực tuyến.")
                    )
                } else {
                    Section {
                        ForEach(filtered) { farmer in
                            NavigationLink {
                                FarmerDetailView(farmer: farmer)
                            } label: {
                                FarmerRow(farmer: farmer)
                            }
                        }
                    } header: {
                        Text("Tổng \(filtered.count)/\(localFarmers.count) hộ trên máy")
                    }
                }
            } else if isLoading && farmers.isEmpty {
                LoadingRow(text: "Đang tải danh sách nông dân…")
            } else if farmers.isEmpty {
                ContentUnavailableView(
                    "Không có nông dân nào",
                    systemImage: "person.2",
                    description: Text("Thử tìm theo tên, số điện thoại hoặc CCCD.")
                )
            } else {
                Section {
                    ForEach(farmers) { farmer in
                        NavigationLink {
                            FarmerDetailView(farmer: farmer)
                        } label: {
                            FarmerRow(farmer: farmer)
                        }
                    }
                    if page < lastPage {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            if isLoadingMore {
                                LoadingRow(text: "Đang tải thêm…")
                            } else {
                                Text("Tải thêm (còn \(total - farmers.count) người)")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .disabled(isLoadingMore)
                    }
                } header: {
                    Text("Tổng \(total) nông dân")
                }
            }
        }
        .refreshable {
            if isLocalMode {
                await loadLocalFarmers()
            } else {
                await reload()
            }
        }
    }

    // MARK: - Loading

    private func loadLocalFarmers() async {
        guard let commune = store.meta(OfflineStore.MetaKey.farmersCommune) else {
            localFarmers = []
            localCommuneCode = nil
            localSyncedAt = nil
            return
        }
        let store = self.store
        let loaded = await Task.detached(priority: .userInitiated) { [store] in
            store.allFarmers(communeCode: commune)
        }.value
        localFarmers = loaded
        localSearchIndex = Dictionary(loaded.map { farmer in
            (farmer.id, OfflineStore.fold(
                [farmer.name, farmer.phone,
                 farmer.citizenIdentificationNumber, farmer.code]
                    .compactMap { $0 }.joined(separator: " ")))
        }, uniquingKeysWith: { first, _ in first })
        localCommuneCode = commune
        localCommuneName = store.meta(OfflineStore.MetaKey.farmersCommuneName)
        localSyncedAt = store.metaDate(OfflineStore.MetaKey.farmersSyncedAt)
    }

    private func query(page: Int) -> [String: String] {
        [
            "search": searchText.trimmingCharacters(in: .whitespaces),
            "paginate": "1",
            "per_page": "30",
            "page": "\(page)",
        ]
    }

    private func reload() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result: Paginator<Farmer> = try await APIClient.shared.getPage(
                "/api/farmer/list", query: query(page: 1)
            )
            farmers = result.data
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
            let result: Paginator<Farmer> = try await APIClient.shared.getPage(
                "/api/farmer/list", query: query(page: page + 1)
            )
            farmers.append(contentsOf: result.data)
            page = result.currentPage
            lastPage = result.lastPage
            total = result.total
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct FarmerDetailView: View {
    var farmer: Farmer

    var body: some View {
        List {
            Section("Thông tin nông dân") {
                InfoRow(label: "Họ và tên", value: farmer.name ?? "—")
                InfoRow(label: "Mã nông dân", value: farmer.code ?? "—")
                InfoRow(label: "Số điện thoại", value: farmer.phone ?? "—")
                InfoRow(label: "Số CCCD", value: farmer.citizenIdentificationNumber ?? "—")
                InfoRow(label: "Địa chỉ", value: farmer.address ?? "—")
                InfoRow(label: "Xã/Phường", value: farmer.commune?.name ?? farmer.communeCode ?? "—")
                InfoRow(label: "Tỉnh/TP", value: farmer.province?.name ?? farmer.provinceCode ?? "—")
                if let note = farmer.note, !note.isEmpty {
                    InfoRow(label: "Ghi chú", value: note)
                }
            }
            Section {
                InfoRow(label: "Ngày tạo", value: Fmt.dateTime(farmer.createdAt))
                InfoRow(label: "Cập nhật", value: Fmt.dateTime(farmer.updatedAt))
            }
        }
        .navigationTitle(farmer.name ?? "Nông dân")
        .navigationBarTitleDisplayMode(.inline)
    }
}
