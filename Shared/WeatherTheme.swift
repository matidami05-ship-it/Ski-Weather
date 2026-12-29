import SwiftUI

/// WMO weather codes (as used by Open-Meteo) → text, SF Symbols and background colors.
enum WeatherCode {
    enum Kind { case clear, partly, cloudy, fog, rain, snow, storm }

    static func kind(_ code: Int) -> Kind {
        switch code {
        case 0: return .clear
        case 1, 2: return .partly
        case 3: return .cloudy
        case 45, 48: return .fog
        case 51...67, 80...82: return .rain
        case 71...77, 85, 86: return .snow
        case 95...99: return .storm
        default: return .cloudy
        }
    }

    static func description(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly Clear"
        case 2: return "Partly Cloudy"
        case 3: return "Cloudy"
        case 45: return "Fog"
        case 48: return "Freezing Fog"
        case 51: return "Light Drizzle"
        case 53: return "Drizzle"
        case 55: return "Heavy Drizzle"
        case 56, 57: return "Freezing Drizzle"
        case 61: return "Light Rain"
        case 63: return "Rain"
        case 65: return "Heavy Rain"
        case 66, 67: return "Freezing Rain"
        case 71: return "Light Snow"
        case 73: return "Snow"
        case 75: return "Heavy Snow"
        case 77: return "Snow Grains"
        case 80: return "Showers"
        case 81: return "Rain Showers"
        case 82: return "Heavy Showers"
        case 85: return "Snow Showers"
        case 86: return "Heavy Snow Showers"
        case 95: return "Thunderstorms"
        case 96, 99: return "Storms with Hail"
        default: return "Cloudy"
        }
    }

    static func precipNoun(_ code: Int) -> String {
        switch kind(code) {
        case .snow: return "Snow"
        case .storm: return "Storms"
        default: return "Rain"
        }
    }

    static func symbol(_ code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61, 63: return "cloud.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 80, 81: return isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 95: return "cloud.bolt.rain.fill"
        case 96, 99: return "cloud.hail.fill"
        default: return "cloud.fill"
        }
    }

    static func gradient(_ code: Int, isDay: Bool) -> [Color] {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
        switch (kind(code), isDay) {
        case (.clear, true): return [rgb(0.13, 0.42, 0.86), rgb(0.42, 0.70, 0.97)]
        case (.partly, true): return [rgb(0.22, 0.45, 0.78), rgb(0.55, 0.70, 0.88)]
        case (.cloudy, true): return [rgb(0.33, 0.42, 0.53), rgb(0.58, 0.65, 0.74)]
        case (.fog, true): return [rgb(0.45, 0.49, 0.53), rgb(0.67, 0.69, 0.71)]
        case (.rain, true): return [rgb(0.20, 0.27, 0.37), rgb(0.38, 0.47, 0.57)]
        case (.snow, true): return [rgb(0.47, 0.57, 0.70), rgb(0.76, 0.82, 0.90)]
        case (.storm, true): return [rgb(0.17, 0.14, 0.28), rgb(0.36, 0.31, 0.46)]
        case (.clear, false), (.partly, false): return [rgb(0.03, 0.05, 0.16), rgb(0.12, 0.16, 0.34)]
        case (.storm, false): return [rgb(0.07, 0.05, 0.13), rgb(0.20, 0.16, 0.30)]
        case (.snow, false): return [rgb(0.12, 0.16, 0.26), rgb(0.30, 0.36, 0.48)]
        default: return [rgb(0.08, 0.10, 0.16), rgb(0.22, 0.26, 0.33)]
        }
    }
}
