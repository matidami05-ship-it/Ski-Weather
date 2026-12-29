import Foundation

/// Forecast data from Open-Meteo (free, no API key).
enum OpenMeteoClient {
    static func forecast(latitude: Double, longitude: Double, units: Units) async throws -> Forecast {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,dew_point_2m,is_day,precipitation,weather_code,cloud_cover,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m,uv_index,visibility"),
            URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability,precipitation,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset,uv_index_max,wind_speed_10m_max"),
            URLQueryItem(name: "temperature_unit", value: units.temperatureParam),
            URLQueryItem(name: "wind_speed_unit", value: units.windParam),
            URLQueryItem(name: "precipitation_unit", value: units.precipParam),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "10"),
            URLQueryItem(name: "forecast_hours", value: "48")
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw WeatherError.badResponse(status) }
        let raw = try JSONDecoder().decode(OMResponse.self, from: data)
        return raw.forecast(units: units)
    }

    private struct ModelResponse: Decodable {
        let hourly: Hourly
        struct Hourly: Decodable {
            let time: [Int]
            let temperature_2m: [Double?]
            let precipitation_probability: [Double?]?
        }
    }

    /// Hourly values from one specific weather model.
    static func model(_ id: String, name: String, latitude: Double, longitude: Double) async throws -> SourceForecast {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", longitude)),
            URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability"),
            URLQueryItem(name: "models", value: id),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "timezone", value: "GMT"),
            URLQueryItem(name: "past_days", value: "1"),
            URLQueryItem(name: "forecast_days", value: "11")
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw WeatherError.badResponse(status) }
        let hourly = try JSONDecoder().decode(ModelResponse.self, from: data).hourly
        var source = SourceForecast(name: name, temperature: [:], precipChance: [:])
        for (i, hour) in hourly.time.enumerated() {
            if let temperature = value(hourly.temperature_2m, i) { source.temperature[hour] = temperature }
            if let chances = hourly.precipitation_probability, let chance = value(chances, i) { source.precipChance[hour] = chance }
        }
        return source
    }
}

private func value<T>(_ array: [T?], _ index: Int) -> T? { array[safe: index] ?? nil }

private struct OMResponse: Decodable {
    let timezone: String
    let utc_offset_seconds: Int
    let current: Current
    let hourly: Hourly
    let daily: Daily

    struct Current: Decodable {
        let time: String
        let temperature_2m: Double?
        let relative_humidity_2m: Double?
        let apparent_temperature: Double?
        let dew_point_2m: Double?
        let is_day: Int?
        let precipitation: Double?
        let weather_code: Int?
        let cloud_cover: Double?
        let pressure_msl: Double?
        let wind_speed_10m: Double?
        let wind_direction_10m: Double?
        let wind_gusts_10m: Double?
        let uv_index: Double?
        let visibility: Double?
    }

    struct Hourly: Decodable {
        let time: [String]
        let temperature_2m: [Double?]
        let precipitation_probability: [Double?]
        let precipitation: [Double?]
        let weather_code: [Int?]
        let is_day: [Int?]
    }

    struct Daily: Decodable {
        let time: [String]
        let weather_code: [Int?]
        let temperature_2m_max: [Double?]
        let temperature_2m_min: [Double?]
        let precipitation_probability_max: [Double?]
        let precipitation_sum: [Double?]
        let sunrise: [String?]
        let sunset: [String?]
        let uv_index_max: [Double?]
        let wind_speed_10m_max: [Double?]
    }

    private static func formatter(_ format: String, _ tz: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = format
        return f
    }

    func forecast(units: Units) -> Forecast {
        let tz = TimeZone(identifier: timezone) ?? TimeZone(secondsFromGMT: utc_offset_seconds) ?? .current
        let hourFormat = Self.formatter("yyyy-MM-dd'T'HH:mm", tz)
        let dayFormat = Self.formatter("yyyy-MM-dd", tz)
        let now = Date()

        let c = current
        let currentConditions = CurrentConditions(
            time: hourFormat.date(from: c.time) ?? now,
            temperature: c.temperature_2m ?? 0,
            feelsLike: c.apparent_temperature ?? c.temperature_2m ?? 0,
            humidity: c.relative_humidity_2m ?? 0,
            dewPoint: c.dew_point_2m ?? 0,
            precipitation: c.precipitation ?? 0,
            weatherCode: c.weather_code ?? 0,
            isDay: (c.is_day ?? 1) == 1,
            cloudCover: c.cloud_cover ?? 0,
            pressure: c.pressure_msl ?? 1013,
            windSpeed: c.wind_speed_10m ?? 0,
            windDirection: c.wind_direction_10m ?? 0,
            windGusts: c.wind_gusts_10m ?? 0,
            uvIndex: c.uv_index ?? 0,
            visibility: c.visibility ?? 0
        )

        var hours: [HourlyPoint] = []
        for (i, stamp) in hourly.time.enumerated() {
            guard let date = hourFormat.date(from: stamp), let temperature = value(hourly.temperature_2m, i) else { continue }
            hours.append(HourlyPoint(
                time: date,
                temperature: temperature,
                precipChance: value(hourly.precipitation_probability, i) ?? 0,
                precipitation: value(hourly.precipitation, i) ?? 0,
                weatherCode: value(hourly.weather_code, i) ?? 0,
                isDay: (value(hourly.is_day, i) ?? 1) == 1
            ))
        }

        var days: [DailyPoint] = []
        for (i, stamp) in daily.time.enumerated() {
            guard let date = dayFormat.date(from: stamp),
                  let high = value(daily.temperature_2m_max, i),
                  let low = value(daily.temperature_2m_min, i) else { continue }
            days.append(DailyPoint(
                date: date,
                high: high,
                low: low,
                precipChance: value(daily.precipitation_probability_max, i) ?? 0,
                precipSum: value(daily.precipitation_sum, i) ?? 0,
                weatherCode: value(daily.weather_code, i) ?? 0,
                sunrise: value(daily.sunrise, i).flatMap { hourFormat.date(from: $0) },
                sunset: value(daily.sunset, i).flatMap { hourFormat.date(from: $0) },
                uvMax: value(daily.uv_index_max, i) ?? 0,
                windMax: value(daily.wind_speed_10m_max, i) ?? 0
            ))
        }

        return Forecast(timeZoneID: tz.identifier, utcOffset: utc_offset_seconds, units: units,
                        current: currentConditions, hourly: hours, daily: days, fetchedAt: now)
    }
}
