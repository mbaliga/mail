package dev.aarso.mail.app.widget

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import com.asystemofcells.widgetkit.Art

/** How much mail came each day: one block a day, today last, darker and with its letter in bold. The words beside it say the same. */
class WeekArt(private val arrived: List<Int>, private val letters: List<String>) : Art {

    override fun draw(canvas: Canvas, w: Int, h: Int, dp: Float, night: Boolean) {
        val past = if (night) 0xFF5C5C68.toInt() else 0xFFB4B4C0.toInt()
        val today = if (night) 0xFFECE8E4.toInt() else 0xFF17171C.toInt()
        val quiet = if (night) 0xFFB0ACA9.toInt() else 0xFF4D4D57.toInt()
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER; textSize = 11 * dp }
        val gap = 3 * dp
        val step = (w + gap) / arrived.size
        val named = h >= 56 * dp && step - gap >= 8 * dp
        val floor = if (named) h - 16 * dp else h.toFloat()
        val top = 6 * dp
        val most = arrived.max().coerceAtLeast(1)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG)
        arrived.forEachIndexed { i, n ->
            val last = i == arrived.lastIndex
            val x = i * step
            // A day with nothing still has its place on the ground line.
            val tall = if (n == 0) 2 * dp else maxOf(4 * dp, (floor - top) * n / most)
            fill.color = if (last) today else past
            canvas.drawRect(x, floor - tall, x + step - gap, floor, fill)
            if (named) {
                text.color = if (last) today else quiet
                text.typeface = Typeface.create("sans-serif", if (last) Typeface.BOLD else Typeface.NORMAL)
                canvas.drawText(letters[i], x + (step - gap) / 2, h - 3 * dp, text)
            }
        }
    }
}
