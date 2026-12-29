import Foundation
import CoreLocation
import SwiftUI
import UIKit

struct WeatherAlert: Identifiable, Hashable {
    enum Severity: String {
        case extreme = "Extreme", severe = "Severe", moderate = "Moderate", minor = "Minor", unknown = "Unknown"

        var rank: Int {
            switch self {
            case .extreme: return 4
            case .severe: return 3
            case .moderate: return 2
            case .minor: return 1
            case .unknown: return 0
            }
        }

        var uiColor: UIColor {
            switch self {
            case .extreme: return UIColor(red: 0.85, green: 0.10, blue: 0.55, alpha: 1)
            case .severe: return .systemRed
            case .moderate: return .systemOrange
            case .minor: return .systemYellow
            case .unknown: return .systemGray
            }
        }
    }

    let id: String
    let event: String
    let headline: String?
    let severity: Severity
    let urgency: String?
    let areaDesc: String
    let details: String
    let instruction: String?
    let sender: String?
    let effective: Date?
    let ends: Date?
    var polygons: [[CLLocationCoordinate2D]]

    static func == (lhs: WeatherAlert, rhs: WeatherAlert) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var isWarning: Bool { event.localizedCaseInsensitiveContains("warning") }
    var sortRank: Int { severity.rank * 10 + (isWarning ? 5 : 0) }

    /// Colors loosely follow the NWS hazard map palette.
    var uiColor: UIColor {
        let e = event.lowercased()
        if e.contains("tornado warning") { return UIColor(red: 1, green: 0.05, blue: 0.05, alpha: 1) }
        if e.contains("severe thunderstorm warning") { return .systemOrange }
        if e.contains("flash flood warning") { return UIColor(red: 0.85, green: 0.10, blue: 0.25, alpha: 1) }
        if e.contains("tornado watch") { return .systemYellow }
        if e.contains("severe thunderstorm watch") { return UIColor(red: 0.86, green: 0.44, blue: 0.58, alpha: 1) }
        if e.contains("flood") { return .systemGreen }
        if e.contains("winter storm") || e.contains("blizzard") || e.contains("ice storm") { return .systemPink }
        if e.contains("winter weather") || e.contains("snow") || e.contains("freeze") || e.contains("frost") {
            return UIColor(red: 0.48, green: 0.41, blue: 0.93, alpha: 1)
        }
        if e.contains("heat") { return UIColor(red: 0.78, green: 0.08, blue: 0.52, alpha: 1) }
        if e.contains("wind") { return UIColor(red: 0.82, green: 0.71, blue: 0.55, alpha: 1) }
        return severity.uiColor
    }

    var color: Color { Color(uiColor: uiColor) }

    var symbol: String {
        let e = event.lowercased()
        if e.contains("tornado") { return "tornado" }
        if e.contains("thunderstorm") { return "cloud.bolt.rain.fill" }
        if e.contains("flood") { return "water.waves" }
        if e.contains("winter") || e.contains("snow") || e.contains("ice") || e.contains("blizzard") || e.contains("freeze") { return "snowflake" }
        if e.contains("heat") { return "thermometer.sun.fill" }
        if e.contains("wind") { return "wind" }
        if e.contains("fog") { return "cloud.fog.fill" }
        if e.contains("fire") || e.contains("red flag") { return "flame.fill" }
        return "exclamationmark.triangle.fill"
    }
}

/// Active severe-weather alerts from the National Weather Service (US only, free).
enum AlertsClient {
    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("SkiWeather/1.0 (iOS weather app)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/geo+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        return request
    }

    static func activeAlerts(latitude: Double, longitude: Double) async throws -> [WeatherAlert] {
        let url = URL(string: String(format: "https://api.weather.gov/alerts/active?point=%.4f,%.4f", latitude, longitude))!
        let (data, response) = try await URLSession.shared.data(for: request(url))
        // Points outside the US return an error — treat as "no alerts".
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        let collection = try JSONDecoder().decode(FeatureCollection.self, from: data)
        var alerts = collection.features.map(\.alert)

        // Watches and many winter alerts are county/zone based with no shape — fetch the zone outlines.
        await withTaskGroup(of: (Int, [[CLLocationCoordinate2D]]).self) { group in
            for (i, feature) in collection.features.enumerated() where alerts[i].polygons.isEmpty {
                let zones = Array((feature.properties.affectedZones ?? []).prefix(8))
                group.addTask {
                    let shapes = await zoneShapes(zones)
                    return (i, shapes)
                }
            }
            for await (i, shapes) in group { alerts[i].polygons = shapes }
        }
        return alerts.sorted { $0.sortRank > $1.sortRank }
    }

    private static func zoneShapes(_ urls: [String]) async -> [[CLLocationCoordinate2D]] {
        var shapes: [[CLLocationCoordinate2D]] = []
        for string in urls {
            guard let url = URL(string: string),
                  let result = try? await URLSession.shared.data(for: request(url)),
                  let zone = try? JSONDecoder().decode(ZoneFeature.self, from: result.0) else { continue }
            shapes += zone.geometry?.rings ?? []
        }
        return shapes
    }
}

// MARK: - GeoJSON decoding

private let isoParser = ISO8601DateFormatter()

private struct FeatureCollection: Decodable { let features: [Feature] }

private struct ZoneFeature: Decodable { let geometry: Geometry? }

private struct Feature: Decodable {
    let id: String
    let properties: Properties
    let geometry: Geometry?

    struct Properties: Decodable {
        let event: String
        let headline: String?
        let severity: String?
        let urgency: String?
        let areaDesc: String?
        let description: String?
        let instruction: String?
        let senderName: String?
        let effective: String?
        let ends: String?
        let expires: String?
        let affectedZones: [String]?
    }

    var alert: WeatherAlert {
        let p = properties
        return WeatherAlert(
            id: id,
            event: p.event,
            headline: p.headline,
            severity: WeatherAlert.Severity(rawValue: p.severity ?? "") ?? .unknown,
            urgency: p.urgency,
            areaDesc: p.areaDesc ?? "",
            details: p.description ?? "",
            instruction: p.instruction,
            sender: p.senderName,
            effective: p.effective.flatMap { isoParser.date(from: $0) },
            ends: (p.ends ?? p.expires).flatMap { isoParser.date(from: $0) },
            polygons: geometry?.rings ?? []
        )
    }
}

private struct Geometry: Decodable {
    let rings: [[CLLocationCoordinate2D]]

    enum CodingKeys: String, CodingKey { case type, coordinates }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        var raw: [[[Double]]] = []
        if type == "Polygon" {
            raw = Array(try container.decode([[[Double]]].self, forKey: .coordinates).prefix(1))
        } else if type == "MultiPolygon" {
            raw = try container.decode([[[[Double]]]].self, forKey: .coordinates).compactMap { $0.first }
        }
        rings = raw.map { ring in
            let step = max(1, ring.count / 400) // thin out huge zone outlines
            return stride(from: 0, to: ring.count, by: step).compactMap { i -> CLLocationCoordinate2D? in
                let point = ring[i]
                return point.count >= 2 ? CLLocationCoordinate2D(latitude: point[1], longitude: point[0]) : nil
            }
        }
    }
}
