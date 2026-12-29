import Foundation
import Observation

/// Live connection to the user's Tempest: a full observation every minute, wind every 3 seconds,
/// and lightning / rain-start events the moment they happen.
@MainActor
@Observable
final class TempestLive {
    enum Link { case off, connecting, live, retrying }

    private(set) var link = Link.off
    private(set) var reading: TempestReading?
    private(set) var wind: TempestWind?
    private(set) var rainStarted: Date?
    private(set) var history: [TempestPoint] = []

    /// Called after every full observation from the live feed.
    @ObservationIgnored var onReading: (@MainActor () -> Void)?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var lastMessage = Date()
    @ObservationIgnored private var historyLoaded: Date?

    private struct Message: Decodable {
        let type: String
        let obs: [[Double?]]?
        let ob: [Double?]?
        let evt: [Double?]?
    }

    // MARK: Connection

    func start(_ station: TempestStation, token: String) {
        guard loop == nil else { return }
        link = .connecting
        loop = Task { await run(deviceID: station.deviceID, token: token) }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        link = .off
    }

    /// Forgets everything (used when the station is changed or removed).
    func reset() {
        stop()
        reading = nil
        wind = nil
        rainStarted = nil
        history = []
        historyLoaded = nil
    }

    private func run(deviceID: Int, token: String) async {
        var components = URLComponents(string: "wss://ws.weatherflow.com/swd/data")!
        components.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let url = components.url else { return }
        var delay = 2.0

        while !Task.isCancelled {
            let socket = URLSession.shared.webSocketTask(with: url)
            self.socket = socket
            lastMessage = Date()
            socket.resume()
            let watchdog = Task { await self.watch(socket) }
            do {
                for request in ["listen_start", "listen_rapid_start"] {
                    try await socket.send(.string("{\"type\":\"\(request)\",\"device_id\":\(deviceID),\"id\":\"ski-\(request)\"}"))
                }
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    if Task.isCancelled { break }
                    lastMessage = Date()
                    delay = 2
                    link = .live
                    handle(message)
                }
            } catch {
                // Dropped connection: fall through and reconnect.
            }
            watchdog.cancel()
            socket.cancel(with: .goingAway, reason: nil)
            if Task.isCancelled { return }
            link = .retrying
            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 60)
        }
    }

    /// Observations arrive every minute, so three silent minutes means the connection is dead.
    private func watch(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            if Task.isCancelled { return }
            if Date().timeIntervalSince(lastMessage) > 180 {
                socket.cancel(with: .goingAway, reason: nil)
                return
            }
        }
    }

    // MARK: Messages

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let raw): data = raw
        @unknown default: return
        }
        guard let event = try? JSONDecoder().decode(Message.self, from: data) else { return }

        switch event.type {
        case "obs_st":
            guard let row = event.obs?.last, let new = TempestRow.reading(row, previous: reading) else { return }
            // The first message can be a cached one that's older than what we already have.
            if let current = reading, new.time < current.time { return }
            reading = new
            onReading?()
        case "rapid_wind":
            guard let ob = event.ob, let time = TempestRow.time(ob),
                  let speed = TempestRow.value(ob, 1), let direction = TempestRow.value(ob, 2) else { return }
            wind = TempestWind(time: time, speed: speed, direction: direction)
        case "evt_strike":
            guard let evt = event.evt, let time = TempestRow.time(evt) else { return }
            reading?.lastStrike = time
            reading?.lastStrikeDistance = TempestRow.value(evt, 1)
            reading?.strikesLast3Hours = (reading?.strikesLast3Hours ?? 0) + 1
        case "evt_precip":
            rainStarted = Date()
        default:
            break
        }
    }

    // MARK: REST data

    /// Merges a reading from the REST API. It has values the live feed lacks, but no battery level.
    func merge(_ latest: TempestReading) {
        guard let current = reading, current.time > latest.time else {
            var merged = latest
            merged.battery = latest.battery ?? reading?.battery
            reading = merged
            return
        }
        // The live feed is newer: only take what it doesn't carry.
        var merged = current
        if let sea = latest.seaLevelPressure, let atLatest = latest.stationPressure, let now = current.stationPressure {
            merged.seaLevelPressure = now + (sea - atLatest)
        }
        merged.rainToday = current.rainToday ?? latest.rainToday
        merged.strikesLast3Hours = latest.strikesLast3Hours
        if (latest.lastStrike ?? .distantPast) > (current.lastStrike ?? .distantPast) {
            merged.lastStrike = latest.lastStrike
            merged.lastStrikeDistance = latest.lastStrikeDistance
        }
        reading = merged
    }

    func loadHistory(_ station: TempestStation, token: String) async {
        if let historyLoaded, Date().timeIntervalSince(historyLoaded) < 5 * 60 { return }
        guard let points = try? await TempestClient.history(deviceID: station.deviceID, token: token), !points.isEmpty else { return }
        history = points
        historyLoaded = Date()
    }
}
