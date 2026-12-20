import SwiftUI

/// Farmers tab: searchable paginated list + detail + add.
/// (Farmer update/delete endpoints were not captured from the web.)
struct FarmersView: View {
    @State private var searchText = ""
    @State private var farmers: [Farmer] = []
    @State private var page = 1
    @State private var lastPage = 1
    @State private var total = 0
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var showAddForm = false

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    ErrorBanner(message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                if isLoading && farmers.isEmpty {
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
            .navigationTitle("Quản lý nông dân")
            .searchable(text: $searchText, prompt: "Tên, SĐT hoặc CCCD…")
            .onSubmit(of: .search) { Task { await reload() } }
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
                        Task { await reload() }
                    }
                }
            }
            .refreshable { await reload() }
            .task { await reload() }
        }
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
