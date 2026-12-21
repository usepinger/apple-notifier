# Use Pinger — Apple Notifier

The Apple app for [Pinger](https://usepinger.com). It receives alerts from your Pinger clients
and shows them on your iPhone. It doesn't send pings and isn't a monitored device.
Ping intervals are set on usepinger.com.

iOS ships first. watchOS, tvOS, and macOS share the same core package and add without moving
anything.

## Layout

```
project.yml                      XcodeGen spec (source of truth for the Xcode project)
UsePinger.xcodeproj              Generated from project.yml. Don't edit by hand.
Packages/PingerNotifierCore/     Shared Swift package (iOS 17, watchOS 10, tvOS 17, macOS 14)
  Sources/PingerNotifierCore/
    PingerAPIClient.swift          POST /v1/activate/mint, GET /v1/activate/status
    ActivationModels.swift         NotifierPlatform, LoginCodeSession, ActivationStatus, ApprovedLogin
    ActivationViewModel.swift      Log In state machine (mint, poll, approve, expire)
    NotificationPayload.swift      PingerAlert and the APNs userInfo parser
    NotificationRegistrationStore.swift  Session and push token storage, Firebase hooks
  Tests/PingerNotifierCoreTests/ Unit tests (URLProtocol mocks, no network)
Targets/iOS/
  Sources/                       App, AppDelegate, permissions, LoginView, NotificationStatusView
  Resources/                     Assets.xcassets, UsePingeriOS.entitlements
  Tests/                         Hosted unit tests for the iOS target
```

The core package has no UIKit or AppKit code and builds with Swift 6 strict concurrency.
Platform UI lives in `Targets/<platform>/`.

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
(`brew install xcodegen`).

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
```

## Adding watchOS, tvOS, or macOS

`project.yml` has commented templates for `UsePingerWatchOS`, `UsePingerTVOS`, and
`UsePingerMacOS`. Each one links the same `PingerNotifierCore` package.

1. Create `Targets/<platform>/Sources`, `Resources`, and `Tests`.
2. Add a SwiftUI `@main` app that builds an `ActivationViewModel` and a
   `NotificationRegistrationStore`, the same way `Targets/iOS/Sources/AppEnvironment.swift` does.
3. Uncomment the template in `project.yml` and run `xcodegen generate`.

`NotifierPlatform.current` sends `ios`, `macos`, or `other` (watchOS, tvOS) to the mint
endpoint. No changes to the package or the iOS target are needed.

## Next steps: Firebase and APNs

The app builds and runs without Firebase. Until it's added, Log In completes using the
`uid` from the status response and push tokens are stored locally but not uploaded.

1. **Apple Team ID.** Set `DEVELOPMENT_TEAM` in `project.yml` (or in Xcode under
   Signing & Capabilities), then run `xcodegen generate`.
2. **APNs key.** In the Apple Developer portal, create an APNs auth key (`.p8`). Upload it in
   the Firebase console under Project Settings > Cloud Messaging with its Key ID and your
   Team ID. Never commit the `.p8` file (it's in `.gitignore`).
3. **GoogleService-Info.plist.** Register the iOS app `com.usepinger.notifier` in Firebase,
   download `GoogleService-Info.plist`, and put it in `Targets/iOS/Resources/`. It's
   gitignored, so each developer adds their own copy.
4. **Firebase SDK.** Add `firebase-ios-sdk` (FirebaseAuth, FirebaseMessaging) under
   `packages:` in `project.yml` and to the `UsePingeriOS` dependencies.
5. **Wire it up.**
   - Implement `AuthTokenExchanging` with `Auth.auth().signIn(withCustomToken:)`
     (example in `NotificationRegistrationStore.swift`).
   - Implement `PushTokenUploading` to save the APNs/FCM token for the signed-in user.
   - Pass both to `AppEnvironment` and call `FirebaseApp.configure()` in `AppDelegate`.
6. **Release builds.** Change `aps-environment` in `UsePingeriOS.entitlements` from
   `development` to `production` for TestFlight and App Store builds.

## Push payload

`PingerAlert` reads the standard `aps.alert` title and body, plus these optional keys:
`alertId`, `deviceName`, and `status` (`down` or `up`). Unknown keys are kept in
`rawUserInfo`.
