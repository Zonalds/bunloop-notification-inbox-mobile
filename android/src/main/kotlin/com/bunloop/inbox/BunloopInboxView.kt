package com.bunloop.inbox

import android.app.AlertDialog
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.View
import android.widget.Button
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ExecutorService

enum class BunloopInboxColorMode { LIGHT, DARK, SYSTEM }

/** A self-contained Inbox screen. Attach after identifying the signed-in contact. */
class BunloopInboxView(
    context: Context,
    private val inbox: BunloopInboxClient,
    private val mode: BunloopInboxColorMode? = null,
    private val onRoute: ((String) -> Boolean)? = null,
) : LinearLayout(context) {
    private val heading = TextView(context)
    private val rows = LinearLayout(context)
    private val categoryTabs = LinearLayout(context)
    private var design: JSONObject? = null
    private var category: String? = null
    private var dark = false
    private var accent = 0xff286275.toInt()
    private var ink = 0xff17191b.toInt()
    private var attached = false
    private var watch: AutoCloseable? = null
    private var worker: ExecutorService? = null
    private var nextCursor: String? = null
    private var unreadCount = 0
    private var displayed = emptyList<JSONObject>()
    private var details: AlertDialog? = null

    init {
        orientation = VERTICAL
        heading.textSize = 22f
        heading.setTypeface(null, Typeface.BOLD)
        heading.setPadding(dp(16), dp(12), dp(16), dp(12))
        addView(heading)
        addView(HorizontalScrollView(context).apply { addView(categoryTabs) })
        applyDesign(null)
        rows.orientation = VERTICAL
        addView(ScrollView(context).apply { addView(rows) }, LayoutParams(-1, 0, 1f))
        showLoading()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        attached = true
        start()
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility == View.VISIBLE && attached) start() else stop()
    }

    override fun onDetachedFromWindow() {
        attached = false
        stop()
        details?.dismiss()
        super.onDetachedFromWindow()
    }

    private fun start() {
        if (worker != null || windowVisibility != View.VISIBLE) return
        val active = Executors.newSingleThreadExecutor()
        worker = active
        val selectedCategory = category
        active.execute {
            val preferences = runCatching { inbox.design() }.getOrNull()
            post { if (worker === active) applyDesign(preferences) }
            try {
                val live = inbox.watch { post { if (worker === active) backgroundRefresh() } }
                post { if (worker === active) watch = live else live.close() }
                val page = inbox.list(category = selectedCategory)
                post { if (worker === active && category == selectedCategory) render(page, append = false) }
            } catch (_: Exception) {
                post { if (worker === active && category == selectedCategory) showError() }
            }
        }
    }

    private fun stop() {
        watch?.close()
        watch = null
        worker?.shutdownNow()
        worker = null
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density + .5f).toInt()

    private fun applyDesign(value: JSONObject?) {
        design = value
        val appearance = value?.optJSONObject("appearance")
        dark = when (mode?.name?.lowercase() ?: appearance?.optString("mode")) {
            "dark" -> true
            "light" -> false
            else -> resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        }
        ink = if (dark) 0xfff5f6f7.toInt() else 0xff17191b.toInt()
        accent = runCatching { Color.parseColor(appearance?.optString("accent") ?: "#286275") }
            .getOrDefault(0xff286275.toInt())
        setBackgroundColor(if (dark) 0xff16181b.toInt() else Color.WHITE)
        heading.setTextColor(ink)
        drawTabs()
        setHeading()
    }

    private fun setHeading() {
        val title = design?.optString("title")?.takeIf { it.isNotBlank() } ?: "Notifications"
        val badge = design?.optJSONObject("features")?.optBoolean("unreadBadge", true) ?: true
        heading.text = if (unreadCount > 0 && badge) "$title · $unreadCount unread" else title
    }

    private fun drawTabs() {
        categoryTabs.removeAllViews()
        val tabs = design?.optJSONArray("tabs") ?: return
        if (tabs.length() == 0) return
        fun addTab(label: String, value: String?) {
            categoryTabs.addView(Button(context).apply {
                text = label
                setTextColor(ink)
                if (category == value) background = GradientDrawable().apply {
                    setColor(Color.TRANSPARENT)
                    setStroke(dp(2), accent)
                    setCornerRadius(dp(6).toFloat())
                }
                isSelected = category == value
                setOnClickListener {
                    category = value
                    displayed = emptyList()
                    drawTabs()
                    showLoading()
                    backgroundRefresh()
                }
            })
        }
        addTab("All", null)
        for (i in 0 until tabs.length()) {
            val tab = tabs.getJSONObject(i)
            addTab(tab.getString("label"), tab.getString("category"))
        }
    }

    private fun showLoading() {
        setHeading()
        rows.removeAllViews()
        for (index in 0..3) {
            rows.addView(LinearLayout(context).apply {
                orientation = VERTICAL
                setPadding(dp(16), dp(11), dp(16), dp(11))
                for (width in listOf(if (index % 2 == 0) 160 else 205, 100)) {
                    addView(View(context).apply {
                        background = GradientDrawable().apply {
                            setColor(0x22888888)
                            setCornerRadius(dp(3).toFloat())
                        }
                    }, LayoutParams(dp(width), dp(9)).apply { bottomMargin = dp(7) })
                }
            })
        }
        rows.contentDescription = "Loading notifications"
    }

    private fun showError() {
        rows.removeAllViews()
        rows.contentDescription = null
        rows.addView(Button(context).apply {
            text = "Couldn’t load notifications. Retry"
            setOnClickListener { showLoading(); backgroundRefresh() }
        })
    }

    private fun backgroundRefresh(cursor: String? = null) {
        val active = worker ?: return
        val selectedCategory = category
        active.execute {
            val result = runCatching { inbox.list(category = selectedCategory, cursor = cursor) }
            post {
                if (worker === active && category == selectedCategory) result.fold(
                    { render(it, append = cursor != null) },
                    { if (displayed.isEmpty()) showError() },
                )
            }
        }
    }

    private fun render(page: JSONObject, append: Boolean) {
        val items = page.getJSONArray("items")
        val loaded = List(items.length()) { items.getJSONObject(it) }
        displayed = (if (append) displayed + loaded else loaded).distinctBy { it.getString("id") }
        nextCursor = if (page.isNull("nextCursor")) null else page.getString("nextCursor")
        unreadCount = page.getInt("unreadCount")
        setHeading()
        rows.removeAllViews()
        rows.contentDescription = null
        if (displayed.isEmpty()) rows.addView(TextView(context).apply {
            text = "No notifications yet"
            setTextColor(ink)
            setPadding(dp(16), dp(16), dp(16), dp(16))
        })
        for (item in displayed) {
            rows.addView(TextView(context).apply {
                val title = item.getString("title")
                val description = item.optString("description")
                text = if (description.isBlank()) title else "$title\n$description"
                setTextColor(ink)
                val appearance = design?.optJSONObject("appearance")
                val spacing = if (appearance?.optString("density") == "compact") 8 else 12
                val unread = item.isNull("readAt")
                if (unread) {
                    setTypeface(null, Typeface.BOLD)
                    background = GradientDrawable().apply {
                        setColor(if (dark) 0xff39232a.toInt() else 0xfffff1f3.toInt())
                        setCornerRadius(dp(appearance?.optInt("radius") ?: 0).toFloat())
                    }
                    contentDescription = "Unread. $text"
                }
                textSize = 16f
                setPadding(dp(16), dp(spacing), dp(16), dp(spacing))
                isFocusable = true
                setOnClickListener { open(item) }
            })
        }
        nextCursor?.let { cursor ->
            rows.addView(Button(context).apply {
                text = "Load more"
                setOnClickListener { isEnabled = false; backgroundRefresh(cursor) }
            })
        }
    }

    private fun open(item: JSONObject) {
        val id = UUID.fromString(item.getString("id"))
        val operation = UUID.randomUUID()
        val active = worker ?: return
        val title = item.getString("title")
        val action = item.optJSONObject("action")
        val body = if (item.isNull("body")) "" else item.optString("body")
        active.execute {
            runCatching { if (item.isNull("readAt")) inbox.update("read", operation, id, true) }
            post {
                if (worker !== active) return@post
                if (body.isNotBlank() || (action != null && onRoute == null)) {
                    details = AlertDialog.Builder(context).setTitle(title)
                        .setMessage(body.ifBlank { item.optString("description") })
                        .setNegativeButton("Close", null)
                        .apply {
                            if (action != null && onRoute != null)
                                setPositiveButton(action.getString("label")) { _, _ -> navigate(action) }
                        }.show()
                } else if (action != null) navigate(action)
                backgroundRefresh()
            }
        }
    }

    private fun navigate(action: JSONObject) {
        if (onRoute?.invoke(action.getString("destination")) != true)
            details = AlertDialog.Builder(context)
                .setMessage("This destination is unavailable.")
                .setPositiveButton("OK", null).show()
    }
}
