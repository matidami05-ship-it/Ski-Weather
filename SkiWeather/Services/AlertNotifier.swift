import Foundation
import UserNotifications
import BackgroundTasks
import WidgetKit

/// Posts a local notification the first time each NWS alert is seen.
enum AlertNotifier {
    private static let seenKey = "seenAlertIDs"

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func notifyNew(_ alerts: [WeatherAlert], locationName: String) async {
        let defaults = UserDefaults.standard
        var seen = defaults.stringArray(forKey: seenKey) ?? []
        let fresh = alerts.filter { !seen.contains($0.id) }
        guard !fresh.isEmpty else { return }

        let center = UNUserNotificationCenter.current()
        for alert in fresh {
            let content = UNMutableNotificationContent()
            content.title = alert.event
            content.subtitle = locationName
            content.body = alert.headline ?? alert.areaDesc
            content.sound = .default
            let request = UNNotificationRequest(identifier: alert.id, content: content, trigger: nil)
            try? await center.add(request)
        }
        seen.append(contentsOf: fresh.map(\.id))
        defaults.set(Array(seen.suffix(300)), forKey: seenKey)
    }
}

/// Shows alert notifications as banners even while the app is open.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

/// Periodic background check for new alerts + widget refresh. iOS decides the exact timing.
enum BackgroundRefresh {
    static let identifier = "com.skistudio.weather.refresh"

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func run() async {
        schedule()
        for place in SharedStore.alertLocations {
            if let alerts = try? await AlertsClient.activeAlerts(latitude: place.latitude, longitude: place.longitude) {
                await AlertNotifier.notifyNew(alerts, locationName: place.name)
            }
        }
        guard let location = SharedStore.widgetLocation else { return }
        if let forecast = try? await WeatherLoader.forecast(for: location, units: SharedStore.units) {
            SharedStore.widgetForecast = forecast
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
