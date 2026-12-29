import Foundation

/// Settings and cached data shared between the app and the widget (via the App Group).
enum SharedStore {
    static let appGroup = "group.com.skistudio.weather"

    static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    static var units: Units {
        get { Units(rawValue: defaults.string(forKey: "units") ?? "") ?? .localDefault }
        set { defaults.set(newValue.rawValue, forKey: "units") }
    }

    static var savedLocations: [WeatherLocation] {
        get { load("savedLocations") ?? [] }
        set { save(newValue, "savedLocations") }
    }

    /// The user's Tempest station. Its access token is in the Keychain (see TempestToken), not here.
    static var tempestStation: TempestStation? {
        get { load("tempestStation") }
        set { save(newValue, "tempestStation") }
    }

    /// Forecasts waiting to be checked against the sensor: source → hour → °C.
    static var pendingPredictions: [String: [String: Double]] {
        get { load("pendingPredictions") ?? [:] }
        set { save(newValue, "pendingPredictions") }
    }

    static var sourceScores: [String: SourceScore] {
        get { load("sourceScores") ?? [:] }
        set { save(newValue, "sourceScores") }
    }

    /// Places checked for severe alerts in the background: the station and where the phone last was.
    static var alertLocations: [WeatherLocation] {
        get { load("alertLocations") ?? [] }
        set { save(newValue, "alertLocations") }
    }

    /// The location shown in the widget.
    static var widgetLocation: WeatherLocation? {
        get { load("widgetLocation") }
        set { save(newValue, "widgetLocation") }
    }

    static var widgetForecast: Forecast? {
        get { load("widgetForecast") }
        set { save(newValue, "widgetForecast") }
    }
}
