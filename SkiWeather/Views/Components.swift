import SwiftUI

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

struct CardHeader: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title.uppercased(), systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.65))
    }
}

struct WeatherBackground: View {
    let code: Int
    let isDay: Bool

    var body: some View {
        LinearGradient(colors: WeatherCode.gradient(code, isDay: isDay), startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

struct WeatherIcon: View {
    let code: Int
    let isDay: Bool

    var body: some View {
        Image(systemName: WeatherCode.symbol(code, isDay: isDay))
            .symbolRenderingMode(.multicolor)
    }
}

/// Apple-Weather-style low→high bar on a shared scale for the week.
struct TemperatureRangeBar: View {
    let low: Double
    let high: Double
    let minAll: Double
    let maxAll: Double
    var current: Double? = nil
    var fahrenheit = true

    var body: some View {
        GeometryReader { geo in
            let span = max(maxAll - minAll, 1)
            let width = geo.size.width
            let start = (low - minAll) / span * width
            let end = (high - minAll) / span * width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [color(low), color(high)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(end - start, 6))
                    .offset(x: start)
                if let current {
                    let x = (current - minAll) / span * width - 3.5
                    Circle()
                        .fill(.white)
                        .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 1.5))
                        .frame(width: 7, height: 7)
                        .offset(x: min(max(x, 0), width - 7))
                }
            }
        }
        .frame(height: 5)
    }

    private func color(_ value: Double) -> Color {
        let f = fahrenheit ? value : value * 9 / 5 + 32
        switch f {
        case ..<32: return Color(red: 0.45, green: 0.62, blue: 1.0)
        case ..<50: return Color(red: 0.30, green: 0.85, blue: 0.90)
        case ..<65: return Color(red: 0.50, green: 0.90, blue: 0.42)
        case ..<78: return Color(red: 1.00, green: 0.85, blue: 0.25)
        case ..<90: return Color(red: 1.00, green: 0.58, blue: 0.20)
        default: return Color(red: 0.95, green: 0.25, blue: 0.20)
        }
    }
}

struct RadarLegend: View {
    var body: some View {
        HStack(spacing: 8) {
            Text("Light")
            Capsule()
                .fill(LinearGradient(colors: [
                    Color(red: 0.55, green: 0.85, blue: 1.0),
                    Color(red: 0.10, green: 0.45, blue: 0.95),
                    Color(red: 0.20, green: 0.75, blue: 0.35),
                    Color(red: 1.00, green: 0.88, blue: 0.10),
                    Color(red: 1.00, green: 0.50, blue: 0.05),
                    Color(red: 0.90, green: 0.10, blue: 0.15),
                    Color(red: 0.80, green: 0.10, blue: 0.65)
                ], startPoint: .leading, endPoint: .trailing))
                .frame(height: 6)
            Text("Heavy")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

/// Colors for the wind (velocity) radar.
struct WindLegend: View {
    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Label("Toward radar", systemImage: "circle.fill").foregroundStyle(.green)
                Spacer()
                Label("Away from radar", systemImage: "circle.fill").foregroundStyle(.red)
            }
            Text("Bright green right next to bright red can mean rotation.").foregroundStyle(.secondary)
        }
        .font(.caption2.weight(.semibold))
    }
}
