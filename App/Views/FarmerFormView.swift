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

    private var isValid: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !phone.trimmingCharacters(in: .whitespaces).isEmpty
            && !citizenId.trimmingCharacters(in: .whitespaces).isEmpty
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
            selectedProvince = provinces.first
            selectedCommune = provinces.first?.communes?.first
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
            "phone": phone.trimmingCharacters(in: .whitespaces),
            "citizen_identification_number": citizenId.trimmingCharacters(in: .whitespaces),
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
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showAddForm = false

    var body: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if isLoading && farmers.isEmpty {
                LoadingRow(text: "Đang tìm nông dân…")
            } else if farmers.isEmpty {
                ContentUnavailableView(
                    "Không tìm thấy nông dân",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("Thử tìm theo tên, số điện thoại hoặc CCCD, hoặc thêm nông hộ mới.")
                )
            } else {
                ForEach(farmers) { farmer in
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
        .onSubmit(of: .search) { Task { await search() } }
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
        .task { await search() }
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
