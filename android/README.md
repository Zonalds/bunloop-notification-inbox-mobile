# Bunloop App Inbox for Android

Show account alerts, announcements, and workflow updates in a native Kotlin Inbox. The view applies your saved Bunloop design and catches up automatically when the app reconnects.

[Open Bunloop](https://app.bunloop.com/widget#app-inbox) · [Maven Central](https://central.sonatype.com/artifact/com.bunloop/notification-inbox) · [Installation docs](https://app.bunloop.com/docs/notification-inbox#mobile-inbox)

## Install

Add `mavenCentral()` to your Gradle repositories and the dependency to your app module. The SDK supports Android 8.0 or later.

```kotlin
dependencies {
    implementation("com.bunloop:notification-inbox:0.1.0-beta.4")
}
```

Add `<uses-permission android:name="android.permission.INTERNET" />` to your app manifest.

## Identify and show the Inbox

Copy your public **App ID** from **Widget → App inbox → Installation**. Set up the [identity endpoint](https://app.bunloop.com/docs/notification-inbox#identify) to validate your app’s existing access token.

```kotlin
import com.bunloop.inbox.BunloopInboxClient
import com.bunloop.inbox.BunloopInboxView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

val inbox = BunloopInboxClient(
    appId = "YOUR_INBOX_APP_ID",
    identityEndpoint = "https://your-app.example/api/inbox/identify",
)
withContext(Dispatchers.IO) {
    inbox.identify(contactId = contactId, accessToken = appAccessToken)
}

// Add the native View to your signed-in Activity.
setContentView(BunloopInboxView(this, inbox))
```

With Jetpack Compose, add the identified Inbox client to a signed-in composable.

```kotlin
import androidx.compose.runtime.Composable
import androidx.compose.ui.viewinterop.AndroidView

@Composable
fun InboxScreen(inbox: BunloopInboxClient) {
    AndroidView(factory = { context -> BunloopInboxView(context, inbox) })
}
```

Use `email = verifiedEmail` to identify by verified email. Call `identify` again when your app renews the access token. Remove the view and call `inbox.reset()` off the main thread before signing out.

Pass the optional route handler to open app routes from notifications. Return `true` when the requested route opens.

Pass a `BunloopInboxColorMode` to the view to follow your app’s theme.
