import SwiftUI
import MapKit
import CoreLocation
import UIKit

enum MapMode {
    case view           // pan/zoom only
    case identify       // tap → identify lot at point
    case draw           // tap / crosshair → append polygon vertex
    case editVertices   // drag vertices, tap midpoint to insert, long-press vertex to delete
    case pickCenter     // tap / crosshair / GPS → garden center point
}

final class VertexAnnotation: MKPointAnnotation {
    var index: Int = 0
}

final class MidpointAnnotation: MKPointAnnotation {
    /// Insert position: new vertex goes between edgeIndex and edgeIndex+1.
    var edgeIndex: Int = 0
}

final class CenterAnnotation: MKPointAnnotation {}

/// Large-hit-area annotation view for gloved/one-hand field use (≥44pt target).
final class HandleAnnotationView: MKAnnotationView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -16, dy: -16).contains(point)
    }
}

/// Full-screen native map: satellite/hybrid/standard base, cadastral
/// lot-boundary layer rasterized on-device from offline vectors (WMS as
/// online fallback), administrative boundary, status-colored lot polygon
/// with field-grade vertex editing (drag + snap + midpoint insert +
/// long-press delete + live readout callbacks). No web views anywhere.
struct LotMapView: UIViewRepresentable {
    /// Editable polygon ring (open ring, no duplicated closing point).
    @Binding var vertices: [CLLocationCoordinate2D]
    /// Administrative boundary rings (commune/province GeoJSON).
    var boundaryRings: [[CLLocationCoordinate2D]] = []
    var showBoundary: Bool = true
    /// Original lot geometry rings, drawn as reference underlay.
    var referenceRings: [[CLLocationCoordinate2D]] = []
    /// Status color used to tint the reference lot polygon.
    var referenceColor: Color = .yellow
    @Binding var centerPoint: CLLocationCoordinate2D?
    var mode: MapMode = .view
    var mapType: MKMapType = .satellite
    var showWMS: Bool = true
    /// Cadastral lot layer integrated into the map base: tiles rasterized
    /// on-device from the commune's offline polygons, cached to disk.
    var showOfflinePolygons: Bool = false
    /// Commune whose stored polygons to render (nil → none).
    var polygonCommuneCode: String? = nil
    /// Esri satellite base served from the offline tile pack when present
    /// (online Esri fallback per missing tile). Replaces MapKit base.
    var useOfflineBase: Bool = false
    var followUser: Bool = false
    /// Changing this refits the map region (e.g. when switching lots).
    var regionKey: String = ""
    var initialCenter: CLLocationCoordinate2D?
    /// Increment to recenter on the user's location.
    var centerOnUserSignal: Int = 0
    /// Latest GPS coordinate from LocationProvider (continuous updates).
    var userCoordinate: CLLocationCoordinate2D? = nil
    var zoomInSignal: Int = 0
    var zoomOutSignal: Int = 0
    var onTapIdentify: ((CLLocationCoordinate2D) -> Void)?
    var onSelectVertex: ((Int) -> Void)?
    /// Live vertex positions while dragging (nil when drag ends) for
    /// real-time area/perimeter readout.
    var onLiveVertices: (([CLLocationCoordinate2D]?) -> Void)?
    /// Current map center (for crosshair "Thêm điểm" pattern).
    var onCenterChange: ((CLLocationCoordinate2D) -> Void)?
    /// MapKit dropped follow mode (user panned): keep the toggle honest.
    var onFollowChanged: ((Bool) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.mapType = mapType
        map.showsUserLocation = true
        map.showsCompass = true
        map.showsScale = true
        map.isRotateEnabled = true
        map.isPitchEnabled = false

        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: context.coordinator,
                                                     action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        longPress.delegate = context.coordinator
        map.addGestureRecognizer(longPress)

        context.coordinator.mapView = map
        context.coordinator.sync(from: self, forceRegionFit: true)
        return map
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync(from: self, forceRegionFit: false)
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: LotMapView
        weak var mapView: MKMapView?

        private var wmsOverlay: WMSTileOverlay?
        private var offlineOverlay: OfflineTileOverlay?
        private var boundaryOverlays: [MKPolygon] = []
        private var cadastralOverlay: CadastralTileOverlay?
        private var referenceOverlays: [MKPolygon] = []
        private var editableOverlay: MKPolygon?
        private var editableLine: MKPolyline?
        private var vertexAnnotations: [VertexAnnotation] = []
        private var midpointAnnotations: [MidpointAnnotation] = []
        private var centerAnnotation: CenterAnnotation?

        private var lastVertices: [CLLocationCoordinate2D] = []
        private var lastBoundaryKey = ""
        private var lastShowBoundary: Bool?
        private var lastReferenceKey = ""
        /// Region fitted to the lot geometry at least once. Detail loads
        /// async, so the first sync often has no geometry to fit yet.
        private var didFitToLot = false
        private var lastCenter: CLLocationCoordinate2D?
        private var lastMode: MapMode?
        private var lastMapType: MKMapType?
        private var lastShowWMS: Bool?
        private var lastShowOfflinePolygons: Bool?
        private var lastPolygonCommune: String?
        private var lastUseOfflineBase: Bool?
        private var lastFollowUser: Bool?
        private var lastRegionKey: String?
        private var lastCenterSignal = 0
        var pendingCenterOnUser = false
        private var lastZoomInSignal = 0
        private var lastZoomOutSignal = 0
        private var isDraggingVertex = false
        private var lastSnapTarget: CLLocationCoordinate2D?

        init(_ parent: LotMapView) {
            self.parent = parent
        }

        // MARK: Sync SwiftUI state → map

        func sync(from view: LotMapView, forceRegionFit: Bool) {
            guard let map = mapView else { return }

            if lastMapType != view.mapType {
                lastMapType = view.mapType
                map.mapType = view.mapType
            }

            if lastUseOfflineBase != view.useOfflineBase {
                lastUseOfflineBase = view.useOfflineBase
                if view.useOfflineBase {
                    let overlay = OfflineTileOverlay()
                    offlineOverlay = overlay
                    map.insertOverlay(overlay, at: 0)
                } else if let overlay = offlineOverlay {
                    map.removeOverlay(overlay)
                    offlineOverlay = nil
                }
            }

            if lastShowWMS != view.showWMS {
                lastShowWMS = view.showWMS
                if view.showWMS {
                    let overlay = WMSTileOverlay()
                    wmsOverlay = overlay
                    // Cadastral layer always above the (offline) base.
                    map.insertOverlay(overlay, at: offlineOverlay != nil ? 1 : 0)
                } else if let overlay = wmsOverlay {
                    map.removeOverlay(overlay)
                    wmsOverlay = nil
                }
            }

            if lastShowOfflinePolygons != view.showOfflinePolygons
                || lastPolygonCommune != view.polygonCommuneCode {
                lastShowOfflinePolygons = view.showOfflinePolygons
                lastPolygonCommune = view.polygonCommuneCode
                if let old = cadastralOverlay {
                    map.removeOverlay(old)
                    cadastralOverlay = nil
                }
                if view.showOfflinePolygons, let commune = view.polygonCommuneCode {
                    let overlay = CadastralTileOverlay(communeCode: commune)
                    cadastralOverlay = overlay
                    // Above base/WMS, below the reference + editable rings
                    // of the lot being surveyed.
                    if let reference = referenceOverlays.first {
                        map.insertOverlay(overlay, below: reference)
                    } else if let editable = editableOverlay {
                        map.insertOverlay(overlay, below: editable)
                    } else {
                        map.addOverlay(overlay)
                    }
                }
            }

            let boundaryKey = Self.ringsKey(view.boundaryRings)
            if lastBoundaryKey != boundaryKey || lastShowBoundary != view.showBoundary {
                lastBoundaryKey = boundaryKey
                lastShowBoundary = view.showBoundary
                map.removeOverlays(boundaryOverlays)
                boundaryOverlays = view.showBoundary
                    ? view.boundaryRings.filter { $0.count >= 3 }
                        .map { MKPolygon(coordinates: $0, count: $0.count) }
                    : []
                boundaryOverlays.forEach { $0.title = "boundary" }
                map.addOverlays(boundaryOverlays)
            }

            let referenceKey = Self.ringsKey(view.referenceRings)
            if lastReferenceKey != referenceKey {
                lastReferenceKey = referenceKey
                map.removeOverlays(referenceOverlays)
                referenceOverlays = view.referenceRings
                    .filter { $0.count >= 3 }
                    .map { MKPolygon(coordinates: $0, count: $0.count) }
                referenceOverlays.forEach { $0.title = "reference" }
                map.addOverlays(referenceOverlays)
            }

            if !isDraggingVertex && !coordsEqual(lastVertices, view.vertices) {
                lastVertices = view.vertices
                rebuildEditablePolygon(on: map, vertices: view.vertices, mode: view.mode)
            } else if lastMode != view.mode {
                rebuildHandles(on: map, vertices: view.vertices, mode: view.mode)
            }
            lastMode = view.mode

            if !coordsEqual(lastCenter, view.centerPoint) {
                lastCenter = view.centerPoint
                if let old = centerAnnotation { map.removeAnnotation(old) }
                centerAnnotation = nil
                if let center = view.centerPoint {
                    let ann = CenterAnnotation()
                    ann.coordinate = center
                    ann.title = "Tâm vườn"
                    centerAnnotation = ann
                    map.addAnnotation(ann)
                }
            }

            if lastFollowUser != view.followUser {
                lastFollowUser = view.followUser
                map.userTrackingMode = view.followUser ? .follow : .none
            }

            if forceRegionFit || lastRegionKey != view.regionKey {
                lastRegionKey = view.regionKey
                didFitToLot = false
                fitRegion(on: map, view: view)
            } else if !didFitToLot,
                      view.vertices.count >= 2
                        || (view.referenceRings.first?.count ?? 0) >= 2 {
                // Geometry arrived after first sync (async detail load):
                // fit once now. Later syncs never yank the user's pan/zoom.
                fitRegion(on: map, view: view)
            }

            if view.centerOnUserSignal != lastCenterSignal {
                lastCenterSignal = view.centerOnUserSignal
                pendingCenterOnUser = true
            }
            if pendingCenterOnUser {
                // Prefer the provider coordinate; fall back to MapKit's.
                // If neither is ready yet, stay pending and center as soon
                // as the first GPS fix arrives (updateUIView re-runs then).
                if let coord = view.userCoordinate ?? map.userLocation.location?.coordinate {
                    pendingCenterOnUser = false
                    map.setRegion(MKCoordinateRegion(center: coord,
                                                     latitudinalMeters: 500,
                                                     longitudinalMeters: 500),
                                  animated: true)
                }
            }
            if view.zoomInSignal != lastZoomInSignal {
                lastZoomInSignal = view.zoomInSignal
                zoom(on: map, factor: 0.5)
            }
            if view.zoomOutSignal != lastZoomOutSignal {
                lastZoomOutSignal = view.zoomOutSignal
                zoom(on: map, factor: 2.0)
            }
        }

        private func zoom(on map: MKMapView, factor: Double) {
            var region = map.region
            region.span.latitudeDelta = min(max(region.span.latitudeDelta * factor, 0.0002), 2.0)
            region.span.longitudeDelta = min(max(region.span.longitudeDelta * factor, 0.0002), 2.0)
            map.setRegion(region, animated: true)
        }

        private func rebuildEditablePolygon(on map: MKMapView,
                                            vertices: [CLLocationCoordinate2D],
                                            mode: MapMode) {
            if let old = editableOverlay { map.removeOverlay(old) }
            if let old = editableLine { map.removeOverlay(old) }
            editableOverlay = nil
            editableLine = nil
            if vertices.count >= 3 {
                let polygon = MKPolygon(coordinates: vertices, count: vertices.count)
                polygon.title = "editable"
                editableOverlay = polygon
                map.addOverlay(polygon)
            } else if vertices.count == 2 {
                let line = MKPolyline(coordinates: vertices, count: vertices.count)
                line.title = "editable"
                editableLine = line
                map.addOverlay(line)
            }
            rebuildHandles(on: map, vertices: vertices, mode: mode)
        }

        private func rebuildHandles(on map: MKMapView,
                                    vertices: [CLLocationCoordinate2D],
                                    mode: MapMode) {
            map.removeAnnotations(vertexAnnotations)
            map.removeAnnotations(midpointAnnotations)
            vertexAnnotations = []
            midpointAnnotations = []
            guard mode == .draw || mode == .editVertices else { return }

            for (i, coord) in vertices.enumerated() {
                let ann = VertexAnnotation()
                ann.coordinate = coord
                ann.index = i
                vertexAnnotations.append(ann)
            }
            // Midpoint insert handles on every edge (edit mode, closed ring).
            if mode == .editVertices && vertices.count >= 3 {
                for i in vertices.indices {
                    let a = vertices[i]
                    let b = vertices[(i + 1) % vertices.count]
                    let ann = MidpointAnnotation()
                    ann.coordinate = CLLocationCoordinate2D(
                        latitude: (a.latitude + b.latitude) / 2,
                        longitude: (a.longitude + b.longitude) / 2
                    )
                    ann.edgeIndex = i
                    midpointAnnotations.append(ann)
                }
            }
            map.addAnnotations(vertexAnnotations)
            map.addAnnotations(midpointAnnotations)
        }

        private func fitRegion(on map: MKMapView, view: LotMapView) {
            let focus = view.vertices.isEmpty ? (view.referenceRings.first ?? []) : view.vertices
            if focus.count >= 2 {
                didFitToLot = true
                var rect = MKMapRect.null
                for coord in focus {
                    let point = MKMapPoint(coord)
                    rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
                }
                let padded = rect.insetBy(dx: -rect.width * 0.4 - 250,
                                          dy: -rect.height * 0.4 - 250)
                map.setVisibleMapRect(padded, animated: false)
            } else if let center = view.initialCenter ?? focus.first {
                // Center known but ring not loaded yet: center now, still
                // refit to the ring when it arrives (didFitToLot stays false
                // unless this is the initial sync with a known center only).
                map.setRegion(MKCoordinateRegion(center: center,
                                                 latitudinalMeters: 1000,
                                                 longitudinalMeters: 1000),
                              animated: false)
            }
        }

        /// Cheap content key for ring sets (count + endpoints), so an
        /// overlay refresh triggers when geometry changes even if the
        /// ring count stays the same (e.g. after saving a new boundary).
        private static func ringsKey(_ rings: [[CLLocationCoordinate2D]]) -> String {
            var key = "\(rings.count)"
            for ring in rings {
                key += "|\(ring.count)"
                if let first = ring.first, let last = ring.last {
                    key += String(format: ":%.6f,%.6f-%.6f,%.6f",
                                  first.latitude, first.longitude,
                                  last.latitude, last.longitude)
                }
            }
            return key
        }

        // MARK: Gestures

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let map = mapView, gesture.state == .ended else { return }
            let point = gesture.location(in: map)
            // Ignore taps that landed on a handle annotation.
            if hitHandle(at: point, on: map) != nil { return }
            let coord = map.convert(point, toCoordinateFrom: map)
            switch parent.mode {
            case .identify:
                parent.onTapIdentify?(coord)
            case .draw:
                parent.vertices.append(coord)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .pickCenter:
                parent.centerPoint = coord
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .view, .editVertices:
                break
            }
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard let map = mapView, gesture.state == .began else { return }
            guard parent.mode == .editVertices || parent.mode == .draw else { return }
            let point = gesture.location(in: map)
            guard let vertex = nearestVertex(to: point, on: map, threshold: 44) else { return }
            var coords = parent.vertices
            guard coords.indices.contains(vertex.index), coords.count > 3 || parent.mode == .draw else { return }
            coords.remove(at: vertex.index)
            parent.vertices = coords
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }

        private func hitHandle(at point: CGPoint, on map: MKMapView) -> MKAnnotation? {
            for ann in vertexAnnotations {
                let annPoint = map.convert(ann.coordinate, toPointTo: map)
                if hypot(annPoint.x - point.x, annPoint.y - point.y) < 26 {
                    return ann
                }
            }
            for ann in midpointAnnotations {
                let annPoint = map.convert(ann.coordinate, toPointTo: map)
                if hypot(annPoint.x - point.x, annPoint.y - point.y) < 26 {
                    return ann
                }
            }
            return nil
        }

        private func nearestVertex(to point: CGPoint, on map: MKMapView,
                                   threshold: CGFloat) -> VertexAnnotation? {
            var best: (VertexAnnotation, CGFloat)?
            for ann in vertexAnnotations {
                let annPoint = map.convert(ann.coordinate, toPointTo: map)
                let dist = hypot(annPoint.x - point.x, annPoint.y - point.y)
                if dist < threshold, best == nil || dist < best!.1 {
                    best = (ann, dist)
                }
            }
            return best?.0
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            // Only crosshair modes consume the center; reporting it always
            // re-renders SwiftUI on every pan frame for nothing.
            if parent.mode == .draw || parent.mode == .pickCenter {
                parent.onCenterChange?(mapView.centerCoordinate)
            }
        }

        func mapView(_ mapView: MKMapView,
                     didChange mode: MKUserTrackingMode, animated: Bool) {
            let following = mode == .follow || mode == .followWithHeading
            if following != parent.followUser {
                lastFollowUser = following
                parent.onFollowChanged?(following)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            if let polygon = overlay as? MKPolygon {
                let renderer = MKPolygonRenderer(polygon: polygon)
                switch polygon.title {
                case "boundary":
                    renderer.strokeColor = UIColor.white.withAlphaComponent(0.95)
                    renderer.lineWidth = 2
                    renderer.lineDashPattern = [8, 5]
                    renderer.fillColor = UIColor.white.withAlphaComponent(0.03)
                case "reference":
                    let color = UIColor(parent.referenceColor)
                    renderer.strokeColor = color
                    renderer.lineWidth = 2.5
                    renderer.fillColor = color.withAlphaComponent(0.15)
                default: // editable — selected lot, highlighted distinctly
                    renderer.strokeColor = .systemGreen
                    renderer.lineWidth = 3
                    renderer.fillColor = UIColor.systemGreen.withAlphaComponent(0.22)
                }
                return renderer
            }
            if let line = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = .systemGreen
                renderer.lineWidth = 3
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }

            if let vertex = annotation as? VertexAnnotation {
                let id = "vertex"
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id)
                    as? HandleAnnotationView)
                    ?? HandleAnnotationView(annotation: vertex, reuseIdentifier: id)
                view.annotation = vertex
                view.image = Self.vertexImage(index: vertex.index)
                view.centerOffset = .zero
                view.isDraggable = (parent.mode == .editVertices || parent.mode == .draw)
                view.canShowCallout = false
                view.displayPriority = .required
                return view
            }
            if annotation is MidpointAnnotation {
                let id = "midpoint"
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id)
                    as? HandleAnnotationView)
                    ?? HandleAnnotationView(annotation: annotation, reuseIdentifier: id)
                view.annotation = annotation
                view.image = Self.midpointImage()
                view.centerOffset = .zero
                view.isDraggable = false
                view.canShowCallout = false
                view.displayPriority = .required
                return view
            }
            if annotation is CenterAnnotation {
                let id = "center"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id)
                    ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: id)
                view.annotation = annotation
                if let marker = view as? MKMarkerAnnotationView {
                    marker.markerTintColor = .systemRed
                    marker.glyphImage = UIImage(systemName: "scope")
                    marker.displayPriority = .required
                }
                view.isDraggable = (parent.mode == .pickCenter)
                view.canShowCallout = true
                return view
            }
            return nil
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let vertex = view.annotation as? VertexAnnotation {
                parent.onSelectVertex?(vertex.index)
            } else if let midpoint = view.annotation as? MidpointAnnotation {
                // Tap edge midpoint → insert vertex there, ready to drag.
                var coords = parent.vertices
                let insertAt = min(midpoint.edgeIndex + 1, coords.count)
                coords.insert(midpoint.coordinate, at: insertAt)
                parent.vertices = coords
                parent.onSelectVertex?(insertAt)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                mapView.deselectAnnotation(midpoint, animated: false)
            }
        }

        func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView,
                     didChange newState: MKAnnotationView.DragState,
                     fromOldState oldState: MKAnnotationView.DragState) {
            if view.annotation is CenterAnnotation {
                if newState == .ending {
                    parent.centerPoint = view.annotation?.coordinate
                }
                return
            }
            guard let vertex = view.annotation as? VertexAnnotation else { return }
            switch newState {
            case .starting:
                isDraggingVertex = true
                lastSnapTarget = nil
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .dragging:
                // Snap to nearby vertices (own ring + reference geometry).
                if let snapped = snapTarget(for: vertex, on: mapView) {
                    if lastSnapTarget?.latitude != snapped.latitude
                        || lastSnapTarget?.longitude != snapped.longitude {
                        lastSnapTarget = snapped
                        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                    }
                    vertex.coordinate = snapped
                } else {
                    lastSnapTarget = nil
                }
                var coords = parent.vertices
                if coords.indices.contains(vertex.index) {
                    coords[vertex.index] = vertex.coordinate
                    redrawEditableOverlay(on: mapView, coords: coords)
                    parent.onLiveVertices?(coords)
                }
            case .ending, .canceling:
                isDraggingVertex = false
                var coords = parent.vertices
                if coords.indices.contains(vertex.index) {
                    coords[vertex.index] = vertex.coordinate
                    lastVertices = coords
                    parent.vertices = coords
                }
                parent.onLiveVertices?(nil)
                rebuildHandles(on: mapView, vertices: parent.vertices, mode: parent.mode)
            default:
                break
            }
        }

        private func redrawEditableOverlay(on map: MKMapView, coords: [CLLocationCoordinate2D]) {
            if let old = editableOverlay { map.removeOverlay(old) }
            editableOverlay = nil
            if coords.count >= 3 {
                let polygon = MKPolygon(coordinates: coords, count: coords.count)
                polygon.title = "editable"
                editableOverlay = polygon
                map.addOverlay(polygon)
            }
        }

        /// Nearest snap candidate within ~20pt on screen.
        private func snapTarget(for vertex: VertexAnnotation,
                                on map: MKMapView) -> CLLocationCoordinate2D? {
            let dragPoint = map.convert(vertex.coordinate, toPointTo: map)
            var candidates: [CLLocationCoordinate2D] = []
            for (i, coord) in parent.vertices.enumerated() where i != vertex.index {
                candidates.append(coord)
            }
            for ring in parent.referenceRings {
                candidates.append(contentsOf: ring)
            }
            var best: (CLLocationCoordinate2D, CGFloat)?
            for candidate in candidates {
                let p = map.convert(candidate, toPointTo: map)
                let dist = hypot(p.x - dragPoint.x, p.y - dragPoint.y)
                if dist < 20, best == nil || dist < best!.1 {
                    best = (candidate, dist)
                }
            }
            return best?.0
        }

        // MARK: Handle images

        private static var vertexImageCache: [Int: UIImage] = [:]

        static func vertexImage(index: Int) -> UIImage {
            if let cached = vertexImageCache[index] { return cached }
            // Bound the cache: a 500-vertex lot shouldn't pin 500 images.
            if vertexImageCache.count > 300 { vertexImageCache.removeAll() }
            let size = CGSize(width: 32, height: 32)
            let image = UIGraphicsImageRenderer(size: size).image { ctx in
                let rect = CGRect(x: 2, y: 2, width: 28, height: 28)
                ctx.cgContext.setFillColor(UIColor.systemGreen.cgColor)
                ctx.cgContext.setStrokeColor(UIColor.white.cgColor)
                ctx.cgContext.setLineWidth(3)
                ctx.cgContext.addEllipse(in: rect)
                ctx.cgContext.drawPath(using: .fillStroke)
                let text = "\(index + 1)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: 14),
                    .foregroundColor: UIColor.white,
                ]
                let textSize = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: (size.width - textSize.width) / 2,
                                      y: (size.height - textSize.height) / 2),
                          withAttributes: attrs)
            }
            vertexImageCache[index] = image
            return image
        }

        private static var cachedMidpointImage: UIImage?

        static func midpointImage() -> UIImage {
            if let cached = cachedMidpointImage { return cached }
            let size = CGSize(width: 20, height: 20)
            let image = UIGraphicsImageRenderer(size: size).image { ctx in
                let rect = CGRect(x: 2, y: 2, width: 16, height: 16)
                ctx.cgContext.setFillColor(UIColor.white.cgColor)
                ctx.cgContext.setStrokeColor(UIColor.systemGreen.cgColor)
                ctx.cgContext.setLineWidth(2.5)
                ctx.cgContext.addEllipse(in: rect)
                ctx.cgContext.drawPath(using: .fillStroke)
                // plus sign
                ctx.cgContext.setStrokeColor(UIColor.systemGreen.cgColor)
                ctx.cgContext.setLineWidth(2)
                ctx.cgContext.move(to: CGPoint(x: 10, y: 6))
                ctx.cgContext.addLine(to: CGPoint(x: 10, y: 14))
                ctx.cgContext.move(to: CGPoint(x: 6, y: 10))
                ctx.cgContext.addLine(to: CGPoint(x: 14, y: 10))
                ctx.cgContext.strokePath()
            }
            cachedMidpointImage = image
            return image
        }

        // MARK: Helpers

        private func coordsEqual(_ a: [CLLocationCoordinate2D], _ b: [CLLocationCoordinate2D]) -> Bool {
            guard a.count == b.count else { return false }
            for i in a.indices {
                if a[i].latitude != b[i].latitude || a[i].longitude != b[i].longitude { return false }
            }
            return true
        }

        private func coordsEqual(_ a: CLLocationCoordinate2D?, _ b: CLLocationCoordinate2D?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case let (x?, y?): return x.latitude == y.latitude && x.longitude == y.longitude
            default: return false
            }
        }
    }
}
