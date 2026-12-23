package com.destinovacall.app

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Region
import android.os.Build
import android.os.SystemClock
import android.view.View
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random

/**
 * Whether one of [shields] (left, top, right, bottom for each, in dp) covers the whole view of [w] by [h] pixels. Dart
 * rounds them outwards, to whole dp.
 */
internal fun snowCovered(shields: FloatArray, density: Float, w: Float, h: Float): Boolean {
    for (s in 0..shields.size - 4 step 4) {
        if (shields[s] * density <= 1f && shields[s + 1] * density <= 1f &&
            shields[s + 2] * density >= w - 1f && shields[s + 3] * density >= h - 1f
        ) return true
    }
    return false
}

/**
 * How many milliseconds to wait before asking for the next frame at medium quality, 30 a second, when this one was drawn
 * [late] ms after the refresh of the screen it is for. The wait counts from the drawing, and the frame comes at the first
 * refresh after it: 33 ms on, that was just past the one it was meant for, so a screen of 60 Hz got 20 a second. It now
 * ends 29 ms after the refresh: past the ones at 25 (120 Hz) and 27.8 ms (144 Hz), before the ones at 33.3 and 34.7.
 */
internal fun snowWait(late: Long) = (29 - late).coerceIn(16, 29)

/**
 * The falling snow on phones and tablets, drawn by Android itself in a see-through view over the app
 * (lib/ui/snowfall.dart sets it through the "destinova/snow" channel). Drawn by Flutter, every snow frame redrew the
 * whole screen (with its blurs): that is what made the snow dear on a phone. Here a frame only draws the flakes.
 *
 * The same flakes as the Flutter snow (four layers, far to near), in dp. It never takes touches. It stops drawing
 * while the app isn't shown, and once every flake is down after [falling] was turned off (a phone left alone).
 */
class SnowView(context: Context) : View(context) {
    private class Layer(val count: Int, val radius: Float, val opacity: Float, val speed: Float)

    private val layers = arrayOf(
        Layer(34, 1.1f, .32f, 18f), Layer(24, 1.7f, .45f, 28f), Layer(12, 2.5f, .6f, 40f), Layer(5, 3.6f, .5f, 58f),
    )
    private val maxAmount = 3f // Appearance.snowRange.max
    private val room = IntArray(layers.size) { Math.ceil((layers[it].count * maxAmount).toDouble()).toInt() }
    private val total = room.sum()
    private val x = FloatArray(total) { Random.nextFloat() }
    private val y = FloatArray(total) { Random.nextFloat() }
    private val phase = FloatArray(total) { Random.nextFloat() * 6.2832f }
    private val swaySpeed = FloatArray(total) { .4f + Random.nextFloat() * .8f }
    private val jitter = FloatArray(total) { .8f + Random.nextFloat() * .45f }
    private val points = Array(layers.size) { FloatArray(room[it] * 2) }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        color = 0xFFFFFFFF.toInt()
    }
    private val density = resources.displayMetrics.density

    private var amount = 1f
    private var flakeSize = 1f
    private var speed = 1f
    private var quality = "medium"
    private var falling = true
    private var shields = FloatArray(0) // left, top, right, bottom for each, in dp
    private var last = 0L
    private var time = 0f

    // Asks for the next frame. Only one is ever waited for: new settings (a phone left alone, a call) draw at once, and
    // that frame would else go on asking for its own next ones beside those of the last, for two or three times as many.
    private val next = Runnable { invalidate() }

    /** New settings (from Dart). [shields]: where no snow is drawn (shared screens), four numbers each, in dp. */
    fun set(amount: Float, size: Float, speed: Float, quality: String, falling: Boolean, shields: FloatArray) {
        this.amount = amount
        this.flakeSize = size
        this.speed = speed
        this.quality = quality
        this.shields = shields
        if (falling && !this.falling) {
            // Snow falls again: the waiting flakes spread out above the top so they don't come down all at once.
            for (i in 0 until total) if (y[i] >= 2f) y[i] = -.02f - Random.nextFloat() * .6f
        }
        this.falling = falling
        invalidate()
    }

    private fun shown(layer: Int): Int {
        if (layer == layers.size - 1 && quality != "high") return 0
        val share = if (quality == "low") .5f else 1f
        return min(room[layer], max(1, (layers[layer].count * amount * share).roundToInt()))
    }

    override fun onVisibilityChanged(changedView: View, visibility: Int) {
        super.onVisibilityChanged(changedView, visibility)
        if (visibility == VISIBLE) invalidate()
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility == VISIBLE) invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        // A stream fills the screen: no flake would show, so nothing is drawn until [set] tells that it closed (Dart
        // looks twice a second). The flakes wait where they are.
        if (snowCovered(shields, density, w, h)) {
            last = 0L
            return
        }
        val now = SystemClock.uptimeMillis()
        val step = if (last == 0L) 0f else min(.1f, (now - last) / 1000f)
        last = now
        time += step
        var i = 0
        while (i + 3 < shields.size) {
            val l = shields[i] * density
            val t = shields[i + 1] * density
            val r = shields[i + 2] * density
            val b = shields[i + 3] * density
            if (Build.VERSION.SDK_INT >= 26) {
                canvas.clipOutRect(l, t, r, b)
            } else {
                @Suppress("DEPRECATION")
                canvas.clipRect(l, t, r, b, Region.Op.DIFFERENCE)
            }
            i += 4
        }
        var moving = 0
        var first = 0
        for (l in layers.indices) {
            val layer = layers[l]
            val n = shown(l)
            val pts = points[l]
            val fall = layer.speed * density * speed
            val sway = 14f * density
            for (k in 0 until n) {
                val f = first + k
                if (y[f] >= 2f) {
                    // Waiting above the top while the snow rests: out of sight.
                    pts[k * 2] = -100f
                    pts[k * 2 + 1] = -100f
                    continue
                }
                moving++
                var ny = y[f] + fall * jitter[f] * step / h
                if (ny > 1.02f) {
                    x[f] = Random.nextFloat()
                    ny = if (falling) -.02f else 2f
                }
                y[f] = ny
                var px = (x[f] * w + sin(time * swaySpeed[f] + phase[f]) * sway) % w
                if (px < 0f) px += w
                pts[k * 2] = px
                pts[k * 2 + 1] = ny * h
            }
            first += room[l]
            if (n == 0) continue
            paint.strokeWidth = layer.radius * 2f * flakeSize * density
            paint.alpha = (layer.opacity * 255f).roundToInt()
            canvas.drawPoints(pts, 0, n * 2, paint)
        }
        // The next frame: every screen refresh at high quality, else 30 or at most 20 a second (low is also what a call
        // gets, to keep the phone cool); none once every flake is down.
        removeCallbacks(next)
        if (moving > 0) {
            when (quality) {
                "high" -> postInvalidateOnAnimation()
                "low" -> postDelayed(next, 50)
                else -> postDelayed(next, snowWait(SystemClock.uptimeMillis() - drawingTime))
            }
        } else {
            last = 0L
        }
    }
}
