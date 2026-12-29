# Bunloop App Inbox for Android

Show account alerts, announcements, and workflow updates in a native Kotlin Inbox. The view applies your saved Bunloop design and catches up automatically when the app reconnects.

[Open Bunloop](https://app.bunloop.com/widget#app-inbox) · [Maven Central](https://central.sonatype.com/artifact/com.bunloop/notification-inbox) · [Installation docs](https://bunloop.com/docs/app-inbox/mobile#android)

![Compact App Inbox preview with an unread billing notification](https://bunloop.com/product/guides/app-inbox-test-notification.webp)

[View notification details](https://bunloop.com/product/guides/app-inbox-notification-details.webp) · [Full installation guide](https://bunloop.com/help/set-up-app-inbox/android)

[In-app message setup](https://bunloop.com/help/set-up-in-app-messages/android)

## Install

Add `mavenCentral()` to your Gradle repositories and the dependency to your app module. The SDK supports Android 8.0 or later.

```kotlin
dependencies {
    implementation("com.bunloop:notification-inbox:0.1.0-beta.6")
}
```

Add `<uses-permission android:name="android.permission.INTERNET" />` to your app manifest.

## Identify and show the Inbox

Copy your public **App ID** from **Widget → App inbox → Installation**. Connect `getInboxToken` once to your existing authenticated session flow. In this example, `appAuth` is your app’s auth client. After sign-in, identify with the contact ID or verified email. The SDK fetches fresh proof on renewal. See [how to connect your sign-in](https://bunloop.com/help/connect-app-inbox-identity).

```kotlin
import com.bunloop.inbox.BunloopInboxClient
import com.bunloop.inbox.BunloopInboxView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

val inbox = BunloopInboxClient(
    appId = "YOUR_INBOX_APP_ID",
    getInboxToken = { appAuth.refreshSessionBlocking().inboxToken },
)
withContext(Dispatchers.IO) {
    inbox.identify(contactId = contactId)
    // Or use: inbox.identify(email = verifiedEmail)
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

Remove the view and call `inbox.reset()` off the main thread before signing out.

Pass the optional route handler to open app routes from notifications. Return `true` when the requested route opens.

Pass a `BunloopInboxColorMode` to the view to follow your app’s theme.

## Authentication options

If your app manages Inbox tokens directly, call `identify(token = inboxToken)` and optionally supply `getToken` for renewal.

If your backend already verifies the app’s access token through a dedicated route, you can configure the optional `identityEndpoint` for that flow. See the [sign-in setup guide](https://bunloop.com/help/connect-app-inbox-identity#optional-identity-endpoint) and [security guidelines](https://bunloop.com/docs/app-inbox/identity#security).

## Show in-app messages

In **Settings → Messaging → Channels → In-app messages**, choose **Copy App ID** under **Public App ID**. Use the Website and environment you want to test.

![Bunloop Channels settings with the in-app Copy App ID button](https://bunloop.com/product/guides/in-app-message-app-id.png)

Connect `getInboxToken` to your authenticated session function once, then identify by Bunloop contact ID or verified email. If you already identify the contact with the same SDK client, mount the overlay with that client. See the [in-app identity guide](https://bunloop.com/help/identify-in-app-message-recipients#mobile).

![Rich in-app modal with report details and actions in the Android sample](screenshots/in-app-message.png)

Captured from the native Android sample on the Android 15 emulator.

```kotlin
import android.widget.FrameLayout
import com.bunloop.inbox.BunloopInAppMessages
import com.bunloop.inbox.BunloopInboxClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

val inbox = BunloopInboxClient(
    appId = "YOUR_APP_ID",
    getInboxToken = { appAuth.refreshSessionBlocking().inboxToken },
)
withContext(Dispatchers.IO) {
    inbox.identify(contactId = user.bunloopContactId)
    // Or use: inbox.identify(email = user.verifiedEmail)
}

val overlay = BunloopInAppMessages(this, inbox)
root.addView(overlay, FrameLayout.LayoutParams(-1, -1))
```

Here `root` is your signed-in Activity’s root `FrameLayout`. In a Compose Activity, add the overlay to the Activity’s root frame after setting up Compose. Use `View.GONE` on screens such as checkout. Pass an optional navigation callback to handle HTTPS links yourself.

Remove the overlay and call `inbox.reset()` off the main thread before sign-out. Create a new client when a different account signs in. For a first test, open the app as a contact subscribed to the in-app topic, then trigger a message from Bunloop. The foreground app claims one eligible message at a time. Cards, banners, and modals apply your mobile placement from Appearance. Tap a video block to open its HTTPS source.

[Follow the Android setup guide](https://bunloop.com/help/set-up-in-app-messages/android) · [Send a test message](https://bunloop.com/help/send-in-app-messages) · [Troubleshoot delivery](https://bunloop.com/help/troubleshoot-in-app-messages)
