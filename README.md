# Bunloop App Inbox for Swift

Add this repository as a Swift Package dependency in Xcode. Select the exact
version `0.1.0-beta.1` and add the `BunloopInbox` product to your iOS 16 or
newer app. This beta requires a Bunloop server with the standalone mobile Inbox API.
Compose its recipient data into your own UIKit or SwiftUI screen.

```swift
import BunloopInbox
import Foundation

let inbox = try BunloopInboxClient(
    apiBase: URL(string: "https://app.bunloop.com")!,
    appID: notificationAppID,
    identityProvider: { challenge in
        try await hostBackend.issueAssertion(challenge: challenge)
    }
)
let page = try await inbox.list()
```

Use `get` for a detail, `design` for workspace defaults, and `summary` for
unread state. Reuse the same operation UUID when retrying an update. Use the
app's authorized route map for action keys and the app's theme or device
appearance when appropriate. Clear the screen and call `try await inbox.reset()`
before ending the host login. Create a new client after switching accounts.

The Android client is available under [android](android/README.md).
