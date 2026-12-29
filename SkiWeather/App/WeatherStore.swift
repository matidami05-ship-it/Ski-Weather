import SwiftUI
import CoreLocation
import WidgetKit
import Observation

@MainActor
@Observable
final class WeatherStore {
    private(set) var savedLocations: [WeatherLocation] = SharedStore.savedLocations
    private(set) var currentLocation: WeatherLocation?
    var selectedID: String?
    private(set) var forecasts: [String: Forecast] = [:]
    private(set) var alerts: [String: [WeatherAlert]] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var units: Units = SharedStore.units
    private(set) var locationUnavailable = false
    private(set) var lastRefresh: Date?

    private(set) var tempestStation: TempestStation? = SharedStore.tempestStation
    private(set) var tempestError: String?
    private var widgetReloaded = Date.distantPast

    let radar = RadarModel()
    let live = TempestLive()
    private let locator = LocationManager()

    /// The user's own station comes first, and replaces "My Location" while they're at home.
    var allLocations: [WeatherLocation] {
        var list: [WeatherLocation] = []
        if let stationLocation { list.append(stationLocation) }
        if let currentLocation, !isAtStation(currentLocation) { list.append(currentLocation) }
        return list + savedLocations
    }
    var stationLocation: WeatherLocation? { tempestStation.map { WeatherLocation(station: $0) } }
    var selectedLocation: WeatherLocation? { allLocations.first { $0.id == selectedID } ?? allLocations.first }
    /// The location used for the widget and background alert checks.
    var primaryLocation: WeatherLocation? { stationLocation ?? currentLocation ?? savedLocations.first }

    func forecast(for location: WeatherLocation?) -> Forecast? {
        guard let location else { return nil }
        guard let forecast = forecasts[location.id] else { return nil }
        if location.stationID != nil, let reading = live.reading { return forecast.applying(reading) }
        return forecast
    }

    func isAtStation(_ location: WeatherLocation) -> Bool {
        guard let station = tempestStation else { return false }
        let here = CLLocation(latitude: location.latitude, longitude: location.longitude)
        return here.distance(from: CLLocation(latitude: station.latitude, longitude: station.longitude)) < 1500
    }

    func select(_ location: WeatherLocation) {
        if location.isCurrent, isAtStation(location), let stationLocation {
            selectedID = stationLocation.id
        } else {
            selectedID = location.id
        }
    }

    // MARK: Loading

    func start() async {
        if let cachedLocation = SharedStore.widgetLocation, let cached = SharedStore.widgetForecast {
            if cachedLocation.isCurrent { currentLocation = cachedLocation }
            forecasts[cachedLocation.id] = cached
        }
        startLive()
        if selectedID == nil { selectedID = allLocations.first?.id }
        await updateCurrentLocation()
        if selectedID == nil { selectedID = allLocations.first?.id }
        await refreshAll()
    }

    func updateCurrentLocation() async {
        guard let fix = await locator.requestLocation() else {
            locationUnavailable = locator.isDenied
            return
        }
        locationUnavailable = false
        let name = await Self.placeName(for: fix) ?? currentLocation?.name ?? "My Location"
        currentLocation = WeatherLocation(name: name, latitude: fix.coordinate.latitude,
                                          longitude: fix.coordinate.longitude, isCurrent: true)
        // "My Location" gives way to the station page at home, so keep the selection on a page that exists.
        if selectedID != nil, !allLocations.contains(where: { $0.id == selectedID }) { selectedID = allLocations.first?.id }
    }

    private static func placeName(for location: CLLocation) async -> String? {
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        return placemark.locality ?? placemark.subAdministrativeArea ?? placemark.name
    }

    func refreshAll() async {
        lastRefresh = Date()
        let locations = allLocations
        SharedStore.alertLocations = locations.filter { $0.isCurrent || $0.stationID != nil || $0.id == primaryLocation?.id }
        await withTaskGroup(of: Void.self) { group in
            for location in locations {
                group.addTask { await self.refresh(location) }
            }
        }
    }

    func refreshIfStale() async {
        guard let lastRefresh, Date().timeIntervalSince(lastRefresh) > 10 * 60 else { return }
        await updateCurrentLocation()
        await refreshAll()
    }

    /// Pull-to-refresh: re-locate first when refreshing "My Location".
    func pullToRefresh(_ location: WeatherLocation) async {
        if location.isCurrent {
            await updateCurrentLocation()
            if let current = currentLocation { await refresh(current) }
        } else {
            await refresh(location)
        }
        await radar.loadPreview(force: true)
    }

    func refresh(_ location: WeatherLocation) async {
        if location.stationID != nil { await refreshTempest() }
        let units = self.units
        async let forecastTask = WeatherLoader.blended(for: location, units: units, record: true)
        async let alertsTask = AlertsClient.activeAlerts(latitude: location.latitude, longitude: location.longitude)

        do {
            let forecast = try await forecastTask
            forecasts[location.id] = forecast
            errors[location.id] = nil
            if location.id == primaryLocation?.id { updateWidget() }
        } catch {
            if forecasts[location.id] == nil { errors[location.id] = error.localizedDescription }
        }

        if let found = try? await alertsTask {
            alerts[location.id] = found
            await AlertNotifier.notifyNew(found, locationName: location.name)
        }
    }

    private func updateWidget() {
        guard let location = primaryLocation, let forecast = self.forecast(for: location) else { return }
        SharedStore.widgetLocation = location
        SharedStore.widgetForecast = forecast
        widgetReloaded = Date()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Tempest

    func connectTempest(_ station: TempestStation, token: String) {
        live.reset()
        TempestToken.save(token)
        SharedStore.tempestStation = station
        SharedStore.pendingPredictions = [:]
        SharedStore.sourceScores = [:]
        tempestStation = station
        tempestError = nil
        selectedID = stationLocation?.id
        startLive()
        Task { await refreshAll() }
    }

    func disconnectTempest() {
        live.reset()
        TempestToken.save(nil)
        SharedStore.tempestStation = nil
        tempestStation = nil
        tempestError = nil
        SharedStore.widgetLocation = nil
        SharedStore.widgetForecast = nil
        selectedID = allLocations.first?.id
        Task {
            await refreshAll()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func startLive() {
        guard let station = tempestStation, let token = TempestToken.load() else { return }
        live.onReading = { [weak self] in
            guard let self, Date().timeIntervalSince(self.widgetReloaded) > 5 * 60 else { return }
            self.updateWidget()
        }
        live.start(station, token: token)
    }

    func refreshTempest() async {
        guard let station = tempestStation else { return }
        guard let token = TempestToken.load() else {
            tempestError = "Your Tempest token is missing. Disconnect and connect again."
            return
        }
        do {
            let latest = try await TempestClient.latest(stationID: station.id, token: token)
            guard station == tempestStation else { return }
            live.merge(latest)
            tempestError = nil
        } catch {
            tempestError = error.localizedDescription
        }
        await live.loadHistory(station, token: token)
        AccuracyLog.verify(live.history)
    }

    // MARK: Saved locations & settings

    func add(_ location: WeatherLocation) {
        if !savedLocations.contains(where: { $0.id == location.id }) {
            savedLocations.append(location)
            SharedStore.savedLocations = savedLocations
        }
        selectedID = location.id
        Task { await refresh(location) }
    }

    func removeSaved(at offsets: IndexSet) {
        savedLocations.remove(atOffsets: offsets)
        SharedStore.savedLocations = savedLocations
        if !allLocations.contains(where: { $0.id == selectedID }) { selectedID = allLocations.first?.id }
    }

    func moveSaved(from source: IndexSet, to destination: Int) {
        savedLocations.move(fromOffsets: source, toOffset: destination)
        SharedStore.savedLocations = savedLocations
    }

    func setUnits(_ newUnits: Units) {
        guard newUnits != units else { return }
        units = newUnits
        SharedStore.units = newUnits
        Task { await refreshAll() }
    }
}
