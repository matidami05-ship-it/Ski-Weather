import SwiftUI

/// Connects the app to the user's own Tempest station with a personal access token.
struct TempestSetupView: View {
    @Environment(WeatherStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var token = ""
    @State private var stations: [TempestStation] = []
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                if let station = store.tempestStation {
                    connected(station)
                } else {
                    connect
                }
            }
            .navigationTitle("My Tempest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private var connect: some View {
        Section {
            Text("1. Open the page below and sign in with your Tempest account.")
            Link(destination: URL(string: "https://tempestwx.com/settings/tokens")!) {
                Label("Open tempestwx.com tokens", systemImage: "safari")
            }
            Text("2. Tap Create Token, then copy it.")
            Text("3. Paste it here and tap Connect.")
        } header: {
            Text("Get your token")
        } footer: {
            Text("The token is kept in this iPhone's Keychain and only sent to Tempest.")
        }

        Section {
            SecureField("Access token", text: $token)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                Task { await findStations() }
            } label: {
                HStack {
                    Text("Connect")
                    if working {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(working || cleanToken.isEmpty)
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }

        if stations.count > 1 {
            Section("Choose a station") {
                ForEach(stations) { station in
                    Button(station.name) { choose(station) }
                }
            }
        }
    }

    @ViewBuilder private func connected(_ station: TempestStation) -> some View {
        Section {
            LabeledContent("Station", value: station.name)
            if let reading = store.live.reading {
                LabeledContent("Last reading", value: reading.time.formatted(date: .abbreviated, time: .shortened))
            }
            if let message = store.tempestError {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
        } footer: {
            Text("Your sensor supplies the current conditions on its page and in the widget. The forecast, radar and alerts are for the station's location.")
        }
        Section {
            Button("Disconnect", role: .destructive) {
                store.disconnectTempest()
                token = ""
                stations = []
            }
        }
    }

    private var cleanToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func findStations() async {
        working = true
        error = nil
        stations = []
        defer { working = false }
        do {
            let found = try await TempestClient.stations(token: cleanToken)
            if found.count == 1 { choose(found[0]) } else { stations = found }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func choose(_ station: TempestStation) {
        store.connectTempest(station, token: cleanToken)
        dismiss()
    }
}
