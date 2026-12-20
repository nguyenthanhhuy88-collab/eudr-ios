import SwiftUI

/// Add-farmer form → POST /api/farmer/store.
/// Fields mirror the web "Thêm thông tin nông hộ" form.
struct FarmerFormView: View {
    var onCreated: ((Farmer) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var phone = ""
    @State private var citizenId = ""
    @State private var address = ""
    @State private var note = ""
    @State private var provinces: [Province] = []
    @State private var selectedProvince: Province?
    @State private var selectedCommune: Commune?
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("Thông tin nông hộ") {
                TextField("Họ và tên *", text: $name)
                    .textInputAutocapitalization(.words)
                TextField("Số điện thoại *", text: $phone)
                    .keyboardType(.phonePad)
                TextField("Số CCCD *", text: $citizenId)
                    .keyboardType(.numberPad)
                TextField("Địa chỉ chi tiết", text: $address)
                    .textInputAutocapitalization(.sentences)
            }
            Section("Địa bàn") {
                Picker("Tỉnh/TP *", selection: $selectedProvince) {
                    Text("Chọn tỉnh").tag(Province?.none)
                    ForEach(provinces) { province in
                        Text(province.name).tag(Province?.some(province))
                    }
                }
                .onChange(of: selectedProvince) { _, _ in
                    selectedCommune = selectedProvince?.communes?.first
                }
                Picker("Xã/Phường *", selection: $selectedCommune) {
                    Text("Chọn xã").tag(Commune?.none)
                    ForEach(selectedProvince?.communes ?? []) { commune in
                        Text(commune.name).tag(Commune?.some(commune))
                    }
                }
            }
            Section("Ghi chú") {
                TextField("Ghi chú", text: $note, axis: .vertical)
                    .lineLimit(2...4)
            }
            if let validationHint {
                Section {
                    Label(validationHint, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                }
            }
            if let errorMessage {
                Section {
                    ErrorBanner(message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            Section {
                Button {
                    Task { await save() }
                } label: {
                    if isSaving {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Lưu nông hộ").frame(maxWidth: .infinity)
                    }
                }
                .disabled(isSaving || !isValid)
            }
        }
        .navigationTitle("Thêm nông hộ")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadProvinces() }
    }

    /// Digits only, for phone/CCCD validation + normalization.
    private var phoneDigits: String { phone.filter(\.isNumber) }
    private var citizenDigits: String { citizenId.filter(\.isNumber) }

    private var validationHint: String? {
        if !phone.isEmpty, !(9...11).contains(phoneDigits.count) {
            return "Số điện thoại cần 9–11 chữ số."
        }
        if !citizenId.isEmpty, citizenDigits.count != 9, citizenDigits.count != 12 {
            return "Số CCCD/CMND cần 9 hoặc 12 chữ số."
        }
        return nil
    }

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (9...11).contains(phoneDigits.count)
            && (citizenDigits.count == 9 || citizenDigits.count == 12)
            && selectedProvince != nil
            && selectedCommune != nil
    }

    private func loadProvinces() async {
        // address_lookup variant returns provinces for address forms;
        // fall back to the survey list if needed.
        if let result: [Province] = try? await APIClient.shared.get(
            "/api/provinces/list", query: ["address_lookup": "1"]
        ), !result.isEmpty {
            provinces = result
        } else if let result: [Province] = try? await APIClient.shared.get(
            "/api/provinces/list", query: ["survey_access": "1"]
        ) {
            provinces = result
        }
        if selectedProvince == nil {
            // Preselect the working commune (saved selection), else Lâm Đồng
            // (code 26) — never an arbitrary first province/commune, which
            // could silently file the farmer under the wrong commune.
            let store = OfflineStore.shared
            let savedProvince = store.meta(OfflineStore.MetaKey.selectedProvince)
            let savedCommune = store.meta(OfflineStore.MetaKey.selectedCommune)
            selectedProvince = provinces.first(where: { $0.code == savedProvince })
                ?? provinces.first(where: { $0.code == "26" })
                ?? provinces.first
            let communes = selectedProvince?.communes ?? []
            selectedCommune = communes.first(where: { $0.code == savedCommune })
                ?? communes.first
        }
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        // ASSUMPTION: JSON body accepted (web posts a form; Laravel input()
        // reads both). _method mirrors the web form's hidden field.
        let body: [String: Any] = [
            "_method": "POST",
            "name": name.trimmingCharacters(in: .whitespaces),
            "phone": phoneDigits,
            "citizen_identification_number": citizenDigits,
            "address": address.trimmingCharacters(in: .whitespaces),
            "province_c": selectedProvince?.code ?? "",
            "commune_c": selectedCommune?.code ?? "",
            "note": note.trimmingCharacters(in: .whitespaces),
        ]
        do {
            let created: Farmer = try await APIClient.shared.send(
                method: "POST", path: "/api/farmer/store", body: body
            )
            onCreated?(created)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Searchable farmer picker (GET /api/farmer/list?search=).
struct FarmerPickerView: View {
    var title: String
    var onPick: (Farmer) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var farmers: [Farmer] = []
    /// Synced commune farmers, when present: search runs on-device,
    /// instant and offline — the common field case.
    @State private var localFarmers: [Farmer] = []
    @State private var localIndex: [Int: String] = [:]
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showAddForm = false
    @State private var searchTask: Task<Void, Never>?

    private var hasLocalData: Bool { !localFarmers.isEmpty }

    private var displayedFarmers: [Farmer] {
        guard hasLocalData else { return farmers }
        let query = OfflineStore.fold(
            searchText.trimmingCharacters(in: .whitespaces))
        guard !query.isEmpty else { return Array(localFarmers.prefix(50)) }
        return localFarmers.filter {
            (localIndex[$0.id] ?? "").contains(query)
        }
    }

    var body: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if hasLocalData {
                Label("Đang tìm trong danh sách nông hộ trên máy (offline).",
                      systemImage: "internaldrive.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
            if isLoading && displayedFarmers.isEmpty {
                LoadingRow(text: "Đang tìm nông dân…")
            } else if displayedFarmers.isEmpty {
                ContentUnavailableView(
                    "Không tìm thấy nông dân",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("Thử tìm theo tên, số điện thoại hoặc CCCD, hoặc thêm nông hộ mới.")
                )
            } else {
                ForEach(displayedFarmers) { farmer in
                    Button {
                        onPick(farmer)
                        dismiss()
                    } label: {
                        FarmerRow(farmer: farmer)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Tên, SĐT hoặc CCCD…")
        .onSubmit(of: .search) { if !hasLocalData { Task { await search() } } }
        .onChange(of: searchText) { _, _ in
            // Online search-as-you-type, debounced; local search is instant.
            guard !hasLocalData else { return }
            searchTask?.cancel()
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                await search()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddForm = true
                } label: {
                    Label("Thêm mới", systemImage: "person.badge.plus")
                }
            }
        }
        .sheet(isPresented: $showAddForm) {
            NavigationStack {
                FarmerFormView { created in
                    onPick(created)
                    dismiss()
                }
            }
        }
        .task {
            await loadLocalFarmers()
            if !hasLocalData { await search() }
        }
    }

    private func loadLocalFarmers() async {
        let store = OfflineStore.shared
        guard let commune = store.meta(OfflineStore.MetaKey.farmersCommune),
              store.metaDate(OfflineStore.MetaKey.farmersSyncedAt) != nil
        else { return }
        let loaded = await Task.detached(priority: .userInitiated) { [store] in
            store.allFarmers(communeCode: commune)
        }.value
        localFarmers = loaded
        localIndex = Dictionary(loaded.map { farmer in
            (farmer.id, OfflineStore.fold(
                [farmer.name, farmer.phone,
                 farmer.citizenIdentificationNumber, farmer.code]
                    .compactMap { $0 }.joined(separator: " ")))
        }, uniquingKeysWith: { first, _ in first })
    }

    private func search() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result: Paginator<Farmer> = try await APIClient.shared.getPage(
                "/api/farmer/list",
                query: [
                    "search": searchText.trimmingCharacters(in: .whitespaces),
                    "paginate": "1",
                    "per_page": "30",
                ]
            )
            farmers = result.data
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct FarmerRow: View {
    var farmer: Farmer

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(farmer.name ?? "—").font(.headline)
            HStack(spacing: 12) {
                if let phone = farmer.phone, !phone.isEmpty {
                    Label(phone, systemImage: "phone.fill")
                }
                if let commune = farmer.commune?.name {
                    Label(commune, systemImage: "mappin.and.ellipse")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
