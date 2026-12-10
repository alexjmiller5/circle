import Observation
import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#endif

/// Hands this phone's APNs token to the nearby-alert push service the user runs (a URL they enter).
/// The service decides when a friend is nearby; the phone only needs to be reachable.
@Observable @MainActor final class NearbyAlertsRegistration {
    static let shared = NearbyAlertsRegistration()
    private static let serverKey = "nearby-alerts-server-v1"
    private static let preferencesKey = "nearby-alert-preferences-v1"

    private static func savedPreferences() -> NearbyAlertPreferences {
        guard let data = UserDefaults.standard.data(forKey: preferencesKey),
              let saved = try? JSONDecoder().decode(NearbyAlertPreferences.self, from: data),
              NearbyAlertPreferences.dayRange.contains(saved.minimumDays) else { return NearbyAlertPreferences() }
        return saved
    }

    var server: String = UserDefaults.standard.string(forKey: serverKey) ?? "" {
        didSet { UserDefaults.standard.set(server, forKey: Self.serverKey) }
    }
    var enabled = NearbyAlertsRegistration.savedPreferences().enabled
    var minimumDays = NearbyAlertsRegistration.savedPreferences().minimumDays
    private(set) var status: String?
    private(set) var busy = false

    /// Gets the device token so the server can save this phone's preferences.
    func save() async {
        guard endpoint != nil else { status = "Enter the alerts server's https:// address."; return }
        busy = true
        status = nil
        #if os(iOS)
        if enabled {
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { busy = false; status = "Notifications are off for Circle. Allow them in Settings."; return }
        }
        UIApplication.shared.registerForRemoteNotifications()
        #else
        busy = false; status = "Nearby alerts come to the iPhone app."
        #endif
    }

    func deliver(token: Data) async {
        defer { busy = false }
        guard let url = endpoint?.appendingPathComponent("devices") else { status = "Enter the alerts server's https:// address."; return }
        #if DEBUG
        let environment = "development"
        #else
        let environment = "production"
        #endif
        let preferences = NearbyAlertPreferences(enabled: enabled, minimumDays: minimumDays)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "token": token.map { String(format: "%02x", $0) }.joined(),
            "environment": environment,
            "nearbyAlerts": ["enabled": preferences.enabled, "minimumDays": preferences.minimumDays]
        ])
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 204:
                UserDefaults.standard.set(try JSONEncoder().encode(preferences), forKey: Self.preferencesKey)
                status = preferences.enabled ? "Nearby alerts are on for this phone." : "Nearby alerts are off for this phone."
            case 403: status = "The alerts server did not accept this phone's tailnet user."
            case let code: status = "The alerts server answered \(code.map(String.init) ?? "nothing")."
            }
        } catch {
            status = "The alerts server could not be reached. Is Tailscale on?"
        }
    }

    func failed(_ error: Error) {
        busy = false
        status = "This build cannot receive push notifications."
    }

    private var endpoint: URL? {
        guard let url = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https",
              url.host?.isEmpty == false else { return nil }
        return url
    }
}

struct NearbyAlertsSettings: View {
    @State private var registration = NearbyAlertsRegistration.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Find My nearby alerts").font(.headline)
            #if os(iOS)
            Text("Get an alert when you and a friend are in the same city again after the selected time apart.")
                .font(.caption).foregroundStyle(.secondary)
            Group {
                TextField("Alerts server (https://...)", text: $registration.server)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    .textInputAutocapitalization(.never).keyboardType(.URL)
                    .accessibilityIdentifier("nearby-alerts-server")
                Toggle("Nearby alerts on this phone", isOn: $registration.enabled)
                Stepper(value: $registration.minimumDays, in: NearbyAlertPreferences.dayRange) {
                    Text("Minimum time apart: \(registration.minimumDays) days")
                }
                .disabled(!registration.enabled)
                Button("Save nearby alert settings") { Task { await registration.save() } }
                    .buttonStyle(.bordered)
            }
            .disabled(registration.busy)
            if let status = registration.status { Text(status).font(.caption) }
            #else
            Text("Manage nearby alerts in Circle on your iPhone.")
                .font(.caption).foregroundStyle(.secondary)
            #endif
        }
    }
}

#if os(iOS)
final class CircleAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await NearbyAlertsRegistration.shared.deliver(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in NearbyAlertsRegistration.shared.failed(error) }
    }
}
#endif
