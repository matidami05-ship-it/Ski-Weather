import Foundation
import CoreLocation

/// One forecast source, hour by hour. Keys are hour timestamps (epoch seconds); temperatures are °C.
struct SourceForecast {
    var name: String
    var temperature: [Int: Double]
    var precipChance: [Int: Double]
}

/// How well a source has done at the user's own sensor, 3–12 hours ahead (°C, recent results count most).
struct SourceScore: Codable {
    var bias = 0.0      // average forecast minus measured
    var miss = 0.0      // average size of the error
    var spread = 0.0    // average error left after removing the bias
    var count = 0

    static let needed = 24
    var isTrained: Bool { count >= Self.needed }
    /// Fades in over the first day of checks and never corrects by more than 4 °C.
    var correction: Double { min(max(bias, -4), 4) * min(Double(count) / Double(Self.needed), 1) }

    mutating func add(error: Double) {
        count += 1
        let rate = 1 / Double(min(count, 72))
        bias += (error - bias) * rate
        miss += (abs(error) - miss) * rate
        spread += (abs(error - bias) - spread) * rate
    }
}

/// What the app shows about each source.
struct SourceSummary: Codable, Identifiable {
    var name: String
    var tomorrowHigh: Double?   // °C, as the source published it
    var share: Double           // 0–1 of the blend
    var miss: Double?           // °C, once there are enough checks
    var checks: Int
    var id: String { name }
}

/// Latest report from the closest official station.
struct NearbyObservation: Codable {
    var name: String
    var distance: Double        // km
    var reading: TempestReading
}

// MARK: - Learning from the sensor

/// Remembers what each source predicted, then checks it against what the Tempest measured.
enum AccuracyLog {
    static func record(_ sources: [SourceForecast], now: Date = Date()) {
        var pending = SharedStore.pendingPredictions
        let start = Int(now.timeIntervalSince1970)
        for source in sources {
            for (hour, value) in source.temperature where hour >= start + 3 * 3600 && hour <= start + 12 * 3600 {
                if pending[source.name]?[String(hour)] == nil {
                    pending[source.name, default: [:]][String(hour)] = value
                }
            }
        }
        SharedStore.pendingPredictions = pending
    }

    static func verify(_ history: [TempestPoint], now: Date = Date()) {
        guard !history.isEmpty else { return }
        var pending = SharedStore.pendingPredictions
        var scores = SharedStore.sourceScores
        let current = Int(now.timeIntervalSince1970)
        for (name, predictions) in pending {
            for (key, predicted) in predictions {
                guard let hour = Int(key), hour <= current - 15 * 60 else { continue }
                // Points are ten-minute averages, so these two cover ten minutes either side of the hour.
                let measured = history
                    .filter { abs($0.time.timeIntervalSince1970 + 300 - Double(hour)) <= 300 }
                    .compactMap(\.temperature)
                if !measured.isEmpty {
                    let actual = measured.reduce(0, +) / Double(measured.count)
                    scores[name, default: SourceScore()].add(error: predicted - actual)
                    pending[name]?[key] = nil
                } else if hour < current - 24 * 3600 {
                    pending[name]?[key] = nil
                }
            }
        }
        SharedStore.pendingPredictions = pending
        SharedStore.sourceScores = scores
    }
}

// MARK: - Blending

enum ForecastBlender {
    static let baseName = "Open-Meteo (US high-res)"
    /// Starting weights, used until the sensor has checked every source.
    private static let startingWeight: [String: Double] = [
        "National Weather Service": 3, "National Blend of Models": 3, baseName: 2, "European model": 2
    ]

    static func source(from base: Forecast) -> SourceForecast {
        var source = SourceForecast(name: baseName, temperature: [:], precipChance: [:])
        for hour in base.hourly {
            let key = Int(hour.time.timeIntervalSince1970)
            source.temperature[key] = base.units.celsius(hour.temperature)
            source.precipChance[key] = hour.precipChance
        }
        return source
    }

    static func weights(_ names: [String], scores: [String: SourceScore]) -> [String: Double] {
        let trained = names.allSatisfy { scores[$0]?.isTrained == true }
        var result: [String: Double] = [:]
        for name in names {
            if trained, let score = scores[name] {
                result[name] = 1 / pow(score.spread + 0.4, 2)
            } else {
                result[name] = startingWeight[name] ?? 1
            }
        }
        return result
    }

    /// Weighted average that ignores a source far away from the rest.
    static func combine(_ values: [String: Double], weights: [String: Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.values.sorted()
        let middle = sorted.count / 2
        let median = sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
        var total = 0.0
        var weightSum = 0.0
        for (name, value) in values where values.count < 3 || abs(value - median) <= 6 {
            let weight = weights[name] ?? 1
            total += value * weight
            weightSum += weight
        }
        return weightSum > 0 ? total / weightSum : median
    }

    static func blend(_ base: Forecast, others: [SourceForecast], scores: [String: SourceScore]) -> Forecast {
        let units = base.units
        let sources = [ForecastBlender.source(from: base)] + others.filter { !$0.temperature.isEmpty }
        let weights = ForecastBlender.weights(sources.map(\.name), scores: scores)
        func corrected(_ value: Double, _ name: String) -> Double { value - (scores[name]?.correction ?? 0) }
        var result = base

        // Hours
        for index in result.hourly.indices {
            let key = Int(result.hourly[index].time.timeIntervalSince1970)
            var temperatures: [String: Double] = [:]
            var chances: [Double] = []
            for source in sources {
                if let value = source.temperature[key] { temperatures[source.name] = corrected(value, source.name) }
                if let value = source.precipChance[key] { chances.append(value) }
            }
            if let value = combine(temperatures, weights: weights) {
                result.hourly[index].temperature = units.temperature(celsius: value)
            }
            if !chances.isEmpty { result.hourly[index].precipChance = chances.reduce(0, +) / Double(chances.count) }
        }

        // Days: only sources that cover the whole day get a say in its high and low.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = base.timeZone
        var tomorrow: [String: Double] = [:]
        for index in result.daily.indices {
            let day = result.daily[index]
            let start = calendar.startOfDay(for: day.date)
            guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { continue }
            let range = Int(start.timeIntervalSince1970)..<Int(end.timeIntervalSince1970)
            let baseHigh = units.celsius(day.high)
            let baseLow = units.celsius(day.low)
            var highs = [baseName: corrected(baseHigh, baseName)]
            var lows = [baseName: corrected(baseLow, baseName)]
            var chances = [day.precipChance]
            if index == 1 { tomorrow[baseName] = baseHigh }
            for source in sources where source.name != baseName {
                let temperatures = source.temperature.filter { range.contains($0.key) }.map(\.value)
                if temperatures.count >= 22, let high = temperatures.max(), let low = temperatures.min() {
                    highs[source.name] = corrected(high, source.name)
                    lows[source.name] = corrected(low, source.name)
                    if index == 1 { tomorrow[source.name] = high }
                }
                let rain = source.precipChance.filter { range.contains($0.key) }.map(\.value)
                if rain.count >= 22, let chance = rain.max() { chances.append(chance) }
            }
            if let high = combine(highs, weights: weights), let low = combine(lows, weights: weights) {
                result.daily[index].high = units.temperature(celsius: max(high, low))
                result.daily[index].low = units.temperature(celsius: min(high, low))
            }
            result.daily[index].precipChance = chances.reduce(0, +) / Double(chances.count)
        }

        let totalWeight = weights.values.reduce(0, +)
        result.sources = sources.map { source in
            let score = scores[source.name]
            return SourceSummary(name: source.name,
                                 tomorrowHigh: tomorrow[source.name],
                                 share: totalWeight > 0 ? (weights[source.name] ?? 0) / totalWeight : 0,
                                 miss: score?.isTrained == true ? score?.miss : nil,
                                 checks: score?.count ?? 0)
        }
        return result
    }
}

extension Units {
    func celsius(_ value: Double) -> Double { self == .imperial ? (value - 32) * 5 / 9 : value }
    /// A temperature difference such as "1.8°", without the 32° offset.
    func difference(celsius: Double) -> String {
        String(format: "%.1f°", self == .imperial ? celsius * 9 / 5 : celsius)
    }
}

// MARK: - Loading

/// Every forecast in the app and widget goes through here.
enum WeatherLoader {
    /// All forecast sources blended. Any source other than the base can fail without breaking the forecast.
    static func blended(for location: WeatherLocation, units: Units, record: Bool = false) async throws -> Forecast {
        let latitude = location.latitude
        let longitude = location.longitude
        async let baseTask = OpenMeteoClient.forecast(latitude: latitude, longitude: longitude, units: units)
        async let nbm = try? OpenMeteoClient.model("ncep_nbm_conus", name: "National Blend of Models", latitude: latitude, longitude: longitude)
        async let european = try? OpenMeteoClient.model("ecmwf_ifs025", name: "European model", latitude: latitude, longitude: longitude)
        async let nws = try? NWSClient.shared.hourly(latitude: latitude, longitude: longitude)
        async let nearby = try? NWSClient.shared.nearestObservation(latitude: latitude, longitude: longitude)

        let base = try await baseTask
        let others = [await nws, await nbm, await european].compactMap { $0 }
        let isStation = location.stationID != nil
        if isStation && record { AccuracyLog.record([ForecastBlender.source(from: base)] + others) }

        // What the sensor has learned only applies at the sensor.
        var forecast = ForecastBlender.blend(base, others: others, scores: isStation ? SharedStore.sourceScores : [:])
        if let nearby = await nearby {
            forecast.nearby = nearby
            if !isStation { forecast = forecast.applying(nearby.reading, maxAge: 75 * 60, isSensor: false) }
        }
        return forecast
    }

    /// Blended forecast plus the sensor's latest reading (for the widget and background refresh).
    static func forecast(for location: WeatherLocation, units: Units) async throws -> Forecast {
        async let blend = blended(for: location, units: units)
        var reading: TempestReading?
        if let stationID = location.stationID, let token = TempestToken.load() {
            reading = try? await TempestClient.latest(stationID: stationID, token: token)
        }
        let forecast = try await blend
        guard let reading else { return forecast }
        return forecast.applying(reading)
    }
}
