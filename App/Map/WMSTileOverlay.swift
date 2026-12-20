import MapKit

/// GeoServer WMS raster overlay: cadastral lot boundaries
/// (layer `_2025_EUDR:land_use_status_data`, style `eudr_cadastral_survey`),
/// the same layer the web map draws over satellite imagery.
final class WMSTileOverlay: MKTileOverlay {
    override init(urlTemplate: String?) {
        super.init(urlTemplate: nil)
        canReplaceMapContent = false
        tileSize = CGSize(width: 256, height: 256)
        minimumZ = 10
        maximumZ = 22
    }

    convenience init() {
        self.init(urlTemplate: nil)
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        // EPSG:3857 bbox for this XYZ tile.
        let earthCircumference = 40_075_016.68557849
        let origin = -earthCircumference / 2
        let tileSpan = earthCircumference / pow(2.0, Double(path.z))
        let minX = origin + Double(path.x) * tileSpan
        let maxX = minX + tileSpan
        let maxY = -origin - Double(path.y) * tileSpan
        let minY = maxY - tileSpan

        var components = URLComponents()
        components.scheme = "https"
        components.host = "eudrlamdong.vn"
        components.path = "/geoserver/_2025_EUDR/wms"
        components.queryItems = [
            URLQueryItem(name: "service", value: "WMS"),
            URLQueryItem(name: "request", value: "GetMap"),
            URLQueryItem(name: "layers", value: "_2025_EUDR:land_use_status_data"),
            URLQueryItem(name: "styles", value: "eudr_cadastral_survey"),
            URLQueryItem(name: "format", value: "image/png"),
            URLQueryItem(name: "transparent", value: "true"),
            URLQueryItem(name: "version", value: "1.1.1"),
            URLQueryItem(name: "width", value: "256"),
            URLQueryItem(name: "height", value: "256"),
            URLQueryItem(name: "srs", value: "EPSG:3857"),
            URLQueryItem(name: "bbox", value: "\(minX),\(minY),\(maxX),\(maxY)"),
        ]
        return components.url!
    }
}
