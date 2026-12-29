import Foundation
import CoreLocation

/// National Weather Service forecasts (made by the local office) and official station reports. US only, free.
actor NWSClient {
    static let shared = NWSClient()

    private struct Point: Decodable {
        let properties: Properties
        struct Properties: Decodable {
            let forecastHourly: String?
            let observationStations: String?
        }
    }

    private struct Hourly: Decodable {
        let properties: Properties
        struct Properties: Decodable { let periods: [Period] }
        struct Period: Decodable {
            let startTime: String
            let temperature: Double?
            let temperatureUnit: String?
            let probabilityOfPrecipitation: Quantity?
        }
    }

    private struct Quantity: Decodable {
        let value: Double?
        let unitCode: String?
    }

    private struct Stations: Decodable {
        let features: [Feature]
        struct Feature: Decodable {
            let geometry: Geometry
            let properties: Properties
        }
        struct Geometry: Decodable { let coordinates: [Double] }
        struct Properties: Decodable {
            let stationIdentifier: String
            let name: String?
        }
    }

    private struct Observation: Decodable {
        let properties: Properties
        struct Properties: Decodable {
            let timestamp: String
            let temperature: Quantity?
            let relativeHumidity: Quantity?
            let windSpeed: Quantity?
            let windGust: Quantity?
            let windDirection: Quantity?
            let seaLevelPressure: Quantity?
        }
    }

    private var points: [String: Point] = [:]
    private var stations: [String: [Stations.Feature]] = [:]

    private func get<T: Decodable>(_ string: String) async throws -> T {
        guard let url = URL(string: string) else { throw WeatherError.badResponse(0) }
        var request = URLRequest(url: url)
        request.setValue("SkiWeather/1.0 (iOS weather app)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/geo+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw WeatherError.badResponse(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func key(_ latitude: Double, _ longitude: Double) -> String {
        // The API rejects coordinates with trailing zeros by redirecting; URLSession follows that.
        String(format: "%.3f,%.3f", latitude, longitude)
    }

    private func point(_ key: String) async throws -> Point {
        if let cached = points[key] { return cached }
        let point: Point = try await get("https://api.weather.gov/points/\(key)")
        points[key] = point
        return point
    }

    private static func date(_ string: String) -> Date? { ISO8601DateFormatter().date(from: string) }

    func hourly(latitude: Double, longitude: Double) async throws -> SourceForecast {
        guard let link = try await point(key(latitude, longitude)).properties.forecastHourly else { throw WeatherError.badResponse(404) }
        let response: Hourly = try await get(link)
        var source = SourceForecast(name: "National Weather Service", temperature: [:], precipChance: [:])
        for period in response.properties.periods {
            guard let time = Self.date(period.startTime) else { continue }
            let hour = Int(time.timeIntervalSince1970)
            if let value = period.temperature {
                source.temperature[hour] = period.temperatureUnit == "C" ? value : (value - 32) * 5 / 9
            }
            if let chance = period.probabilityOfPrecipitation?.value { source.precipChance[hour] = chance }
        }
        return source
    }

    /// The closest official station that has reported a temperature in the last 75 minutes, within 40 km.
    func nearestObservation(latitude: Double, longitude: Double) async throws -> NearbyObservation? {
        let place = key(latitude, longitude)
        let here = CLLocation(latitude: latitude, longitude: longitude)
        if stations[place] == nil {
            guard let link = try await point(place).properties.observationStations else { return nil }
            let list: Stations = try await get(link)
            stations[place] = list.features
        }
        func distance(_ station: Stations.Feature) -> Double {
            let c = station.geometry.coordinates
            guard c.count >= 2 else { return .infinity }
            return here.distance(from: CLLocation(latitude: c[1], longitude: c[0])) / 1000
        }
        let nearest = (stations[place] ?? []).sorted { distance($0) < distance($1) }.prefix(4)
        for station in nearest where distance(station) < 40 {
            let id = station.properties.stationIdentifier
            let latest: Observation
            do {
                latest = try await get("https://api.weather.gov/stations/\(id)/observations/latest")
            } catch {
                continue
            }
            let p = latest.properties
            guard let time = Self.date(p.timestamp), Date().timeIntervalSince(time) < 75 * 60,
                  let temperature = p.temperature?.value else { continue }
            var reading = TempestReading(time: time)
            reading.temperature = temperature
            reading.humidity = p.relativeHumidity?.value
            reading.windAverage = Self.metersPerSecond(p.windSpeed)
            reading.windGust = Self.metersPerSecond(p.windGust)
            reading.windDirection = p.windDirection?.value
            reading.seaLevelPressure = p.seaLevelPressure?.value.map { $0 / 100 } // Pa → hPa
            return NearbyObservation(name: station.properties.name ?? id, distance: distance(station), reading: reading)
        }
        return nil
    }

    private static func metersPerSecond(_ quantity: Quantity?) -> Double? {
        guard let value = quantity?.value else { return nil }
        return quantity?.unitCode?.hasSuffix("m_s-1") == true ? value : value / 3.6
    }
}
