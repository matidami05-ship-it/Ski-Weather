import SwiftUI
import Charts

/// Live dashboard for the user's own Tempest sensor.
struct TempestCard: View {
    @Environment(WeatherStore.self) private var store

    var body: some View {
        let live = store.live
        let units = store.units
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                CardHeader(title: "My Tempest", systemImage: "sensor.fill")
                Spacer()
                LinkBadge(link: live.link)
            }
            if let reading = live.reading {
                if !reading.isFresh {
                    Label("Your sensor hasn't reported since \(reading.time.formatted(date: .abbreviated, time: .shortened)). Showing the forecast's current conditions instead.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.yellow)
                }
                HStack(spacing: 18) {
                    WindDial(speed: units.wind(metersPerSecond: live.wind?.speed ?? reading.windAverage ?? 0),
                             direction: live.wind?.direction ?? reading.windDirection ?? 0,
                             unit: units.windLabel)
                        .frame(width: 132, height: 132)
                    VStack(alignment: .leading, spacing: 10) {
                        stat("Average", windText(reading.windAverage, units))
                        stat("Gust", windText(reading.windGust, units))
                        stat("Lull", windText(reading.windLull, units))
                    }
                    Spacer(minLength: 0)
                }
                Divider().overlay(.white.opacity(0.2))
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading, spacing: 12) {
                    stat("Rain today", reading.rainToday.map { units.precipitation(units.rain(millimeters: $0)) } ?? "—")
                    stat("Rain rate", rainRate(reading, units))
                    stat("Sunlight", reading.solarRadiation.map { "\(Int($0.rounded())) W/m²" } ?? "—")
                    stat("Dew point", reading.dewPoint.map { degrees(units.temperature(celsius: $0)) } ?? "—")
                }
                if let started = live.rainStarted, Date().timeIntervalSince(started) < 3600 {
                    Label("Rain started at \(started.formatted(date: .omitted, time: .shortened))", systemImage: "cloud.rain.fill")
                        .font(.subheadline.weight(.semibold))
                }
                LightningRow(reading: reading, units: units)
                if live.history.count > 1 {
                    Divider().overlay(.white.opacity(0.2))
                    TempestHistoryChart(points: live.history, units: units)
                }
                HStack(spacing: 4) {
                    Text("Updated \(reading.time, style: .relative) ago")
                    Spacer()
                    if let volts = reading.battery {
                        Image(systemName: volts >= 2.41 ? "battery.100" : "battery.25")
                        Text(String(format: "%.2f V", volts))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
            } else if let error = store.tempestError {
                Label(error, systemImage: "wifi.exclamationmark").font(.subheadline)
                Button("Try again") { Task { await store.refreshTempest() } }.buttonStyle(.bordered)
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Connecting to your sensor…").font(.subheadline)
                }
                .padding(.vertical, 8)
            }
        }
        .card()
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.65))
            Text(value).font(.headline.monospacedDigit())
        }
    }

    private func windText(_ value: Double?, _ units: Units) -> String {
        value.map { String(format: "%.1f %@", units.wind(metersPerSecond: $0), units.windLabel) } ?? "—"
    }

    private func rainRate(_ reading: TempestReading, _ units: Units) -> String {
        guard let rate = reading.rainRate else { return "—" }
        return rate > 0 ? units.precipitation(units.rain(millimeters: rate)) + "/hr" : "None"
    }
}

private struct LinkBadge: View {
    let link: TempestLive.Link

    var body: some View {
        switch link {
        case .live:
            Text("LIVE")
                .font(.caption2.weight(.heavy))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.green.opacity(0.85), in: Capsule())
        case .connecting:
            Text("Connecting…").font(.caption2).foregroundStyle(.white.opacity(0.6))
        case .retrying:
            Text("Reconnecting…").font(.caption2).foregroundStyle(.yellow)
        case .off:
            EmptyView()
        }
    }
}

private struct LightningRow: View {
    let reading: TempestReading
    let units: Units

    private var recent: Bool {
        guard let strike = reading.lastStrike else { return false }
        return Date().timeIntervalSince(strike) < 3 * 3600
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: recent ? "bolt.fill" : "bolt.slash.fill")
                .foregroundStyle(recent ? Color.yellow : Color.white.opacity(0.5))
                .font(.title3)
                .frame(width: 26)
            if recent, let strike = reading.lastStrike {
                VStack(alignment: .leading, spacing: 1) {
                    Text(reading.lastStrikeDistance.map { "Lightning about \(units.distance(kilometers: $0)) away" } ?? "Lightning detected")
                        .font(.subheadline.weight(.semibold))
                    Text("\(strike, style: .relative) ago · \(max(reading.strikesLast3Hours ?? 1, 1)) in 3 hours")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else {
                Text("No lightning in the last 3 hours").font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

/// Compass with a pointer on the side the wind comes from.
struct WindDial: View {
    let speed: Double
    let direction: Double
    let unit: String
    @State private var angle: Double = 0

    var body: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(0.15), lineWidth: 10)
            ForEach(Array(["N", "E", "S", "W"].enumerated()), id: \.offset) { index, point in
                Text(point)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .rotationEffect(.degrees(Double(index) * -90))
                    .offset(y: -46)
                    .rotationEffect(.degrees(Double(index) * 90))
            }
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 18))
                .foregroundStyle(.cyan)
                .offset(y: -60)
                .rotationEffect(.degrees(angle))
            VStack(spacing: 0) {
                Text(String(format: "%.1f", speed))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                Text("\(unit) \(compassDirection(direction))").font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
        }
        .animation(.easeOut(duration: 0.6), value: speed)
        .onAppear { angle = direction }
        .onChange(of: direction) { _, new in
            // Turn the short way round (350° → 10° is 20°, not 340°).
            var change = (new - angle).truncatingRemainder(dividingBy: 360)
            if change > 180 { change -= 360 }
            if change < -180 { change += 360 }
            withAnimation(.easeOut(duration: 0.8)) { angle += change }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wind \(Int(speed.rounded())) \(unit) from \(compassDirection(direction))")
    }
}

/// The sensor's last 24 hours.
struct TempestHistoryChart: View {
    enum Metric: String, CaseIterable { case temperature = "Temp", wind = "Wind", pressure = "Pressure", rain = "Rain" }

    private struct Sample: Identifiable {
        let time: Date
        let value: Double
        var id: Date { time }
    }

    let points: [TempestPoint]
    let units: Units
    @State private var metric = Metric.temperature

    private var samples: [Sample] {
        switch metric {
        case .temperature:
            return points.compactMap { p in p.temperature.map { Sample(time: p.time, value: units.temperature(celsius: $0)) } }
        case .wind:
            return points.compactMap { p in p.gust.map { Sample(time: p.time, value: units.wind(metersPerSecond: $0)) } }
        case .pressure:
            return points.compactMap { p in p.pressure.map { Sample(time: p.time, value: units.pressureValue($0)) } }
        case .rain:
            let hours = Dictionary(grouping: points) { Int($0.time.timeIntervalSince1970) / 3600 }
            return hours.keys.sorted().map { hour in
                let total = (hours[hour] ?? []).reduce(0.0) { $0 + $1.rain }
                return Sample(time: Date(timeIntervalSince1970: Double(hour) * 3600), value: units.rain(millimeters: total))
            }
        }
    }

    var body: some View {
        let data = samples
        VStack(alignment: .leading, spacing: 10) {
            Picker("History", selection: $metric) {
                ForEach(Metric.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Text(summary(data)).font(.caption).foregroundStyle(.white.opacity(0.75))
            chart(data).frame(height: 130)
        }
    }

    @ViewBuilder private func chart(_ data: [Sample]) -> some View {
        if metric == .rain {
            Chart(data) { sample in
                BarMark(x: .value("Hour", sample.time, unit: .hour), y: .value("Rain", sample.value))
                    .foregroundStyle(.cyan)
            }
            .chartXAxis { hourAxis }
        } else {
            let range = domain(data)
            Chart(data) { sample in
                LineMark(x: .value("Time", sample.time), y: .value(metric.rawValue, sample.value))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartYScale(domain: range)
            .chartXAxis { hourAxis }
        }
    }

    private var hourAxis: some AxisContent {
        AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
            AxisGridLine().foregroundStyle(.white.opacity(0.1))
            AxisValueLabel(format: .dateTime.hour())
        }
    }

    private var color: Color {
        switch metric {
        case .temperature: return .orange
        case .wind: return .mint
        case .pressure: return .purple
        case .rain: return .cyan
        }
    }

    private func domain(_ data: [Sample]) -> ClosedRange<Double> {
        let values = data.map(\.value)
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad: Double = metric == .pressure ? units.pressureValue(1.5) : 2
        return (metric == .wind ? 0 : low - pad)...(high + pad)
    }

    private func summary(_ data: [Sample]) -> String {
        let values = data.map(\.value)
        guard let low = values.min(), let high = values.max(), let first = values.first, let last = values.last else {
            return "No readings for the last 24 hours."
        }
        switch metric {
        case .temperature:
            return "Last 24 hours: low \(degrees(low)), high \(degrees(high))"
        case .wind:
            return "Gusts, last 24 hours: strongest \(Int(high.rounded())) \(units.windLabel)"
        case .pressure:
            let steady = abs(last - first) < units.pressureValue(1)
            return "At your sensor, last 24 hours: " + (steady ? "steady" : (last > first ? "rising" : "falling"))
        case .rain:
            return "Last 24 hours: \(units.precipitation(values.reduce(0, +)))"
        }
    }
}
