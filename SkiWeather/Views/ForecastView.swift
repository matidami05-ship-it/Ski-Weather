import SwiftUI
import CoreLocation

struct ForecastPager: View {
    @Environment(WeatherStore.self) private var store
    var openRadar: () -> Void
    var openLocations: () -> Void

    var body: some View {
        @Bindable var store = store
        let forecast = store.forecast(for: store.selectedLocation)
        ZStack {
            WeatherBackground(code: forecast?.current.weatherCode ?? 0, isDay: forecast?.current.isDay ?? true)
                .animation(.easeInOut(duration: 0.6), value: forecast?.current.weatherCode)

            if store.allLocations.isEmpty {
                EmptyLocationsView(openLocations: openLocations)
            } else {
                TabView(selection: $store.selectedID) {
                    ForEach(store.allLocations) { location in
                        LocationForecastView(location: location, openRadar: openRadar)
                            .tag(Optional(location.id))
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: store.allLocations.count > 1 ? .always : .never))
            }
        }
    }
}

struct EmptyLocationsView: View {
    @Environment(WeatherStore.self) private var store
    var openLocations: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor).font(.system(size: 64))
            Text("Ski Weather").font(.largeTitle.bold())
            Text("Allow location access or add a city to see the forecast and radar.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button {
                Task {
                    await store.updateCurrentLocation()
                    await store.refreshAll()
                }
            } label: {
                Label("Use my location", systemImage: "location.fill").frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            Button("Search for a city", action: openLocations).buttonStyle(.bordered)
        }
        .padding(32)
    }
}

struct LocationForecastView: View {
    @Environment(WeatherStore.self) private var store
    let location: WeatherLocation
    var openRadar: () -> Void
    @State private var selectedAlert: WeatherAlert?

    var body: some View {
        ScrollView {
            if let forecast = store.forecast(for: location) {
                let alerts = store.alerts[location.id] ?? []
                VStack(spacing: 14) {
                    CurrentHeader(location: location, forecast: forecast)
                    ForEach(alerts) { alert in
                        Button { selectedAlert = alert } label: { AlertBanner(alert: alert, forecast: forecast) }
                            .buttonStyle(.plain)
                    }
                    if location.stationID != nil { TempestCard() }
                    HourlyCard(forecast: forecast)
                    Button(action: openRadar) { RadarPreviewCard(location: location, alerts: alerts) }
                        .buttonStyle(.plain)
                    DailyCard(forecast: forecast)
                    SourcesCard(forecast: forecast)
                    DetailsGrid(forecast: forecast)
                    Text("Updated \(forecast.fetchedAt.formatted(date: .omitted, time: .shortened)) · Forecast: NWS, NOAA, ECMWF, Open-Meteo · Alerts: NWS · Radar: NWS via Iowa State")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 48)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            } else if let error = store.errors[location.id] {
                ContentUnavailableView {
                    Label("Couldn't load weather", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again") { Task { await store.refresh(location) } }
                }
                .padding(.top, 120)
            } else {
                ProgressView().controlSize(.large).padding(.top, 220)
            }
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(.white)
        .refreshable { await store.pullToRefresh(location) }
        .sheet(item: $selectedAlert) { AlertDetailView(alert: $0) }
    }
}

struct CurrentHeader: View {
    let location: WeatherLocation
    let forecast: Forecast

    var body: some View {
        let current = forecast.current
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if location.isCurrent { Image(systemName: "location.fill").font(.caption) }
                if location.stationID != nil { Image(systemName: "house.fill").font(.caption) }
                Text(location.name).font(.title2.weight(.semibold)).lineLimit(1)
            }
            Text(degrees(current.temperature))
                .font(.system(size: 96, weight: .thin))
                .contentTransition(.numericText())
            HStack(spacing: 8) {
                WeatherIcon(code: current.weatherCode, isDay: current.isDay)
                Text(WeatherCode.description(current.weatherCode))
            }
            .font(.title3.weight(.medium))
            if let measured = forecast.stationTime, Date().timeIntervalSince(measured) < TempestReading.maxAge {
                Label("Measured by your Tempest", systemImage: "sensor.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            if let today = forecast.today {
                Text("H:\(degrees(today.high))  L:\(degrees(today.low))  ·  Feels like \(degrees(current.feelsLike))")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(.top, 36)
        .padding(.bottom, 12)
    }
}

struct AlertBanner: View {
    let alert: WeatherAlert
    let forecast: Forecast

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: alert.symbol)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(alert.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.event).font(.headline)
                if let ends = alert.ends {
                    Text("Until \(forecast.format(ends, "EEE j:mm"))").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                } else {
                    Text(alert.sender ?? "National Weather Service").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                }
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.5))
        }
        .card()
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(alert.color.opacity(0.9), lineWidth: 1.5))
    }
}

struct AlertDetailView: View {
    let alert: WeatherAlert
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: alert.symbol)
                            .font(.title)
                            .foregroundStyle(.white)
                            .frame(width: 54, height: 54)
                            .background(alert.color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading) {
                            Text(alert.event).font(.title2.bold())
                            Text("\(alert.severity.rawValue) · \(alert.urgency ?? "")").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if let headline = alert.headline { Text(headline).font(.headline) }
                    VStack(alignment: .leading, spacing: 6) {
                        if let start = alert.effective {
                            Label("From \(start.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock")
                        }
                        if let ends = alert.ends {
                            Label("Until \(ends.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock.badge.checkmark")
                        }
                        Label(alert.areaDesc, systemImage: "map")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                    if !alert.details.isEmpty {
                        section("Details", alert.details)
                    }
                    if let instruction = alert.instruction, !instruction.isEmpty {
                        section("What to do", instruction)
                    }
                    if let sender = alert.sender {
                        Text("Issued by \(sender)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("Weather Alert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text.replacingOccurrences(of: "\n\n", with: "\u{2029}").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\u{2029}", with: "\n\n"))
                .font(.body)
        }
    }
}

struct RadarPreviewCard: View {
    @Environment(WeatherStore.self) private var store
    let location: WeatherLocation
    let alerts: [WeatherAlert]

    var body: some View {
        let radar = store.radar
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                CardHeader(title: "Radar", systemImage: "dot.radiowaves.left.and.right")
                Spacer()
                Text("Open").font(.caption.weight(.semibold))
                Image(systemName: "chevron.right").font(.caption)
            }
            .foregroundStyle(.white.opacity(0.7))
            RadarMapView(frames: radar.previewFrame.map { [$0] } ?? [],
                         frameIndex: 0,
                         opacity: 0.8,
                         alerts: alerts,
                         center: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
                         interactive: false,
                         span: 3)
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .allowsHitTesting(false)
        }
        .card()
        .contentShape(Rectangle())
        .task { await radar.loadPreview() }
    }
}
