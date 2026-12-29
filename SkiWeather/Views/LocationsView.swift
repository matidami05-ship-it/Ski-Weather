import SwiftUI
import UIKit

struct LocationsView: View {
    @Environment(WeatherStore.self) private var store
    @Environment(\.openURL) private var openURL
    var onSelect: () -> Void

    @State private var query = ""
    @State private var results: [GeoPlace] = []
    @State private var searching = false
    @State private var showTempest = false
    @State private var hadTempest = false

    var body: some View {
        NavigationStack {
            List {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section("Results") {
                        if searching && results.isEmpty { ProgressView() }
                        if !searching && results.isEmpty { Text("No matches").foregroundStyle(.secondary) }
                        ForEach(results) { place in
                            Button {
                                store.add(WeatherLocation(name: place.name, region: place.subtitle,
                                                          latitude: place.latitude, longitude: place.longitude))
                                query = ""
                                onSelect()
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(place.name).font(.headline)
                                    Text(place.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                } else {
                    Section("My Tempest") {
                        if let station = store.stationLocation { row(station) }
                        Button {
                            hadTempest = store.tempestStation != nil
                            showTempest = true
                        } label: {
                            Label(store.tempestStation == nil ? "Connect my Tempest" : "Tempest settings", systemImage: "sensor.fill")
                        }
                    }

                    Section("My location") {
                        if let current = store.currentLocation {
                            row(current)
                        } else {
                            Button {
                                Task {
                                    await store.updateCurrentLocation()
                                    if let current = store.currentLocation { await store.refresh(current) }
                                }
                            } label: {
                                Label("Use current location", systemImage: "location")
                            }
                            if store.locationUnavailable {
                                Button("Location is off — open Settings") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                                }
                                .font(.footnote)
                            }
                        }
                    }

                    Section("Saved") {
                        if store.savedLocations.isEmpty {
                            Text("Search for a city to add it.").foregroundStyle(.secondary)
                        }
                        ForEach(store.savedLocations) { row($0) }
                            .onDelete { store.removeSaved(at: $0) }
                            .onMove { store.moveSaved(from: $0, to: $1) }
                    }

                    Section {
                        Picker("Units", selection: Binding(get: { store.units }, set: { store.setUnits($0) })) {
                            ForEach(Units.allCases) { Text($0.title).tag($0) }
                        }
                        Button("Notification settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    } header: {
                        Text("Settings")
                    } footer: {
                        Text("Severe weather alerts come from the National Weather Service and cover US locations. Ski Weather checks for new alerts in the background, but iOS decides how often that runs.")
                    }

                    Section("Data sources") {
                        Text("Forecast: National Weather Service, NOAA, ECMWF and Open-Meteo\nAlerts: National Weather Service\nRadar: NWS via Iowa State University (RainViewer as backup)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Locations")
            .searchable(text: $query, prompt: "Search for a city")
            .task(id: query) { await search() }
            .toolbar { EditButton() }
            .sheet(isPresented: $showTempest, onDismiss: showStation) { TempestSetupView() }
        }
    }

    /// After connecting, jump straight to the station's page.
    private func showStation() {
        if !hadTempest && store.tempestStation != nil { onSelect() }
    }

    private func row(_ location: WeatherLocation) -> some View {
        Button {
            store.select(location)
            onSelect()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        if location.isCurrent { Image(systemName: "location.fill").font(.caption) }
                        Text(location.name).font(.headline)
                    }
                    if let region = location.region, !region.isEmpty {
                        Text(region).font(.caption).foregroundStyle(.secondary)
                    }
                    if let count = store.alerts[location.id]?.count, count > 0 {
                        Label("\(count) alert\(count == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
                if let forecast = store.forecast(for: location) {
                    WeatherIcon(code: forecast.current.weatherCode, isDay: forecast.current.isDay)
                    Text(degrees(forecast.current.temperature)).font(.title2.weight(.medium))
                }
            }
        }
        .foregroundStyle(.primary)
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { results = []; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        let name = text.split(separator: ",").first.map(String.init) ?? text
        results = (try? await GeocodingClient.search(name.trimmingCharacters(in: .whitespaces))) ?? []
    }
}
