import Foundation
import CoreLocation
import MapKit
import UIKit
import Observation

struct RadarFrame: Hashable {
    let time: Date
    /// Tile address with {z}, {x} and {y} placeholders. Also identifies the frame.
    let template: String
    let maxZoom: Int
    var isForecast = false
}

enum RadarMode: String, CaseIterable, Identifiable {
    case national = "National", local = "Local HD", wind = "Wind"
    var id: String { rawValue }
}

/// A Doppler radar site.
struct RadarSite: Hashable, Identifiable {
    let id: String
    let name: String
    let distance: Double // km
}

/// NWS radar images and government-model future radar, served by Iowa State University (US only, free).
enum IowaRadarClient {
    private static let api = "https://mesonet.agron.iastate.edu/json/radar.py"
    private static let tiles = "https://mesonet.agron.iastate.edu/c/tile.py/1.0.0/"

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = format
        return f
    }

    private static func get<T: Decodable>(_ url: String) async throws -> T {
        guard let url = URL(string: url) else { throw WeatherError.badResponse(0) }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw WeatherError.badResponse(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private struct Sites: Decodable {
        let radars: [Site]
        struct Site: Decodable {
            let id: String
            let name: String
            let lat: Double
            let lon: Double
            let type: String
        }
    }

    /// Weather radars that can see this place, nearest first.
    static func sites(near place: CLLocationCoordinate2D) async throws -> [RadarSite] {
        let start = formatter("yyyy-MM-dd'T'HH:mm'Z'").string(from: Date().addingTimeInterval(-3600))
        let response: Sites = try await get(api + String(format: "?operation=available&lat=%.3f&lon=%.3f&start=", place.latitude, place.longitude) + start)
        let here = CLLocation(latitude: place.latitude, longitude: place.longitude)
        return response.radars.filter { $0.type == "NEXRAD" }
            .map { RadarSite(id: $0.id, name: $0.name, distance: here.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lon)) / 1000) }
            .filter { $0.distance < 300 }
            .sorted { $0.distance < $1.distance }
    }

    private struct Scans: Decodable {
        let scans: [Scan]
        struct Scan: Decodable { let ts: String }
    }

    /// The last 90 minutes of images, at most 12.
    static func frames(radar: String, product: String, maxZoom: Int) async throws -> [RadarFrame] {
        let parser = formatter("yyyy-MM-dd'T'HH:mm'Z'")
        let stamp = formatter("yyyyMMddHHmm")
        let now = Date()
        let query = "?operation=list&radar=\(radar)&product=\(product)"
            + "&start=\(parser.string(from: now.addingTimeInterval(-90 * 60)))&end=\(parser.string(from: now.addingTimeInterval(300)))"
        let response: Scans = try await get(api + query)
        let times = response.scans.compactMap { parser.date(from: $0.ts) }.sorted()
        return times.suffix(12).map { time in
            RadarFrame(time: time, template: tiles + "ridge::\(radar)-\(product)-\(stamp.string(from: time))/{z}/{x}/{y}.png", maxZoom: maxZoom)
        }
    }

    private struct ModelRun: Decodable { let model_init_utc: String }

    /// Future radar from NOAA's HRRR model, every 15 minutes for the next 3 hours.
    static func future(after time: Date) async throws -> [RadarFrame] {
        // Asking about the 6-hour image makes sure every earlier image of that run exists.
        let run: ModelRun = try await get("https://mesonet.agron.iastate.edu/data/gis/images/4326/hrrr/refd_0360.json")
        guard let start = ISO8601DateFormatter().date(from: run.model_init_utc) else { return [] }
        let stamp = formatter("yyyyMMddHHmm").string(from: start)
        return stride(from: 15, through: 360, by: 15).compactMap { minute in
            let valid = start.addingTimeInterval(Double(minute) * 60)
            guard valid > time, valid > Date(), valid < Date().addingTimeInterval(3 * 3600) else { return nil }
            let layer = String(format: "hrrr::REFD-F%04d-", minute) + stamp
            return RadarFrame(time: valid, template: tiles + layer + "/{z}/{x}/{y}.png", maxZoom: 8, isForecast: true)
        }
    }
}

/// Backup radar outside the US, or if the main source is down.
enum RainViewerClient {
    private struct Manifest: Decodable {
        let host: String
        let radar: Radar
        struct Radar: Decodable { let past: [Frame]? }
        struct Frame: Decodable {
            let time: Double
            let path: String
        }
    }

    static func frames() async throws -> [RadarFrame] {
        let url = URL(string: "https://api.rainviewer.com/public/weather-maps.json")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        return (manifest.radar.past ?? [])
            .map { RadarFrame(time: Date(timeIntervalSince1970: $0.time), template: manifest.host + $0.path + "/256/{z}/{x}/{y}/2/1_1.png", maxZoom: 7) }
            .sorted { $0.time < $1.time }
    }
}

@MainActor
@Observable
final class RadarModel {
    private(set) var frames: [RadarFrame] = []
    private(set) var storms: [StormCell] = []
    private(set) var sites: [RadarSite] = []
    private(set) var site: RadarSite?
    private(set) var error: String?
    private(set) var isBackup = false
    private(set) var previewFrame: RadarFrame?
    private(set) var mode = RadarMode.national
    var index = 0
    var isPlaying = false

    @ObservationIgnored private var previewLoaded: Date?
    @ObservationIgnored private var place: CLLocationCoordinate2D?
    @ObservationIgnored private var request = 0

    var currentFrame: RadarFrame? { frames[safe: index] }
    /// The newest real radar image; anything after it is a forecast.
    var liveIndex: Int { frames.lastIndex { !$0.isForecast } ?? max(0, frames.count - 1) }
    var isLive: Bool { !frames.isEmpty && index == liveIndex }

    func setMode(_ new: RadarMode) async {
        guard new != mode else { return }
        mode = new
        await reload()
    }

    func setSite(_ new: RadarSite) async {
        guard new != site else { return }
        site = new
        await reload()
    }

    private func reload() async {
        isPlaying = false
        frames = []
        await load(at: place)
    }

    func load(at newPlace: CLLocationCoordinate2D?) async {
        request += 1
        let ticket = request
        if let newPlace, newPlace.latitude != place?.latitude || newPlace.longitude != place?.longitude {
            place = newPlace
            sites = []
            site = nil
            storms = []
            frames = []
        }
        if sites.isEmpty, let place {
            let found = (try? await IowaRadarClient.sites(near: place)) ?? []
            guard ticket == request else { return }
            sites = found
            site = found.first
        }

        var new = await currentFrames()
        let backup = new.isEmpty
        if backup {
            new = (try? await RainViewerClient.frames()) ?? []
        } else if mode != .wind, let last = new.last {
            new += (try? await IowaRadarClient.future(after: last.time)) ?? []
        }
        var cells: [StormCell] = []
        if let place { cells = (try? await StormCellClient.storms(near: place, preferredRadar: site?.id)) ?? [] }
        // A newer request (another mode, site or city) has taken over.
        guard ticket == request, !Task.isCancelled else { return }

        storms = cells
        guard !new.isEmpty else {
            if frames.isEmpty { error = "Radar is unavailable right now." }
            return
        }
        error = backup && mode != .national ? "\(mode.rawValue) isn't available here right now. Showing basic radar." : nil
        isBackup = backup
        let viewed = currentFrame
        let wasLive = frames.isEmpty || isLive
        frames = new
        if wasLive {
            index = liveIndex
        } else {
            index = viewed.flatMap { new.firstIndex(of: $0) } ?? liveIndex
        }
    }

    private func currentFrames() async -> [RadarFrame] {
        switch mode {
        case .national:
            // The national map covers the lower 48; no nearby site means we're outside it.
            guard !sites.isEmpty else { return [] }
            return (try? await IowaRadarClient.frames(radar: "USCOMP", product: "N0Q", maxZoom: 8)) ?? []
        case .local:
            guard let site else { return [] }
            return (try? await IowaRadarClient.frames(radar: site.id, product: "N0B", maxZoom: 10)) ?? []
        case .wind:
            guard let site else { return [] }
            return (try? await IowaRadarClient.frames(radar: site.id, product: "N0S", maxZoom: 9)) ?? []
        }
    }

    /// The small map on the weather page.
    func loadPreview(force: Bool = false) async {
        if !force, let previewLoaded, Date().timeIntervalSince(previewLoaded) < 300 { return }
        let national = try? await IowaRadarClient.frames(radar: "USCOMP", product: "N0Q", maxZoom: 8)
        if let frame = national?.last {
            previewFrame = frame
        } else if let frame = (try? await RainViewerClient.frames())?.last {
            previewFrame = frame
        }
        previewLoaded = Date()
    }

    func togglePlay() {
        if !isPlaying && (isLive || index >= frames.count - 1) && frames.count > 1 { index = 0 }
        isPlaying.toggle()
    }

    func play() async {
        while isPlaying && !Task.isCancelled && frames.count > 1 {
            let pause: Duration = isLive || index >= frames.count - 1 ? .milliseconds(1200) : .milliseconds(400)
            try? await Task.sleep(for: pause)
            guard isPlaying, !Task.isCancelled, !frames.isEmpty else { break }
            index = (index + 1) % frames.count
        }
    }
}

/// Map tiles for one radar frame. Zooms past the source's real detail are cropped and upscaled.
final class RadarTileOverlay: MKTileOverlay {
    let frame: RadarFrame

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 30_000_000, diskCapacity: 150_000_000)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()
    private static let cache = NSCache<NSString, NSData>()

    init(frame: RadarFrame) {
        self.frame = frame
        super.init(urlTemplate: nil)
        tileSize = CGSize(width: 256, height: 256)
        canReplaceMapContent = false
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let maxZ = frame.maxZoom
        guard path.z > maxZ else {
            fetch(z: path.z, x: path.x, y: path.y) { result($0, nil) }
            return
        }
        let factor = 1 << (path.z - maxZ)
        let subX = path.x % factor
        let subY = path.y % factor
        fetch(z: maxZ, x: path.x / factor, y: path.y / factor) { data in
            guard let data, let image = UIImage(data: data)?.cgImage else { result(nil, nil); return }
            let side = CGFloat(image.width) / CGFloat(factor)
            let rect = CGRect(x: CGFloat(subX) * side, y: CGFloat(subY) * side, width: side, height: side).integral
            guard rect.width >= 1, let cropped = image.cropping(to: rect) else { result(nil, nil); return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let png = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).pngData { ctx in
                ctx.cgContext.interpolationQuality = .medium
                UIImage(cgImage: cropped).draw(in: CGRect(x: 0, y: 0, width: 256, height: 256))
            }
            result(png, nil)
        }
    }

    private func fetch(z: Int, x: Int, y: Int, completion: @escaping (Data?) -> Void) {
        let count = 1 << z
        guard x >= 0, y >= 0, x < count, y < count else { completion(nil); return }
        let address = frame.template
            .replacingOccurrences(of: "{z}", with: String(z))
            .replacingOccurrences(of: "{x}", with: String(x))
            .replacingOccurrences(of: "{y}", with: String(y))
        let key = address as NSString
        if let hit = Self.cache.object(forKey: key) { completion(hit as Data); return }
        guard let url = URL(string: address) else { completion(nil); return }
        Self.session.dataTask(with: url) { data, response, _ in
            if let data, (response as? HTTPURLResponse)?.statusCode == 200 {
                Self.cache.setObject(data as NSData, forKey: key)
                completion(data)
            } else {
                completion(nil)
            }
        }.resume()
    }
}
