import Foundation

/// Read-only bulk sync into the offline store. Only ever issues GETs;
/// runs solely when the user taps a sync button (no silent auto sync).
///
/// - Lots: every page for one commune (per_page=100, 600ms throttle,
///   429 → wait 5s and retry the same page, max 6 retries). Collected in
///   memory and swapped into SQLite in one transaction at the end, so a
///   failed sync keeps the previous commune data untouched.
/// - Farmers: the server has NO commune filter (verified 20/12/2026), so
///   this scans the whole ~49,918-record list and keeps only the target
///   commune. Incremental + resumable: matched rows are written page by
///   page and the next page is persisted, so cancel/429/app-kill can resume.
@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    enum Phase: Equatable {
        case idle
        case running(page: Int, totalPages: Int, scanned: Int, kept: Int)
        case failed(String)
        case done
    }

    @Published private(set) var lotsPhase: Phase = .idle
    @Published private(set) var farmersPhase: Phase = .idle
    /// Commune code the current/last lots sync targeted (for UI matching).
    @Published private(set) var lotsSyncCommune: String?
    @Published private(set) var farmersSyncCommune: String?

    private var lotsTask: Task<Void, Never>?
    private var farmersTask: Task<Void, Never>?

    private let store = OfflineStore.shared
    private let api = APIClient.shared

    private init() {}

    var isSyncingLots: Bool { if case .running = lotsPhase { return true }; return false }
    var isSyncingFarmers: Bool { if case .running = farmersPhase { return true }; return false }

    // MARK: - Lots

    func syncLots(provinceCode: String, communeCode: String) {
        guard !isSyncingLots else { return }
        lotsSyncCommune = communeCode
        lotsPhase = .running(page: 0, totalPages: 0, scanned: 0, kept: 0)
        lotsTask = Task { [weak self] in
            guard let self else { return }
            do {
                var records: [OfflineStore.LotRecord] = []
                var decodeFailures = 0
                var page = 1
                var lastPage = 1
                let decoder = JSONDecoder()
                while page <= lastPage {
                    try Task.checkCancellation()
                    let result = try await self.fetchPageWithBackoff(
                        path: "/api/task/detail/list",
                        query: [
                            "paginate": "1", "per_page": "100", "page": "\(page)",
                            "province_c": provinceCode, "commune_c": communeCode,
                            "status": "", "search": "",
                        ])
                    lastPage = max(result.lastPage, 1)
                    for raw in result.items {
                        if let detail = try? decoder.decode(TaskDetail.self, from: raw) {
                            records.append(.init(detail: detail, rawJSON: raw,
                                                 communeCodeFallback: communeCode))
                        } else {
                            decodeFailures += 1
                        }
                    }
                    self.lotsPhase = .running(page: page, totalPages: lastPage,
                                              scanned: records.count, kept: records.count)
                    page += 1
                    if page <= lastPage { try await self.throttle() }
                }
                try Task.checkCancellation()
                // Never silently store an empty/partial commune because the
                // payload shape changed (e.g. numeric commune codes).
                if records.isEmpty && decodeFailures > 0 {
                    throw SyncError.decodeFailed(count: decodeFailures)
                }
                // Atomic swap: old commune data survives any failure above.
                let finalRecords = records
                await Task.detached { [store = self.store] in
                    store.replaceLots(communeCode: communeCode, records: finalRecords)
                }.value
                // Status tints are baked into cached cadastral tiles;
                // invalidate so the map re-tints with the fresh statuses.
                CadastralTileOverlay.invalidateCache(communeCode: communeCode)
                self.lotsPhase = .done
            } catch is CancellationError {
                self.lotsPhase = .idle
            } catch {
                self.lotsPhase = .failed(error.localizedDescription)
            }
        }
    }

    func cancelLotsSync() { lotsTask?.cancel() }

    // MARK: - Farmers (full scan, commune-filtered on device, resumable)

    /// Resume state persisted across launches, if a previous farmer sync
    /// for some commune was interrupted.
    var farmerResume: (communeCode: String, communeName: String?, nextPage: Int, totalPages: Int)? {
        guard let commune = store.meta(OfflineStore.MetaKey.farmersResumeCommune),
              let pageRaw = store.meta(OfflineStore.MetaKey.farmersResumePage),
              let page = Int(pageRaw), page > 1 else { return nil }
        let total = store.meta(OfflineStore.MetaKey.farmersTotalPages).flatMap(Int.init) ?? 0
        return (commune, store.meta(OfflineStore.MetaKey.farmersResumeCommuneName), page, total)
    }

    func syncFarmers(communeCode: String, communeName: String?) {
        guard !isSyncingFarmers else { return }
        farmersSyncCommune = communeCode
        farmersPhase = .running(page: 0, totalPages: 0, scanned: 0, kept: 0)
        farmersTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Resume only when the interrupted sync targeted this commune;
                // otherwise start fresh (clearing this commune's partial rows).
                var page = 1
                if let resume = self.farmerResume, resume.communeCode == communeCode {
                    page = resume.nextPage
                } else {
                    await Task.detached { [store = self.store] in store.deleteFarmers(communeCode: communeCode) }.value
                    self.clearFarmerResume()
                }
                var lastPage = page
                var scanned = (page - 1) * 100
                let decoder = JSONDecoder()
                while page <= lastPage {
                    try Task.checkCancellation()
                    let result = try await self.fetchPageWithBackoff(
                        path: "/api/farmer/list",
                        query: [
                            "paginate": "1", "per_page": "100", "page": "\(page)",
                            "search": "",
                        ])
                    lastPage = max(result.lastPage, page)
                    scanned += result.items.count
                    var matched: [OfflineStore.FarmerRecord] = []
                    for raw in result.items {
                        // Match commune from raw JSON too, in case commune_c
                        // arrives as a number instead of a string.
                        let rawCommune = Self.rawStringField("commune_c", in: raw)
                        guard let farmer = try? decoder.decode(Farmer.self, from: raw),
                              farmer.communeCode == communeCode || rawCommune == communeCode
                        else { continue }
                        matched.append(.init(farmer: farmer, rawJSON: raw))
                    }
                    let batch = matched
                    await Task.detached { [store = self.store] in store.upsertFarmers(batch) }.value
                    // Persist resume point after every completed page.
                    self.store.setMeta(OfflineStore.MetaKey.farmersResumeCommune, communeCode)
                    self.store.setMeta(OfflineStore.MetaKey.farmersResumeCommuneName, communeName)
                    self.store.setMeta(OfflineStore.MetaKey.farmersResumePage, "\(page + 1)")
                    self.store.setMeta(OfflineStore.MetaKey.farmersTotalPages, "\(lastPage)")
                    let kept = self.store.farmerCount(communeCode: communeCode)
                    self.farmersPhase = .running(page: page, totalPages: lastPage,
                                                 scanned: scanned, kept: kept)
                    page += 1
                    if page <= lastPage { try await self.throttle() }
                }
                // Completed: this commune becomes THE on-device farmer list.
                await Task.detached { [store = self.store] in store.deleteFarmers(exceptCommune: communeCode) }.value
                self.store.setMeta(OfflineStore.MetaKey.farmersCommune, communeCode)
                self.store.setMeta(OfflineStore.MetaKey.farmersCommuneName, communeName)
                self.store.setMetaDate(OfflineStore.MetaKey.farmersSyncedAt, Date())
                self.clearFarmerResume()
                self.farmersPhase = .done
            } catch is CancellationError {
                // Resume point stays persisted; user can continue later.
                self.farmersPhase = .idle
            } catch {
                self.farmersPhase = .failed(error.localizedDescription)
            }
        }
    }

    func cancelFarmersSync() { farmersTask?.cancel() }

    private func clearFarmerResume() {
        store.setMeta(OfflineStore.MetaKey.farmersResumeCommune, nil)
        store.setMeta(OfflineStore.MetaKey.farmersResumeCommuneName, nil)
        store.setMeta(OfflineStore.MetaKey.farmersResumePage, nil)
        store.setMeta(OfflineStore.MetaKey.farmersTotalPages, nil)
    }

    // MARK: - Paging helpers

    enum SyncError: LocalizedError {
        case decodeFailed(count: Int)
        var errorDescription: String? {
            switch self {
            case .decodeFailed(let count):
                return "Máy chủ trả \(count) bản ghi không đọc được (định dạng dữ liệu có thể đã thay đổi). Dữ liệu cũ trên máy được giữ nguyên."
            }
        }
    }

    /// Stringify a raw JSON field that may be a string or a number.
    private static func rawStringField(_ key: String, in data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let s = obj[key] as? String { return s }
        if let n = obj[key] as? NSNumber { return n.stringValue }
        return nil
    }

    /// 600ms between pages — the server rate-limits bulk paging (HTTP 429
    /// after ~5,700 records at 100/page with no pause, verified 20/12/2026).
    private func throttle() async throws {
        try await Task.sleep(nanoseconds: 600_000_000)
    }

    /// Fetch one page; on HTTP 429 wait 5s and retry the same page (max 6).
    /// Transient network drops (weak field signal) also retry the same page
    /// with backoff — one dropped page shouldn't kill a long sync.
    private func fetchPageWithBackoff(path: String,
                                      query: [String: String]) async throws -> APIClient.RawPage {
        var rateLimitRetries = 0
        var networkRetries = 0
        while true {
            do {
                return try await api.getRawPage(path, query: query)
            } catch let error as APIClient.APIError
                        where error.isRateLimited && rateLimitRetries < 6 {
                rateLimitRetries += 1
                try await Task.sleep(nanoseconds: 5_000_000_000)
                try Task.checkCancellation()
            } catch let error as APIClient.APIError
                        where error.isTransientNetwork && networkRetries < 4 {
                networkRetries += 1
                let delay = [2, 5, 10, 15][min(networkRetries - 1, 3)]
                try await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                try Task.checkCancellation()
            }
        }
    }
}
