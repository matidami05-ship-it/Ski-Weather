import WidgetKit
import SwiftUI
import CoreLocation

struct WeatherEntry: TimelineEntry {
    let date: Date
    let location: WeatherLocation?
    let forecast: Forecast?

    static var placeholder: WeatherEntry {
        WeatherEntry(date: Date(), location: WeatherLocation(name: "Chicago", latitude: 41.88, longitude: -87.63), forecast: .sample)
    }
}

struct WeatherProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeatherEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WeatherEntry) -> Void) {
        if context.isPreview && SharedStore.widgetForecast == nil {
            completion(.placeholder)
            return
        }
        completion(WeatherEntry(date: Date(), location: SharedStore.widgetLocation, forecast: SharedStore.widgetForecast))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeatherEntry>) -> Void) {
        Task {
            var location = SharedStore.widgetLocation
            if location == nil, let fix = CLLocationManager().location {
                location = WeatherLocation(name: "My Location", latitude: fix.coordinate.latitude,
                                           longitude: fix.coordinate.longitude, isCurrent: true)
            }
            var forecast = SharedStore.widgetForecast
            if let location,
               let fresh = try? await WeatherLoader.forecast(for: location, units: SharedStore.units) {
                forecast = fresh
                SharedStore.widgetForecast = fresh
            }

            let now = Date()
            var entries = [WeatherEntry(date: now, location: location, forecast: forecast)]
            if let forecast {
                // One entry per upcoming hour so the temperature keeps moving between refreshes.
                for hour in forecast.hourly where hour.time > now && hour.time < now.addingTimeInterval(5 * 3600) {
                    entries.append(WeatherEntry(date: hour.time, location: location, forecast: forecast))
                }
            }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
        }
    }
}

struct WeatherWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WeatherEntry

    var body: some View {
        content
            .containerBackground(for: .widget) {
                if let forecast = entry.forecast {
                    let now = forecast.conditions(at: entry.date)
                    LinearGradient(colors: WeatherCode.gradient(now.code, isDay: now.isDay), startPoint: .top, endPoint: .bottom)
                } else {
                    LinearGradient(colors: WeatherCode.gradient(0, isDay: true), startPoint: .top, endPoint: .bottom)
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let forecast = entry.forecast {
            let now = forecast.conditions(at: entry.date)
            let symbol = WeatherCode.symbol(now.code, isDay: now.isDay)
            let name = entry.location?.name ?? "Weather"
            switch family {
            case .accessoryInline:
                Label("\(degrees(now.temperature)) \(WeatherCode.description(now.code))", systemImage: symbol)
            case .accessoryCircular:
                VStack(spacing: 0) {
                    Image(systemName: symbol).font(.title3)
                    Text(degrees(now.temperature)).font(.headline)
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Image(systemName: symbol)
                        Text("\(degrees(now.temperature)) \(name)").font(.headline).lineLimit(1)
                    }
                    Text(WeatherCode.description(now.code)).lineLimit(1)
                    if let today = forecast.today {
                        Text("H:\(degrees(today.high)) L:\(degrees(today.low))")
                    }
                }
            case .systemMedium:
                HStack(alignment: .top) {
                    summary(forecast, now: now, symbol: symbol, name: name)
                    Spacer(minLength: 8)
                    HStack(spacing: 10) {
                        ForEach(forecast.hourly.filter { $0.time > entry.date }.prefix(5)) { hour in
                            VStack(spacing: 6) {
                                Text(forecast.format(hour.time, "j")).font(.caption2.weight(.semibold))
                                Image(systemName: WeatherCode.symbol(hour.weatherCode, isDay: hour.isDay))
                                    .symbolRenderingMode(.multicolor)
                                    .frame(height: 20)
                                Text(degrees(hour.temperature)).font(.caption.weight(.semibold))
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .foregroundStyle(.white)
            default:
                summary(forecast, now: now, symbol: symbol, name: name)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .foregroundStyle(.white)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor).font(.title)
                Text("Open Ski Weather to set your location").font(.caption).multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
        }
    }

    private func summary(_ forecast: Forecast, now: (temperature: Double, code: Int, isDay: Bool), symbol: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                if entry.location?.isCurrent == true { Image(systemName: "location.fill").font(.caption2) }
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            Text(degrees(now.temperature)).font(.system(size: 40, weight: .light))
            Spacer(minLength: 0)
            Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.title3)
            Text(WeatherCode.description(now.code)).font(.caption.weight(.semibold)).lineLimit(1)
            if let today = forecast.today {
                Text("H:\(degrees(today.high)) L:\(degrees(today.low))").font(.caption)
            }
        }
    }
}

struct SkiWeatherWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SkiWeatherWidget", provider: WeatherProvider()) { entry in
            WeatherWidgetView(entry: entry)
        }
        .configurationDisplayName("Ski Weather")
        .description("Current conditions and the next few hours.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct SkiWeatherWidgetBundle: WidgetBundle {
    var body: some Widget {
        SkiWeatherWidget()
    }
}
