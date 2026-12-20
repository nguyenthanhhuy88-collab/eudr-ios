import Foundation
import CoreLocation

/// WKT / GeoJSON parsing and polygon math (area, centroid) for lot boundaries.
enum Geo {

    // MARK: - WKT

    /// Parse POLYGON / MULTIPOLYGON WKT into rings of coordinates.
    /// First ring of a POLYGON is the outer ring; extra rings are holes
    /// (or additional outers for MULTIPOLYGON) — callers draw all rings.
    static func parseWKT(_ wkt: String) -> [[CLLocationCoordinate2D]] {
        // Deepest parenthesized groups hold the coordinate lists.
        guard let regex = try? NSRegularExpression(pattern: #"\(([^()]*)\)"#) else { return [] }
        let ns = wkt as NSString
        var rings: [[CLLocationCoordinate2D]] = []
        for match in regex.matches(in: wkt, range: NSRange(location: 0, length: ns.length)) {
            let inner = ns.substring(with: match.range(at: 1))
            let coords = inner.split(separator: ",").compactMap { pair -> CLLocationCoordinate2D? in
                let parts = pair.trimmingCharacters(in: .whitespaces)
                    .split(separator: " ")
                    .compactMap { Double($0) }
                guard parts.count >= 2 else { return nil }
                return CLLocationCoordinate2D(latitude: parts[1], longitude: parts[0])
            }
            if coords.count >= 3 { rings.append(coords) }
        }
        return rings
    }

    /// Build a closed POLYGON WKT string from ring vertices (lon lat order).
    static func wktPolygon(from coords: [CLLocationCoordinate2D]) -> String {
        var pts = coords
        if let first = pts.first, let last = pts.last,
           first.latitude != last.latitude || first.longitude != last.longitude {
            pts.append(first)
        }
        let body = pts
            .map { String(format: "%.8f %.8f", $0.longitude, $0.latitude) }
            .joined(separator: ", ")
        return "POLYGON ((\(body)))"
    }

    // MARK: - GeoJSON

    /// Parse a GeoJSON FeatureCollection / Feature / bare geometry into rings.
    static func parseGeoJSON(_ data: Data) -> [[CLLocationCoordinate2D]] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var rings: [[CLLocationCoordinate2D]] = []
        collectGeoJSON(obj, into: &rings)
        return rings
    }

    private static func collectGeoJSON(_ obj: Any, into rings: inout [[CLLocationCoordinate2D]]) {
        guard let dict = obj as? [String: Any] else { return }
        switch dict["type"] as? String {
        case "FeatureCollection":
            for feature in dict["features"] as? [Any] ?? [] {
                collectGeoJSON(feature, into: &rings)
            }
        case "Feature":
            if let geometry = dict["geometry"] { collectGeoJSON(geometry, into: &rings) }
        case "Polygon":
            if let coords = dict["coordinates"] as? [[[Double]]] {
                for ring in coords { rings.append(ringCoords(ring)) }
            }
        case "MultiPolygon":
            if let polys = dict["coordinates"] as? [[[[Double]]]] {
                for poly in polys {
                    for ring in poly { rings.append(ringCoords(ring)) }
                }
            }
        default:
            break
        }
    }

    private static func ringCoords(_ ring: [[Double]]) -> [CLLocationCoordinate2D] {
        ring.compactMap { pair in
            guard pair.count >= 2 else { return nil }
            return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
        }
    }

    // MARK: - Measurements

    /// Spherical polygon area in hectares (Chamberlain–Duquette).
    static func areaHectares(of coords: [CLLocationCoordinate2D]) -> Double {
        guard coords.count >= 3 else { return 0 }
        let earthRadius = 6_378_137.0
        var total = 0.0
        for i in 0..<coords.count {
            let p1 = coords[i]
            let p2 = coords[(i + 1) % coords.count]
            let lon1 = p1.longitude * .pi / 180
            let lon2 = p2.longitude * .pi / 180
            let lat1 = p1.latitude * .pi / 180
            let lat2 = p2.latitude * .pi / 180
            total += (lon2 - lon1) * (2 + sin(lat1) + sin(lat2))
        }
        let areaM2 = abs(total * earthRadius * earthRadius / 2)
        return areaM2 / 10_000
    }

    /// Perimeter of the closed ring in meters.
    static func perimeterMeters(of coords: [CLLocationCoordinate2D]) -> Double {
        guard coords.count >= 2 else { return 0 }
        var total = 0.0
        for i in 0..<coords.count {
            let a = CLLocation(latitude: coords[i].latitude, longitude: coords[i].longitude)
            let b = CLLocation(latitude: coords[(i + 1) % coords.count].latitude,
                               longitude: coords[(i + 1) % coords.count].longitude)
            total += a.distance(from: b)
        }
        return total
    }

    /// Planar centroid of the ring; falls back to the vertex average.
    static func centroid(of coords: [CLLocationCoordinate2D]) -> CLLocationCoordinate2D? {
        guard !coords.isEmpty else { return nil }
        var crossSum = 0.0
        var cx = 0.0
        var cy = 0.0
        for i in 0..<coords.count {
            let p1 = coords[i]
            let p2 = coords[(i + 1) % coords.count]
            let cross = p1.longitude * p2.latitude - p2.longitude * p1.latitude
            crossSum += cross
            cx += (p1.longitude + p2.longitude) * cross
            cy += (p1.latitude + p2.latitude) * cross
        }
        let area2 = crossSum // = 2 * signed area
        if abs(area2) < 1e-12 {
            let avgLat = coords.map(\.latitude).reduce(0, +) / Double(coords.count)
            let avgLon = coords.map(\.longitude).reduce(0, +) / Double(coords.count)
            return CLLocationCoordinate2D(latitude: avgLat, longitude: avgLon)
        }
        return CLLocationCoordinate2D(latitude: cy / (3 * area2), longitude: cx / (3 * area2))
    }
}
