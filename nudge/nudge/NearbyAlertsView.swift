import Observation
import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#endif

private final class PushTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Register only with the configured service. Never forward credentials on redirects.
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

    private var invitation: PushEnrollment?
    private let host = Bundle.main.object(forInfoDictionaryKey: "CirclePushHost") as? String ?? ""
    var enrollmentResult: String?

    func open(_ link: URL) async {
        guard !busy, let enrollment = PushEnrollment(link, host: host) else { return }
        invitation = enrollment
        await save()
        if !busy, invitation != nil { finishEnrollment() }
    }

    private func finishEnrollment() {
        if invitation != nil { enrollmentResult = status }
        invitation = nil
    }

    /// Gets the device token so the server can save this phone's preferences.
    func save() async {
        guard invitation != nil || endpoint != nil else { status = "Enter the alerts server's https:// address."; return }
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
        defer { busy = false; finishEnrollment() }
        guard let target = invitation?.server ?? endpoint else { status = "Enter the alerts server's https:// address."; return }
        #if DEBUG
        let environment = "development"
        #else
        let environment = "production"
        #endif
        let preferences = NearbyAlertPreferences(enabled: enabled, minimumDays: minimumDays)
        let store = CircleKeychainStore(service: "circle.push." + host)
        var request = URLRequest(url: target.appendingPathComponent(invitation == nil ? "devices" : "enroll"))
        if target.absoluteString == "https://" + host {
            guard let secret = invitation?.code ?? (try? store.read(String.self)) else {
                status = "Open a new Circle connection link on this phone."
                return
            }
            request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "token": token.map { String(format: "%02x", $0) }.joined(),
            "environment": environment,
            "nearbyAlerts": ["enabled": preferences.enabled, "minimumDays": preferences.minimumDays]
        ])
        do {
            let (data, response) = try await URLSession.shared.data(for: request, delegate: PushTransport())
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200 where invitation != nil:
                guard let credential = try JSONDecoder().decode([String: String].self, from: data)["credential"],
                      credential.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
                    status = "Circle could not verify this connection."
                    return
                }
                do { try store.write(credential) }
                catch { status = "Unlock your phone and open a new connection link."; return }
                server = target.absoluteString
                UserDefaults.standard.set(try JSONEncoder().encode(preferences), forKey: Self.preferencesKey)
                status = "This phone is connected to Circle alerts."
            case 204 where invitation == nil:
                UserDefaults.standard.set(try JSONEncoder().encode(preferences), forKey: Self.preferencesKey)
                status = preferences.enabled ? "Nearby alerts are on for this phone." : "Nearby alerts are off for this phone."
            case 403: status = "Connection refused. Open a new Circle connection link."
            case let code: status = "The alerts server answered \(code.map(String.init) ?? "nothing")."
            }
        } catch {
            status = "The alerts server could not be reached."
        }
    }

    func failed(_ error: Error) {
        busy = false
        status = "This build cannot receive push notifications."
        finishEnrollment()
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

/// Without a delegate the system hides a notification that arrives while Circle is open.
final class CircleNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CircleNotifications()

    func register() { UNUserNotificationCenter.current().delegate = self }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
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
