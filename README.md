# Bunloop App Inbox for iOS

Show account alerts, announcements, and workflow updates in a native SwiftUI Inbox. The view uses your saved Bunloop design and catches up automatically when the app reconnects.

[Open Bunloop](https://app.bunloop.com/widget#app-inbox) · [Installation docs](https://bunloop.com/docs/app-inbox/mobile#swift) · [Bunloop](https://bunloop.com/)

![Compact App Inbox preview with an unread billing notification](https://bunloop.com/product/guides/app-inbox-test-notification.webp)

[View notification details](https://bunloop.com/product/guides/app-inbox-notification-details.webp) · [Full installation guide](https://bunloop.com/help/set-up-app-inbox/swiftui)

For cards, banners, and rich modals, use the [Bunloop In-app Messages SDK](https://github.com/Zonalds/bunloop-in-app-messages-mobile). If you installed the in-app overlay from this repository’s beta.6 release, see the [migration guide](https://bunloop.com/help/identify-in-app-message-recipients#existing-installations).

## Add the package

In Xcode, choose **File → Add Package Dependencies**. Enter the package URL and choose version `0.1.0-beta.5`.

```text
https://github.com/Zonalds/bunloop-notification-inbox-mobile
```

Add the **BunloopInbox** product to your iOS target. The package supports iOS 16 and later.

## Identify and show the Inbox

Copy your public **App ID** from **Widget → App inbox → Installation**. Connect `getInboxToken` once to your existing authenticated session flow. In this example, `appAuth` is your app’s auth client. After sign-in, identify with the contact ID or verified email. The SDK fetches fresh proof on renewal. See [how to connect your sign-in](https://bunloop.com/help/connect-app-inbox-identity).

```swift
import BunloopInbox
import SwiftUI

let inbox = try BunloopInboxClient(
    appID: "YOUR_INBOX_APP_ID",
    getInboxToken: { try await appAuth.refreshSession().inboxToken }
)
try await inbox.identify(.contactID(contactID))
// Or use: try await inbox.identify(.email(verifiedEmail))

// Present from your signed-in SwiftUI app.
BunloopInboxView(inbox: inbox)
```

In UIKit, present `UIHostingController(rootView: BunloopInboxView(inbox: inbox))`. Remove the view and await `inbox.reset()` before signing out.

Pass `onRoute` to open app routes from notifications. Return `true` when the requested route opens.

Pass `mode: .light`, `mode: .dark`, or `mode: .system` to the view to follow your app’s theme.

## Authentication options

If your app manages Inbox tokens directly, call `identify(token: inboxToken)` and optionally supply `getToken` for renewal.

If your backend already verifies the app’s access token through a dedicated route, you can configure the optional `identityEndpoint` for that flow. See the [sign-in setup guide](https://bunloop.com/help/connect-app-inbox-identity#optional-identity-endpoint) and [security guidelines](https://bunloop.com/docs/app-inbox/identity#security).
