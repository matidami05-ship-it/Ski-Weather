import SwiftUI
import UserNotifications

@main
struct SkiWeatherApp: App {
    @State private var store = WeatherStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .preferredColorScheme(.dark)
                .task {
                    AlertNotifier.requestPermission()
                    await store.start()
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background:
                        store.live.stop()
                        BackgroundRefresh.schedule()
                    case .active:
                        store.startLive()
                        Task { await store.refreshIfStale() }
                    default: break
                    }
                }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BackgroundRefresh.run()
        }
    }
}

struct ContentView: View {
    enum AppTab { case weather, radar, locations }
    @State private var tab = AppTab.weather

    var body: some View {
        TabView(selection: $tab) {
            ForecastPager(openRadar: { tab = .radar }, openLocations: { tab = .locations })
                .tabItem { Label("Weather", systemImage: "cloud.sun.fill") }
                .tag(AppTab.weather)
            RadarScreen()
                .tabItem { Label("Radar", systemImage: "dot.radiowaves.left.and.right") }
                .tag(AppTab.radar)
            LocationsView(onSelect: { tab = .weather })
                .tabItem { Label("Locations", systemImage: "list.bullet") }
                .tag(AppTab.locations)
        }
        .tint(.white)
    }
}
