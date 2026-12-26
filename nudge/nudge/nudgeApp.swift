import SwiftUI

@main
struct CircleApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(CircleAppDelegate.self) private var delegate
    #endif
    @State private var push = NearbyAlertsRegistration.shared
    init() { ReachOutNotifications.shared.register() }

    var body: some Scene {
        WindowGroup {
            ContentView(preview: ProcessInfo.processInfo.arguments.contains("--preview-graph"))
                #if os(iOS)
                .onOpenURL { url in Task { await push.open(url) } }
                .alert("Circle alerts", isPresented: Binding(get: { push.enrollmentResult != nil },
                        set: { if !$0 { push.enrollmentResult = nil } })) {
                    Button("OK") { push.enrollmentResult = nil }
                } message: { Text(push.enrollmentResult ?? "") }
                #endif
        }
        .defaultSize(width: 1100, height: 840)
    }
}
