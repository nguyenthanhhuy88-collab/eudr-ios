import Foundation
import SwiftUI

// MARK: - Flexible decoding helpers
// The Laravel backend sometimes serializes numbers as strings (area, lat, lon…),
// so decode numbers leniently.

struct FlexibleDouble: Decodable, Equatable, Hashable {
    var value: Double?
    init(_ value: Double?) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { value = d }
        else if let s = try? c.decode(String.self) { value = Double(s) }
        else if let i = try? c.decode(Int.self) { value = Double(i) }
        else { value = nil }
    }
}

struct FlexibleInt: Decodable, Equatable, Hashable {
    var value: Int?
    init(_ value: Int?) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { value = i }
        else if let s = try? c.decode(String.self) { value = Int(s) }
        else if let d = try? c.decode(Double.self) { value = Int(d) }
        else { value = nil }
    }
}

struct FlexibleBool: Decodable, Equatable, Hashable {
    var value: Bool
    init(_ value: Bool) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i != 0 }
        else if let s = try? c.decode(String.self) { value = (s == "1" || s.lowercased() == "true") }
        else { value = false }
    }
}


/// Decodes a field that may be a plain string, an object with a `name`
/// (or `converted`/`original`) field, or null.
struct LenientString: Decodable, Equatable {
    var value: String?
    init(_ value: String?) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            value = s
        } else if let dict = try? c.decode([String: String].self) {
            value = dict["name"] ?? dict["converted"] ?? dict["original"]
        } else {
            value = nil
        }
    }
}

// MARK: - Envelope & paginator

struct Envelope<T: Decodable>: Decodable {
    var data: T?
    var message: String?
}

struct Paginator<T: Decodable>: Decodable {
    var currentPage: Int
    var data: [T]
    var lastPage: Int
    var perPage: Int
    var total: Int

    enum CodingKeys: String, CodingKey {
        case currentPage = "current_page"
        case data
        case lastPage = "last_page"
        case perPage = "per_page"
        case total
    }
}

// MARK: - Reference data

struct Province: Decodable, Identifiable, Hashable {
    var code: String
    var name: String
    var lat: FlexibleDouble?
    var lon: FlexibleDouble?
    var communes: [Commune]?

    var id: String { code }
}

struct Commune: Decodable, Identifiable, Hashable {
    var code: String
    var name: String
    var lat: FlexibleDouble?
    var lon: FlexibleDouble?
    var provinceCode: String?

    var id: String { code }
    enum CodingKeys: String, CodingKey {
        case code, name, lat, lon
        case provinceCode = "province_c"
    }
}

// MARK: - Survey status

enum SurveyStatus: String, CaseIterable, Identifiable {
    case assigned
    case pending
    case pendingApproval = "pending_approval"
    case accepted
    case rejected

    var id: String { rawValue }

    var label: String {
        switch self {
        case .assigned: return "Đã giao"
        case .pending: return "Đang khảo sát"
        case .pendingApproval: return "Chờ duyệt"
        case .accepted: return "Hoàn thành"
        case .rejected: return "Từ chối"
        }
    }

    var color: Color {
        switch self {
        case .assigned: return .blue
        case .pending: return .teal
        case .pendingApproval: return .orange
        case .accepted: return .green
        case .rejected: return .red
        }
    }
}

struct StatusObject: Decodable, Equatable {
    var converted: String?
    var color: String?
    var original: String?

    var surveyStatus: SurveyStatus? {
        guard let original else { return nil }
        return SurveyStatus(rawValue: original)
    }

    var label: String {
        converted ?? surveyStatus?.label ?? original ?? "—"
    }

    /// Map the server's Bootstrap-style color name to a SwiftUI color.
    var swiftUIColor: Color {
        switch (color ?? "").lowercased() {
        case "primary": return .blue
        case "info": return .teal
        case "success": return .green
        case "warning": return .orange
        case "danger": return .red
        case "secondary": return .gray
        case "dark": return .primary
        default: return surveyStatus?.color ?? .gray
        }
    }
}

// MARK: - Lots / tasks

struct LotData: Decodable, Identifiable {
    var id: Int
    var tt: FlexibleInt?
    var code: String?
    var landType: String?
    var area: FlexibleDouble?
    var provinceCode: String?
    var communeCode: String?
    var province: String?
    var commune: String?
    var lat: FlexibleDouble?
    var lon: FlexibleDouble?
    var owner: LenientString?
    var riskLevel: String?
    var spatialMode: String?
    var geom: String?
    var garden: Garden?

    enum CodingKeys: String, CodingKey {
        case id, tt, code, area, province, commune, lat, lon, owner, geom, garden
        case landType = "land_type"
        case provinceCode = "province_c"
        case communeCode = "commune_c"
        case riskLevel = "risk_level"
        case spatialMode = "spatial_mode"
    }
}

extension LotData {
    /// Lenient decode: find-at-point / list payloads may serialize `id` and
    /// the province/commune codes as strings, and `province`/`commune` as
    /// objects. A strict Int id used to fail the whole envelope decode
    /// ("Không đọc được dữ liệu từ máy chủ") on an otherwise fine response.
    /// In an extension so the memberwise initializer stays available.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let flexibleId = try c.decodeIfPresent(FlexibleInt.self, forKey: .id)
        tt = try c.decodeIfPresent(FlexibleInt.self, forKey: .tt)
        id = flexibleId?.value ?? tt?.value ?? 0
        code = Self.lenientCode(c, .code)
        landType = Self.lenientCode(c, .landType)
        area = try c.decodeIfPresent(FlexibleDouble.self, forKey: .area)
        provinceCode = Self.lenientCode(c, .provinceCode)
        communeCode = Self.lenientCode(c, .communeCode)
        province = (try? c.decodeIfPresent(LenientString.self, forKey: .province))??.value
        commune = (try? c.decodeIfPresent(LenientString.self, forKey: .commune))??.value
        lat = try c.decodeIfPresent(FlexibleDouble.self, forKey: .lat)
        lon = try c.decodeIfPresent(FlexibleDouble.self, forKey: .lon)
        owner = try c.decodeIfPresent(LenientString.self, forKey: .owner)
        riskLevel = Self.lenientCode(c, .riskLevel)
        spatialMode = Self.lenientCode(c, .spatialMode)
        geom = try c.decodeIfPresent(String.self, forKey: .geom)
        // A malformed embedded garden must not sink the whole lot decode.
        if let embedded = try? c.decodeIfPresent(Garden.self, forKey: .garden) {
            garden = embedded
        } else {
            garden = nil
        }
    }

    /// String field that may arrive as a JSON number (codes like 24853).
    private static func lenientCode(
        _ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
    ) -> String? {
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return s }
        if let n = try? c.decodeIfPresent(FlexibleInt.self, forKey: key),
           let value = n.value { return String(value) }
        return nil
    }
}

struct SurveyTask: Decodable {
    var id: Int
    var code: String?
    var provinceCode: String?
    var province: String?
    var communeCode: String?
    var commune: String?
    var totalPlot: FlexibleInt?
    var totalPlotDone: FlexibleInt?

    enum CodingKeys: String, CodingKey {
        case id, code, province, commune
        case provinceCode = "province_c"
        case communeCode = "commune_c"
        case totalPlot = "total_plot"
        case totalPlotDone = "total_plot_done"
    }
}

struct TaskDetail: Decodable, Identifiable {
    var id: Int
    var taskId: Int? = nil
    var landUseStatusDataId: Int? = nil
    var requesterId: Int? = nil
    var approverId: Int? = nil
    var completedAt: String? = nil
    var rejectionReason: String? = nil
    var status: StatusObject? = nil
    var submittedAt: String? = nil
    var reviewedAt: String? = nil
    var canDeleteSurveyDraft: FlexibleBool? = nil
    var canEditSurveyResult: FlexibleBool? = nil
    var task: SurveyTask? = nil
    var lot: LotData? = nil
    var createdAt: String? = nil
    var updatedAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, status, task
        case taskId = "task_id"
        case landUseStatusDataId = "land_use_status_data_id"
        case requesterId = "requester_id"
        case approverId = "approver_id"
        case completedAt = "completed_at"
        case rejectionReason = "rejection_reason"
        case submittedAt = "submitted_at"
        case reviewedAt = "reviewed_at"
        case canDeleteSurveyDraft = "can_delete_survey_draft"
        case canEditSurveyResult = "can_edit_survey_result"
        case lot = "land_use_status_data"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

extension TaskDetail {
    /// Web flags first; status fallback when the flag is absent
    /// (offline-synced rows may lack them).
    var canEditSurvey: Bool {
        if let flag = canEditSurveyResult { return flag.value }
        switch status?.original {
        case "pending", "pending_approval", "rejected": return true
        default: return false
        }
    }
    /// Web allows deleting the survey in these states even when
    /// can_delete_survey_draft is false/absent (e.g. Chờ duyệt lots),
    /// so the status check is OR-ed with the server flag. The server
    /// still has the final say — its error is shown verbatim.
    var canDeleteDraft: Bool {
        if canDeleteSurveyDraft?.value == true { return true }
        switch status?.original {
        case "pending", "pending_approval", "rejected": return true
        default: return false
        }
    }
    var lotCode: String { lot?.code ?? "#\(id)" }
}

/// Response of GET /api/land-use-status-data/show?id={tt}
struct LotDetail: Decodable {
    var id: Int
    var tt: FlexibleInt?
    var code: String?
    var landType: String?
    var area: FlexibleDouble?
    var provinceCode: String?
    var communeCode: String?
    var province: String?
    var commune: String?
    var lat: FlexibleDouble?
    var lon: FlexibleDouble?
    var owner: LenientString?
    var riskLevel: String?
    var spatialMode: String?
    var geom: String?
    var taskDetail: TaskDetailSummary?
    var garden: Garden?

    enum CodingKeys: String, CodingKey {
        case id, tt, code, area, province, commune, lat, lon, owner, geom, garden
        case landType = "land_type"
        case provinceCode = "province_c"
        case communeCode = "commune_c"
        case riskLevel = "risk_level"
        case spatialMode = "spatial_mode"
        case taskDetail = "task_detail"
    }
}

struct TaskDetailSummary: Decodable {
    var id: Int
    var taskId: Int?
    var landUseStatusDataId: Int?
    var status: StatusObject?
    var submittedAt: String?
    var reviewedAt: String?
    var rejectionReason: String?

    enum CodingKeys: String, CodingKey {
        case id, status
        case taskId = "task_id"
        case landUseStatusDataId = "land_use_status_data_id"
        case submittedAt = "submitted_at"
        case reviewedAt = "reviewed_at"
        case rejectionReason = "rejection_reason"
    }

    // The show endpoint may serialize status as a plain string instead of an object.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        taskId = try c.decodeIfPresent(Int.self, forKey: .taskId)
        landUseStatusDataId = try c.decodeIfPresent(Int.self, forKey: .landUseStatusDataId)
        if let obj = try? c.decode(StatusObject.self, forKey: .status) {
            status = obj
        } else if let s = try? c.decode(String.self, forKey: .status) {
            status = StatusObject(converted: SurveyStatus(rawValue: s)?.label, color: nil, original: s)
        } else {
            status = nil
        }
        submittedAt = try c.decodeIfPresent(String.self, forKey: .submittedAt)
        reviewedAt = try c.decodeIfPresent(String.self, forKey: .reviewedAt)
        rejectionReason = try c.decodeIfPresent(String.self, forKey: .rejectionReason)
    }
}

// MARK: - Garden

struct Garden: Decodable, Identifiable {
    var id: Int
    var landUseStatusDataId: Int?
    var tt: FlexibleInt?
    var code: String?
    var status: LenientString?
    var spatialMode: String?
    var provinceCode: String?
    var communeCode: String?
    var province: String?
    var commune: String?
    var village: String?
    var lat: FlexibleDouble?
    var lon: FlexibleDouble?
    var ownerId: FlexibleInt?
    var farmerId: FlexibleInt?
    var landType: String?
    var landLegalStatus: String?
    var totalArea: FlexibleDouble?
    var perennialCropLandArea: FlexibleDouble?
    var annualCropArea: FlexibleDouble?
    var landAreaAndConstruction: FlexibleDouble?
    var pondSurfaceArea: FlexibleDouble?
    var riceCultivationArea: FlexibleDouble?
    var otherLandArea: FlexibleDouble?
    var areaNote: String?
    var isChangeLandUseArea: FlexibleBool?
    var reasonChangeLandUseArea: String?
    var owner: Farmer?
    var farmer: Farmer?
    var createdAt: String?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, tt, code, status, province, commune, village, lat, lon, owner, farmer
        case landUseStatusDataId = "land_use_status_data_id"
        case spatialMode = "spatial_mode"
        case provinceCode = "province_c"
        case communeCode = "commune_c"
        case ownerId = "owner_id"
        case farmerId = "farmer_id"
        case landType = "land_type"
        case landLegalStatus = "land_legal_status"
        case totalArea = "total_area"
        case perennialCropLandArea = "perennial_crop_land_area"
        case annualCropArea = "annual_crop_area"
        case landAreaAndConstruction = "land_area_and_construction"
        case pondSurfaceArea = "pond_surface_area"
        case riceCultivationArea = "rice_cultivation_area"
        case otherLandArea = "other_land_area"
        case areaNote = "area_note"
        case isChangeLandUseArea = "is_change_land_use_area"
        case reasonChangeLandUseArea = "reason_change_land_use_area"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct GardenLog: Decodable, Identifiable {
    var id: Int
    var gardenId: Int?
    var updaterId: Int?
    var descriptions: String?
    var createdAt: String?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, descriptions
        case gardenId = "garden_id"
        case updaterId = "updater_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct OverlapResult: Decodable {
    var hasOverlap: FlexibleBool?
    var hasCadastralOverlap: FlexibleBool?
    var cadastralOverlapAreaM2: FlexibleDouble?
    var overlapAreaM2: FlexibleDouble?

    enum CodingKeys: String, CodingKey {
        case hasOverlap = "has_overlap"
        case hasCadastralOverlap = "has_cadastral_overlap"
        case cadastralOverlapAreaM2 = "cadastral_overlap_area_m2"
        case overlapAreaM2 = "overlap_area_m2"
    }
}

// MARK: - Plants

struct PlantType: Identifiable, Hashable {
    var id: Int
    var name: String

    static let all: [PlantType] = [
        PlantType(id: 1, name: "Cafe Robusta"),
        PlantType(id: 2, name: "Cafe Arabica"),
        PlantType(id: 3, name: "Cao su"),
        PlantType(id: 4, name: "Bơ"),
        PlantType(id: 5, name: "Sầu riêng"),
        PlantType(id: 6, name: "Hồ tiêu"),
        PlantType(id: 7, name: "Macca"),
        PlantType(id: 8, name: "Dâu"),
        PlantType(id: 9, name: "Bời lời"),
    ]

    static func name(for id: Int?) -> String {
        guard let id, let p = all.first(where: { $0.id == id }) else { return "—" }
        return p.name
    }
}

struct PlantSeed: Decodable, Identifiable, Hashable {
    var id: Int
    var name: String?
    var plantId: FlexibleInt?

    enum CodingKeys: String, CodingKey {
        case id, name
        case plantId = "plant_id"
    }
}

struct GardenPlantAge: Decodable {
    var id: Int?
    var plantedYear: FlexibleInt?
    var age: FlexibleInt?
    var treeQuantity: FlexibleInt?
    var plantSeedId: FlexibleInt?

    enum CodingKeys: String, CodingKey {
        case id, age
        case plantedYear = "planted_year"
        case treeQuantity = "tree_quantity"
        case plantSeedId = "plant_seed_id"
    }
}

struct GardenPlantOutput: Decodable {
    var id: Int?
    var year: FlexibleInt?
    var totalFreshFruitWeight: FlexibleDouble?
    var totalParticleMass: FlexibleDouble?
    var note: String?
    var latexMass: FlexibleDouble?
    var impureLatexMass: FlexibleDouble?
    var totalWeight: FlexibleDouble?

    enum CodingKeys: String, CodingKey {
        case id, year, note
        case totalFreshFruitWeight = "total_fresh_fruit_weight"
        case totalParticleMass = "total_particle_mass"
        case latexMass = "latex_mass"
        case impureLatexMass = "impure_latex_mass"
        case totalWeight = "total_weight"
    }
}

struct GardenPlant: Decodable, Identifiable {
    var id: Int
    var gardenId: FlexibleInt?
    var plantId: FlexibleInt?
    var purePlantingArea: FlexibleDouble?
    var intercroppingArea: FlexibleDouble?
    var totalPlant: FlexibleInt?
    var density: FlexibleDouble?
    var ages: [GardenPlantAge]?
    var outputs: [GardenPlantOutput]?

    enum CodingKeys: String, CodingKey {
        case id, ages, outputs, density
        case gardenId = "garden_id"
        case plantId = "plant_id"
        case purePlantingArea = "pure_planting_area"
        case intercroppingArea = "intercropping_area"
        case totalPlant = "total_plant"
        // The web JS reads `garden_plant_ages` in some places; accept both keys.
        case gardenPlantAges = "garden_plant_ages"
        case gardenPlantOutputs = "garden_plant_outputs"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        gardenId = try c.decodeIfPresent(FlexibleInt.self, forKey: .gardenId)
        plantId = try c.decodeIfPresent(FlexibleInt.self, forKey: .plantId)
        purePlantingArea = try c.decodeIfPresent(FlexibleDouble.self, forKey: .purePlantingArea)
        intercroppingArea = try c.decodeIfPresent(FlexibleDouble.self, forKey: .intercroppingArea)
        totalPlant = try c.decodeIfPresent(FlexibleInt.self, forKey: .totalPlant)
        density = try c.decodeIfPresent(FlexibleDouble.self, forKey: .density)
        ages = try c.decodeIfPresent([GardenPlantAge].self, forKey: .ages)
            ?? c.decodeIfPresent([GardenPlantAge].self, forKey: .gardenPlantAges)
        outputs = try c.decodeIfPresent([GardenPlantOutput].self, forKey: .outputs)
            ?? c.decodeIfPresent([GardenPlantOutput].self, forKey: .gardenPlantOutputs)
    }
}

// MARK: - Farmers

struct Farmer: Decodable, Identifiable {
    var id: Int
    var name: String?
    var phone: String?
    var address: String?
    var provinceCode: String?
    var communeCode: String?
    var code: String?
    var citizenIdentificationNumber: String?
    var note: String?
    var province: ProvinceRef?
    var commune: CommuneRef?
    var canEdit: FlexibleBool?
    var createdAt: String?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name, phone, address, code, note, province, commune
        case provinceCode = "province_c"
        case communeCode = "commune_c"
        case citizenIdentificationNumber = "citizen_identification_number"
        case canEdit = "can_edit"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct ProvinceRef: Decodable {
    var code: String?
    var name: String?

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let name = try? single.decode(String.self) {
            self.code = nil
            self.name = name
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code)
        name = try c.decodeIfPresent(String.self, forKey: .name)
    }
    enum CodingKeys: String, CodingKey { case code, name }
}

struct CommuneRef: Decodable {
    var code: String?
    var name: String?

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let name = try? single.decode(String.self) {
            self.code = nil
            self.name = name
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code)
        name = try c.decodeIfPresent(String.self, forKey: .name)
    }
    enum CodingKeys: String, CodingKey { case code, name }
}

// MARK: - Dashboard

struct DashboardTotals: Decodable {
    var total: FlexibleInt?
    var accepted: FlexibleInt?
    var pending: FlexibleInt?
    var pendingApproval: FlexibleInt?
    var rejected: FlexibleInt?
    var notStarted: FlexibleInt?
    var acceptedPercentage: FlexibleDouble?
    var legacy: FlexibleInt?
}

struct DashboardChart: Decodable {
    var labels: [String]
    var data: [FlexibleDouble]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        labels = (try? c.decode([String].self, forKey: .labels)) ?? []
        data = (try? c.decode([FlexibleDouble].self, forKey: .data)) ?? []
    }
    enum CodingKeys: String, CodingKey { case labels, data }
}

struct DashboardData: Decodable {
    var totals: DashboardTotals?
    var chart: DashboardChart?
    // `details` groups are intentionally not decoded: item shape was not captured.
}

struct NotificationSummary: Decodable {
    var count: FlexibleInt?
    var generatedAt: String?
    enum CodingKeys: String, CodingKey {
        case count
        case generatedAt = "generated_at"
    }
}

// MARK: - Formatting helpers

enum Fmt {
    static func ha(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.3f ha", value)
    }

    static func number(_ value: Double?, digits: Int = 2) -> String {
        guard let value else { return "—" }
        return String(format: "%.\(digits)f", value)
    }

    /// Parse Laravel timestamps ("2026-12-20T16:13:10.000000Z" or "2026-12-20 16:13:10")
    /// and render in Asia/Saigon.
    static func dateTime(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "—" }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = iso.date(from: raw)
        if date == nil {
            iso.formatOptions = [.withInternetDateTime]
            date = iso.date(from: raw)
        }
        if date == nil {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "Asia/Saigon")
            f.dateFormat = "yyyy-MM-dd HH:mm:ss"
            date = f.date(from: raw)
        }
        guard let date else { return raw }
        let out = DateFormatter()
        out.locale = Locale(identifier: "vi_VN")
        out.timeZone = TimeZone(identifier: "Asia/Saigon")
        out.dateFormat = "dd/MM/yyyy HH:mm"
        return out.string(from: date)
    }
}
