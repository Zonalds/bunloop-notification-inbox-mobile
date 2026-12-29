# Bunloop App Inbox for iOS

Show account alerts, announcements, and workflow updates in a native SwiftUI Inbox. The view uses your saved Bunloop design and catches up automatically when the app reconnects.

[Open Bunloop](https://app.bunloop.com/widget#app-inbox) · [Installation docs](https://bunloop.com/docs/app-inbox/mobile#swift) · [Bunloop](https://bunloop.com/)

![Compact App Inbox preview with an unread billing notification](https://bunloop.com/product/guides/app-inbox-test-notification.webp)

[View notification details](https://bunloop.com/product/guides/app-inbox-notification-details.webp) · [Full installation guide](https://bunloop.com/help/set-up-app-inbox/swiftui)

[In-app message setup](https://bunloop.com/help/set-up-in-app-messages/ios)

## Add the package

In Xcode, choose **File → Add Package Dependencies**. Enter the package URL and choose version `0.1.0-beta.6`.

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

## Show in-app messages

In **Settings → Messaging → Channels → In-app messages**, choose **Copy App ID** under **Public App ID**. Use the Website and environment you want to test.

![Bunloop Channels settings with the in-app Copy App ID button](https://bunloop.com/product/guides/in-app-message-app-id.png)

Connect `getInboxToken` to your authenticated session function once, then identify by Bunloop contact ID or verified email. If you already identify the contact with the same SDK client, mount the overlay with that client. See the [in-app identity guide](https://bunloop.com/help/identify-in-app-message-recipients#mobile).

![Rich in-app modal with report details and actions in the SwiftUI sample](screenshots/in-app-message.png)

Captured from the SwiftUI sample on the iPhone 16 simulator.

```swift
import BunloopInbox

let inbox = try BunloopInboxClient(
    appID: "YOUR_APP_ID",
    getInboxToken: { try await appAuth.refreshSession().inboxToken }
)
try await inbox.identify(.contactID(user.bunloopContactId))
// Or use: try await inbox.identify(.email(user.verifiedEmail))

// Attach to the signed-in root view.
SignedInApp().bunloopInAppMessages(inbox: inbox)
```

The modifier handles foreground and background transitions. In UIKit, host the SwiftUI view with `UIHostingController`. Pass `onNavigate` to handle an HTTPS link in your app.

Unmount the overlay before awaiting `inbox.reset()` on sign-out. Create a new client when a different account signs in. For a first test, open the app as a contact subscribed to the in-app topic, then trigger a message from Bunloop. The foreground app claims one eligible message at a time. Cards, banners, and modals apply your mobile placement from Appearance. Tap a video block to open its HTTPS source.

[Follow the SwiftUI setup guide](https://bunloop.com/help/set-up-in-app-messages/ios) · [Send a test message](https://bunloop.com/help/send-in-app-messages) · [Troubleshoot delivery](https://bunloop.com/help/troubleshoot-in-app-messages)
