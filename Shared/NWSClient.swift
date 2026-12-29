import Foundation
import CoreLocation

/// National Weather Service forecasts (made by the local office) and official station reports. US only, free.
actor NWSClient {
    static let shared = NWSClient()

    private struct Point: Decodable {
        let properties: Properties
        struct Properties: Decodable {
            let forecastHourly: String?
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
    }

    /// Airport report (METAR) from the Aviation Weather Center.
    private struct AirportReport: Decodable {
        let icaoId: String
        let name: String?
        let lat: Double
        let lon: Double
        let obsTime: Double
        let temp: Double?       // °C
        let dewp: Double?       // °C
        let wdir: Direction?
        let wspd: Double?       // knots
        let wgst: Double?       // knots
        let slp: Double?        // hPa
        let altim: Double?      // hPa

        /// Degrees, or the text "VRB" when the wind is variable.
        struct Direction: Decodable {
            let degrees: Double?
            init(from decoder: Decoder) throws {
                degrees = try? decoder.singleValueContainer().decode(Double.self)
            }
        }
    }

    private var points: [String: Point] = [:]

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

    /// The closest airport station within 40 km that reported a temperature in the last 75 minutes.
    /// Read from the Aviation Weather Center, because api.weather.gov can run over an hour late with blank values.
    func nearestObservation(latitude: Double, longitude: Double) async throws -> NearbyObservation? {
        let here = CLLocation(latitude: latitude, longitude: longitude)
        let tall = 0.4
        let wide = tall / max(cos(latitude * .pi / 180), 0.2)
        let box = String(format: "%.2f,%.2f,%.2f,%.2f", latitude - tall, longitude - wide, latitude + tall, longitude + wide)
        let reports: [AirportReport] = try await get("https://aviationweather.gov/api/data/metar?bbox=\(box)&format=json")
        let now = Date().timeIntervalSince1970
        func distance(_ report: AirportReport) -> Double {
            here.distance(from: CLLocation(latitude: report.lat, longitude: report.lon)) / 1000
        }
        let usable = reports.filter { $0.temp != nil && now - $0.obsTime < 75 * 60 && distance($0) < 40 }
        guard let report = usable.min(by: { distance($0) < distance($1) }), let temperature = report.temp else { return nil }

        var reading = TempestReading(time: Date(timeIntervalSince1970: report.obsTime))
        reading.temperature = temperature
        if let dew = report.dewp {
            let ratio = exp(17.625 * dew / (243.04 + dew)) / exp(17.625 * temperature / (243.04 + temperature))
            reading.humidity = min(100 * ratio, 100)
        }
        reading.windAverage = report.wspd.map { $0 * 0.514444 }
        reading.windGust = report.wgst.map { $0 * 0.514444 }
        reading.windDirection = report.wdir?.degrees
        reading.seaLevelPressure = report.slp ?? report.altim
        let name = report.name?.components(separatedBy: ",").first ?? report.icaoId
        return NearbyObservation(name: name, distance: distance(report), reading: reading)
    }
}
