import SwiftUI

/// Step 2: owner/farmer, land legal status, area breakdown.
/// Saves via PATCH /api/garden/update with the web `gardenForm` shape.
struct GardenFormView: View {
    var garden: Garden
    var lotCode: String

    @State private var owner: Farmer?
    @State private var farmer: Farmer?
    @State private var landLegalStatus: String = ""
    @State private var landType = ""
    @State private var village = ""
    @State private var areaNote = ""
    @State private var isChangeLandUseArea = false
    @State private var reasonChange = ""
    @State private var reasonCustom = ""

    @State private var totalArea: Double?
    @State private var perennial = AreaInput()
    @State private var annual = AreaInput()
    @State private var construction = AreaInput()
    @State private var pond = AreaInput()
    @State private var rice = AreaInput()
    @State private var other = AreaInput()

    /// Full garden fetched from /api/garden/show before editing. The garden
    /// embedded in lot detail may lack fields; saving from it would PATCH
    /// nulls over real server data, so save stays blocked until this loads.
    @State private var freshGarden: Garden?
    /// populate() from the passed garden runs ONCE: onAppear also fires
    /// when returning from the farmer picker, and re-populating there
    /// silently discarded the owner/farmer just picked.
    @State private var didPopulate = false
    @State private var isLoadingFresh = true
    @State private var freshLoadFailed = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @Environment(\.dismiss) private var dismiss

    struct AreaInput {
        var value: Double?
        var unit: String = "ha" // ha | m2 | %

        /// Convert to hectares. ASSUMPTION: "%" is percent of total area,
        /// matching the web form's unit options.
        func hectares(totalArea: Double?) -> Double? {
            guard let value else { return nil }
            switch unit {
            case "m2": return value / 10_000
            case "%":
                // % of an unknown total is unknown — never save it as 0.
                guard let totalArea, totalArea > 0 else { return nil }
                return totalArea * value / 100
            default: return value
            }
        }
    }

    private let legalStatuses: [(value: String, label: String)] = [
        ("", "Chọn"),
        ("certified", "Có giấy chứng nhận QSDĐ"),
        ("extract_pending", "Có trích lục địa chính (đang chờ cấp)"),
        ("not_certified", "Chưa có sổ"),
    ]

    private let changeReasons = [
        "Mua thêm đất ngoài sổ",
        "Chuyển nhượng một phần",
        "Cho tặng/Thừa kế",
        "Khác (Nhập lý do)",
    ]

    var body: some View {
        Form {
            Section("Người sở hữu / Người canh tác") {
                NavigationLink {
                    FarmerPickerView(title: "Chọn người sở hữu") { picked in
                        owner = picked
                    }
                } label: {
                    pickerLabel(title: "Người sở hữu", farmer: owner,
                                fallbackId: garden.ownerId?.value)
                }
                NavigationLink {
                    FarmerPickerView(title: "Chọn người canh tác") { picked in
                        farmer = picked
                    }
                } label: {
                    pickerLabel(title: "Người canh tác", farmer: farmer,
                                fallbackId: garden.farmerId?.value)
                }
                if owner != nil {
                    Button {
                        farmer = owner
                    } label: {
                        Label("Người canh tác là người sở hữu", systemImage: "arrow.down.doc")
                    }
                }
            }

            Section("Pháp lý & loại đất") {
                Picker("Tình trạng pháp lý đất", selection: $landLegalStatus) {
                    ForEach(legalStatuses, id: \.value) { item in
                        Text(item.label).tag(item.value)
                    }
                }
                HStack {
                    Text("Mã loại đất")
                    Spacer()
                    TextField("VD: LNC, BHK…", text: $landType)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                HStack {
                    Text("Thôn/Buôn")
                    Spacer()
                    TextField("Tên thôn", text: $village)
                        .multilineTextAlignment(.trailing)
                }
                if let lat = garden.lat?.value, let lon = garden.lon?.value {
                    InfoRow(label: "Tâm vườn",
                            value: String(format: "%.6f, %.6f", lat, lon))
                }
            }

            Section("Diện tích") {
                DecimalField(title: "Tổng diện tích (ha)", value: $totalArea)
                areaRow(title: "Đất trồng cây lâu năm", input: $perennial)
                areaRow(title: "Đất trồng cây hàng năm", input: $annual)
                areaRow(title: "Đất ở & xây dựng", input: $construction)
                areaRow(title: "Mặt nước ao/hồ", input: $pond)
                areaRow(title: "Đất trồng lúa", input: $rice)
                areaRow(title: "Đất khác", input: $other)
                Button {
                    totalArea = breakdownSumHa
                } label: {
                    Label("Tính tổng từ chi tiết (\(Fmt.ha(breakdownSumHa)))",
                          systemImage: "sum")
                }
                TextField("Ghi chú diện tích", text: $areaNote, axis: .vertical)
                    .lineLimit(2...4)
            }

            Section("Thay đổi diện tích sử dụng đất") {
                Toggle("Diện tích thay đổi so với sổ", isOn: $isChangeLandUseArea)
                if isChangeLandUseArea {
                    Picker("Lý do", selection: $reasonChange) {
                        Text("Chọn lý do").tag("")
                        ForEach(changeReasons, id: \.self) { reason in
                            Text(reason).tag(reason)
                        }
                    }
                    if reasonChange == "Khác (Nhập lý do)" {
                        TextField("Nhập lý do cụ thể", text: $reasonCustom)
                    }
                }
            }

            if let errorMessage {
                Section {
                    ErrorBanner(message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if let infoMessage {
                Section {
                    Label(infoMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            if freshLoadFailed {
                Section {
                    Label("Chưa tải được dữ liệu vườn mới nhất từ máy chủ nên chưa lưu được, tránh ghi đè mất dữ liệu cũ.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button {
                        Task { await loadFreshGarden() }
                    } label: {
                        Label("Thử tải lại", systemImage: "arrow.clockwise")
                    }
                }
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    if isSaving {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Lưu bước 2").frame(maxWidth: .infinity)
                    }
                }
                .disabled(isSaving || isLoadingFresh || freshLoadFailed)
            }
        }
        .navigationTitle("Bước 2 — \(lotCode)")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(isLoadingFresh)
        .overlay {
            if isLoadingFresh {
                LoadingRow(text: "Đang tải dữ liệu vườn mới nhất…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .onAppear(perform: populate)
        .task { await loadFreshGarden() }
    }

    private func pickerLabel(title: String, farmer: Farmer?, fallbackId: Int?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let farmer {
                Text(farmer.name ?? "#\(farmer.id)")
                    .foregroundStyle(.secondary)
            } else if let fallbackId {
                Text("Đã chọn (#\(fallbackId))")
                    .foregroundStyle(.secondary)
            } else {
                Text("Chọn").foregroundStyle(.secondary)
            }
        }
    }

    private func areaRow(title: String, input: Binding<AreaInput>) -> some View {
        HStack(spacing: 8) {
            DecimalField(title: title, value: input.value)
            Picker("Đơn vị", selection: input.unit) {
                Text("ha").tag("ha")
                Text("m²").tag("m2")
                Text("%").tag("%")
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 64)
        }
    }

    private var breakdownSumHa: Double {
        [perennial, annual, construction, pond, rice, other]
            .compactMap { $0.hectares(totalArea: totalArea) }
            .reduce(0, +)
    }

    private func loadFreshGarden() async {
        isLoadingFresh = true
        defer { isLoadingFresh = false }
        do {
            let fresh: Garden = try await APIClient.shared.get(
                "/api/garden/show", query: ["id": "\(garden.id)"]
            )
            freshGarden = fresh
            freshLoadFailed = false
            populate(from: fresh)
        } catch {
            freshLoadFailed = true
        }
    }

    private func populate() {
        guard !didPopulate else { return }
        didPopulate = true
        populate(from: garden)
    }

    private func populate(from garden: Garden) {
        owner = garden.owner
        farmer = garden.farmer
        landLegalStatus = garden.landLegalStatus ?? ""
        landType = garden.landType ?? ""
        village = garden.village ?? ""
        areaNote = garden.areaNote ?? ""
        isChangeLandUseArea = garden.isChangeLandUseArea?.value ?? false
        let reason = garden.reasonChangeLandUseArea ?? ""
        if changeReasons.contains(reason) {
            reasonChange = reason
        } else if !reason.isEmpty {
            reasonChange = "Khác (Nhập lý do)"
            reasonCustom = reason
        }
        totalArea = garden.totalArea?.value
        perennial.value = garden.perennialCropLandArea?.value
        annual.value = garden.annualCropArea?.value
        construction.value = garden.landAreaAndConstruction?.value
        pond.value = garden.pondSurfaceArea?.value
        rice.value = garden.riceCultivationArea?.value
        other.value = garden.otherLandArea?.value
    }

    private func save() async {
        errorMessage = nil
        infoMessage = nil
        if isChangeLandUseArea, reasonChange.isEmpty {
            errorMessage = "Đã bật \"Diện tích thay đổi so với sổ\" thì cần chọn lý do thay đổi."
            return
        }
        if isChangeLandUseArea, reasonChange == "Khác (Nhập lý do)",
           reasonCustom.trimmingCharacters(in: .whitespaces).isEmpty {
            errorMessage = "Nhập lý do thay đổi diện tích cụ thể giúp mình."
            return
        }
        if let totalArea, totalArea > 0, breakdownSumHa > totalArea * 1.001 {
            errorMessage = "Tổng diện tích chi tiết (\(Fmt.ha(breakdownSumHa))) đang lớn hơn tổng diện tích (\(Fmt.ha(totalArea))). Kiểm tra lại số liệu trước khi lưu."
            return
        }
        isSaving = true
        defer { isSaving = false }

        let reason: String? = {
            guard isChangeLandUseArea else { return nil }
            if reasonChange == "Khác (Nhập lý do)",
               !reasonCustom.trimmingCharacters(in: .whitespaces).isEmpty {
                return reasonCustom.trimmingCharacters(in: .whitespaces)
            }
            return reasonChange.isEmpty ? nil : reasonChange
        }()

        func num(_ value: Double?) -> Any { value.map { $0 as Any } ?? NSNull() }
        func intOrNull(_ value: Int?) -> Any { value.map { $0 as Any } ?? NSNull() }
        func strOrNull(_ value: String) -> Any {
            value.trimmingCharacters(in: .whitespaces).isEmpty
                ? NSNull()
                : value.trimmingCharacters(in: .whitespaces)
        }

        let base = freshGarden ?? garden
        // gardenForm shape exactly as the web sends it.
        let body: [String: Any] = [
            "id": base.id,
            "land_use_status_data_id": intOrNull(base.landUseStatusDataId ?? base.tt?.value),
            "spatial_mode": base.spatialMode ?? "polygon",
            "owner_id": intOrNull(owner?.id ?? base.ownerId?.value),
            "farmer_id": intOrNull(farmer?.id ?? base.farmerId?.value),
            "lat": num(base.lat?.value),
            "lon": num(base.lon?.value),
            "land_type": strOrNull(landType),
            "village": strOrNull(village),
            "total_area": num(totalArea ?? (breakdownSumHa > 0 ? breakdownSumHa : nil)),
            "perennial_crop_land_area": num(perennial.hectares(totalArea: totalArea)),
            "annual_crop_area": num(annual.hectares(totalArea: totalArea)),
            "land_area_and_construction": num(construction.hectares(totalArea: totalArea)),
            "pond_surface_area": num(pond.hectares(totalArea: totalArea)),
            "rice_cultivation_area": num(rice.hectares(totalArea: totalArea)),
            "other_land_area": num(other.hectares(totalArea: totalArea)),
            "area_note": strOrNull(areaNote),
            "land_legal_status": strOrNull(landLegalStatus),
            "is_change_land_use_area": isChangeLandUseArea,
            "reason_change_land_use_area": reason.map { $0 as Any } ?? NSNull(),
        ]

        do {
            let message = try await APIClient.shared.sendIgnoringData(
                method: "PATCH", path: "/api/garden/update", body: body
            )
            infoMessage = message ?? "Đã lưu thông tin vườn."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
