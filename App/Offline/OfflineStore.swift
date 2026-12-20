import Foundation
import SQLite3

/// Local offline database (raw SQLite3 system library — no dependencies).
///
/// Stores synced lots + farmers so the list screens load instantly in the
/// field, plus sync metadata. Each record keeps its raw server JSON so the
/// existing online models (`TaskDetail`, `Farmer`) can be rebuilt exactly;
/// denormalized columns + a diacritic-folded `search_text` make filtering
/// and search fast without decoding every blob.
///
/// All access is serialized on one queue; methods are synchronous but cheap.
/// Heavy reads (thousands of rows) should be called off the main actor.
final class OfflineStore: @unchecked Sendable {
    static let shared = OfflineStore()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "vn.eudr.offline-store")

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("offline.sqlite3").path
        if sqlite3_open(path, &db) != SQLITE_OK {
            db = nil
        }
        queue.sync { createSchema() }
    }

    var databaseFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                in: .userDomainMask).first!
            .appendingPathComponent("offline.sqlite3")
    }

    private func createSchema() {
        exec("""
        CREATE TABLE IF NOT EXISTS lots(
            task_detail_id INTEGER PRIMARY KEY,
            tt INTEGER, code TEXT, owner TEXT, land_type TEXT, area REAL,
            province_c TEXT, commune_c TEXT, commune_name TEXT,
            status_original TEXT, status_converted TEXT, status_color TEXT,
            garden_lat REAL, garden_lon REAL, garden_total_area REAL,
            garden_spatial_mode TEXT,
            requester_name TEXT, approver_name TEXT, submitted_at TEXT,
            search_text TEXT, raw_json TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_lots_commune ON lots(commune_c, status_original);
        CREATE TABLE IF NOT EXISTS farmers(
            id INTEGER PRIMARY KEY,
            name TEXT, phone TEXT, address TEXT,
            province_c TEXT, commune_c TEXT, code TEXT, cccd TEXT, note TEXT,
            commune_name TEXT, province_name TEXT,
            search_text TEXT, raw_json TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_farmers_commune ON farmers(commune_c);
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
        """)
    }

    // MARK: - Meta key/value

    enum MetaKey {
        static func lotsSyncedAt(_ commune: String) -> String { "lots_synced_at_\(commune)" }
        static let farmersCommune = "farmers_commune_c"
        static let farmersCommuneName = "farmers_commune_name"
        static let farmersSyncedAt = "farmers_synced_at"
        static let farmersResumePage = "farmers_resume_page"
        static let farmersResumeCommune = "farmers_resume_commune_c"
        static let farmersResumeCommuneName = "farmers_resume_commune_name"
        static let farmersTotalPages = "farmers_total_pages"
        static let provincesJSON = "provinces_json"
        static let selectedProvince = "selected_province_c"
        static let selectedCommune = "selected_commune_c"
        static let selectedCommuneName = "selected_commune_name"
    }

    func meta(_ key: String) -> String? {
        queue.sync {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key=?", -1, &stmt, nil) == SQLITE_OK
            else { return nil }
            bindText(stmt, 1, key)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return columnText(stmt, 0)
        }
    }

    func setMeta(_ key: String, _ value: String?) {
        queue.sync {
            if let value {
                run("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                    binds: [.text(key), .text(value)])
            } else {
                run("DELETE FROM meta WHERE key=?", binds: [.text(key)])
            }
        }
    }

    func metaDate(_ key: String) -> Date? {
        guard let raw = meta(key), let ts = TimeInterval(raw) else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    func setMetaDate(_ key: String, _ date: Date?) {
        setMeta(key, date.map { String($0.timeIntervalSince1970) })
    }

    // MARK: - Lots

    /// One synced lot ready for storage: decoded model (for columns) + raw JSON.
    struct LotRecord {
        var detail: TaskDetail
        var rawJSON: Data
        /// Commune being synced; fallback for the commune_c column if the
        /// payload omits it on both lot and task.
        var communeCodeFallback: String? = nil
    }

    /// Atomically replace all lots of a commune (single transaction, so a
    /// failed/interrupted sync never leaves a half-written commune behind).
    func replaceLots(communeCode: String, records: [LotRecord]) {
        queue.sync {
            exec("BEGIN IMMEDIATE TRANSACTION")
            run("DELETE FROM lots WHERE commune_c=?", binds: [.text(communeCode)])
            for record in records { insertLot(record) }
            exec("COMMIT")
        }
        setMetaDate(MetaKey.lotsSyncedAt(communeCode), Date())
    }

    private func insertLot(_ record: LotRecord) {
        let d = record.detail
        let lot = d.lot
        let garden = lot?.garden
        let search = Self.fold([lot?.code, lot?.owner?.value,
                                lot?.tt?.value.map(String.init),
                                d.landUseStatusDataId.map(String.init)]
            .compactMap { $0 }.joined(separator: " "))
        run("""
        INSERT OR REPLACE INTO lots(task_detail_id,tt,code,owner,land_type,area,
            province_c,commune_c,commune_name,status_original,status_converted,
            status_color,garden_lat,garden_lon,garden_total_area,garden_spatial_mode,
            requester_name,approver_name,submitted_at,search_text,raw_json)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, binds: [
            .int(Int64(d.id)),
            .int(lot?.tt?.value.map(Int64.init)),
            .text(lot?.code),
            .text(lot?.owner?.value),
            .text(lot?.landType),
            .double(lot?.area?.value),
            .text(lot?.provinceCode ?? d.task?.provinceCode),
            .text(lot?.communeCode ?? d.task?.communeCode ?? record.communeCodeFallback),
            .text(lot?.commune ?? d.task?.commune),
            .text(d.status?.original),
            .text(d.status?.converted),
            .text(d.status?.color),
            .double(garden?.lat?.value ?? lot?.lat?.value),
            .double(garden?.lon?.value ?? lot?.lon?.value),
            .double(garden?.totalArea?.value),
            .text(garden?.spatialMode ?? lot?.spatialMode),
            // ASSUMPTION: requester/approver embed as {name} objects (API.md);
            // names are extracted from raw JSON at sync time, see SyncEngine.
            .text(record.requesterName),
            .text(record.approverName),
            .text(d.submittedAt),
            .text(search),
            .text(String(data: record.rawJSON, encoding: .utf8) ?? "{}"),
        ])
    }

    func lotCount(communeCode: String) -> Int {
        queue.sync {
            scalarInt("SELECT COUNT(*) FROM lots WHERE commune_c=?", binds: [.text(communeCode)])
        }
    }

    func lotsSyncedAt(communeCode: String) -> Date? {
        metaDate(MetaKey.lotsSyncedAt(communeCode))
    }

    /// All lots of a commune, rebuilt as the exact online model objects.
    /// Call off the main actor (thousands of rows).
    func allLots(communeCode: String) -> [TaskDetail] {
        let raws: [String] = queue.sync {
            queryStrings("SELECT raw_json FROM lots WHERE commune_c=? ORDER BY code",
                         binds: [.text(communeCode)])
        }
        let decoder = JSONDecoder()
        return raws.compactMap { raw in
            guard let data = raw.data(using: .utf8) else { return nil }
            return try? decoder.decode(TaskDetail.self, from: data)
        }
    }

    // MARK: - Farmers

    struct FarmerRecord {
        var farmer: Farmer
        var rawJSON: Data
    }

    /// Insert/replace a batch (farmer sync is incremental + resumable, so it
    /// writes page by page instead of one atomic replace).
    func upsertFarmers(_ records: [FarmerRecord]) {
        guard !records.isEmpty else { return }
        queue.sync {
            exec("BEGIN IMMEDIATE TRANSACTION")
            for record in records {
                let f = record.farmer
                let search = Self.fold([f.name, f.phone, f.citizenIdentificationNumber, f.code]
                    .compactMap { $0 }.joined(separator: " "))
                run("""
                INSERT OR REPLACE INTO farmers(id,name,phone,address,province_c,
                    commune_c,code,cccd,note,commune_name,province_name,search_text,raw_json)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, binds: [
                    .int(Int64(f.id)),
                    .text(f.name), .text(f.phone), .text(f.address),
                    .text(f.provinceCode), .text(f.communeCode), .text(f.code),
                    .text(f.citizenIdentificationNumber), .text(f.note),
                    .text(f.commune?.name), .text(f.province?.name),
                    .text(search),
                    .text(String(data: record.rawJSON, encoding: .utf8) ?? "{}"),
                ])
            }
            exec("COMMIT")
        }
    }

    func deleteFarmers(communeCode: String) {
        queue.sync { run("DELETE FROM farmers WHERE commune_c=?", binds: [.text(communeCode)]) }
    }

    /// After a completed farmer sync for one commune, drop other communes so
    /// the on-device list is exactly that commune.
    func deleteFarmers(exceptCommune communeCode: String) {
        queue.sync {
            run("DELETE FROM farmers WHERE commune_c IS NULL OR commune_c<>?",
                binds: [.text(communeCode)])
        }
    }

    func farmerCount(communeCode: String) -> Int {
        queue.sync {
            scalarInt("SELECT COUNT(*) FROM farmers WHERE commune_c=?", binds: [.text(communeCode)])
        }
    }

    /// All synced farmers of a commune as online model objects.
    /// Call off the main actor.
    func allFarmers(communeCode: String) -> [Farmer] {
        let raws: [String] = queue.sync {
            queryStrings("SELECT raw_json FROM farmers WHERE commune_c=? ORDER BY name",
                         binds: [.text(communeCode)])
        }
        let decoder = JSONDecoder()
        return raws.compactMap { raw in
            guard let data = raw.data(using: .utf8) else { return nil }
            return try? decoder.decode(Farmer.self, from: data)
        }
    }

    // MARK: - Provinces cache + selection

    func cacheProvinces(rawJSON: Data) {
        setMeta(MetaKey.provincesJSON, String(data: rawJSON, encoding: .utf8))
    }

    func cachedProvinces() -> [Province] {
        guard let raw = meta(MetaKey.provincesJSON),
              let data = raw.data(using: .utf8) else { return [] }
        return Self.decodeProvinces(data)
    }

    /// provinces/list returns a bare array; tolerate an envelope too.
    static func decodeProvinces(_ data: Data) -> [Province] {
        let decoder = JSONDecoder()
        if let bare = try? decoder.decode([Province].self, from: data) { return bare }
        if let envelope = try? decoder.decode(Envelope<[Province]>.self, from: data),
           let list = envelope.data { return list }
        return []
    }

    func saveSelection(provinceCode: String?, communeCode: String?, communeName: String?) {
        setMeta(MetaKey.selectedProvince, provinceCode)
        setMeta(MetaKey.selectedCommune, communeCode)
        setMeta(MetaKey.selectedCommuneName, communeName)
    }

    // MARK: - Housekeeping

    func deleteAllOfflineData() {
        queue.sync {
            exec("DELETE FROM lots; DELETE FROM farmers; DELETE FROM meta; VACUUM;")
        }
    }

    func databaseSizeBytes() -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: databaseFileURL.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: - Text folding (Vietnamese search without diacritics)

    static func fold(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "đ", with: "d")
            .applyingTransform(.stripDiacritics, reverse: false) ?? text.lowercased()
    }

    // MARK: - SQLite plumbing (call only on `queue`)

    private enum Bind {
        case text(String?)
        case int(Int64?)
        case double(Double?)
    }

    private func exec(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func run(_ sql: String, binds: [Bind]) {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        for (index, bind) in binds.enumerated() {
            let i = Int32(index + 1)
            switch bind {
            case .text(let value): bindText(stmt, i, value)
            case .int(let value):
                if let value { sqlite3_bind_int64(stmt, i, value) }
                else { sqlite3_bind_null(stmt, i) }
            case .double(let value):
                if let value { sqlite3_bind_double(stmt, i, value) }
                else { sqlite3_bind_null(stmt, i) }
            }
        }
        sqlite3_step(stmt)
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, Self.transient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cString)
    }

    private func scalarInt(_ sql: String, binds: [Bind]) -> Int {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        for (index, bind) in binds.enumerated() {
            if case .text(let value) = bind { bindText(stmt, Int32(index + 1), value) }
        }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func queryStrings(_ sql: String, binds: [Bind]) -> [String] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        for (index, bind) in binds.enumerated() {
            if case .text(let value) = bind { bindText(stmt, Int32(index + 1), value) }
        }
        var rows: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let value = columnText(stmt, 0) { rows.append(value) }
        }
        return rows
    }
}

extension OfflineStore.LotRecord {
    /// requester/approver display names pulled from the raw JSON at sync time
    /// (the decoded TaskDetail model does not carry them).
    var requesterName: String? { Self.embeddedName("requester", in: rawJSON) }
    var approverName: String? { Self.embeddedName("approver", in: rawJSON) }

    private static func embeddedName(_ key: String, in data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let dict = obj[key] as? [String: Any] { return dict["name"] as? String }
        return obj[key] as? String
    }
}

extension Fmt {
    static func dateTime(_ date: Date?) -> String {
        guard let date else { return "—" }
        let out = DateFormatter()
        out.locale = Locale(identifier: "vi_VN")
        out.timeZone = TimeZone(identifier: "Asia/Saigon")
        out.dateFormat = "dd/MM/yyyy HH:mm"
        return out.string(from: date)
    }

    static func megabytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        if mb < 1 { return String(format: "%.0f KB", Double(bytes) / 1_000) }
        return String(format: "%.1f MB", mb)
    }
}
