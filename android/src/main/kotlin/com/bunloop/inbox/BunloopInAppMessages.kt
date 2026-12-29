package com.bunloop.inbox

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.roundToInt

/** Add once as the last child of the signed-in Activity's root FrameLayout. */
class BunloopInAppMessages(
    context: Context,
    private val inbox: BunloopInboxClient,
    private val onNavigate: ((Uri) -> Unit)? = null,
) : FrameLayout(context) {
    private var watch: AutoCloseable? = null
    private var worker = Executors.newSingleThreadExecutor()
    private var current: JSONObject? = null
    private val claiming = AtomicBoolean()
    private var generation = 0
    private val timer = Runnable { finish("dismissed") }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (worker.isShutdown) worker = Executors.newSingleThreadExecutor()
        syncVisibility()
    }

    override fun onDetachedFromWindow() {
        stop()
        worker.shutdown()
        super.onDetachedFromWindow()
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        syncVisibility()
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (changedView === this) syncVisibility()
    }

    private fun syncVisibility() {
        if (windowToken == null || !isShown || windowVisibility != VISIBLE) {
            stop()
        } else if (watch == null) {
            watch = inbox.watch(true) { post { pull() } }
            pull()
        }
    }

    private fun stop() {
        generation++
        watch?.close()
        watch = null
        clear()
    }

    private fun clear() {
        current = null
        removeCallbacks(timer)
        removeAllViews()
        setBackgroundColor(Color.TRANSPARENT)
        isClickable = false
    }

    private fun pull() {
        if (watch == null || current != null || !claiming.compareAndSet(false, true)) return
        val session = generation
        worker.execute {
            val next = runCatching { inbox.claimInApp() }.getOrNull()
            claiming.set(false)
            post {
                if (session != generation || watch == null || current != null) return@post
                if (next != null && next.getLong("expiresAt") > System.currentTimeMillis()) {
                    current = next
                    render(next)
                    val expiry = next.getLong("expiresAt") - System.currentTimeMillis()
                    val duration = next.optLong("displayTimeoutSeconds", Long.MAX_VALUE / 1000) * 1000
                    postDelayed(timer, minOf(expiry, duration))
                    post { if (current === next) record(next, "displayed") }
                }
            }
        }
    }

    private fun record(message: JSONObject, event: String) {
        if (worker.isShutdown) return
        worker.execute {
            repeat(3) {
                if (runCatching { inbox.recordInApp(message.getString("id"), event) }.isSuccess) return@execute
            }
        }
    }

    private fun finish(event: String) {
        val message = current ?: return
        clear()
        record(message, event)
        pull()
    }

    private fun navigate(url: String) {
        val uri = Uri.parse(url)
        if (uri.scheme != "https" || uri.host.isNullOrEmpty()) return
        finish("action")
        if (onNavigate != null) onNavigate.invoke(uri)
        else runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri)) }
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).roundToInt()

    private fun surface(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color)
        setCornerRadius(dp(radius).toFloat())
    }

    private fun text(value: String, color: Int, size: Float, bold: Boolean = false) =
        TextView(context).apply {
            text = value
            setTextColor(color)
            textSize = size
            if (bold) setTypeface(null, Typeface.BOLD)
        }

    internal fun render(message: JSONObject) {
        val style = message.getJSONObject("appearance")
        val modal = message.getString("placement") == "modal"
        val position = style.getString("position")
        val ink = Color.parseColor(style.getString("textColor"))
        val inset = dp(style.getInt("inset"))
        val width = minOf(dp(style.getInt("width")), (this.width - inset * 2).coerceAtLeast(1))
        val horizontal = when {
            position.endsWith("left") -> Gravity.LEFT
            position.endsWith("right") -> Gravity.RIGHT
            else -> Gravity.CENTER_HORIZONTAL
        }
        val vertical = when {
            position.startsWith("top") -> Gravity.TOP
            position.startsWith("bottom") -> Gravity.BOTTOM
            else -> Gravity.CENTER_VERTICAL
        }
        isClickable = modal
        if (modal) setBackgroundColor(Color.argb(style.getInt("backdropOpacity") * 255 / 100, 11, 12, 14))
        val panel = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            background = surface(Color.parseColor(style.getString("backgroundColor")), style.getInt("radius"))

            setPadding(dp(20), dp(18), dp(20), dp(18))
        }
        val header = LinearLayout(context).apply { setGravity(Gravity.TOP) }
        header.addView(text(message.getString("title"), ink, if (modal) 20f else 17f, true),
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        if (style.getBoolean("dismissible")) {
            header.addView(text("×", ink, 22f).apply {
                contentDescription = "Dismiss message"
                gravity = Gravity.CENTER
                setOnClickListener { finish("dismissed") }
            }, dp(36), dp(36))
        }
        panel.addView(header)
        val content = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val blocks = message.getJSONArray("blocks")
        for (index in 0 until blocks.length()) {
            val block = blocks.getJSONObject(index)
            val heading = block.getString("kind") == "heading"
            content.addView(text(block.getString("text"), ink, if (heading) 17f else 15f, heading).apply {
                setPadding(0, dp(9), 0, 0)
                if (block.has("url")) {
                    paint.isUnderlineText = true
                    setOnClickListener { navigate(block.getString("url")) }
                }
            })
        }
        val secondary = message.optJSONObject("secondaryAction")
        val actions = listOfNotNull(secondary, message.optJSONObject("action"))
        if (actions.isNotEmpty()) {
            val row = LinearLayout(context).apply {
                setGravity(if (modal) Gravity.END else Gravity.START)
                setPadding(0, dp(18), 0, 0)
            }
            for (action in actions) {
                val isSecondary = action === secondary
                val foreground = if (isSecondary) "#0b0c0e" else style.getString("buttonTextColor")
                val backgroundColor = if (isSecondary) "#f0f1f3" else style.getString("accentColor")
                row.addView(text(action.getString("label"), Color.parseColor(foreground), 14f, true).apply {
                    background = surface(Color.parseColor(backgroundColor), 8)
                    gravity = Gravity.CENTER
                    setPadding(dp(12), dp(10), dp(12), dp(10))
                    setOnClickListener { navigate(action.getString("url")) }
                }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                    if (row.childCount > 0) leftMargin = dp(8)
                })
            }
            content.addView(row)
        }
        panel.addView(ScrollView(context).apply { addView(content) })
        addView(panel, LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT, horizontal or vertical).apply {
            setMargins(inset, inset, inset, inset)
        })
    }
}
