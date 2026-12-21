import PingerNotifierCore
import SwiftUI

@main
struct UsePingeriOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView(environment: appDelegate.environment)
        }
    }
}

/// Shows Log In until there is a session, then the notification status screen.
struct RootView: View {
    let environment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if environment.activation.isSignedIn {
                NotificationStatusView(
                    activation: environment.activation,
                    permissions: environment.permissions,
                    registration: environment.registrationStore
                )
            } else {
                LoginView(viewModel: environment.activation)
            }
        }
        .animation(.default, value: environment.activation.isSignedIn)
        .task(id: scenePhase) {
            // The user may change notification settings while the app is in the background.
            if scenePhase == .active {
                await environment.permissions.refresh()
            }
        }
    }
}
