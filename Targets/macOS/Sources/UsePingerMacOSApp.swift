import AppKit
import PingerNotifierCore
import PingerNotifierUI
import SwiftUI

@main
struct UsePingerMacOSApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // A single window: the notifier has one screen at a time. Closing it keeps the app
        // running; Window > Use Pinger or the Dock icon reopens it.
        Window(AppCopy.Status.title, id: MainWindow.id) {
            RootView(environment: appDelegate.environment)
                .frame(
                    minWidth: MainWindow.minSize.width, idealWidth: MainWindow.defaultSize.width,
                    minHeight: MainWindow.minSize.height, idealHeight: MainWindow.defaultSize.height
                )
        }
        .defaultSize(MainWindow.defaultSize)
        .windowResizability(.contentMinSize)
        .commands {
            NotifierCommands(environment: appDelegate.environment)
        }
    }
}

/// Window sizing, kept in one place for tests.
enum MainWindow {
    static let id = "main"
    static let minSize = CGSize(width: 440, height: 520)
    static let defaultSize = CGSize(width: 520, height: 680)
}

/// Menu bar changes: no New Window, Sign Out in the app menu, and a Help menu that opens
/// usepinger.com in the default browser.
struct NotifierCommands: Commands {
    let environment: AppEnvironment

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}

        CommandGroup(after: .appSettings) {
            Button(AppCopy.Status.signOut) {
                Task { await environment.activation.signOut() }
            }
            .disabled(!environment.activation.isSignedIn)
        }

        CommandGroup(replacing: .help) {
            Button(AppCopy.Status.website) {
                NSWorkspace.shared.open(AppCopy.websiteURL)
            }
        }
    }
}

/// Shows Log In until there is a session, then the notification status screen.
struct RootView: View {
    let environment: AppEnvironment
    @Environment(\.openWindow) private var openWindow

    private func refreshAndRegister() async {
        await environment.permissions.refresh()
        environment.registerForPushIfReady()
    }

    var body: some View {
        Group {
            if environment.activation.isSignedIn {
                SignedInView(environment: environment)
            } else {
                LoginView(viewModel: environment.activation)
            }
        }
        .navigationTitle(environment.activation.isSignedIn ? AppCopy.Status.title : AppCopy.Login.title)
        .animation(.default, value: environment.activation.isSignedIn)
        #if DEBUG
        .safeAreaInset(edge: .bottom) { FirebaseDeveloperNote(environment: environment) }
        #endif
        // Lets a clicked notification reopen the window after it was closed.
        .onAppear {
            let openWindow = openWindow
            environment.navigation.openMainWindow = { openWindow(id: MainWindow.id) }
        }
        // Push registration starts once the user is signed in with notifications allowed.
        .task(id: environment.activation.isSignedIn) { await refreshAndRegister() }
        // The user may change notification settings in System Settings while the app is inactive.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshAndRegister() }
        }
    }
}

/// The signed-in screen: the device list (opened when a notification is clicked) and the
/// notification status screen, as tabs.
struct SignedInView: View {
    let environment: AppEnvironment

    var body: some View {
        @Bindable var navigation = environment.navigation
        TabView(selection: $navigation.selectedTab) {
            DeviceListView(
                deviceList: environment.deviceList,
                navigation: environment.navigation,
                activation: environment.activation
            )
            .tabItem { Label(AppCopy.Devices.tab, systemImage: "sensor") }
            .tag(AppNavigation.Tab.devices)

            NotificationStatusView(
                activation: environment.activation,
                permissions: environment.permissions,
                registration: environment.registrationStore
            )
            .tabItem { Label(AppCopy.Devices.notificationsTab, systemImage: "bell") }
            .tag(AppNavigation.Tab.notifications)
        }
        .padding(.top, 8)
    }
}
