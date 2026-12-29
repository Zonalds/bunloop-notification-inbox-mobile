package com.bunloop.inbox

import java.net.HttpURLConnection
import java.net.URI
import java.net.URLEncoder
import java.time.Instant
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject

class InboxRequestException(
    val status: Int,
    val code: String,
    message: String,
) : java.io.IOException(message)

/**
 * A signed-in App Inbox session. Run calls on a background dispatcher.
 */
class BunloopInboxClient(
    private val appId: String,
    private val identityEndpoint: String? = null,
    private val getInboxToken: (() -> String)? = null,
) {
    private val endpoint: String
    private var grant: JSONObject? = null
    private var recipient: Pair<String, String>? = null
    private var accessToken: String? = null
    private var inboxToken: String? = null
    private var getToken: (() -> String)? = null
    private var activeContactId: String? = null
    private var closed = false
    private val inAppLease = UUID.randomUUID().toString()
    private val subscriptions = mutableSetOf<LiveSubscription>()

    init {
        if (identityEndpoint != null) {
            val identity = URI(identityEndpoint)
            require(identity.scheme == "https" && identity.host != null && identity.rawUserInfo == null && identity.rawFragment == null) {
                "Use an HTTPS identity endpoint on your own backend."
            }
        }
        require(appId.matches(Regex("napp_[a-f0-9]{32}"))) { "Use a public notification App ID." }
        endpoint = "https://app.bunloop.com/api/v1/notifications/mobile/$appId/"
    }

    private fun call(
        operation: String,
        method: String = "GET",
        token: String? = null,
        body: JSONObject? = null,
        url: String = endpoint + operation,
    ): JSONObject {
        val connection = URI(url).toURL().openConnection() as HttpURLConnection
        try {
            connection.requestMethod = method
            connection.connectTimeout = 15_000
            connection.readTimeout = 20_000
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.setRequestProperty("Accept", "application/json")
            if (token != null) connection.setRequestProperty("Authorization", "Bearer $token")
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            }
            val status = connection.responseCode
            if (status == 204) return JSONObject()
            if (status !in 200..299) {
                val error = connection.errorStream?.bufferedReader()?.use { runCatching { JSONObject(it.readText()) }.getOrNull() }
                throw InboxRequestException(status, error?.optString("error") ?: "REQUEST_FAILED",
                    error?.optString("message") ?: "Bunloop Inbox request failed.")
            }
            return connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
        } finally {
            connection.disconnect()
        }
    }

    private fun connect(renew: Boolean = false): JSONObject {
        check(!closed) { "Create an Inbox client for the next sign-in." }
        val previous = grant
        if (!renew && previous != null && Instant.parse(previous.getString("expiresAt")).isAfter(Instant.now().plusSeconds(30))) return previous
        val user = recipient
        val usingToken = accessToken == null
        val proof = if (usingToken) {
            val token = inboxToken ?: getToken?.invoke()
            if (token == null || !token.matches(Regex("[a-f0-9]{64}"))) {
                inboxToken = null
                error("Provide a fresh Bunloop Inbox token from your app.")
            }
            inboxToken = token
            JSONObject().put("token", token).apply {
                if (user != null) put("user", JSONObject().put(user.first, user.second))
            }
        } else {
            val host = checkNotNull(identityEndpoint)
            val target = checkNotNull(user)
            val challenge = call("bootstrap", method = "POST").getString("challenge")
            val identity = JSONObject().put("appId", appId).put("challenge", challenge)
                .put("user", JSONObject().put(target.first, target.second))
            val assertion = call("identify", "POST", accessToken, identity, host).getString("assertion")
            JSONObject().put("challenge", challenge).put("assertion", assertion)
        }
        val session = try {
            call("session", method = "POST", token = previous?.getString("token"), body = proof)
        } catch (error: InboxRequestException) {
            if (error.status == 401 || error.code == "RECIPIENT_MISMATCH") inboxToken = null
            throw error
        }
        if (usingToken) {
            inboxToken = null
            val contactId = session.getString("contactId")
            check(activeContactId == null || activeContactId == contactId) { "Create a new Inbox client for the next sign-in." }
            activeContactId = contactId
        }
        grant = session
        return session
    }

    private fun request(operation: String, method: String = "GET", body: JSONObject? = null): JSONObject {
        val token = connect().getString("token")
        return try {
            call(operation, method, token, body)
        } catch (error: InboxRequestException) {
            if (error.status != 401) throw error
            call(operation, method, connect(renew = true).getString("token"), body)
        }
    }

    private fun query(operation: String, values: Map<String, String?>): String {
        val encoded = values.entries.mapNotNull { (key, value) ->
            value?.let { "$key=${URLEncoder.encode(it, "UTF-8")}" }
        }.joinToString("&")
        return if (encoded.isEmpty()) operation else "$operation?$encoded"
    }

    @Synchronized fun identify(token: String? = null, getToken: (() -> String)? = null) {
        check(recipient == null) { "Create a new Inbox client to change identity methods." }
        inboxToken = token
        this.getToken = getToken
        connect(renew = true)
    }

    /** Identify an account using the token provider configured for the signed-in app. */
    @Synchronized fun identify(contactId: String? = null, email: String? = null, accessToken: String? = null) {
        require((contactId == null) != (email == null)) { "Supply a contact ID or email." }
        val next = contactId?.let { "contactId" to it } ?: ("email" to email!!.lowercase())
        check(recipient == null || next == recipient) { "Create a new Inbox client for the next sign-in." }
        if (accessToken == null) {
            val provider = checkNotNull(getInboxToken) { "Set getInboxToken to connect your app’s signed-in session." }
            check(this.accessToken == null && (recipient != null || (inboxToken == null && getToken == null && activeContactId == null))) {
                "Create a new Inbox client to change identity methods."
            }
            getToken = provider
        } else {
            check(identityEndpoint != null && inboxToken == null && getToken == null && activeContactId == null) {
                "Configure an identity endpoint to use your app’s access token."
            }
            require(accessToken.isNotBlank() && !accessToken.contains('\n') && !accessToken.contains('\r')) {
                "Provide your app’s signed-in access token."
            }
            this.accessToken = accessToken
        }
        recipient = next
        connect()
    }

    /** Listener callbacks run on a background thread. Close when the app backgrounds. */
    @Synchronized fun watch(listener: (JSONObject) -> Unit): AutoCloseable {
        return watch(false, listener)
    }

    @Synchronized internal fun watch(includeWakeups: Boolean, listener: (JSONObject) -> Unit): AutoCloseable {
        check(!closed) { "Create an Inbox client for the next sign-in." }
        val subscription = LiveSubscription(includeWakeups, listener)
        subscriptions.add(subscription)
        subscription.start()
        return subscription
    }

    private inner class LiveSubscription(private val includeWakeups: Boolean, private val listener: (JSONObject) -> Unit) : AutoCloseable {
        private val stopped = AtomicBoolean()
        private val executor = Executors.newSingleThreadScheduledExecutor()
        private val client = OkHttpClient.Builder()
            .pingInterval(25, TimeUnit.SECONDS)
            .followRedirects(false)
            .build()
        @Volatile private var socket: WebSocket? = null
        private var deadline: ScheduledFuture<*>? = null
        private var heartbeat: ScheduledFuture<*>? = null
        private var pending: ScheduledFuture<*>? = null
        private var retry = 1L
        private var revision = -1L

        fun start() = submit {
            executor.scheduleWithFixedDelay({ refresh() }, 45, 45, TimeUnit.SECONDS)
            refresh()
            open()
        }

        private fun submit(operation: () -> Unit) {
            if (!stopped.get()) {
                try {
                    executor.execute { if (!stopped.get()) operation() }
                } catch (_: java.util.concurrent.RejectedExecutionException) {}
            }
        }

        private fun ticket(): JSONObject = synchronized(this@BunloopInboxClient) {
            request("realtime")
        }

        private fun refresh() {
            if (stopped.get()) return
            pending?.cancel(false)
            val value = try { summary() } catch (_: Exception) { return }
            val next = value.getLong("revision")
            if (!stopped.get() && (includeWakeups || next > revision)) {
                revision = next
                runCatching { listener(value) }
            }
            if (!stopped.get() && value.optBoolean("pending"))
                pending = executor.schedule({ refresh() }, 250, TimeUnit.MILLISECONDS)
        }

        private fun open() {
            val ticket = try { ticket() } catch (_: Exception) {
                reschedule()
                return
            }
            if (stopped.get()) return
            val gateway = ticket.optString("transport") == "apiGateway"
            val peer = client.newWebSocket(
                Request.Builder().url(ticket.getString("url"))
                    .header("Origin", ticket.getString("origin")).build(),
                object : WebSocketListener() {
                    override fun onOpen(webSocket: WebSocket, response: Response) {
                        if (gateway) webSocket.send("""{"type":"hello"}""")
                    }
                    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) =
                        submit { if (socket === webSocket) reschedule() }
                    override fun onClosed(webSocket: WebSocket, code: Int, reason: String) =
                        submit { if (socket === webSocket) reschedule() }
                    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) =
                        submit { if (socket === webSocket) reschedule() }
                    override fun onMessage(webSocket: WebSocket, text: String) = submit {
                        if (socket !== webSocket) return@submit
                        val frame = try { JSONObject(text) } catch (_: Exception) { return@submit }
                        when (frame.optString("type")) {
                            "ready" -> {
                                retry = 1
                                deadline?.cancel(false)
                                val expires = frame.optLong("leaseExpiresAt", ticket.getLong("expiresAt"))
                                val delay = (expires - System.currentTimeMillis() - 20_000).coerceAtLeast(1000)
                                deadline = executor.schedule({ reschedule() }, delay, TimeUnit.MILLISECONDS)
                                if (gateway && heartbeat == null) {
                                    heartbeat = executor.scheduleAtFixedRate({
                                        webSocket.send(JSONObject().put("type", "ping").put("id", UUID.randomUUID().toString()).toString())
                                    }, 25, 25, TimeUnit.SECONDS)
                                }
                                refresh()
                            }
                            "changed" -> refresh()
                        }
                    }
                },
            )
            socket = peer
            if (stopped.get()) peer.cancel()
            else deadline = executor.schedule({ reschedule() }, 10, TimeUnit.SECONDS)
        }

        private fun reschedule() {
            deadline?.cancel(false)
            heartbeat?.cancel(false)
            heartbeat = null
            socket?.cancel()
            socket = null
            if (stopped.get()) return
            refresh()
            val delay = retry
            retry = (retry * 2).coerceAtMost(15)
            executor.schedule({ open() }, delay, TimeUnit.SECONDS)
        }

        override fun close() {
            if (!stopped.compareAndSet(false, true)) return
            socket?.cancel()
            executor.shutdownNow()
            client.dispatcher.executorService.shutdown()
            client.connectionPool.evictAll()
            synchronized(this@BunloopInboxClient) { subscriptions.remove(this) }
        }
    }

    @Synchronized internal fun claimInApp(): JSONObject? =
        request("inApp", "POST", JSONObject().put("leaseId", inAppLease)).optJSONObject("message")

    @Synchronized internal fun recordInApp(id: String, event: String) {
        request("inAppEvents", "POST", JSONObject().put("id", id).put("event", event).put("leaseId", inAppLease))
    }

    @Synchronized fun design(): JSONObject = request("design")

    @Synchronized fun list(filter: String = "all", category: String? = null, cursor: String? = null, limit: Int? = null): JSONObject =
        request(query("inbox", mapOf("filter" to filter, "category" to category, "cursor" to cursor, "limit" to limit?.toString())))

    @Synchronized fun get(itemId: UUID): JSONObject =
        request(query("item", mapOf("itemId" to itemId.toString()))).getJSONObject("item")

    @Synchronized fun summary(): JSONObject = request("summary")

    @Synchronized fun update(type: String, operationId: UUID, itemId: UUID? = null, value: Boolean? = null): JSONObject =
        request("actions", "POST", JSONObject().put("type", type).put("operationId", operationId.toString())
            .put("itemId", itemId?.toString()).put("value", value))

    @Synchronized fun preferences(): JSONObject = request("preferences")

    @Synchronized fun setPreference(category: String, enabled: Boolean): JSONObject =
        request("preferences", "POST", JSONObject().put("category", category).put("enabled", enabled))

    @Synchronized fun reset() {
        closed = true
        accessToken = null
        inboxToken = null
        getToken = null
        recipient = null
        subscriptions.toList().forEach { it.close() }
        grant?.let { call("inboxReset", "POST", it.getString("token")) }
        grant = null
    }
}
