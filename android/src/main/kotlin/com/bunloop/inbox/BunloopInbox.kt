package com.bunloop.inbox

import java.net.HttpURLConnection
import java.net.URI
import java.net.URLEncoder
import java.time.Instant
import java.util.UUID
import org.json.JSONObject

class InboxRequestException(
    val status: Int,
    val code: String,
    message: String,
) : java.io.IOException(message)

/**
 * A signed-in App Inbox session. Run calls on a background dispatcher.
 * The identity provider exchanges a challenge through the host's own backend.
 */
class BunloopInboxClient(
    apiBase: String,
    appId: String,
    private val identityProvider: (challenge: String) -> String,
) {
    private val endpoint: String
    private var grant: JSONObject? = null
    private var closed = false

    init {
        val uri = URI(apiBase)
        require(uri.scheme == "https" && uri.host != null && uri.rawUserInfo == null &&
            uri.rawPath.isEmpty() && uri.rawQuery == null && uri.rawFragment == null) {
            "Use an exact HTTPS Bunloop API origin."
        }
        require(appId.matches(Regex("napp_[a-f0-9]{32}"))) { "Use a public notification App ID." }
        endpoint = "$apiBase/api/v1/notifications/mobile/$appId/"
    }

    private fun call(
        operation: String,
        method: String = "GET",
        token: String? = null,
        body: JSONObject? = null,
    ): JSONObject {
        val connection = URI(endpoint + operation).toURL().openConnection() as HttpURLConnection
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

    private fun connect(): JSONObject {
        check(!closed) { "Create an Inbox client for the next sign-in." }
        val previous = grant
        if (previous != null && Instant.parse(previous.getString("expiresAt")).isAfter(Instant.now().plusSeconds(30))) return previous
        val challenge = call("bootstrap", method = "POST").getString("challenge")
        val session = call("session", method = "POST", token = previous?.getString("token"),
            body = JSONObject().put("challenge", challenge).put("assertion", identityProvider(challenge)))
        grant = session
        return session
    }

    private fun request(operation: String, method: String = "GET", body: JSONObject? = null) =
        call(operation, method, connect().getString("token"), body)

    private fun query(operation: String, values: Map<String, String?>): String {
        val encoded = values.entries.mapNotNull { (key, value) ->
            value?.let { "$key=${URLEncoder.encode(it, "UTF-8")}" }
        }.joinToString("&")
        return if (encoded.isEmpty()) operation else "$operation?$encoded"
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
        grant?.let { call("inboxReset", "POST", it.getString("token")) }
        grant = null
    }
}
