import SwiftUI
import CoreLocation

struct RadarScreen: View {
    @Environment(WeatherStore.self) private var store
    @State private var opacity = 0.75
    @State private var satellite = false
    @State private var showAlerts = true
    @State private var showStorms = true
    @Environment(\.openURL) private var openURL
    @State private var recenter = 0
    @State private var selectedAlert: WeatherAlert?

    var body: some View {
        let radar = store.radar
        let location = store.selectedLocation
        let alerts = location.flatMap { store.alerts[$0.id] } ?? []

        ZStack {
            RadarMapView(frames: radar.frames,
                         frameIndex: radar.index,
                         opacity: opacity,
                         alerts: showAlerts ? alerts : [],
                         storms: showStorms ? radar.storms : [],
                         units: store.units,
                         center: location.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                         recenterToken: recenter,
                         satellite: satellite,
                         interactive: true,
                         span: 5)
                .ignoresSafeArea(edges: .top)

            VStack(spacing: 12) {
                topBar(location: location, alerts: alerts)
                if showStorms, let location { approachBanner(radar, location) }
                Spacer()
                controls(radar)
            }
            .padding(12)
        }
        .task(id: location?.id) {
            while !Task.isCancelled {
                await radar.load(at: location.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                try? await Task.sleep(for: .seconds(120))
            }
        }
        .task(id: radar.isPlaying) {
            if radar.isPlaying { await radar.play() }
        }
        .onDisappear { radar.isPlaying = false }
        .sheet(item: $selectedAlert) { AlertDetailView(alert: $0) }
    }

    // MARK: Top bar

    private func topBar(location: WeatherLocation?, alerts: [WeatherAlert]) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                if let location {
                    Label(location.name, systemImage: location.isCurrent ? "location.fill" : "mappin")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                if !alerts.isEmpty {
                    Menu {
                        ForEach(alerts) { alert in
                            Button { selectedAlert = alert } label: { Label(alert.event, systemImage: alert.symbol) }
                        }
                    } label: {
                        Label("\(alerts.count) active alert\(alerts.count == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(alerts[0].color.opacity(0.85), in: Capsule())
                    }
                }
            }
            Spacer()
            VStack(spacing: 10) {
                circleButton(satellite ? "map.fill" : "globe.americas.fill") { satellite.toggle() }
                circleButton(showAlerts ? "exclamationmark.triangle.fill" : "exclamationmark.triangle") { showAlerts.toggle() }
                circleButton(showStorms ? "bolt.fill" : "bolt.slash.fill") { showStorms.toggle() }
                circleButton("location.fill") { recenter += 1 }
            }
        }
        .foregroundStyle(.white)
    }

    /// The storm expected to pass closest to the chosen place, if any.
    @ViewBuilder private func approachBanner(_ radar: RadarModel, _ location: WeatherLocation) -> some View {
        let place = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
        let next = radar.storms
            .compactMap { storm in storm.approach(to: place).map { (storm: storm, approach: $0) } }
            .min { $0.approach.time < $1.approach.time }
        if let next {
            VStack(alignment: .leading, spacing: 2) {
                Label("\(next.storm.title) may pass near \(location.name) around \(next.approach.time.formatted(date: .omitted, time: .shortened))",
                      systemImage: next.storm.symbol)
                    .font(.subheadline.weight(.semibold))
                Text("\(next.storm.detail(store.units)). This is an estimate. Follow official warnings.")
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .foregroundStyle(.white)
            .background(Color(red: 0.62, green: 0.25, blue: 0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func circleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
    }

    // MARK: Playback controls

    private func controls(_ radar: RadarModel) -> some View {
        VStack(spacing: 10) {
            if let error = radar.error {
                Text(error).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                Picker("Radar type", selection: Binding(get: { radar.mode }, set: { new in Task { await radar.setMode(new) } })) {
                    ForEach(RadarMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if radar.mode != .national, radar.sites.count > 1 {
                    Menu {
                        ForEach(radar.sites) { site in
                            Button("\(site.name) (\(store.units.distance(kilometers: site.distance)))") { Task { await radar.setSite(site) } }
                        }
                    } label: {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                    }
                    .accessibilityLabel("Choose radar site")
                }
            }
            HStack(spacing: 12) {
                Button { radar.togglePlay() } label: {
                    Image(systemName: radar.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 46, height: 46)
                        .background(.white.opacity(0.18), in: Circle())
                }
                .disabled(radar.frames.count < 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(radar.currentFrame.map { $0.time.formatted(date: .omitted, time: .shortened) } ?? "--")
                        .font(.headline.monospacedDigit())
                    Text(relativeLabel(radar))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if radar.isLive || radar.currentFrame?.isForecast == true {
                    Text(radar.isLive ? (isCurrent(radar) ? "LIVE" : "LATEST") : "FORECAST")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(radar.isLive ? (isCurrent(radar) ? Color.red : Color.gray) : Color.purple, in: Capsule())
                }
            }

            if radar.frames.count > 1 {
                Slider(value: Binding(get: { Double(radar.index) },
                                      set: { radar.isPlaying = false; radar.index = Int($0.rounded()) }),
                       in: 0...Double(radar.frames.count - 1),
                       step: 1)
                    .tint(.cyan)
            }

            if radar.mode == .wind && !radar.isBackup { WindLegend() } else { RadarLegend() }

            HStack(spacing: 8) {
                Image(systemName: "circle.lefthalf.filled")
                Slider(value: $opacity, in: 0.2...1)
                Text("\(Int(opacity * 100))%").monospacedDigit().frame(width: 40, alignment: .trailing)
            }
            .font(.caption)

            HStack {
                Text(credit(radar)).foregroundStyle(.secondary)
                Spacer()
                Button("WeatherWise") {
                    if let url = URL(string: "https://www.weatherwise.app") { openURL(url) }
                }
            }
            .font(.caption2)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Radars scan every 4–10 minutes, so anything older than 15 isn't live.
    private func isCurrent(_ radar: RadarModel) -> Bool {
        guard let frame = radar.currentFrame else { return false }
        return Date().timeIntervalSince(frame.time) < 15 * 60
    }

    private func credit(_ radar: RadarModel) -> String {
        if radar.isBackup { return "Radar: RainViewer" }
        if radar.mode != .national, let site = radar.site { return "NWS \(site.name) (\(site.id))" }
        return "NWS radar · Forecast: NOAA HRRR"
    }

    private func relativeLabel(_ radar: RadarModel) -> String {
        guard let frame = radar.currentFrame else { return "Loading radar…" }
        if frame.isForecast {
            let ahead = max(1, Int((frame.time.timeIntervalSinceNow / 60).rounded()))
            return ahead < 60 ? "In \(ahead) min" : "In \(ahead / 60) hr \(ahead % 60) min"
        }
        let minutes = Int(Date().timeIntervalSince(frame.time) / 60)
        if radar.isLive { return minutes <= 1 ? "Just now" : "Latest · \(minutes) min ago" }
        return "\(minutes) min ago"
    }
}
