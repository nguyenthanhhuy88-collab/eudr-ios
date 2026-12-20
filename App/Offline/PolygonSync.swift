import Foundation
import CoreLocation

/// Downloads the commune's cadastral lot boundaries once from the public
/// GeoServer WFS (GeoJSON, EPSG:4326) into the offline store, so the map
/// renders lot polygons from local vectors — instant, no signal needed —
/// instead of the slow WMS raster tiles.
///
/// Verified 20/12/2026: commune 24853 → 4,824 features, ~5.3 MB, ~4 s.
/// Read-only GET, no auth (public GeoServer). Runs automatically in the
/// background when the lot map opens and the commune's layer is missing
/// or stale (>30 days) — the layer is part of the map base, no manual
/// download step. Manual re-sync/delete stays in OfflineDataView.
/// The commune's polygons are swapped in one SQLite transaction at the
/// end, so a failed/cancelled sync keeps the previous layer untouched.
@MainActor
final class PolygonSync: ObservableObject {
    static let shared = PolygonSync()

    enum Phase: Equatable {
        case idle
        case downloading(bytes: Int64)
        case parsing
        case done
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    /// Commune code the current/last polygon sync targeted (UI matching).
    @Published private(set) var syncCommune: String?

    private var task: Task<Void, Never>?
    private var downloadTask: URLSessionDataTask?
    private let store = OfflineStore.shared
    /// Last automatic attempt per commune, so a failing auto-sync (no
    /// signal in the field) is not retried on every map open.
    private var lastAutoAttempt: [String: Date] = [:]

    private init() {}

    var isSyncing: Bool {
        switch phase {
        case .downloading, .parsing: return true
        default: return false
        }
    }

    func sync(communeCode: String, communeName: String?) {
        guard !isSyncing else { return }
        syncCommune = communeCode
        phase = .downloading(bytes: 0)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let data = try await self.download(communeCode: communeCode)
                try Task.checkCancellation()
                self.phase = .parsing
                // Parse + simplify + build records off the main thread.
                let records = try await Task.detached(priority: .userInitiated) {
                    try Self.parseFeatures(data: data, communeCode: communeCode)
                }.value
                try Task.checkCancellation()
                if records.isEmpty {
                    throw SyncFailure.empty
                }
                await Task.detached { [store = self.store] in
                    store.replacePolygons(communeCode: communeCode,
                                          communeName: communeName,
                                          records: records)
                }.value
                // Boundaries changed: rendered cadastral tiles are stale.
                CadastralTileOverlay.invalidateCache(communeCode: communeCode)
                self.phase = .done
            } catch is CancellationError {
                self.phase = .idle
            } catch let error as URLError where error.code == .cancelled {
                self.phase = .idle
            } catch {
                self.phase = .failed(error.localizedDescription)
            }
            self.downloadTask = nil
        }
    }

    /// Background auto-sync for the map: download the commune's lot layer
    /// when it is missing on device or older than 30 days. No-op while a
    /// sync is already running, and throttled after a failed attempt.
    /// ASSUMPTION: 30-day staleness is acceptable for cadastral boundaries;
    /// the surveyor can force a refresh in OfflineDataView any time.
    func autoSyncIfNeeded(communeCode: String, communeName: String?) {
        guard !isSyncing, !communeCode.isEmpty else { return }
        let hasCurrent = store.meta(OfflineStore.MetaKey.polygonsCommune) == communeCode
            && store.polygonCount(communeCode: communeCode) > 0
        if hasCurrent,
           let syncedAt = store.metaDate(OfflineStore.MetaKey.polygonsSyncedAt),
           Date().timeIntervalSince(syncedAt) < 30 * 24 * 3600 {
            return
        }
        if let last = lastAutoAttempt[communeCode],
           Date().timeIntervalSince(last) < 600 {
            return
        }
        lastAutoAttempt[communeCode] = Date()
        sync(communeCode: communeCode, communeName: communeName)
    }

    func cancel() {
        downloadTask?.cancel()
        task?.cancel()
    }

    enum SyncFailure: LocalizedError {
        case empty
        case badResponse(Int)
        var errorDescription: String? {
            switch self {
            case .empty:
                return "Máy chủ bản đồ không trả ranh giới thửa nào cho xã này. Dữ liệu cũ trên máy được giữ nguyên."
            case .badResponse(let status):
                return "Máy chủ bản đồ trả lỗi HTTP \(status). Dữ liệu cũ trên máy được giữ nguyên."
            }
        }
    }

    // MARK: - Download with byte progress

    private func download(communeCode: String) async throws -> Data {
        // Commune codes are numeric; strip anything else so the CQL filter
        // can never be bent by a malformed code.
        let safeCode = communeCode.filter { $0.isNumber }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "eudrlamdong.vn"
        components.path = "/geoserver/_2025_EUDR/ows"
        components.queryItems = [
            URLQueryItem(name: "service", value: "WFS"),
            URLQueryItem(name: "version", value: "1.1.0"),
            URLQueryItem(name: "request", value: "GetFeature"),
            URLQueryItem(name: "typeName", value: "_2025_EUDR:land_use_status_data"),
            URLQueryItem(name: "outputFormat", value: "application/json"),
            URLQueryItem(name: "srsName", value: "EPSG:4326"),
            URLQueryItem(name: "CQL_FILTER", value: "commune_c=\(safeCode)"),
        ]
        guard let url = components.url else { throw SyncFailure.empty }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 120

        let delegate = DownloadDelegate { [weak self] bytes in
            Task { @MainActor in
                guard let self, case .downloading = self.phase else { return }
                self.phase = .downloading(bytes: bytes)
            }
        }
        let session = URLSession(configuration: .default,
                                 delegate: delegate,
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            let dataTask = session.dataTask(with: request)
            downloadTask = dataTask
            dataTask.resume()
        }
    }

    /// Accumulates the response body and reports downloaded bytes.
    /// Delegate callbacks arrive serially on the session's delegate queue.
    private final class DownloadDelegate: NSObject, URLSessionDataDelegate {
        var continuation: CheckedContinuation<Data, Error>?
        private var data = Data()
        private var lastReported: Int64 = 0
        private let onProgress: (Int64) -> Void

        init(onProgress: @escaping (Int64) -> Void) {
            self.onProgress = onProgress
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                        didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                completionHandler(.cancel)
                continuation?.resume(throwing: SyncFailure.badResponse(http.statusCode))
                continuation = nil
                return
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                        didReceive chunk: Data) {
            data.append(chunk)
            let total = Int64(data.count)
            if total - lastReported >= 262_144 {
                lastReported = total
                onProgress(total)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            if let error {
                continuation?.resume(throwing: error)
            } else {
                onProgress(Int64(data.count))
                continuation?.resume(returning: data)
            }
            continuation = nil
        }
    }

    // MARK: - GeoJSON parsing (off main thread)

    /// FeatureCollection → storage records. Geometry MultiPolygon (Polygon
    /// tolerated), properties {tt, code, land_type, area, commune_c,
    /// commune, owner, ...}. Rings over 200 points are Douglas–Peucker
    /// simplified (ε = 1e-5°, ≈1 m) to keep map rendering fast; the
    /// cadastral original stays on the server, this is a display copy.
    nonisolated static func parseFeatures(data: Data,
                                          communeCode: String) throws -> [OfflineStore.PolygonRecord] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = obj["features"] as? [Any] else {
            throw SyncFailure.empty
        }
        var records: [OfflineStore.PolygonRecord] = []
        records.reserveCapacity(features.count)
        for case let feature as [String: Any] in features {
            guard let props = feature["properties"] as? [String: Any],
                  let tt = intField(props["tt"]),
                  let geometry = feature["geometry"] as? [String: Any]
            else { continue }

            let rawParts: [[[[Double]]]]
            switch geometry["type"] as? String {
            case "MultiPolygon":
                rawParts = geometry["coordinates"] as? [[[[Double]]]] ?? []
            case "Polygon":
                if let rings = geometry["coordinates"] as? [[[Double]]] {
                    rawParts = [rings]
                } else { rawParts = [] }
            default:
                rawParts = []
            }

            var minLat = Double.greatestFiniteMagnitude
            var maxLat = -Double.greatestFiniteMagnitude
            var minLon = Double.greatestFiniteMagnitude
            var maxLon = -Double.greatestFiniteMagnitude
            var parts: [[[[Double]]]] = []
            for part in rawParts {
                var rings: [[[Double]]] = []
                for ring in part {
                    var points = ring.filter { $0.count >= 2 }
                    guard points.count >= 4 else { continue } // closed ring min
                    if points.count > 200 {
                        points = PolygonGeometry.simplify(points, epsilon: 1e-5)
                    }
                    guard points.count >= 4 else { continue }
                    for p in points {
                        minLon = min(minLon, p[0]); maxLon = max(maxLon, p[0])
                        minLat = min(minLat, p[1]); maxLat = max(maxLat, p[1])
                    }
                    rings.append(points)
                }
                if !rings.isEmpty { parts.append(rings) }
            }
            guard !parts.isEmpty else { continue }

            records.append(OfflineStore.PolygonRecord(
                tt: tt,
                code: stringField(props["code"]),
                communeCode: stringField(props["commune_c"]) ?? communeCode,
                communeName: stringField(props["commune"]),
                owner: stringField(props["owner"]),
                landType: stringField(props["land_type"]),
                area: doubleField(props["area"]),
                minLat: minLat, maxLat: maxLat,
                minLon: minLon, maxLon: maxLon,
                ringsJSON: encodeRings(parts)
            ))
        }
        return records
    }

    /// Compact rings JSON: parts → rings → [lon,lat], 7-decimal coords.
    nonisolated private static func encodeRings(_ parts: [[[[Double]]]]) -> String {
        var out = "["
        for (pi, part) in parts.enumerated() {
            if pi > 0 { out += "," }
            out += "["
            for (ri, ring) in part.enumerated() {
                if ri > 0 { out += "," }
                out += "["
                for (i, p) in ring.enumerated() {
                    if i > 0 { out += "," }
                    out += String(format: "[%.7f,%.7f]", p[0], p[1])
                }
                out += "]"
            }
            out += "]"
        }
        out += "]"
        return out
    }

    nonisolated private static func intField(_ value: Any?) -> Int? {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }

    nonisolated private static func doubleField(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    nonisolated private static func stringField(_ value: Any?) -> String? {
        if let s = value as? String { return s.isEmpty ? nil : s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
}

// MARK: - Polygon geometry helpers

enum PolygonGeometry {

    /// Ray-casting point-in-polygon over stored parts: inside any part's
    /// outer ring and outside its holes. Coordinates are [lon, lat].
    static func contains(_ parts: [[[[Double]]]],
                         latitude: Double, longitude: Double) -> Bool {
        for part in parts {
            guard let outer = part.first,
                  ringContains(outer, latitude: latitude, longitude: longitude)
            else { continue }
            let inHole = part.dropFirst().contains {
                ringContains($0, latitude: latitude, longitude: longitude)
            }
            if !inHole { return true }
        }
        return false
    }

    private static func ringContains(_ ring: [[Double]],
                                     latitude: Double, longitude: Double) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let xi = ring[i][0], yi = ring[i][1]
            let xj = ring[j][0], yj = ring[j][1]
            if (yi > latitude) != (yj > latitude) {
                let xIntersect = (xj - xi) * (latitude - yi) / (yj - yi) + xi
                if longitude < xIntersect { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Douglas–Peucker simplification (iterative; ring points are [lon, lat],
    /// epsilon in degrees). Keeps first/last points so closed rings stay closed.
    static func simplify(_ points: [[Double]], epsilon: Double) -> [[Double]] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack: [(Int, Int)] = [(0, points.count - 1)]
        while let (start, end) = stack.popLast() {
            guard end > start + 1 else { continue }
            let a = points[start], b = points[end]
            var maxDist = 0.0
            var maxIndex = start
            for i in (start + 1)..<end {
                let d = perpendicularDistance(points[i], a, b)
                if d > maxDist {
                    maxDist = d
                    maxIndex = i
                }
            }
            if maxDist > epsilon {
                keep[maxIndex] = true
                stack.append((start, maxIndex))
                stack.append((maxIndex, end))
            }
        }
        return points.enumerated().compactMap { keep[$0.offset] ? $0.element : nil }
    }

    private static func perpendicularDistance(_ p: [Double],
                                              _ a: [Double], _ b: [Double]) -> Double {
        let dx = b[0] - a[0]
        let dy = b[1] - a[1]
        let length = hypot(dx, dy)
        if length == 0 { return hypot(p[0] - a[0], p[1] - a[1]) }
        return abs(dy * p[0] - dx * p[1] + b[0] * a[1] - b[1] * a[0]) / length
    }
}
