import SwiftUI

/// Step 3: crops & yield per garden.
/// GET /api/garden/plant/list, POST plant/store|update|delete.
struct PlantsView: View {
    var gardenId: Int
    var lotCode: String

    @State private var plants: [GardenPlant] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var editingPlant: GardenPlant?
    @State private var showAddForm = false
    @State private var plantToDelete: GardenPlant?

    var body: some View {
        List {
            if let errorMessage {
                ErrorBanner(message: errorMessage)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if isLoading && plants.isEmpty {
                LoadingRow(text: "Đang tải cây trồng…")
            } else if plants.isEmpty {
                ContentUnavailableView(
                    "Chưa có cây trồng",
                    systemImage: "leaf",
                    description: Text("Bấm + để thêm loại cây trồng trong vườn này.")
                )
            } else {
                ForEach(plants) { plant in
                    Button {
                        editingPlant = plant
                    } label: {
                        plantRow(plant)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            plantToDelete = plant
                        } label: {
                            Label("Xóa", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("Bước 3 — \(lotCode)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddForm = true
                } label: {
                    Label("Thêm cây", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddForm) {
            NavigationStack {
                PlantFormView(gardenId: gardenId, existing: nil) {
                    Task { await load() }
                }
            }
        }
        .sheet(item: $editingPlant) { plant in
            NavigationStack {
                PlantFormView(gardenId: gardenId, existing: plant) {
                    Task { await load() }
                }
            }
        }
        .confirmationDialog(
            "Xóa loại cây này khỏi vườn?",
            isPresented: Binding(get: { plantToDelete != nil },
                                 set: { if !$0 { plantToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Xóa", role: .destructive) {
                if let plant = plantToDelete {
                    Task { await delete(plant) }
                }
                plantToDelete = nil
            }
            Button("Hủy", role: .cancel) { plantToDelete = nil }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func plantRow(_ plant: GardenPlant) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(PlantType.name(for: plant.plantId?.value))
                    .font(.headline)
                Spacer()
                if let total = plant.totalPlant?.value {
                    Text("\(total) cây")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 14) {
                Label("Thuần: \(Fmt.ha(plant.purePlantingArea?.value))",
                      systemImage: "square.dashed")
                Label("Xen: \(Fmt.ha(plant.intercroppingArea?.value))",
                      systemImage: "square.split.2x2")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if let ages = plant.ages, !ages.isEmpty {
                Text(ages.map { age in
                    let year = age.plantedYear?.value.map(String.init) ?? "?"
                    let qty = age.treeQuantity?.value.map(String.init) ?? "?"
                    return "Trồng \(year): \(qty) cây"
                }.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result: [GardenPlant] = try await APIClient.shared.get(
                "/api/garden/plant/list", query: ["garden_id": "\(gardenId)"]
            )
            plants = result
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ plant: GardenPlant) async {
        do {
            _ = try await APIClient.shared.sendIgnoringData(
                method: "DELETE",
                path: "/api/garden/plant/delete",
                query: ["id": "\(plant.id)"]
            )
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Add / edit form

struct PlantFormView: View {
    var gardenId: Int
    var existing: GardenPlant?
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var plantId: Int = 1
    @State private var pureArea: Double?
    @State private var intercroppingArea: Double?
    @State private var totalPlant: Int?
    @State private var density: Double?
    @State private var ages: [AgeRow] = []
    @State private var outputs: [OutputRow] = []
    @State private var seeds: [PlantSeed] = []
    @State private var isSaving = false
    @State private var errorMessage: String?

    struct AgeRow: Identifiable {
        var id = UUID()
        var plantedYear: Int?
        var age: Int?
        var treeQuantity: Int?
        var plantSeedId: Int?
    }

    struct OutputRow: Identifiable {
        var id = UUID()
        var year: Int?
        var totalFreshFruitWeight: Double?
        var totalParticleMass: Double?
        var latexMass: Double?
        var impureLatexMass: Double?
        var totalWeight: Double?
        var note: String = ""
    }

    var body: some View {
        Form {
            Section("Loại cây") {
                Picker("Cây trồng", selection: $plantId) {
                    ForEach(PlantType.all) { plant in
                        Text(plant.name).tag(plant.id)
                    }
                }
                .onChange(of: plantId) { _, _ in
                    Task { await loadSeeds() }
                }
                DecimalField(title: "Diện tích trồng thuần (ha)", value: $pureArea)
                DecimalField(title: "Diện tích trồng xen (ha)", value: $intercroppingArea)
                IntField(title: "Tổng số cây", value: $totalPlant)
                DecimalField(title: "Mật độ (cây/ha)", value: $density)
            }

            Section("Cấp tuổi") {
                ForEach($ages) { $row in
                    VStack(spacing: 6) {
                        IntField(title: "Năm trồng", value: $row.plantedYear)
                        IntField(title: "Tuổi cây", value: $row.age)
                        IntField(title: "Số cây", value: $row.treeQuantity)
                        Picker("Giống cây", selection: $row.plantSeedId) {
                            Text("Chọn giống").tag(Int?.none)
                            ForEach(seeds) { seed in
                                Text(seed.name ?? "Giống #\(seed.id)").tag(Int?.some(seed.id))
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { ages.remove(atOffsets: $0) }
                Button {
                    ages.append(AgeRow())
                } label: {
                    Label("Thêm cấp tuổi", systemImage: "plus.circle")
                }
            }

            Section("Sản lượng theo năm") {
                ForEach($outputs) { $row in
                    VStack(spacing: 6) {
                        IntField(title: "Năm", value: $row.year)
                        DecimalField(title: "Khối lượng quả tươi (kg)", value: $row.totalFreshFruitWeight)
                        DecimalField(title: "Khối lượng nhân (kg)", value: $row.totalParticleMass)
                        DecimalField(title: "Khối lượng mủ (kg)", value: $row.latexMass)
                        DecimalField(title: "Mủ tạp (kg)", value: $row.impureLatexMass)
                        DecimalField(title: "Tổng khối lượng (kg)", value: $row.totalWeight)
                        TextField("Ghi chú", text: $row.note)
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { outputs.remove(atOffsets: $0) }
                Button {
                    outputs.append(OutputRow())
                } label: {
                    Label("Thêm sản lượng", systemImage: "plus.circle")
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
                        Text(existing == nil ? "Thêm cây trồng" : "Lưu thay đổi")
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(isSaving)
            }
        }
        .navigationTitle(existing == nil ? "Thêm cây trồng" : "Sửa cây trồng")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Hủy") { dismiss() }
            }
        }
        .task {
            populate()
            await loadSeeds()
        }
    }

    private func populate() {
        guard let existing else { return }
        plantId = existing.plantId?.value ?? 1
        pureArea = existing.purePlantingArea?.value
        intercroppingArea = existing.intercroppingArea?.value
        totalPlant = existing.totalPlant?.value
        density = existing.density?.value
        ages = (existing.ages ?? []).map {
            AgeRow(plantedYear: $0.plantedYear?.value,
                   age: $0.age?.value,
                   treeQuantity: $0.treeQuantity?.value,
                   plantSeedId: $0.plantSeedId?.value)
        }
        outputs = (existing.outputs ?? []).map {
            OutputRow(year: $0.year?.value,
                      totalFreshFruitWeight: $0.totalFreshFruitWeight?.value,
                      totalParticleMass: $0.totalParticleMass?.value,
                      latexMass: $0.latexMass?.value,
                      impureLatexMass: $0.impureLatexMass?.value,
                      totalWeight: $0.totalWeight?.value,
                      note: $0.note ?? "")
        }
    }

    private func loadSeeds() async {
        // ASSUMPTION: seed list filtered by plant_id; response is a bare
        // array or {data: [...]} of {id, name}.
        let requestedPlantId = plantId
        if let result: [PlantSeed] = try? await APIClient.shared.get(
            "/api/plant/seed/list", query: ["plant_id": "\(requestedPlantId)"]
        ), requestedPlantId == plantId {
            // Guard against out-of-order responses when switching crops fast.
            seeds = result
        }
    }

    private func save() async {
        errorMessage = nil
        // Drop fully-empty rows the user added but never filled — sending
        // all-null rows can make the server reject the whole save.
        let filledAges = ages.filter {
            $0.plantedYear != nil || $0.age != nil
                || $0.treeQuantity != nil || $0.plantSeedId != nil
        }
        let filledOutputs = outputs.filter {
            $0.year != nil || $0.totalFreshFruitWeight != nil
                || $0.totalParticleMass != nil || $0.latexMass != nil
                || $0.impureLatexMass != nil || $0.totalWeight != nil
                || !$0.note.trimmingCharacters(in: .whitespaces).isEmpty
        }
        let currentYear = Calendar(identifier: .gregorian)
            .component(.year, from: Date())
        for row in filledAges {
            if let year = row.plantedYear, !(1950...currentYear).contains(year) {
                errorMessage = "Năm trồng \(year) không hợp lệ (1950–\(currentYear)). Kiểm tra lại cấp tuổi."
                return
            }
            if let age = row.age, !(0...100).contains(age) {
                errorMessage = "Tuổi cây \(age) không hợp lệ. Kiểm tra lại cấp tuổi."
                return
            }
        }
        for row in filledOutputs {
            if let year = row.year, !(1990...currentYear).contains(year) {
                errorMessage = "Năm sản lượng \(year) không hợp lệ (1990–\(currentYear))."
                return
            }
        }
        isSaving = true
        defer { isSaving = false }

        func num(_ value: Double?) -> Any { value.map { $0 as Any } ?? NSNull() }
        func intOrNull(_ value: Int?) -> Any { value.map { $0 as Any } ?? NSNull() }

        // ASSUMPTION: JSON body with ages/outputs arrays (web posts the same
        // fields form-encoded as ages[i][...] / outputs[i][...]).
        let body: [String: Any] = [
            "garden_id": gardenId,
            "plant_id": plantId,
            "pure_planting_area": num(pureArea),
            "intercropping_area": num(intercroppingArea),
            "total_plant": intOrNull(totalPlant),
            "density": num(density),
            "ages": filledAges.map { row in
                [
                    "planted_year": intOrNull(row.plantedYear),
                    "age": intOrNull(row.age),
                    "tree_quantity": intOrNull(row.treeQuantity),
                    "plant_seed_id": intOrNull(row.plantSeedId),
                ] as [String: Any]
            },
            "outputs": filledOutputs.map { row in
                [
                    "year": intOrNull(row.year),
                    "total_fresh_fruit_weight": num(row.totalFreshFruitWeight),
                    "total_particle_mass": num(row.totalParticleMass),
                    "latex_mass": num(row.latexMass),
                    "impure_latex_mass": num(row.impureLatexMass),
                    "total_weight": num(row.totalWeight),
                    "note": row.note.isEmpty ? NSNull() : row.note,
                ] as [String: Any]
            },
        ]

        do {
            if let existing {
                _ = try await APIClient.shared.sendIgnoringData(
                    method: "POST",
                    path: "/api/garden/plant/update",
                    query: ["id": "\(existing.id)"],
                    body: body
                )
            } else {
                _ = try await APIClient.shared.sendIgnoringData(
                    method: "POST",
                    path: "/api/garden/plant/store",
                    body: body
                )
            }
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
