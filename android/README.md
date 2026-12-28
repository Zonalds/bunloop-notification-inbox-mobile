# Bunloop Inbox for Android

Add Maven Central to your Gradle repositories.

```kotlin
implementation("com.bunloop:notification-inbox:0.1.0-beta.3")
```

Identify the signed-in contact, then mount the native Inbox view.

```kotlin
val inbox = BunloopInboxClient(appId = "YOUR_INBOX_APP_ID") { request ->
    hostBackend.issueAssertion(request)
}
withContext(Dispatchers.IO) { inbox.identify(contactId = contactId) }
setContentView(BunloopInboxView(this, inbox))
```

You can use `identify(email = verifiedEmail)` instead. Your authenticated backend
uses the [Inbox identity endpoint](https://app.bunloop.com/docs/notification-inbox#identify).
Declare Android’s Internet permission. The SDK supports Android 8.0 and newer.

The view subscribes while visible and recovers missed notifications on
reconnect. Pass an optional route handler to open destinations in your app.
Remove the view and call `reset()` off the main thread before signing out.
