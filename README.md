# Bunloop App Inbox for iOS

Show account alerts, announcements, and workflow updates in a native SwiftUI Inbox. The view uses your saved Bunloop design and catches up automatically when the app reconnects.

[Open Bunloop](https://app.bunloop.com/widget#app-inbox) · [Installation docs](https://app.bunloop.com/docs/notification-inbox#mobile-inbox) · [Bunloop](https://bunloop.com/)

## Add the package

In Xcode, choose **File → Add Package Dependencies**. Enter the package URL and choose the `0.1.0-beta.4` version.

```text
https://github.com/Zonalds/bunloop-notification-inbox-mobile
```

Add the **BunloopInbox** product to your iOS target. The package supports iOS 16 and later.

## Identify and show the Inbox

Copy your public **App ID** from **Widget → App inbox → Installation**. Set up the [identity endpoint](https://app.bunloop.com/docs/notification-inbox#identify) to validate your app’s existing access token.

```swift
import BunloopInbox
import SwiftUI

let inbox = try BunloopInboxClient(
    appID: "YOUR_INBOX_APP_ID",
    identityEndpoint: URL(string: "https://your-app.example/api/inbox/identify")!
)
try await inbox.identify(.contactID(contactID), accessToken: appAccessToken)

// Present from your signed-in SwiftUI app.
BunloopInboxView(inbox: inbox)
```

In UIKit, present `UIHostingController(rootView: BunloopInboxView(inbox: inbox))`. Use `.email(verifiedEmail)` to identify by verified email. Call `identify` again when your app renews the access token. Remove the view and await `inbox.reset()` before signing out.

Pass `onRoute` to open app routes from notifications. Return `true` when the requested route opens.

Pass `mode: .light`, `mode: .dark`, or `mode: .system` to the view to follow your app’s theme.
