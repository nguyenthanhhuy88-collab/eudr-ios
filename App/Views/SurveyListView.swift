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

struct SurveyListView: View {
    @State private var provinces: [Province] = []
    @State private var selectedProvince: Province?
    @State private var selectedCommune: Commune?
    @State private var statusFilter: SurveyStatus?
    @State private var searchText = ""

    @State private var lots: [TaskDetail] = []
    @State private var page = 1
    @State private var lastPage = 1
    @State private var total = 0
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                if let errorMessage {
                    ErrorBanner(message: errorMessage).padding(.horizontal)
                }
                lotList
            }
            .navigationTitle("Bắt đầu khảo sát")
            .searchable(text: $searchText, prompt: "Tìm mã lô, chủ vườn…")
            .onSubmit(of: .search) { Task { await reload() } }
            .task { await loadProvinces() }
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
                    Task { await reload() }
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
                    Task { await reload() }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip(title: "Tất cả", isOn: statusFilter == nil) {
                        statusFilter = nil
                        Task { await reload() }
                    }
                    ForEach(SurveyStatus.allCases) { status in
                        filterChip(title: status.label, isOn: statusFilter == status) {
                            statusFilter = status
                            Task { await reload() }
                        }
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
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
            if isLoading && lots.isEmpty {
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
        .refreshable { await reload() }
    }

    // MARK: - Loading

    private func loadProvinces() async {
        do {
            let result: [Province] = try await APIClient.shared.get(
                "/api/provinces/list", query: ["survey_access": "1"]
            )
            provinces = result
            if selectedProvince == nil {
                selectedProvince = result.first
                selectedCommune = result.first?.communes?.first
                await reload()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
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
