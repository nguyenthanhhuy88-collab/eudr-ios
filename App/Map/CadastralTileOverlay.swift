import MapKit
import UIKit

/// Cadastral lot-boundary layer integrated into the map base: tiles are
/// rasterized on-device from the offline vector polygons (SQLite) instead
/// of fetched from the slow GeoServer WMS. Each tile is drawn once, then
/// served from memory/disk cache — panning and zooming never wait on the
/// network or on rebuilding hundreds of MKPolygon overlays.
///
/// Rendered at 512px for a 256pt tile (retina-crisp), zoom 12–19: vector
/// source means boundaries stay sharp at any zoom. Cache lives in
/// Application Support/CadastralTiles/{commune}/{z}/{x}/{y}.png and is
/// invalidated whenever the commune's polygons are re-synced/deleted.
final class CadastralTileOverlay: MKTileOverlay {
    let communeCode: String

    init(communeCode: String) {
        self.communeCode = communeCode
        super.init(urlTemplate: nil)
        canReplaceMapContent = false
        tileSize = CGSize(width: 256, height: 256)
        minimumZ = 12
        maximumZ = 22 // vector-drawn locally, crisp at any zoom; MapKit hides non-base overlays past maximumZ
    }

    // MARK: - Cache

    private static let memoryCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 600
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    private static let ioQueue = DispatchQueue(label: "vn.eudr.cadastral-tiles",
                                               qos: .utility)

    private static func cacheRoot() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first!
            .appendingPathComponent("CadastralTiles", isDirectory: true)
    }

    private func diskURL(for path: MKTileOverlayPath) -> URL {
        Self.cacheRoot()
            .appendingPathComponent(communeCode, isDirectory: true)
            .appendingPathComponent("\(path.z)", isDirectory: true)
            .appendingPathComponent("\(path.x)", isDirectory: true)
            .appendingPathComponent("\(path.y).png")
    }

    /// Drop every cached tile for a commune (after polygon re-sync/delete,
    /// so stale boundaries are never drawn). Safe to call from any thread.
    static func invalidateCache(communeCode: String) {
        memoryCache.removeAllObjects()
        let dir = cacheRoot().appendingPathComponent(communeCode, isDirectory: true)
        ioQueue.async {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    static func invalidateAllCaches() {
        memoryCache.removeAllObjects()
        let dir = cacheRoot()
        ioQueue.async {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: - Tile loading (MapKit calls on background threads)

    override func loadTile(at path: MKTileOverlayPath,
                           result: @escaping (Data?, Error?) -> Void) {
        let key = "\(communeCode)/\(path.z)/\(path.x)/\(path.y)" as NSString
        if let cached = Self.memoryCache.object(forKey: key) {
            result(cached as Data, nil)
            return
        }
        let fileURL = diskURL(for: path)
        if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
            Self.memoryCache.setObject(data as NSData, forKey: key, cost: data.count)
            result(data, nil)
            return
        }
        let data = renderTile(at: path)
        Self.memoryCache.setObject(data as NSData, forKey: key, cost: data.count)
        Self.ioQueue.async {
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }
        result(data, nil)
    }

    // MARK: - Rendering

    /// Render size in pixels (2× the 256pt tile for retina).
    private static let renderSize: CGFloat = 512

    private func renderTile(at path: MKTileOverlayPath) -> Data {
        // Tile bbox in lon/lat, padded by a few pixels so strokes crossing
        // the tile edge are not clipped short of the neighbouring tile.
        let n = pow(2.0, Double(path.z))
        let pad = 6.0 / Double(Self.renderSize) / n // in tile-fraction units
        let minLon = (Double(path.x) / n - pad) * 360.0 - 180.0
        let maxLon = (Double(path.x + 1) / n + pad) * 360.0 - 180.0
        let maxLat = Self.latitude(forTileY: Double(path.y) / n - pad)
        let minLat = Self.latitude(forTileY: Double(path.y + 1) / n + pad)

        // Cap high: at low zoom one tile covers much of the commune; the
        // store returns largest-first so the cap drops the smallest lots.
        let rows = OfflineStore.shared.polygons(
            communeCode: communeCode,
            minLat: minLat, maxLat: maxLat,
            minLon: minLon, maxLon: maxLon,
            limit: 4000)
        if rows.isEmpty { return Self.emptyTileData }

        let size = Self.renderSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: size, height: size), format: format
        ).image { ctx in
            let cg = ctx.cgContext
            cg.setLineWidth(3) // ≈1.5pt at tile scale
            cg.setLineJoin(.round)
            for row in rows {
                let fill = Self.fillColor(statusColor: row.statusColor,
                                          statusOriginal: row.statusOriginal)
                for part in row.parts {
                    let cgPath = CGMutablePath()
                    for ring in part where ring.count >= 3 {
                        var started = false
                        for point in ring where point.count >= 2 {
                            let px = Self.pixel(point: point, tile: path,
                                                renderSize: size)
                            if !started { cgPath.move(to: px); started = true }
                            else { cgPath.addLine(to: px) }
                        }
                        if started { cgPath.closeSubpath() }
                    }
                    if cgPath.isEmpty { continue }
                    cg.addPath(cgPath)
                    cg.setFillColor(fill.cgColor)
                    cg.fillPath(using: .evenOdd) // holes stay unfilled
                    cg.addPath(cgPath)
                    cg.setStrokeColor(
                        UIColor.systemCyan.withAlphaComponent(0.9).cgColor)
                    cg.strokePath()
                }
            }
        }
        return image.pngData() ?? Self.emptyTileData
    }

    /// lon/lat → pixel inside this tile (Web Mercator).
    private static func pixel(point: [Double], tile: MKTileOverlayPath,
                              renderSize: CGFloat) -> CGPoint {
        let n = pow(2.0, Double(tile.z))
        let worldX = (point[0] + 180.0) / 360.0 * n
        let latRad = point[1] * .pi / 180.0
        let worldY = (1.0 - log(tan(latRad) + 1.0 / cos(latRad)) / .pi) / 2.0 * n
        return CGPoint(x: CGFloat(worldX - Double(tile.x)) * renderSize,
                       y: CGFloat(worldY - Double(tile.y)) * renderSize)
    }

    /// Inverse Web Mercator: tile-Y fraction (0 = top) → latitude.
    private static func latitude(forTileY fraction: Double) -> Double {
        atan(sinh(.pi * (1.0 - 2.0 * fraction))) * 180.0 / .pi
    }

    private static func fillColor(statusColor: String?,
                                  statusOriginal: String?) -> UIColor {
        if let tint = statusTint(colorName: statusColor, original: statusOriginal) {
            return tint.withAlphaComponent(0.20)
        }
        return UIColor.white.withAlphaComponent(0.08)
    }

    /// Bootstrap-style status color name (or status key) → map tint.
    static func statusTint(colorName: String?, original: String?) -> UIColor? {
        switch (colorName ?? "").lowercased() {
        case "primary": return .systemBlue
        case "info": return .systemTeal
        case "success": return .systemGreen
        case "warning": return .systemOrange
        case "danger": return .systemRed
        case "secondary", "dark": return .systemGray
        default:
            switch original {
            case "assigned": return .systemBlue
            case "pending": return .systemTeal
            case "pending_approval": return .systemOrange
            case "accepted": return .systemGreen
            case "rejected": return .systemRed
            default: return nil
            }
        }
    }

    /// Fully transparent tile, reused for areas without lots.
    private static let emptyTileData: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(
            size: CGSize(width: renderSize, height: renderSize), format: format
        ).image { _ in }
        return image.pngData() ?? Data()
    }()
}
