import SwiftUI

/// Shows which forecast sources are in the blend, how much each counts, and how each has done at the user's sensor.
struct SourcesCard: View {
    let forecast: Forecast

    var body: some View {
        if let sources = forecast.sources, !sources.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Forecast sources", systemImage: "square.stack.3d.up.fill")
                Text(agreement(sources)).font(.subheadline.weight(.medium))
                ForEach(sources.sorted { $0.share > $1.share }) { source in
                    row(source)
                }
                if forecast.stationTime != nil {
                    Text(learning(sources)).font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                if let nearby = forecast.nearby, let temperature = nearby.reading.temperature {
                    Divider().overlay(.white.opacity(0.2))
                    comparison(nearby, temperature)
                }
            }
            .card()
        }
    }

    private func row(_ source: SourceSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(source.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                Text(source.tomorrowHigh.map { "\(degrees(forecast.units.temperature(celsius: $0))) tomorrow" } ?? "—")
                    .font(.subheadline.monospacedDigit())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(Color.cyan).frame(width: max(geo.size.width * source.share, 4))
                }
            }
            .frame(height: 4)
            HStack {
                Text("\(Int((source.share * 100).rounded()))% of the forecast")
                Spacer()
                if let miss = source.miss { Text("off by \(forecast.units.difference(celsius: miss)) here on average") }
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.65))
        }
    }

    private func agreement(_ sources: [SourceSummary]) -> String {
        let highs = sources.compactMap(\.tomorrowHigh)
        guard highs.count > 1, let low = highs.min(), let high = highs.max() else { return "Only one source is available right now." }
        let gap = high - low
        let text = forecast.units.difference(celsius: gap)
        if gap < 2 { return "Sources agree on tomorrow's high within \(text)." }
        if gap < 4 { return "Sources differ by \(text) on tomorrow's high." }
        return "Tomorrow is uncertain: sources differ by \(text)."
    }

    private func learning(_ sources: [SourceSummary]) -> String {
        let checks = sources.map(\.checks).min() ?? 0
        if checks >= SourceScore.needed { return "Weights are based on how close each source has been to your Tempest." }
        return "Learning which source is best at your house: \(checks) of \(SourceScore.needed) checks done. This continues while you use the app."
    }

    private func comparison(_ nearby: NearbyObservation, _ temperature: Double) -> some View {
        let units = forecast.units
        let gap = abs(units.celsius(forecast.current.temperature) - temperature)
        return VStack(alignment: .leading, spacing: 2) {
            Text("Official station: \(degrees(units.temperature(celsius: temperature))) at \(nearby.name)")
                .font(.subheadline.weight(.semibold))
            Text("\(units.distance(kilometers: nearby.distance)) away, reported \(nearby.reading.time.formatted(date: .omitted, time: .shortened))")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            if forecast.stationTime != nil, gap >= 5 {
                Text("Your sensor differs by \(units.difference(celsius: gap)). That can be real, or it can mean the sensor is in direct sun or near something warm.")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            }
        }
    }
}
