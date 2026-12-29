import Foundation
import CoreLocation

/// A storm being tracked by a National Weather Service radar.
struct StormCell: Identifiable, Hashable {
    let id: String
    let radar: String
    let latitude: Double
    let longitude: Double
    let time: Date
    let intensity: Double       // dBZ
    let top: Double             // thousands of feet
    let hailChance: Double      // % chance of severe hail
    let hailSize: Double        // inches
    let rotation: Bool
    let tornadoSignature: Bool
    let movingFrom: Double      // degrees the storm comes FROM, like wind
    let speed: Double           // m/s

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var isMoving: Bool { speed > 1 }
    /// Direction the storm is heading.
    var heading: Double { (movingFrom + 180).truncatingRemainder(dividingBy: 360) }

    var title: String {
        if tornadoSignature { return "Possible tornado signature" }
        if rotation { return "Rotating storm" }
        if hailChance >= 50 { return "Hail likely" }
        return intensity >= 55 ? "Strong storm" : "Storm"
    }

    var symbol: String {
        if tornadoSignature { return "tornado" }
        if rotation { return "hurricane" }
        if hailChance >= 50 { return "cloud.hail.fill" }
        return "cloud.bolt.rain.fill"
    }

    func detail(_ units: Units) -> String {
        var parts: [String] = []
        if isMoving {
            parts.append("Moving \(compassDirection(heading)) at \(Int(units.wind(metersPerSecond: speed).rounded())) \(units.windLabel)")
        } else {
            parts.append("Nearly stationary")
        }
        if hailChance >= 30, hailSize > 0 { parts.append(String(format: "hail up to %.2g in", hailSize)) }
        if top > 0 { parts.append("top \(Int(top.rounded()))k ft") }
        return parts.joined(separator: " · ")
    }

    /// Where the storm will be if it keeps its current speed and direction.
    func position(at date: Date) -> CLLocationCoordinate2D {
        let distance = speed * date.timeIntervalSince(time)
        let angle = heading * .pi / 180
        let north = distance * cos(angle) / 111_320
        let east = distance * sin(angle) / (111_320 * cos(latitude * .pi / 180))
        return CLLocationCoordinate2D(latitude: latitude + north, longitude: longitude + east)
    }

    struct Approach {
        let time: Date
        let distance: Double    // km at the closest point
    }

    /// Closest pass within the next 90 minutes, if it comes within 15 km.
    func approach(to place: CLLocationCoordinate2D, now: Date = Date()) -> Approach? {
        guard isMoving else { return nil }
        let start = position(at: now)
        let scale = cos(place.latitude * .pi / 180)
        let x = (place.longitude - start.longitude) * 111_320 * scale
        let y = (place.latitude - start.latitude) * 111_320
        let angle = heading * .pi / 180
        let vx = speed * sin(angle)
        let vy = speed * cos(angle)
        let seconds = (x * vx + y * vy) / (speed * speed)
        guard seconds > 0, seconds < 90 * 60 else { return nil }
        let miss = hypot(x - vx * seconds, y - vy * seconds) / 1000
        guard miss <= 15 else { return nil }
        return Approach(time: now.addingTimeInterval(seconds), distance: miss)
    }
}

/// Storm attributes from every NWS radar, collected by Iowa State University (free).
enum StormCellClient {
    private struct Collection: Decodable { let features: [Feature] }
    private struct Feature: Decodable {
        let geometry: Geometry
        let properties: Properties
        struct Geometry: Decodable { let coordinates: [Double] }
        struct Properties: Decodable {
            let nexrad: String
            let storm_id: String
            let tvs: String?
            let meso: String?
            let posh: Double?
            let max_size: Double?
            let max_dbz: Double?
            let top: Double?
            let drct: Double?
            let sknt: Double?
            let valid: String
        }
    }

    /// Storms within 250 km. Neighboring radars track the same storm separately, so one radar is used at a time.
    static func storms(near place: CLLocationCoordinate2D, preferredRadar: String?) async throws -> [StormCell] {
        let url = URL(string: "https://mesonet.agron.iastate.edu/geojson/nexrad_attr.geojson")!
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        let (data, _) = try await URLSession.shared.data(for: request)
        let collection = try JSONDecoder().decode(Collection.self, from: data)
        let parser = ISO8601DateFormatter()
        let here = CLLocation(latitude: place.latitude, longitude: place.longitude)

        let cells = collection.features.compactMap { feature -> StormCell? in
            let p = feature.properties
            let c = feature.geometry.coordinates
            guard c.count >= 2, let time = parser.date(from: p.valid), Date().timeIntervalSince(time) < 20 * 60 else { return nil }
            guard here.distance(from: CLLocation(latitude: c[1], longitude: c[0])) < 250_000 else { return nil }
            // Higher mesocyclone ranks mean stronger rotation; 1–4 are weak and common.
            let rotation = Int(p.meso ?? "").map { $0 >= 5 } ?? false
            let tornado = !["NONE", ""].contains(p.tvs ?? "NONE")
            let intensity = p.max_dbz ?? 0
            guard intensity >= 45 || rotation || tornado else { return nil }
            return StormCell(id: p.nexrad + p.storm_id, radar: p.nexrad, latitude: c[1], longitude: c[0], time: time,
                             intensity: intensity, top: p.top ?? 0, hailChance: p.posh ?? 0, hailSize: p.max_size ?? 0,
                             rotation: rotation, tornadoSignature: tornado,
                             movingFrom: p.drct ?? 0, speed: (p.sknt ?? 0) * 0.514444)
        }
        if let preferredRadar {
            let own = cells.filter { $0.radar == preferredRadar }
            if !own.isEmpty { return own }
        }
        let busiest = Dictionary(grouping: cells, by: \.radar).max { $0.value.count < $1.value.count }
        return busiest?.value ?? []
    }
}
