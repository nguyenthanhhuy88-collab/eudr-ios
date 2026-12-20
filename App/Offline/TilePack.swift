import Foundation
import MapKit
import CoreLocation

/// Offline satellite tile packs (Esri World Imagery — same source the
/// colleague's Android app uses; imagery date may differ from the web's
/// Google base). Tiles live in Application Support/OfflineTiles/{z}/{x}/{y}.jpg
/// and are served to MapKit by `OfflineTileOverlay`, which falls back to
/// fetching the Esri tile online when a file is missing.
enum TileStore {
    static var rootURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first!
        return base.appendingPathComponent("OfflineTiles", isDirectory: true)
    }

    static func fileURL(z: Int, x: Int, y: Int) -> URL {
        rootURL.appendingPathComponent("\(z)/\(x)/\(y).jpg")
    }

    static func remoteURL(z: Int, x: Int, y: Int) -> URL {
        // Esri path order is {z}/{y}/{x}.
        URL(string: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/\(z)/\(y)/\(x)")!
    }

    static func hasTile(z: Int, x: Int, y: Int) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(z: z, x: x, y: y).path)
    }

    static func totalSizeBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            total += Int64(size)
        }
        return total
    }

    static func tileCountOnDisk() -> Int {
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL, includingPropertiesForKeys: nil) else { return 0 }
        var count = 0
        for case let url as URL in enumerator where url.pathExtension == "jpg" { count += 1 }
        return count
    }

    static func deleteAllTiles() {
        try? FileManager.default.removeItem(at: rootURL)
    }
}

/// Slippy-map tile math.
enum TileMath {
    struct Tile: Hashable {
        var z: Int
        var x: Int
        var y: Int
    }

    static func tileX(longitude: Double, zoom: Int) -> Int {
        let n = pow(2.0, Double(zoom))
        return Int(floor((longitude + 180.0) / 360.0 * n))
    }

    static func tileY(latitude: Double, zoom: Int) -> Int {
        let n = pow(2.0, Double(zoom))
        let rad = latitude * .pi / 180.0
        return Int(floor((1.0 - log(tan(rad) + 1.0 / cos(rad)) / .pi) / 2.0 * n))
    }

    static func tileCenter(_ tile: Tile) -> CLLocationCoordinate2D {
        let n = pow(2.0, Double(tile.z))
        let lon = (Double(tile.x) + 0.5) / n * 360.0 - 180.0
        let latRad = atan(sinh(.pi * (1.0 - 2.0 * (Double(tile.y) + 0.5) / n)))
        return CLLocationCoordinate2D(latitude: latRad * 180.0 / .pi, longitude: lon)
    }

    /// All tiles whose center falls within `radiusKm` of `center`.
    static func tiles(center: CLLocationCoordinate2D, radiusKm: Double,
                      zooms: ClosedRange<Int>) -> [Tile] {
        var result: [Tile] = []
        let centerLocation = CLLocation(latitude: center.latitude, longitude: center.longitude)
        // Bounding box in degrees (1° lat ≈ 111.32 km).
        let latDelta = radiusKm / 111.32
        let lonDelta = radiusKm / (111.32 * max(cos(center.latitude * .pi / 180.0), 0.01))
        for z in zooms {
            let xMin = tileX(longitude: center.longitude - lonDelta, zoom: z)
            let xMax = tileX(longitude: center.longitude + lonDelta, zoom: z)
            let yMin = tileY(latitude: center.latitude + latDelta, zoom: z)
            let yMax = tileY(latitude: center.latitude - latDelta, zoom: z)
            let limit = Int(pow(2.0, Double(z))) - 1
            for x in max(xMin, 0)...min(xMax, limit) {
                for y in max(yMin, 0)...min(yMax, limit) {
                    let tile = Tile(z: z, x: x, y: y)
                    let c = tileCenter(tile)
                    let distance = centerLocation.distance(
                        from: CLLocation(latitude: c.latitude, longitude: c.longitude))
                    if distance <= radiusKm * 1000 {
                        result.append(tile)
                    }
                }
            }
        }
        return result
    }
}

struct TilePackInfo: Codable, Equatable {
    var centerLatitude: Double
    var centerLongitude: Double
    var centerLabel: String
    var radiusKm: Double
    var minZoom: Int
    var maxZoom: Int
    var tileCount: Int
    var downloadedAt: Date
}

/// Downloads / manages the offline tile pack. One pack at a time (a new
/// download reuses tiles already on disk, so enlarging the radius or
/// resuming after cancel only fetches what's missing).
@MainActor
final class TilePackManager: ObservableObject {
    static let shared = TilePackManager()

    static let zoomRange = 13...17
    /// Rough average Esri JPEG tile size for estimates.
    static let estimatedBytesPerTile: Int64 = 25_000

    enum Phase: Equatable {
        case idle
        case downloading(done: Int, total: Int)
        case failed(String)
        case done
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var pack: TilePackInfo?
    @Published private(set) var diskSizeBytes: Int64 = 0
    @Published private(set) var diskTileCount: Int = 0

    private var downloadTask: Task<Void, Never>?
    private static let packDefaultsKey = "offlineTilePackInfo"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.packDefaultsKey),
           let info = try? JSONDecoder().decode(TilePackInfo.self, from: data) {
            pack = info
        }
    }

    var isDownloading: Bool { if case .downloading = phase { return true }; return false }

    /// Cheap check for map defaults (no disk scan).
    static var hasDownloadedPack: Bool {
        UserDefaults.standard.data(forKey: packDefaultsKey) != nil
    }

    func estimate(center: CLLocationCoordinate2D, radiusKm: Double)
        -> (tiles: Int, bytes: Int64) {
        let count = TileMath.tiles(center: center, radiusKm: radiusKm,
                                   zooms: Self.zoomRange).count
        return (count, Int64(count) * Self.estimatedBytesPerTile)
    }

    func refreshDiskStats() {
        Task.detached(priority: .utility) {
            let size = TileStore.totalSizeBytes()
            let count = TileStore.tileCountOnDisk()
            await MainActor.run { [weak self] in
                self?.diskSizeBytes = size
                self?.diskTileCount = count
            }
        }
    }

    func download(center: CLLocationCoordinate2D, centerLabel: String, radiusKm: Double) {
        guard !isDownloading else { return }
        let tiles = TileMath.tiles(center: center, radiusKm: radiusKm, zooms: Self.zoomRange)
        phase = .downloading(done: 0, total: tiles.count)
        downloadTask = Task { [weak self] in
            guard let self else { return }
            var done = 0
            var failures = 0
            // Bounded concurrency (6) over the tile list; existing files are
            // skipped, which is also how resume works after a cancel.
            await withTaskGroup(of: Bool.self) { group in
                var iterator = tiles.makeIterator()
                // Seed the first batch, then top up as tiles finish.
                for _ in 0..<6 {
                    guard let tile = iterator.next() else { break }
                    group.addTask {
                        if TileStore.hasTile(z: tile.z, x: tile.x, y: tile.y) { return true }
                        return await Self.fetchTile(tile)
                    }
                }
                while let ok = await group.next() {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    done += 1
                    if !ok { failures += 1 }
                    self.phase = .downloading(done: done, total: tiles.count)
                    if let tile = iterator.next() {
                        group.addTask {
                            if TileStore.hasTile(z: tile.z, x: tile.x, y: tile.y) { return true }
                            return await Self.fetchTile(tile)
                        }
                    }
                }
            }
            if Task.isCancelled {
                self.phase = .idle
            } else if failures > 0 && failures == tiles.count {
                self.phase = .failed("Không tải được ô bản đồ nào. Kiểm tra kết nối mạng rồi thử lại.")
            } else {
                let info = TilePackInfo(
                    centerLatitude: center.latitude,
                    centerLongitude: center.longitude,
                    centerLabel: centerLabel,
                    radiusKm: radiusKm,
                    minZoom: Self.zoomRange.lowerBound,
                    maxZoom: Self.zoomRange.upperBound,
                    tileCount: tiles.count - failures,
                    downloadedAt: Date()
                )
                self.pack = info
                if let data = try? JSONEncoder().encode(info) {
                    UserDefaults.standard.set(data, forKey: Self.packDefaultsKey)
                }
                self.phase = failures > 0
                    ? .failed("Đã tải \(tiles.count - failures)/\(tiles.count) ô, \(failures) ô lỗi. Bấm tải lại để bổ sung phần thiếu.")
                    : .done
            }
            self.refreshDiskStats()
        }
    }

    func cancelDownload() { downloadTask?.cancel() }

    func deletePack() {
        cancelDownload()
        Task.detached(priority: .utility) {
            TileStore.deleteAllTiles()
            await MainActor.run { [weak self] in
                self?.pack = nil
                self?.phase = .idle
                UserDefaults.standard.removeObject(forKey: Self.packDefaultsKey)
                self?.refreshDiskStats()
            }
        }
    }

    private static func fetchTile(_ tile: TileMath.Tile) async -> Bool {
        do {
            var request = URLRequest(
                url: TileStore.remoteURL(z: tile.z, x: tile.x, y: tile.y))
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            // Esri "no imagery" placeholders are small; real JPEGs start
            // with FFD8. Never store a placeholder as if it were imagery.
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  data.count > 1024,
                  data.starts(with: [0xFF, 0xD8]) else { return false }
            let url = TileStore.fileURL(z: tile.z, x: tile.x, y: tile.y)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

/// MapKit base overlay: local tile file when the pack has it, otherwise the
/// same Esri tile fetched online (so the base keeps working outside the
/// pack area while connected, and fully offline inside it).
final class OfflineTileOverlay: MKTileOverlay {
    override init(urlTemplate: String?) {
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        tileSize = CGSize(width: 256, height: 256)
        minimumZ = 12
        maximumZ = 17 // Esri has no imagery past z17 here; z18+ returns a "Map data not yet available" placeholder. MapKit scales z17 tiles up.
    }

    convenience init() {
        self.init(urlTemplate: nil)
    }

    override func loadTile(at path: MKTileOverlayPath,
                           result: @escaping (Data?, Error?) -> Void) {
        let fileURL = TileStore.fileURL(z: path.z, x: path.x, y: path.y)
        if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
            result(data, nil)
            return
        }
        let remote = TileStore.remoteURL(z: path.z, x: path.x, y: path.y)
        URLSession.shared.dataTask(with: remote) { data, response, error in
            if let http = response as? HTTPURLResponse, http.statusCode == 200,
               let data, data.count > 1024, data.starts(with: [0xFF, 0xD8]) {
                // Cache-on-browse: every tile viewed is kept in the app's
                // offline store, so revisiting an area needs no download.
                try? FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try? data.write(to: fileURL, options: .atomic)
                result(data, nil)
            } else {
                result(nil, error ?? URLError(.badServerResponse))
            }
        }.resume()
    }
}
