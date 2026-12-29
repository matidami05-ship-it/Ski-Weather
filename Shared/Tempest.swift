import Foundation
import Security

// MARK: - Models

/// A weather station with a Tempest sensor on the user's own account.
struct TempestStation: Codable, Hashable, Identifiable {
    var id: Int
    var name: String
    var latitude: Double
    var longitude: Double
    /// The Tempest sensor itself ("ST" device); the live feed and history are per device.
    var deviceID: Int
}

/// One observation from the sensor. Always metric, exactly as Tempest sends it
/// (the API ignores the display units chosen in the Tempest app). Convert with `Units` when showing.
struct TempestReading: Codable, Equatable {
    var time: Date
    var temperature: Double?        // °C
    var humidity: Double?           // %
    var stationPressure: Double?    // mb at the sensor
    var seaLevelPressure: Double?   // mb
    var windLull: Double?           // m/s
    var windAverage: Double?        // m/s
    var windGust: Double?           // m/s
    var windDirection: Double?      // degrees the wind comes from
    var uv: Double?
    var solarRadiation: Double?     // W/m²
    var rainToday: Double?          // mm since local midnight
    var rainRate: Double?           // mm per hour
    var battery: Double?            // volts (live feed only)
    var strikesLast3Hours: Int?
    var lastStrike: Date?
    var lastStrikeDistance: Double? // km

    /// Readings older than this don't replace the forecast's current conditions.
    static let maxAge: TimeInterval = 30 * 60
    var isFresh: Bool { Date().timeIntervalSince(time) < Self.maxAge }

    var dewPoint: Double? {
        guard let temperature, let humidity, humidity > 0 else { return nil }
        let gamma = log(humidity / 100) + 17.625 * temperature / (243.04 + temperature)
        return 243.04 * gamma / (17.625 - gamma)
    }

    /// NWS wind chill when it's cold and breezy, NWS heat index when it's hot and humid, otherwise the air temperature.
    var feelsLike: Double? {
        guard let temperature else { return nil }
        let t = temperature * 9 / 5 + 32
        let mph = (windAverage ?? 0) * 2.23694
        var result = t
        if t <= 50, mph > 3 {
            let v = pow(mph, 0.16)
            let still: Double = 35.74 + 0.6215 * t
            let moving: Double = (0.4275 * t - 35.75) * v
            result = still + moving
        } else if t >= 80, let rh = humidity, rh >= 40 {
            let base: Double = -42.379 + 2.04901523 * t + 10.14333127 * rh
            let tt: Double = t * t
            let hh: Double = rh * rh
            let cross: Double = -0.22475541 * t * rh - 0.00683783 * tt - 0.05481717 * hh
            let high: Double = 0.00122874 * tt * rh + 0.00085282 * t * hh
            let top: Double = 0.00000199 * tt * hh
            result = max(t, base + cross + high - top)
        }
        return (result - 32) * 5 / 9
    }
}

/// The 3-second wind reading.
struct TempestWind: Equatable {
    var time: Date
    var speed: Double       // m/s
    var direction: Double   // degrees
}

/// Ten minutes of sensor history (metric).
struct TempestPoint: Identifiable, Equatable {
    var time: Date
    var temperature: Double?
    var wind: Double?
    var gust: Double?
    var pressure: Double?
    var rain: Double
    var id: Date { time }
}

// MARK: - Raw observation rows

/// Layout of an `obs_st` array.
enum TempestRow {
    static func value(_ row: [Double?], _ index: Int) -> Double? { row[safe: index] ?? nil }

    static func time(_ row: [Double?]) -> Date? {
        value(row, 0).map { Date(timeIntervalSince1970: $0) }
    }

    /// Builds a reading from a live row. The row has no sea-level pressure, lightning totals or (sometimes)
    /// rain total, so those carry over from the previous reading.
    static func reading(_ row: [Double?], previous: TempestReading?) -> TempestReading? {
        guard let time = Self.time(row) else { return nil }
        var reading = previous ?? TempestReading(time: time)
        reading.time = time
        reading.windLull = value(row, 1)
        reading.windAverage = value(row, 2)
        reading.windGust = value(row, 3)
        reading.windDirection = value(row, 4)
        if let pressure = value(row, 6) {
            if let sea = previous?.seaLevelPressure, let old = previous?.stationPressure {
                reading.seaLevelPressure = pressure + (sea - old)
            }
            reading.stationPressure = pressure
        }
        reading.temperature = value(row, 7)
        reading.humidity = value(row, 8)
        reading.uv = value(row, 10)
        reading.solarRadiation = value(row, 11)
        if let rain = value(row, 12) {
            reading.rainRate = rain * 60 / max(value(row, 17) ?? 1, 1)
        }
        reading.battery = value(row, 16) ?? reading.battery
        reading.rainToday = value(row, 18) ?? reading.rainToday
        return reading
    }

    /// Groups one-minute rows into ten-minute points for the charts.
    static func points(_ rows: [[Double?]]) -> [TempestPoint] {
        func average(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        var bins: [Int: [[Double?]]] = [:]
        for row in rows {
            guard let epoch = value(row, 0) else { continue }
            bins[Int(epoch) / 600, default: []].append(row)
        }
        return bins.keys.sorted().map { key in
            let group = bins[key] ?? []
            return TempestPoint(
                time: Date(timeIntervalSince1970: Double(key) * 600),
                temperature: average(group.compactMap { value($0, 7) }),
                wind: average(group.compactMap { value($0, 2) }),
                gust: group.compactMap { value($0, 3) }.max(),
                pressure: average(group.compactMap { value($0, 6) }),
                rain: group.compactMap { value($0, 12) }.reduce(0, +)
            )
        }
    }
}

// MARK: - REST client

enum TempestError: LocalizedError {
    case badToken, noSensor, noData, badResponse(Int)

    var errorDescription: String? {
        switch self {
        case .badToken: return "Tempest didn't accept that token. Copy it again from tempestwx.com and make sure it's complete."
        case .noSensor: return "The token works, but there's no active Tempest sensor on that account."
        case .noData: return "Your station hasn't reported recently. Check that the hub is powered and online."
        case .badResponse(let code): return "Tempest's server returned an error (\(code)). Try again in a minute."
        }
    }
}

enum TempestClient {
    private static func get<T: Decodable>(_ path: String, token: String, query: [URLQueryItem] = []) async throws -> T {
        var components = URLComponents(string: "https://swd.weatherflow.com/swd/rest/" + path)!
        components.queryItems = query + [URLQueryItem(name: "token", value: token)]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw TempestError.badToken }
        guard status == 200 else { throw TempestError.badResponse(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Stations on the account that have an active Tempest sensor.
    static func stations(token: String) async throws -> [TempestStation] {
        let response: StationsResponse = try await get("stations", token: token)
        let found = (response.stations ?? []).compactMap { station -> TempestStation? in
            // Replaced sensors stay listed without a serial number, so skip those.
            guard let sensor = station.devices?.last(where: { $0.device_type == "ST" && $0.serial_number != nil }) else { return nil }
            return TempestStation(id: station.station_id,
                                  name: station.name ?? station.public_name ?? "My Tempest",
                                  latitude: station.latitude, longitude: station.longitude,
                                  deviceID: sensor.device_id)
        }
        if found.isEmpty { throw TempestError.noSensor }
        return found
    }

    /// The newest observation, including the values Tempest works out in the cloud.
    static func latest(stationID: Int, token: String) async throws -> TempestReading {
        let response: ObservationResponse = try await get("observations/station/\(stationID)", token: token)
        guard let o = response.obs?.first, let timestamp = o.timestamp else { throw TempestError.noData }
        var reading = TempestReading(time: Date(timeIntervalSince1970: timestamp))
        reading.temperature = o.air_temperature
        reading.humidity = o.relative_humidity
        reading.stationPressure = o.station_pressure
        reading.seaLevelPressure = o.sea_level_pressure
        reading.windLull = o.wind_lull
        reading.windAverage = o.wind_avg
        reading.windGust = o.wind_gust
        reading.windDirection = o.wind_direction
        reading.uv = o.uv
        reading.solarRadiation = o.solar_radiation
        reading.rainToday = o.precip_accum_local_day
        reading.rainRate = o.precip.map { $0 * 60 } // rain in the last minute
        reading.strikesLast3Hours = o.lightning_strike_count_last_3hr.map { Int($0) }
        reading.lastStrike = o.lightning_strike_last_epoch.map { Date(timeIntervalSince1970: $0) }
        reading.lastStrikeDistance = o.lightning_strike_last_distance
        return reading
    }

    /// The last 24 hours from the sensor.
    static func history(deviceID: Int, token: String) async throws -> [TempestPoint] {
        let end = Int(Date().timeIntervalSince1970)
        let response: HistoryResponse = try await get("observations/device/\(deviceID)", token: token, query: [
            URLQueryItem(name: "time_start", value: String(end - 24 * 3600)),
            URLQueryItem(name: "time_end", value: String(end))
        ])
        return TempestRow.points(response.obs ?? [])
    }

    private struct StationsResponse: Decodable {
        let stations: [Station]?

        struct Station: Decodable {
            let station_id: Int
            let name: String?
            let public_name: String?
            let latitude: Double
            let longitude: Double
            let devices: [Device]?
        }

        struct Device: Decodable {
            let device_id: Int
            let device_type: String?
            let serial_number: String?
        }
    }

    private struct ObservationResponse: Decodable {
        let obs: [Observation]?

        struct Observation: Decodable {
            let timestamp: Double?
            let air_temperature: Double?
            let relative_humidity: Double?
            let station_pressure: Double?
            let sea_level_pressure: Double?
            let wind_lull: Double?
            let wind_avg: Double?
            let wind_gust: Double?
            let wind_direction: Double?
            let uv: Double?
            let solar_radiation: Double?
            let precip: Double?
            let precip_accum_local_day: Double?
            let lightning_strike_count_last_3hr: Double?
            let lightning_strike_last_epoch: Double?
            let lightning_strike_last_distance: Double?
        }
    }

    private struct HistoryResponse: Decodable { let obs: [[Double?]]? }
}

// MARK: - Token storage

/// The personal access token lives in the Keychain, shared with the widget through the App Group.
enum TempestToken {
    private static func query(shared: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "SkiWeather.Tempest",
            kSecAttrAccount as String: "token"
        ]
        if shared { query[kSecAttrAccessGroup as String] = SharedStore.appGroup }
        return query
    }

    static func save(_ token: String?) {
        for shared in [true, false] { SecItemDelete(query(shared: shared) as CFDictionary) }
        guard let token, let data = token.data(using: .utf8) else { return }
        // Sideloaded builds can lose the App Group; fall back to the app's own Keychain then.
        for shared in [true, false] {
            var item = query(shared: shared)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { return }
        }
    }

    static func load() -> String? {
        for shared in [true, false] {
            var item = query(shared: shared)
            item[kSecReturnData as String] = true
            item[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            if SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data {
                return String(data: data, encoding: .utf8)
            }
        }
        return nil
    }
}

// MARK: - Combining the sensor with the forecast

extension Units {
    func temperature(celsius: Double) -> Double { self == .imperial ? celsius * 9 / 5 + 32 : celsius }
    func wind(metersPerSecond: Double) -> Double { metersPerSecond * (self == .imperial ? 2.23694 : 3.6) }
    func rain(millimeters: Double) -> Double { self == .imperial ? millimeters / 25.4 : millimeters }
    func pressureValue(_ hPa: Double) -> Double { self == .imperial ? hPa * 0.02953 : hPa }
    func distance(kilometers: Double) -> String {
        self == .imperial ? "\(Int((kilometers * 0.621371).rounded())) mi" : "\(Int(kilometers.rounded())) km"
    }
}

extension Forecast {
    /// Replaces the model's current conditions with what the sensor actually measures.
    func applying(_ reading: TempestReading, maxAge: TimeInterval = TempestReading.maxAge, isSensor: Bool = true) -> Forecast {
        guard Date().timeIntervalSince(reading.time) < maxAge else { return self }
        var result = self
        var now = current
        now.time = reading.time
        if let value = reading.temperature { now.temperature = units.temperature(celsius: value) }
        if let value = reading.feelsLike { now.feelsLike = units.temperature(celsius: value) }
        if let value = reading.dewPoint { now.dewPoint = units.temperature(celsius: value) }
        if let value = reading.humidity { now.humidity = value }
        if let value = reading.seaLevelPressure { now.pressure = value }
        if let value = reading.windAverage { now.windSpeed = units.wind(metersPerSecond: value) }
        if let value = reading.windGust { now.windGusts = units.wind(metersPerSecond: value) }
        if let value = reading.windDirection { now.windDirection = value }
        if let value = reading.uv { now.uvIndex = value }
        // If the sensor feels rain but the forecast model says it's dry, believe the sensor.
        if let rate = reading.rainRate, rate > 0, (reading.temperature ?? 0) > 2 {
            switch WeatherCode.kind(now.weatherCode) {
            case .rain, .storm, .snow: break
            default: now.weatherCode = rate < 2.5 ? 61 : (rate < 7.6 ? 63 : 65)
            }
        }
        result.current = now
        if isSensor { result.stationTime = reading.time }

        // Start the hourly forecast from what's really happening, fading to the plain forecast over several hours.
        if reading.temperature != nil,
           let before = hourly.last(where: { $0.time <= reading.time }), let after = hourly.first(where: { $0.time > reading.time }) {
            let part = reading.time.timeIntervalSince(before.time) / after.time.timeIntervalSince(before.time)
            let expected = before.temperature + (after.temperature - before.temperature) * part
            let gap = now.temperature - expected
            for index in result.hourly.indices {
                let hours = result.hourly[index].time.timeIntervalSince(reading.time) / 3600
                if hours > -1, hours < 12 { result.hourly[index].temperature += gap * exp(-max(hours, 0) / 3) }
            }
        }
        if !result.daily.isEmpty {
            result.daily[0].high = max(result.daily[0].high, now.temperature)
            result.daily[0].low = min(result.daily[0].low, now.temperature)
        }
        return result
    }
}
