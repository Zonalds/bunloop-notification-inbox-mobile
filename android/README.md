# Bunloop App Inbox for Android

Use `BunloopInboxClient` from the `com.bunloop:notification-inbox` library.
This client targets Android 8.0 (API 26) or newer. Declare the Internet
permission. Call the client on a background dispatcher.

```kotlin
val inbox = BunloopInboxClient("https://app.bunloop.com", notificationAppId) { challenge ->
    hostBackend.issueAssertion(challenge)
}
val page = withContext(Dispatchers.IO) { inbox.list() }
```

The methods return JSON with the same fields as the [App Inbox API](https://app.bunloop.com/docs/notification-inbox#headless-api).
Use `get` for an item, `design` for workspace defaults, `summary` for the
unread count, `update` to change status and `preferences`/`setPreference`
for categories. Generate one operation UUID per action and retain it through
retries. Use the host's own theme and route map. Clear any rendered Inbox and
await `reset` before switching accounts. Use a new client for the next login.
