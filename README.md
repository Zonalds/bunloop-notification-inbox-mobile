# Bunloop Inbox for SwiftUI

Add the [BunloopInbox Swift package](https://github.com/Zonalds/bunloop-notification-inbox-mobile).
Identify the signed-in contact and show the Inbox.

```swift
import BunloopInbox

let inbox = try BunloopInboxClient(appID: "YOUR_INBOX_APP_ID") { request in
    try await hostBackend.issueAssertion(request)
}
try await inbox.identify(.contactID(contactID))
BunloopInboxView(inbox: inbox)
```

Use `.email(verifiedEmail)` to identify by email. Your signed-in backend uses the
[Inbox identity endpoint](https://app.bunloop.com/docs/notification-inbox#identify).
The view handles live updates. Remove it and reset the client before signing out.
