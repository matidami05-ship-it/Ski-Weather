import SwiftUI
import Charts

// MARK: - Hourly

struct HourlyCard: View {
    let forecast: Forecast
    @State private var mode: Mode = .temperature

    enum Mode: String, CaseIterable { case temperature = "Temperature", precip = "Precipitation" }

    private var hours: [HourlyPoint] { forecast.upcomingHours(24) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "Hourly forecast", systemImage: "clock")
            Text(summary).font(.subheadline.weight(.medium))
            Divider().overlay(.white.opacity(0.2))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(Array(hours.enumerated()), id: \.element.id) { i, hour in
                        VStack(spacing: 8) {
                            Text(i == 0 ? "Now" : forecast.format(hour.time, "j"))
                                .font(.caption.weight(.semibold))
                            WeatherIcon(code: hour.weatherCode, isDay: hour.isDay)
                                .font(.title3)
                                .frame(height: 26)
                            Text(hour.precipChance >= 20 ? "\(Int(hour.precipChance))%" : " ")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.cyan)
                            Text(degrees(i == 0 ? forecast.current.temperature : hour.temperature))
                                .font(.callout.weight(.semibold))
                        }
                    }
                }
            }

            Picker("Chart", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)

            chart.frame(height: 130)
        }
        .card()
    }

    private var summary: String {
        let rest = hours.dropFirst()
        let wetNow = (hours.first?.precipChance ?? 0) >= 50
        if wetNow {
            if let dry = rest.first(where: { $0.precipChance < 30 }) {
                return "Precipitation likely until around \(forecast.format(dry.time, "j"))."
            }
            return "Precipitation likely for the next 24 hours."
        }
        if let wet = rest.first(where: { $0.precipChance >= 50 }) {
            return "\(WeatherCode.precipNoun(wet.weatherCode)) likely around \(forecast.format(wet.time, "j"))."
        }
        return "No precipitation expected in the next 24 hours."
    }

    private var hourAxis: some AxisContent {
        AxisMarks(values: .stride(by: .hour, count: 6)) { value in
            AxisGridLine().foregroundStyle(.white.opacity(0.1))
            AxisValueLabel {
                // Hours at the forecast's location, not the phone's.
                if let date = value.as(Date.self) { Text(forecast.format(date, "j")) }
            }
        }
    }

    @ViewBuilder private var chart: some View {
        let temps = hours.map(\.temperature)
        let low = (temps.min() ?? 0) - 3
        let high = (temps.max() ?? 1) + 3
        switch mode {
        case .temperature:
            Chart(hours) { hour in
                AreaMark(x: .value("Hour", hour.time),
                         yStart: .value("Base", low),
                         yEnd: .value("Temperature", hour.temperature))
                    .foregroundStyle(LinearGradient(colors: [.orange.opacity(0.45), .orange.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("Hour", hour.time), y: .value("Temperature", hour.temperature))
                    .foregroundStyle(.orange)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .interpolationMethod(.catmullRom)
            }
            .chartYScale(domain: low...high)
            .chartXAxis { hourAxis }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.1))
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(degrees(v)) }
                    }
                }
            }
        case .precip:
            Chart(hours) { hour in
                BarMark(x: .value("Hour", hour.time, unit: .hour), y: .value("Chance", hour.precipChance))
                    .foregroundStyle(.cyan.gradient)
                    .cornerRadius(3)
            }
            .chartYScale(domain: 0...100)
            .chartXAxis { hourAxis }
            .chartYAxis {
                AxisMarks(position: .leading, values: [0.0, 50.0, 100.0]) { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.1))
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text("\(Int(v))%") }
                    }
                }
            }
        }
    }
}

// MARK: - 10-day

struct DailyCard: View {
    let forecast: Forecast
    @State private var expanded: Date?

    var body: some View {
        let days = forecast.daily
        let minAll = days.map(\.low).min() ?? 0
        let maxAll = days.map(\.high).max() ?? 1
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "\(days.count)-day forecast", systemImage: "calendar")
            ForEach(Array(days.enumerated()), id: \.element.id) { i, day in
                VStack(spacing: 0) {
                    Divider().overlay(.white.opacity(0.15))
                    Button {
                        withAnimation(.snappy) { expanded = expanded == day.date ? nil : day.date }
                    } label: {
                        HStack(spacing: 10) {
                            Text(i == 0 ? "Today" : forecast.format(day.date, "EEE"))
                                .font(.body.weight(.semibold))
                                .frame(width: 56, alignment: .leading)
                            VStack(spacing: 0) {
                                WeatherIcon(code: day.weatherCode, isDay: true).font(.title3)
                                if day.precipChance >= 20 {
                                    Text("\(Int(day.precipChance))%").font(.caption2.bold()).foregroundStyle(.cyan)
                                }
                            }
                            .frame(width: 38)
                            Text(degrees(day.low))
                                .foregroundStyle(.white.opacity(0.6))
                                .frame(width: 40, alignment: .trailing)
                            TemperatureRangeBar(low: day.low, high: day.high, minAll: minAll, maxAll: maxAll,
                                                current: i == 0 ? forecast.current.temperature : nil,
                                                fahrenheit: forecast.units == .imperial)
                            Text(degrees(day.high)).frame(width: 40, alignment: .trailing)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if expanded == day.date {
                        DayDetail(day: day, forecast: forecast)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
        .card()
    }
}

private struct DayDetail: View {
    let day: DailyPoint
    let forecast: Forecast

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(WeatherCode.description(day.weatherCode)).font(.subheadline.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Label(forecast.units.precipitation(day.precipSum), systemImage: "drop.fill")
                    Label("\(Int(day.windMax.rounded())) \(forecast.units.windLabel)", systemImage: "wind")
                    Label("UV \(Int(day.uvMax.rounded()))", systemImage: "sun.max")
                }
                GridRow {
                    if let sunrise = day.sunrise { Label(forecast.format(sunrise, "j:mm"), systemImage: "sunrise.fill") }
                    if let sunset = day.sunset { Label(forecast.format(sunset, "j:mm"), systemImage: "sunset.fill") }
                }
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.8))
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Details

struct DetailsGrid: View {
    let forecast: Forecast

    var body: some View {
        let c = forecast.current
        let u = forecast.units
        let today = forecast.today
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            DetailTile(title: "Wind", icon: "wind",
                       value: "\(Int(c.windSpeed.rounded())) \(u.windLabel)",
                       caption: "From \(compassDirection(c.windDirection)) · Gusts \(Int(c.windGusts.rounded()))",
                       arrow: c.windDirection + 180)
            DetailTile(title: "Feels like", icon: "thermometer.medium",
                       value: degrees(c.feelsLike),
                       caption: feelsLikeNote(c))
            DetailTile(title: "Humidity", icon: "humidity",
                       value: "\(Int(c.humidity.rounded()))%",
                       caption: "Dew point is \(degrees(c.dewPoint)) right now.")
            DetailTile(title: "UV index", icon: "sun.max.fill",
                       value: "\(Int(c.uvIndex.rounded()))",
                       caption: "\(uvLevel(c.uvIndex)) · Max today \(Int((today?.uvMax ?? 0).rounded()))")
            DetailTile(title: "Precipitation", icon: "drop.fill",
                       value: u.precipitation(today?.precipSum ?? 0),
                       caption: "Expected today · \(Int(today?.precipChance ?? 0))% chance")
            DetailTile(title: "Visibility", icon: "eye.fill",
                       value: u.visibility(c.visibility),
                       caption: "Cloud cover \(Int(c.cloudCover.rounded()))%")
            DetailTile(title: "Pressure", icon: "gauge.with.dots.needle.50percent",
                       value: u.pressure(c.pressure),
                       caption: "Sea-level pressure")
            DetailTile(title: "Sunrise", icon: "sunrise.fill",
                       value: today?.sunrise.map { forecast.format($0, "j:mm") } ?? "—",
                       caption: "Sunset \(today?.sunset.map { forecast.format($0, "j:mm") } ?? "—")")
        }
    }

    private func uvLevel(_ uv: Double) -> String {
        switch uv {
        case ..<3: return "Low"
        case ..<6: return "Moderate"
        case ..<8: return "High"
        case ..<11: return "Very high"
        default: return "Extreme"
        }
    }

    private func feelsLikeNote(_ c: CurrentConditions) -> String {
        let diff = c.feelsLike - c.temperature
        if abs(diff) < 2 { return "Similar to the actual temperature." }
        if diff < 0 { return c.windSpeed > 5 ? "Wind is making it feel colder." : "Feels colder than it is." }
        return c.humidity > 60 ? "Humidity is making it feel warmer." : "Feels warmer than it is."
    }
}

struct DetailTile: View {
    let title: String
    let icon: String
    let value: String
    let caption: String
    var arrow: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: title, systemImage: icon)
            HStack {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if let arrow {
                    Image(systemName: "location.north.fill")
                        .rotationEffect(.degrees(arrow))
                        .font(.title3)
                }
            }
            Text(caption)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(2, reservesSpace: true)
        }
        .card()
    }
}
