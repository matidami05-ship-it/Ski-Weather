import Foundation

struct GeoPlace: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let latitude: Double
    let longitude: Double
    let country: String?
    let admin1: String?

    var subtitle: String { [admin1, country].compactMap { $0 }.joined(separator: ", ") }
}

/// City search via Open-Meteo's geocoding API.
enum GeocodingClient {
    private struct Response: Decodable { let results: [GeoPlace]? }

    static func search(_ query: String) async throws -> [GeoPlace] {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "count", value: "15"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json")
        ]
        let (data, _) = try await URLSession.shared.data(from: components.url!)
        return try JSONDecoder().decode(Response.self, from: data).results ?? []
    }
}
