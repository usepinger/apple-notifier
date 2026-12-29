# Use Pinger — Apple Notifier

The Apple notifier app for [Pinger](https://usepinger.com). When one of your Pinger clients
(the devices that send pings on a timer) misses a ping window, Pinger sends a notification,
and this app receives it and shows it on your iPhone, iPad, or Mac. The app is a notifier only: it doesn't
send pings and is never a Pinger client. Ping intervals and devices are managed on
[usepinger.com/dashboard](https://usepinger.com/dashboard).

iOS and macOS are built. watchOS and tvOS share the same package (models and SwiftUI views)
and add without moving anything.

## Layout

```
project.yml                      XcodeGen spec (source of truth for the Xcode project)
UsePinger.xcodeproj              Generated from project.yml. Don't edit by hand.
Packages/PingerNotifierCore/     Shared Swift package (iOS 17, watchOS 10, tvOS 17, macOS 14)
  Sources/PingerNotifierCore/
    PingerAPIClient.swift          POST /v1/activate/mint, GET /v1/activate/status
    ActivationModels.swift         NotifierPlatform, LoginCodeSession, ActivationStatus, ApprovedLogin
    ActivationViewModel.swift      Log In state machine (mint, poll, approve, expire)
    NotificationPayload.swift      PingerNotification and the APNs userInfo parser
    NotificationRegistrationStore.swift  Session and push token storage, recent notifications
  Sources/PingerNotifierUI/      Shared SwiftUI for every platform (second library product)
    AppCopy.swift                  All user-facing text, plus the usepinger.com links
    NotificationPermissionStatus.swift  Permission status and On/Off labels
    NotificationViews.swift        NotificationRow, RecentNotificationsSection, AboutSection
    LoginCodeCard.swift            Login Code, countdown, optional Copy button
  Tests/PingerNotifierCoreTests/ Unit tests (URLProtocol mocks, no network)
  Tests/PingerNotifierUITests/   Copy and label tests (banned terms, dashboard link)
Targets/iOS/
  Sources/                       App, AppDelegate, permission manager, LoginView, NotificationStatusView
  Resources/                     Assets.xcassets, UsePingeriOS.entitlements
  Tests/                         Hosted unit tests for the iOS target
Targets/macOS/                   Native SwiftUI macOS app (not Mac Catalyst)
  Sources/                       App + menus, AppDelegate (NSApplicationDelegateAdaptor),
                                 permission manager, LoginView, NotificationStatusView
  Resources/                     Assets.xcassets, UsePingerMacOS.entitlements
  Tests/                         Hosted unit tests for the macOS target
scripts/build-and-test.sh        Builds and tests every target
```

Neither package product uses UIKit or AppKit, and both build with Swift 6 strict concurrency
for iOS, watchOS, tvOS, and macOS. Put shared views and copy in `PingerNotifierUI`. Anything
that needs `UIApplication`/`NSApplication`, a pasteboard, or the system permission prompt
stays in `Targets/<platform>/Sources`.

### Copy rules

- Say "notification", never "alert", in UI copy.
- A *Pinger client* sends pings on a timer. This app is a *notifier*: it receives
  notifications. Don't use the two terms interchangeably.
- Sign-in uses the 6-character **Login Code** and a **Log In** button.
- Notification states are On, Paused, and Off.
- Ping intervals and device management live on usepinger.com. Link to
  https://usepinger.com/dashboard instead of duplicating them.

`AppCopyTests` and the iOS and macOS `copyUsesProductTerms` tests fail if copy uses a banned term.

## How Log In works

1. The app calls `POST https://api.usepinger.com/v1/activate/mint` and shows a 6-character
   Login Code, like `ABC-234`. It expires in 5 minutes.
2. You go to [usepinger.com/activate](https://usepinger.com/activate), sign in, enter the
   code, and tap **Log In**.
3. The app polls `GET /v1/activate/status` every 3 seconds with
   `Authorization: Bearer <pollToken>` until the status is `approved` or `expired`.
4. On `approved`, the app gets a Firebase custom token, saves the session, and uploads its
   push token.

## Build and test

Requires Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`). No signing identity is needed; every command passes
`CODE_SIGNING_ALLOWED=NO`.

Build and test everything in one go:

```sh
scripts/build-and-test.sh                  # regenerate, package tests, every app target
SKIP_TESTS=1 scripts/build-and-test.sh     # build only
IOS_SIMULATOR="iPhone 17 Pro" scripts/build-and-test.sh
```

It runs `xcodegen generate`, `swift test` for the package, builds the package for iOS,
watchOS, tvOS, and macOS, then builds and tests each app target enabled in `project.yml`
(the watchOS and tvOS app targets are skipped until they're uncommented).

The individual commands:

```sh
# Regenerate the Xcode project after changing project.yml or adding/removing files
xcodegen generate

# Core package tests
(cd Packages/PingerNotifierCore && swift test)

# Build the iOS app
xcodebuild -project UsePinger.xcodeproj -scheme UsePingeriOS \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

# iOS tests
xcodebuild -project UsePinger.xcodeproj -scheme UsePingeriOS \
  -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO test

# Build the macOS app
xcodebuild -project UsePinger.xcodeproj -scheme UsePingerMacOS \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build

# macOS tests (hosted in the app, run on this Mac)
xcodebuild -project UsePinger.xcodeproj -scheme UsePingerMacOS \
  -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO test

# Shared package on another platform (watchOS Simulator, tvOS Simulator, macOS)
(cd Packages/PingerNotifierCore && xcodebuild -scheme PingerNotifierCore-Package \
  -destination 'generic/platform=watchOS Simulator' CODE_SIGNING_ALLOWED=NO build)
```

## macOS

`UsePingerMacOS` is a native SwiftUI app for macOS 14 and later (bundle ID
`com.usepinger.notifier.macos`). It's a notifier like the iOS app, never a Pinger client, and
it reuses `PingerNotifierCore` and `PingerNotifierUI`, so Log In, copy, and the notification
list behave the same. Only the AppKit pieces live in `Targets/macOS/Sources`:

- `AppDelegate` is attached with `@NSApplicationDelegateAdaptor`. It receives the APNs token in
  `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)` and is the
  `UNUserNotificationCenterDelegate` for incoming notifications.
- `NotificationPermissionManager` registers with `NSApplication` and opens
  System Settings > Notifications when notifications are off.
- Log In mints with `platform: "macos"`. The Copy button uses `NSPasteboard`.
- One window (default 520×680, minimum 440×520). Closing it keeps the app running; the Dock
  icon or Window > Use Pinger reopens it. File > New Window is removed, Sign Out is in the
  app menu, and Help > Open usepinger.com opens the dashboard in the default browser.
- `UsePingerMacOS.entitlements` has `com.apple.developer.aps-environment` (macOS uses this key,
  not `aps-environment`), `com.apple.security.app-sandbox`, and
  `com.apple.security.network.client`. Hardened Runtime is on. Signing is Automatic with an
  empty `DEVELOPMENT_TEAM`; with `CODE_SIGNING_ALLOWED=NO` the entitlements are ignored, so
  push registration only works in a signed build.

Devices are added and managed on usepinger.com, not in the app.

## Adding watchOS or tvOS

`project.yml` has commented templates for `UsePingerWatchOS` and `UsePingerTVOS`. Each one
links both products of the `PingerNotifierCore` package.

1. Create `Targets/<platform>/Sources`, `Resources`, and `Tests`.
2. Add a SwiftUI `@main` app that builds an `ActivationViewModel` and a
   `NotificationRegistrationStore`, the same way `Targets/iOS/Sources/AppEnvironment.swift` and
   `Targets/macOS/Sources/AppEnvironment.swift` do. Reuse `LoginCodeCard`,
   `RecentNotificationsSection`, `AboutSection`, and `AppCopy` from `PingerNotifierUI`; write
   only the platform's permission manager and app delegate.
3. Uncomment the template in `project.yml`, run `xcodegen generate`, then
   `scripts/build-and-test.sh` (it picks the new target up automatically).

`NotifierPlatform.current` sends `ios`, `macos`, or `other` (watchOS, tvOS) to the mint
endpoint. No changes to the package or the existing targets are needed.

## Next steps: Firebase and APNs

The app builds and runs without Firebase. Until it's added, Log In completes using the
`uid` from the status response and push tokens are stored locally but not uploaded.

1. **Apple Team ID.** Set `DEVELOPMENT_TEAM` in `project.yml` (or in Xcode under
   Signing & Capabilities), then run `xcodegen generate`.
2. **APNs key.** In the Apple Developer portal, create an APNs auth key (`.p8`). Upload it in
   the Firebase console under Project Settings > Cloud Messaging with its Key ID and your
   Team ID. Never commit the `.p8` file (it's in `.gitignore`).
3. **GoogleService-Info.plist.** Register the iOS app `com.usepinger.notifier` and the macOS
   app `com.usepinger.notifier.macos` in Firebase, download each `GoogleService-Info.plist`,
   and put them in `Targets/iOS/Resources/` and `Targets/macOS/Resources/`. They're
   gitignored, so each developer adds their own copy.
4. **Firebase SDK.** Add `firebase-ios-sdk` (FirebaseAuth, FirebaseMessaging) under
   `packages:` in `project.yml` and to the `UsePingeriOS` and `UsePingerMacOS` dependencies.
5. **Wire it up.**
   - Implement `AuthTokenExchanging` with `Auth.auth().signIn(withCustomToken:)`
     (example in `NotificationRegistrationStore.swift`).
   - Implement `PushTokenUploading` to save the APNs/FCM token for the signed-in user.
   - Pass both to `AppEnvironment` and call `FirebaseApp.configure()` in each `AppDelegate`.
6. **Release builds.** Change `aps-environment` in `UsePingeriOS.entitlements` and
   `com.apple.developer.aps-environment` in `UsePingerMacOS.entitlements` from `development`
   to `production` for TestFlight, App Store, and notarized builds.

## Push payload

`PingerNotification` reads the standard `aps.alert` title and body, plus these optional keys:
`alertId`, `deviceName`, and `status` (`down` or `up`). Unknown keys are kept in
`rawUserInfo`.

The backend (`functions/src/push-notifications/fcm.ts` in the website repo) currently sends
`deviceId`, `eventType`, `status`, and `url` as data keys, and `type: "test"` on test
notifications. It doesn't send `deviceName` or `alertId` yet, so the row subtitle shows only
the status and the ID falls back to the FCM message ID.
