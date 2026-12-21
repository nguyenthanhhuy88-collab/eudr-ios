import SwiftUI

/// Review tab: own lots by status (default "Chờ duyệt") with the same
/// Chỉnh sửa / Xoá bài actions as the web, gated by the server flags
/// can_edit_survey_result / can_delete_survey_draft (status fallback).
///
/// NOTE: approve/reject endpoints were not captured from the web system
/// and approval is likely an approver-role function, so no approve/
/// reject buttons here.
struct ReviewView: View {
    @State private var provinces: [Province] = []
    @State private var selectedProvince: Province?
    @State private var selectedCommune: Commune?
    @State private var statusFilter: SurveyStatus = .pendingApproval
    @State private var lots: [TaskDetail] = []
    @State private var page = 1
    @State private var lastPage = 1
    @State private var total = 0
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    /// True when showing on-device lots because the online load failed.
    @State private var showingLocalFallback = false
    @State private var editItem: TaskDetail?
    @State private var deleteItem: TaskDetail?
    @State private var isDeleting = false
    @State private var infoMessage: String?
    private let store = OfflineStore.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                if let errorMessage {
                    ErrorBanner(message: errorMessage).padding(.horizontal)
                }
                if let infoMessage {
                    Label(infoMessage, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                        .padding(.horizontal)
                        .padding(.vertical, 4)
                }
                if showingLocalFallback {
                    Label("Đang hiển thị dữ liệu trên máy (chưa cập nhật mới nhất). Kéo xuống để thử tải lại.",
                          systemImage: "internaldrive.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal)
                        .padding(.vertical, 4)
                }
                lotList
            }
            .navigationTitle("Duyệt kết quả")
            .task { await loadProvinces() }
            .sheet(item: $editItem, onDismiss: { Task { await reload() } }) { item in
                NavigationStack {
                    LotDetailView(item: item, readOnly: false)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Đóng") { editItem = nil }
                            }
                        }
                }
            }
            .confirmationDialog(
                "Xoá bài khảo sát lô \(deleteItem?.lotCode ?? "")?",
                isPresented: Binding(
                    get: { deleteItem != nil },
                    set: { if !$0 { deleteItem = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Xoá bài", role: .destructive) {
                    if let item = deleteItem { Task { await deleteDraft(item) } }
                }
                Button("Huỷ", role: .cancel) { deleteItem = nil }
            } message: {
                Text("Toàn bộ dữ liệu khảo sát của lô này sẽ bị xoá khỏi hệ thống. Không khôi phục được.")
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
                    selectedCommune = nil
                    Task { await reload() }
                }

                Picker("Xã", selection: $selectedCommune) {
                    Text("Tất cả xã").tag(Commune?.none)
                    ForEach(selectedProvince?.communes ?? []) { commune in
                        Text(commune.name).tag(Commune?.some(commune))
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: selectedCommune) { _, _ in
                    Task { await reload() }
                }
            }

            Picker("Trạng thái", selection: $statusFilter) {
                ForEach(SurveyStatus.allCases) { status in
                    Text(status.label).tag(status)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: statusFilter) { _, _ in
                Task { await reload() }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private var lotList: some View {
        List {
            if isLoading && lots.isEmpty {
                LoadingRow(text: "Đang tải danh sách…")
            } else if lots.isEmpty {
                ContentUnavailableView(
                    "Không có lô nào",
                    systemImage: "checkmark.seal",
                    description: Text("Không có lô ở trạng thái \"\(statusFilter.label)\" trong phạm vi đã chọn.")
                )
            } else {
                Section {
                    ForEach(lots) { item in
                        NavigationLink {
                            LotDetailView(item: item, readOnly: !item.canEditSurvey)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                LotRow(item: item)
                                if let submitted = item.submittedAt {
                                    Text("Gửi duyệt: \(Fmt.dateTime(submitted))")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                if let reason = item.rejectionReason, !reason.isEmpty {
                                    Text("Lý do từ chối: \(reason)")
                                        .font(.footnote)
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if item.canDeleteDraft {
                                Button(role: .destructive) {
                                    deleteItem = item
                                } label: {
                                    Label("Xoá bài", systemImage: "trash")
                                }
                            }
                            if item.canEditSurvey {
                                Button {
                                    editItem = item
                                } label: {
                                    Label("Chỉnh sửa", systemImage: "pencil")
                                }
                                .tint(.blue)
                            }
                        }
                        .contextMenu {
                            if item.canEditSurvey {
                                Button {
                                    editItem = item
                                } label: {
                                    Label("Chỉnh sửa", systemImage: "pencil")
                                }
                            }
                            if item.canDeleteDraft {
                                Button(role: .destructive) {
                                    deleteItem = item
                                } label: {
                                    Label("Xoá bài", systemImage: "trash")
                                }
                            }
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
                    Text("Tổng \(total) lô — \(statusFilter.label)")
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await reload() }
    }

    private func loadProvinces() async {
        // Cached province/commune list first so filters work offline too.
        let cached = store.cachedProvinces()
        if !cached.isEmpty && provinces.isEmpty {
            provinces = cached
            selectedProvince = cached.first(
                where: { $0.code == store.meta(OfflineStore.MetaKey.selectedProvince) })
                ?? cached.first
            if let savedCommune = store.meta(OfflineStore.MetaKey.selectedCommune) {
                selectedCommune = selectedProvince?.communes?.first(
                    where: { $0.code == savedCommune })
            }
            await reload()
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
                selectedProvince = fresh.first
                await reload()
            }
        } catch is CancellationError {
        } catch {
            if provinces.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func query(page: Int) -> [String: String] {
        // ASSUMPTION: without commune_c the endpoint returns the surveyor's
        // lots across the province; if the backend requires a commune,
        // picking one in the filter above still works.
        var q: [String: String] = [
            "paginate": "1",
            "per_page": "20",
            "page": "\(page)",
            "status": statusFilter.rawValue,
        ]
        if let province = selectedProvince { q["province_c"] = province.code }
        if let commune = selectedCommune { q["commune_c"] = commune.code }
        return q
    }

    private func reload() async {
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
            showingLocalFallback = false
        } catch is CancellationError {
        } catch {
            // Offline fallback: synced lots of the selected commune,
            // filtered to the chosen status — better than an empty tab
            // in the field. Only when a commune is picked (local data is
            // per-commune).
            if let commune = selectedCommune,
               store.lotsSyncedAt(communeCode: commune.code) != nil {
                let code = commune.code
                let status = statusFilter.rawValue
                let store = self.store
                let local = await Task.detached(priority: .userInitiated) { [store] in
                    store.allLots(communeCode: code)
                        .filter { $0.status?.original == status }
                }.value
                lots = local
                page = 1
                lastPage = 1
                total = local.count
                showingLocalFallback = true
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteDraft(_ item: TaskDetail) async {
        isDeleting = true
        errorMessage = nil
        infoMessage = nil
        defer { isDeleting = false; deleteItem = nil }
        do {
            let message = try await APIClient.shared.sendIgnoringData(
                method: "DELETE",
                path: "/api/task/detail/survey-draft",
                query: ["id": "\(item.id)"]
            )
            lots.removeAll { $0.id == item.id }
            total = max(0, total - 1)
            infoMessage = message ?? "Đã xoá bài khảo sát lô \(item.lotCode)."
        } catch {
            // Server message verbatim (e.g. pending_approval lots may be
            // refused); do not retry other endpoints.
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
