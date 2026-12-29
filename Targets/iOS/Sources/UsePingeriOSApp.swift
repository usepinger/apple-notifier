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
        #if DEBUG
        .safeAreaInset(edge: .bottom) { FirebaseDeveloperNote(environment: environment) }
        #endif
        .task(id: ScenePushTrigger(phase: scenePhase, isSignedIn: environment.activation.isSignedIn)) {
            // The user may change notification settings while the app is in the background, and
            // push registration starts once they're signed in with notifications allowed.
            if scenePhase == .active {
                await environment.permissions.refresh()
                environment.registerForPushIfReady()
            }
        }
    }
}

/// Re-runs the permission check when the scene becomes active or the user signs in or out.
private struct ScenePushTrigger: Equatable {
    let phase: ScenePhase
    let isSignedIn: Bool
}
