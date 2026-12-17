package com.destinovacall.app

import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.SpannableString
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.text.style.ForegroundColorSpan
import com.pedro.encoder.input.gl.render.filters.`object`.SurfaceFilterRender
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlin.math.roundToInt

/** A transparent texture in the encoder, never a floating window over the player's game. */
class StreamChat(private val config: Map<String, Any>, streamWidth: Int, streamHeight: Int) {
    private fun number(key: String) = (config.getValue(key) as Number).toFloat()
    private val scale = min(1f, 1080f / streamHeight)
    private val width = (streamWidth * scale * number("width")).roundToInt()
    private val height = (streamHeight * scale * number("height")).roundToInt()
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadScheduledExecutor()
    private val background = Paint().apply { alpha = (number("background") * 2.55f).roundToInt() }
    private val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textSize = number("size") * streamHeight * scale / 1080
        val base = listOf(Typeface.SANS_SERIF, Typeface.SERIF, Typeface.MONOSPACE)[number("font").toInt()]
        val weight = number("weight").toInt() * 100
        typeface = if (Build.VERSION.SDK_INT >= 28) Typeface.create(base, weight, false)
            else Typeface.create(base, if (weight >= 600) Typeface.BOLD else Typeface.NORMAL)
        if (config["shadow"] == true) setShadowLayer(textSize * .18f, 0f, 1f, Color.BLACK)
    }
    private val pad = paint.textSize * .18f
    private var lines = emptyList<StaticLayout>()
    private var previous = ""
    private var ready = false
    private var stopped = false

    val filter = SurfaceFilterRender { texture ->
        if (!stopped) {
            texture.setDefaultBufferSize(width, height)
            ready = true
            draw(0f)
        }
    }.apply {
        setScale(number("width") * 100, number("height") * 100)
        setPosition(number("x") * 100, number("y") * 100)
    }

    fun start() {
        worker.scheduleWithFixedDelay({
            val body = runCatching {
                val connection = URL(config["url"] as String).openConnection() as HttpURLConnection
                try {
                    connection.connectTimeout = 5000
                    connection.readTimeout = 6000
                    connection.instanceFollowRedirects = false
                    connection.setRequestProperty("x-stream-chat", config["ticket"] as String)
                    if (connection.responseCode == 404) worker.shutdown()
                    connection.inputStream.bufferedReader().use { it.readText() }
                } finally {
                    connection.disconnect()
                }
            }.getOrDefault("")
            if (previous != body) {
                previous = body
                main.post { if (!stopped) update(body) }
            }
        }, 0, 1, TimeUnit.SECONDS)
    }

    private fun update(body: String) {
        lines = runCatching {
            val rows = JSONObject(body).getJSONArray("rows")
            (rows.length() - 1 downTo 0).map { index ->
                val row = rows.getJSONObject(index)
                val prefix = (if (config["sources"] == true) row.getString("source") + "  " else "") +
                    (if (config["names"] == true) row.getString("name") + ": " else "")
                val text = SpannableString(prefix + row.getString("text"))
                if (prefix.isNotEmpty()) text.setSpan(ForegroundColorSpan(Color.BLACK or row.getInt("color")),
                    0, prefix.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                StaticLayout.Builder.obtain(text, 0, text.length, paint, (width - pad * 2).toInt())
                    .setIncludePad(false).setMaxLines(min(3, ((height - pad) / paint.fontSpacing).toInt().coerceAtLeast(1)))
                    .setEllipsize(TextUtils.TruncateAt.END).build()
            }
        }.getOrDefault(emptyList())
        if (config["animate"] == true && lines.isNotEmpty()) {
            for (step in 0..5) main.postDelayed({
                val t = (5 - step) / 5f
                draw(t * t * paint.textSize * .6f)
            }, step * 36L)
        } else draw(0f)
    }

    private fun draw(shift: Float) {
        if (!ready || stopped) return
        val surface = filter.surface ?: return
        // The GL thread can release the surface as the broadcast ends.
        runCatching {
            val canvas = surface.lockCanvas(null)
            try {
                canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
                var y = height.toFloat()
                for (line in lines) {
                    y -= line.height + pad
                    if (y < 0) break
                    canvas.drawRect(0f, y + shift, width.toFloat(), y + shift + line.height + pad, background)
                    canvas.save()
                    canvas.translate(pad, y + shift + pad / 2)
                    line.draw(canvas)
                    canvas.restore()
                }
            } finally {
                surface.unlockCanvasAndPost(canvas)
            }
        }
    }

    fun stop() {
        stopped = true
        main.removeCallbacksAndMessages(null)
        worker.shutdownNow()
    }
}
