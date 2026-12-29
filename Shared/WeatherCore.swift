import Foundation

// MARK: - Units

enum Units: String, Codable, CaseIterable, Identifiable {
    case imperial, metric

    var id: String { rawValue }
    var title: String { self == .imperial ? "°F, mph, in" : "°C, km/h, mm" }
    var temperatureParam: String { self == .imperial ? "fahrenheit" : "celsius" }
    var windParam: String { self == .imperial ? "mph" : "kmh" }
    var precipParam: String { self == .imperial ? "inch" : "mm" }
    var windLabel: String { self == .imperial ? "mph" : "km/h" }

    static var localDefault: Units {
        Locale.current.measurementSystem == .us ? .imperial : .metric
    }

    func pressure(_ hPa: Double) -> String {
        self == .imperial ? String(format: "%.2f inHg", hPa * 0.02953) : String(format: "%.0f hPa", hPa)
    }

    func visibility(_ meters: Double) -> String {
        if self == .imperial {
            let miles = meters / 1609.34
            return miles >= 10 ? "10+ mi" : String(format: "%.1f mi", miles)
        }
        let km = meters / 1000
        return km >= 16 ? "16+ km" : String(format: "%.1f km", km)
    }

    func precipitation(_ value: Double) -> String {
        self == .imperial ? String(format: "%.2f in", value) : String(format: "%.1f mm", value)
    }
}

// MARK: - Models

struct WeatherLocation: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var region: String?
    var latitude: Double
    var longitude: Double
    var isCurrent: Bool
    /// Set when this location is the user's own Tempest station.
    var stationID: Int?

    init(name: String, region: String? = nil, latitude: Double, longitude: Double, isCurrent: Bool = false) {
        self.id = isCurrent ? "current" : String(format: "%.3f,%.3f", latitude, longitude)
        self.name = name
        self.region = region
        self.latitude = latitude
        self.longitude = longitude
        self.isCurrent = isCurrent
    }

    init(station: TempestStation) {
        self.id = "tempest-\(station.id)"
        self.name = station.name
        self.region = "My Tempest"
        self.latitude = station.latitude
        self.longitude = station.longitude
        self.isCurrent = false
        self.stationID = station.id
    }
}

struct CurrentConditions: Codable {
    var time: Date
    var temperature: Double
    var feelsLike: Double
    var humidity: Double
    var dewPoint: Double
    var precipitation: Double
    var weatherCode: Int
    var isDay: Bool
    var cloudCover: Double
    var pressure: Double
    var windSpeed: Double
    var windDirection: Double
    var windGusts: Double
    var uvIndex: Double
    var visibility: Double
}

struct HourlyPoint: Codable, Identifiable {
    var time: Date
    var temperature: Double
    var precipChance: Double
    var precipitation: Double
    var weatherCode: Int
    var isDay: Bool
    var id: Date { time }
}

struct DailyPoint: Codable, Identifiable {
    var date: Date
    var high: Double
    var low: Double
    var precipChance: Double
    var precipSum: Double
    var weatherCode: Int
    var sunrise: Date?
    var sunset: Date?
    var uvMax: Double
    var windMax: Double
    var id: Date { date }
}

struct Forecast: Codable {
    var timeZoneID: String
    var utcOffset: Int
    var units: Units
    var current: CurrentConditions
    var hourly: [HourlyPoint]
    var daily: [DailyPoint]
    var fetchedAt: Date
    /// When the user's own sensor supplied `current`; nil when it comes from the forecast model.
    var stationTime: Date?
    /// The sources behind this forecast and how much each one counts.
    var sources: [SourceSummary]?
    /// Closest official weather station, for comparison.
    var nearby: NearbyObservation?

    var timeZone: TimeZone {
        TimeZone(identifier: timeZoneID) ?? TimeZone(secondsFromGMT: utcOffset) ?? .current
    }

    var today: DailyPoint? { daily.first }

    /// Formats a date in the forecast location's time zone using a localized template ("j" = hour, "EEE" = weekday).
    func format(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    /// The next `count` hours, starting with the current hour.
    func upcomingHours(_ count: Int, from date: Date = Date()) -> [HourlyPoint] {
        let start = date.addingTimeInterval(-3600)
        return Array(hourly.filter { $0.time > start }.prefix(count))
    }

    /// Best estimate of conditions at a moment (used by widget timeline entries).
    func conditions(at date: Date) -> (temperature: Double, code: Int, isDay: Bool) {
        if date.timeIntervalSince(fetchedAt) < 45 * 60 {
            return (current.temperature, current.weatherCode, current.isDay)
        }
        if let hour = hourly.last(where: { $0.time <= date }) {
            return (hour.temperature, hour.weatherCode, hour.isDay)
        }
        return (current.temperature, current.weatherCode, current.isDay)
    }
}

enum WeatherError: LocalizedError {
    case badResponse(Int)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "The weather service returned an error (\(code))."
        }
    }
}

// MARK: - Helpers

func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

func compassDirection(_ degreesValue: Double) -> String {
    let points = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
    let index = Int((degreesValue.truncatingRemainder(dividingBy: 360) / 22.5).rounded()) % 16
    return points[max(0, index)]
}

extension Forecast {
    static var sample: Forecast {
        let now = Date()
        var hours: [HourlyPoint] = []
        for i in 0..<24 {
            let time: Date = now.addingTimeInterval(TimeInterval(i * 3600))
            let temperature: Double = Double(62 - i % 12)
            let chance: Double = Double((i * 7) % 60)
            let code: Int = i < 6 ? 2 : 61
            hours.append(HourlyPoint(time: time, temperature: temperature, precipChance: chance,
                                     precipitation: 0, weatherCode: code, isDay: i < 8))
        }
        var days: [DailyPoint] = []
        for i in 0..<10 {
            let date: Date = now.addingTimeInterval(TimeInterval(i * 86400))
            let code: Int = i % 3 == 0 ? 61 : 2
            days.append(DailyPoint(date: date, high: Double(68 - i), low: Double(50 - i), precipChance: 30, precipSum: 0.1,
                                   weatherCode: code, sunrise: nil, sunset: nil, uvMax: 4, windMax: 12))
        }
        let current = CurrentConditions(time: now, temperature: 62, feelsLike: 60, humidity: 55, dewPoint: 45, precipitation: 0,
                                        weatherCode: 2, isDay: true, cloudCover: 40, pressure: 1015, windSpeed: 8,
                                        windDirection: 200, windGusts: 15, uvIndex: 3, visibility: 16000)
        return Forecast(timeZoneID: TimeZone.current.identifier, utcOffset: TimeZone.current.secondsFromGMT(), units: .imperial,
                        current: current, hourly: hours, daily: days, fetchedAt: now)
    }
}
