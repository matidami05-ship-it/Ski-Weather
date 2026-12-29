import SwiftUI
import MapKit

/// MKMapView with animated radar tiles and NWS alert outlines.
/// Every frame is added as its own overlay up front (alpha 0) so playback just flips alpha — no flicker.
struct RadarMapView: UIViewRepresentable {
    var frames: [RadarFrame]
    var frameIndex: Int
    var opacity: Double
    var alerts: [WeatherAlert]
    var storms: [StormCell] = []
    var units = Units.imperial
    var center: CLLocationCoordinate2D?
    var recenterToken = 0
    var satellite = false
    var interactive = true
    var span: Double = 5

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.isUserInteractionEnabled = interactive
        map.overrideUserInterfaceStyle = .dark
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 15_000)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.applyStyle(map, satellite: satellite)
        if let center {
            let key = "\(center.latitude),\(center.longitude)#\(recenterToken)"
            if key != coordinator.centerKey {
                let animated = coordinator.centerKey != nil
                coordinator.centerKey = key
                let region = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span))
                map.setRegion(region, animated: animated)
            }
        }
        coordinator.syncFrames(map, frames: frames)
        coordinator.syncAlerts(map, alerts: alerts)
        coordinator.syncStorms(map, storms: storms, units: units)
        coordinator.show(index: frameIndex, opacity: opacity)
    }

    final class AlertPolygon: MKPolygon {
        var color: UIColor = .systemYellow
    }

    /// Projected path of a storm for the next hour.
    final class StormPath: MKPolyline {
        var color: UIColor = .white
    }

    final class StormPin: MKPointAnnotation {
        var symbol = "cloud.bolt.rain.fill"
        var color: UIColor = .white
        var isTick = false
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var centerKey: String?
        private var satellite: Bool?
        private var order: [String] = []
        private var overlays: [String: RadarTileOverlay] = [:]
        private var renderers: [String: MKTileOverlayRenderer] = [:]
        private var alertIDs: [String] = []
        private var alertShapes: [AlertPolygon] = []
        private var storms: [StormCell] = []
        private var stormPaths: [StormPath] = []
        private var stormPins: [StormPin] = []
        private var visiblePath: String?
        private var opacity: Double = 0.75

        func applyStyle(_ map: MKMapView, satellite: Bool) {
            guard self.satellite != satellite else { return }
            self.satellite = satellite
            if satellite {
                let config = MKHybridMapConfiguration(elevationStyle: .flat)
                config.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = config
            } else {
                let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
                config.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = config
            }
        }

        func syncFrames(_ map: MKMapView, frames: [RadarFrame]) {
            let paths = frames.map(\.template)
            guard paths != order else { return }
            for (path, overlay) in overlays where !paths.contains(path) {
                map.removeOverlay(overlay)
                overlays[path] = nil
                renderers[path] = nil
            }
            for frame in frames where overlays[frame.template] == nil {
                let overlay = RadarTileOverlay(frame: frame)
                overlays[frame.template] = overlay
                map.addOverlay(overlay, level: .aboveRoads)
            }
            order = paths
        }

        func syncAlerts(_ map: MKMapView, alerts: [WeatherAlert]) {
            let ids = alerts.map(\.id)
            guard ids != alertIDs else { return }
            alertIDs = ids
            map.removeOverlays(alertShapes)
            alertShapes = alerts.flatMap { alert in
                alert.polygons.map { ring -> AlertPolygon in
                    let polygon = AlertPolygon(coordinates: ring, count: ring.count)
                    polygon.color = alert.uiColor
                    return polygon
                }
            }
            map.addOverlays(alertShapes, level: .aboveLabels)
        }

        func syncStorms(_ map: MKMapView, storms: [StormCell], units: Units) {
            guard storms != self.storms else { return }
            self.storms = storms
            map.removeOverlays(stormPaths)
            map.removeAnnotations(stormPins)
            stormPaths = []
            stormPins = []
            for storm in storms {
                let color: UIColor = storm.tornadoSignature ? .systemRed : (storm.rotation ? .systemPink : (storm.hailChance >= 50 ? .systemOrange : .systemIndigo))
                let pin = StormPin()
                pin.coordinate = storm.coordinate
                pin.title = storm.title
                pin.subtitle = storm.detail(units)
                pin.symbol = storm.symbol
                pin.color = color
                stormPins.append(pin)
                guard storm.isMoving else { continue }
                let ends = [storm.coordinate, storm.position(at: storm.time.addingTimeInterval(3600))]
                let path = StormPath(coordinates: ends, count: ends.count)
                path.color = color
                stormPaths.append(path)
                for minutes in [15, 30, 45, 60] {
                    let tick = StormPin()
                    let time = storm.time.addingTimeInterval(Double(minutes) * 60)
                    tick.coordinate = storm.position(at: time)
                    tick.title = "About \(time.formatted(date: .omitted, time: .shortened))"
                    tick.color = color
                    tick.isTick = true
                    stormPins.append(tick)
                }
            }
            map.addOverlays(stormPaths, level: .aboveLabels)
            map.addAnnotations(stormPins)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? StormPin else { return nil }
            let id = pin.isTick ? "tick" : "storm"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: id) ?? MKAnnotationView(annotation: pin, reuseIdentifier: id)
            view.annotation = pin
            view.canShowCallout = true
            view.displayPriority = pin.isTick ? .defaultLow : .required
            let side: CGFloat = pin.isTick ? 8 : 30
            let format = UIGraphicsImageRendererFormat()
            format.opaque = false
            view.image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
                let rect = CGRect(x: 1, y: 1, width: side - 2, height: side - 2)
                pin.color.setFill()
                context.cgContext.fillEllipse(in: rect)
                UIColor.white.setStroke()
                context.cgContext.setLineWidth(pin.isTick ? 1 : 1.5)
                context.cgContext.strokeEllipse(in: rect)
                if !pin.isTick, let icon = UIImage(systemName: pin.symbol)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                    let scale = min(17 / icon.size.width, 17 / icon.size.height)
                    let size = CGSize(width: icon.size.width * scale, height: icon.size.height * scale)
                    icon.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
                }
            }
            return view
        }

        func show(index: Int, opacity: Double) {
            guard let target = order[safe: index] else { return }
            visiblePath = target
            self.opacity = opacity
            for (path, renderer) in renderers {
                let alpha = CGFloat(path == target ? opacity : 0)
                if renderer.alpha != alpha {
                    renderer.alpha = alpha
                    renderer.setNeedsDisplay()
                }
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? RadarTileOverlay {
                let renderer = MKTileOverlayRenderer(tileOverlay: tiles)
                renderer.alpha = CGFloat(tiles.frame.template == visiblePath ? opacity : 0)
                renderers[tiles.frame.template] = renderer
                return renderer
            }
            if let polygon = overlay as? AlertPolygon {
                let renderer = MKPolygonRenderer(polygon: polygon)
                renderer.strokeColor = polygon.color
                renderer.fillColor = polygon.color.withAlphaComponent(0.14)
                renderer.lineWidth = 2
                return renderer
            }
            if let path = overlay as? StormPath {
                let renderer = MKPolylineRenderer(polyline: path)
                renderer.strokeColor = path.color
                renderer.lineWidth = 2.5
                renderer.lineDashPattern = [6, 5]
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
