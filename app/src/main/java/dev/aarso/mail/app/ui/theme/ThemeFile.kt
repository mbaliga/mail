package dev.aarso.mail.app.ui.theme

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull

/**
 * A theme made outside the app: the colour file that Fotoz and Runout read too, so one file works
 * in all of them. The format is documented at https://asystemofcells.dev/themes/.
 *
 * ```
 * { "version": 1, "name": "Pond", "colors": {
 *     "light": { "primary": "#2F6B4F", "secondary": …, "tertiary": …, "background": …, "surface": …,
 *                "surfaceVariant": …, "onBackground": …, "onSurface": … },
 *     "dark":  { the same eight } } }
 * ```
 *
 * No Android or Compose types here, so all of it is tested on a plain JVM.
 */
data class ThemeFile(val name: String, val light: ThemeColors, val dark: ThemeColors) {

    /** True when the file's own text is hard to read on its own grounds, in either half. */
    val hardToRead: Boolean
        get() = listOf(light, dark).any {
            contrast(it.onBackground, it.background) < READABLE || contrast(it.onSurface, it.surface) < READABLE
        }

    sealed interface Result {
        data class Valid(val theme: ThemeFile) : Result
        /** [reason] names the field that is wrong, so the person can fix that one. */
        data class Invalid(val reason: String) : Result
    }

    companion object {
        const val VERSION = 1

        /** Far more than eight colours twice need; anything larger is not a theme. */
        const val MAX_BYTES = 64 * 1024

        /** WCAG AA for body text. */
        const val READABLE = 4.5

        fun parse(raw: String): Result = try {
            Result.Valid(read(raw))
        } catch (e: Refused) {
            Result.Invalid(e.message.orEmpty())
        } catch (_: SerializationException) {
            Result.Invalid(NOT_JSON)
        }

        /** The theme in [raw], or null: for a stored value, where there is nobody to tell why. */
        fun parseOrNull(raw: String?): ThemeFile? = raw?.takeIf { it.isNotBlank() }?.let { (parse(it) as? Result.Valid)?.theme }

        private const val NOT_JSON = "This isn't a theme file. It should be JSON."

        private class Refused(message: String) : Exception(message)

        private val HEX = Regex("#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})")

        private fun read(raw: String): ThemeFile {
            val root = Json.parseToJsonElement(raw) as? JsonObject ?: throw Refused(NOT_JSON)
            val version = root["version"] ?: throw Refused("\"version\" is missing.")
            if ((version as? JsonPrimitive)?.intOrNull != VERSION) throw Refused("This file is version $version. This app reads version $VERSION.")
            val name = text(root, "name")?.trim().orEmpty()
            if (name.isEmpty()) throw Refused("\"name\" is missing.")
            val colors = root["colors"] as? JsonObject ?: throw Refused("\"colors\" is missing.")
            return ThemeFile(name.take(80), half(colors, "light"), half(colors, "dark"))
        }

        private fun text(o: JsonObject, key: String): String? = (o[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

        private fun half(colors: JsonObject, half: String): ThemeColors {
            val o = colors[half] as? JsonObject ?: throw Refused("\"colors.$half\" is missing.")
            fun color(key: String): Int {
                val given = o[key] ?: throw Refused("\"colors.$half.$key\" is missing.")
                val value = text(o, key)
                if (value == null || !HEX.matches(value)) throw Refused("\"colors.$half.$key\" is $given. Write it as #RRGGBB.")
                val digits = value.drop(1)
                return if (digits.length == 6) digits.toInt(16) or OPAQUE else digits.toLong(16).toInt()
            }
            return ThemeColors(
                primary = color("primary"),
                secondary = color("secondary"),
                tertiary = color("tertiary"),
                // What everything else is drawn on can't be see-through.
                background = color("background") or OPAQUE,
                surface = color("surface") or OPAQUE,
                surfaceVariant = color("surfaceVariant") or OPAQUE,
                onBackground = color("onBackground"),
                onSurface = color("onSurface"),
            )
        }
    }
}

/** One half of a [ThemeFile]: its eight colours, as ARGB. */
data class ThemeColors(
    val primary: Int,
    val secondary: Int,
    val tertiary: Int,
    val background: Int,
    val surface: Int,
    val surfaceVariant: Int,
    val onBackground: Int,
    val onSurface: Int,
)

private const val OPAQUE = 0xFF shl 24

/** [amount] of [top] over [bottom], both taken as opaque. */
fun mix(bottom: Int, top: Int, amount: Float): Int {
    fun channel(shift: Int): Int {
        val b = bottom ushr shift and 0xFF
        val t = top ushr shift and 0xFF
        return (b + (t - b) * amount + 0.5f).toInt().coerceIn(0, 255)
    }
    return OPAQUE or (channel(16) shl 16) or (channel(8) shl 8) or channel(0)
}

/** Relative luminance as WCAG defines it, 0 for black to 1 for white. */
fun luminance(color: Int): Double {
    fun linear(shift: Int): Double {
        val c = (color ushr shift and 0xFF) / 255.0
        return if (c <= 0.03928) c / 12.92 else Math.pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
}

fun contrast(a: Int, b: Int): Double {
    val la = luminance(a)
    val lb = luminance(b)
    return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
}

/** Near-black or white, whichever reads better on [fill]. */
fun inkOn(fill: Int): Int {
    val dark = 0xFF111114.toInt()
    val white = 0xFFFFFFFF.toInt()
    return if (contrast(dark, fill) >= contrast(white, fill)) dark else white
}
