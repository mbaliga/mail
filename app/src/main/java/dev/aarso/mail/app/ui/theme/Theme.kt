package dev.aarso.mail.app.ui.theme

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.asystemofcells.hyle.Provenance
import com.asystemofcells.hyle.tokens.HyleTokens
import dev.aarso.mail.app.R

/**
 * The look of the home screen, taken from its reference design and generalised: a black field
 * with large grotesk type, coloured underlined phrases you can tap, a bold tab strip, and a white
 * sheet that holds the mail. Everything else in the app is built from the same parts.
 *
 * These are its colours. A theme file replaces them: see [ThemeFile.toMailColors].
 */
@Immutable
data class MailColors(
    // ---- the field, and the dark rooms on it ----
    val field: Color = Color(0xFF000000),
    val ink: Color = Color(0xFFFFFFFF),
    val inkDim: Color = Color(0xFF8A8A8A),
    val tabActive: Color = Color(0xFFFFFFFF),
    val tabIdle: Color = Color(0xFF333333),
    /** Links and phrases in a dark room. */
    val window: Color = Color(0xFF428EFF),
    /** The assistant's mark in the bar while it has something to say. */
    val busy: Color = Color(0xFF005475),
    val room: Color = Color(HyleTokens.Color.colorPaletteFieldRaised),
    val roomCard: Color = Color(HyleTokens.Color.controlSurface),
    val roomCardRaised: Color = Color(HyleTokens.Color.controlSurfaceRaised),
    val roomCardHigh: Color = Color(HyleTokens.Color.controlSurfaceHigh),
    val roomInk: Color = Color(HyleTokens.Color.colorTextPrimary),
    val roomInkDim: Color = Color(HyleTokens.Color.colorTextSecondary),
    val roomHairline: Color = Color(HyleTokens.Color.colorBorderStrong),
    val onRoomInk: Color = Color(0xFF000000),
    val roomCount: Color = Color(0xFF818AFF),
    val accent: Color = Color(HyleTokens.Color.colorActionPrimary),
    val onAccent: Color = Color(0xFF000000),
    val fabTop: Color = Color(0xFF4A5CBA),
    val fabBottom: Color = Color(0xFF2C3870),
    /** The open tabs along the foot: the one on screen, then the others. */
    val openTab: List<Color> = listOf(Color(0xFFFFFFFF), Color(0xFFD9DADF)),
    val openTabInk: Color = Color(0xFF111111),
    val otherTab: List<Color> = listOf(Color(0xFF454545), Color(0xFF383838)),
    val otherTabInk: Color = Color(0xFFFFFFFF),
    // ---- the sheet ----
    val sheet: Color = Color(0xFFFFFFFF),
    val sheetInk: Color = Color(0xFF000000),
    val sheetInkRead: Color = Color(0xFF5C5C5C),
    val sheetInkDim: Color = Color(0xFF8C8C8C),
    val hairline: Color = Color(0xFFC1C1C1),
    val sheetRaised: Color = Color(0xFFF2F2F2),
    val select: Color = Color(0xFFE6E8FF),
    val sheetTab: Color = Color(0xFF4A4A4A),
    val sheetTabIdle: Color = Color(0xFFE3E3E3),
    /** The count in "298 new mail". */
    val count: Color = Color(0xFF818AFF),
    /** "on Gmail ▾" — which accounts. */
    val accounts: Color = Color(0xFF005475),
    /** "since yesterday ▾" — which window, and links on the sheet. */
    val sheetLink: Color = Color(0xFF428EFF),
    val quoteLink: Color = Color(0xFF4B3FD9),
    val navy: Color = Color(0xFF1F3354),
    /** What is written on a filled button or swipe; null picks black or white for each fill. */
    val onFill: Color? = Color(0xFFFFFFFF),
)

/**
 * The file's dark half colours the field and the rooms, its light half the sheet, because both are
 * on screen at once. What the file doesn't name is mixed from what it does.
 */
fun ThemeFile.toMailColors(): MailColors {
    val d = dark
    val l = light
    return MailColors(
        field = Color(d.background),
        ink = Color(d.onBackground),
        inkDim = Color(mix(d.background, d.onBackground, 0.62f)),
        tabActive = Color(d.onBackground),
        tabIdle = Color(mix(d.background, d.onBackground, 0.2f)),
        window = Color(d.secondary),
        busy = Color(d.tertiary),
        room = Color(d.surface),
        roomCard = Color(d.surfaceVariant),
        roomCardRaised = Color(mix(d.surfaceVariant, d.onSurface, 0.06f)),
        roomCardHigh = Color(mix(d.surfaceVariant, d.onSurface, 0.12f)),
        roomInk = Color(d.onSurface),
        roomInkDim = Color(mix(d.surface, d.onSurface, 0.7f)),
        roomHairline = Color(mix(d.surface, d.onSurface, 0.25f)),
        onRoomInk = Color(inkOn(d.onSurface)),
        roomCount = Color(d.primary),
        accent = Color(d.primary),
        onAccent = Color(inkOn(d.primary)),
        fabTop = Color(d.primary),
        fabBottom = Color(mix(d.primary, d.background, 0.2f)),
        openTab = listOf(Color(l.background), Color(mix(l.background, l.onBackground, 0.12f))),
        openTabInk = Color(l.onBackground),
        otherTab = listOf(Color(mix(d.surfaceVariant, d.onSurface, 0.1f)), Color(d.surfaceVariant)),
        otherTabInk = Color(d.onSurface),
        sheet = Color(l.background),
        sheetInk = Color(l.onBackground),
        sheetInkRead = Color(mix(l.background, l.onBackground, 0.74f)),
        sheetInkDim = Color(mix(l.background, l.onBackground, 0.64f)),
        hairline = Color(mix(l.background, l.onBackground, 0.24f)),
        sheetRaised = Color(l.surfaceVariant),
        select = Color(mix(l.background, l.primary, 0.16f)),
        sheetTab = Color(l.onBackground),
        sheetTabIdle = Color(mix(l.background, l.onBackground, 0.14f)),
        count = Color(l.primary),
        accounts = Color(l.tertiary),
        sheetLink = Color(l.secondary),
        quoteLink = Color(l.secondary),
        navy = Color(l.primary),
        onFill = null,
    )
}

/** The colours in use. Reads are observed, so a new theme redraws what is on screen. */
object Palette {
    private var colors by mutableStateOf(MailColors())

    /** Wears [theme], or the app's own colours when null. */
    fun wear(theme: ThemeFile?) { colors = theme?.toMailColors() ?: MailColors() }

    val Field get() = colors.field
    val Ink get() = colors.ink
    val InkDim get() = colors.inkDim
    val TabActive get() = colors.tabActive
    val TabIdle get() = colors.tabIdle
    val Window get() = colors.window
    val Busy get() = colors.busy
    val Room get() = colors.room
    val RoomCard get() = colors.roomCard
    val RoomCardRaised get() = colors.roomCardRaised
    val RoomCardHigh get() = colors.roomCardHigh
    val RoomInk get() = colors.roomInk
    val RoomInkDim get() = colors.roomInkDim
    val RoomHairline get() = colors.roomHairline
    val OnRoomInk get() = colors.onRoomInk
    val RoomCount get() = colors.roomCount
    val Accent get() = colors.accent
    val OnAccent get() = colors.onAccent
    val FabTop get() = colors.fabTop
    val OpenTab get() = colors.openTab
    val OpenTabInk get() = colors.openTabInk
    val OtherTab get() = colors.otherTab
    val OtherTabInk get() = colors.otherTabInk
    val Sheet get() = colors.sheet
    val SheetInk get() = colors.sheetInk
    val SheetInkRead get() = colors.sheetInkRead
    val SheetInkDim get() = colors.sheetInkDim
    val Hairline get() = colors.hairline
    val SheetRaised get() = colors.sheetRaised
    val Select get() = colors.select
    val SheetTab get() = colors.sheetTab
    val SheetTabIdle get() = colors.sheetTabIdle
    val Count get() = colors.count
    val Accounts get() = colors.accounts
    val SheetLink get() = colors.sheetLink
    val QuoteLink get() = colors.quoteLink
    val Navy get() = colors.navy
    val fab: Brush get() = Brush.linearGradient(listOf(colors.fabTop, colors.fabBottom))

    /** What to write in on top of [fill]. */
    fun on(fill: Color): Color = colors.onFill ?: Color(inkOn(fill.toArgb()))

    // The same in every theme: the splash, the switch's two bars, warnings, and where a model's words came from.
    val Brand = Color(0xFF1F3354)
    val ToggleTop = Color(0xFF797979)
    val ToggleBottom = Color(0xFFEDEDED)
    val Danger = Color(HyleTokens.Color.colorFeedbackDanger)
    val Warning = Color(HyleTokens.Color.colorFeedbackWarning)
    val Success = Color(HyleTokens.Color.colorFeedbackSuccess)
    val OnDevice = Color(Provenance.OnDevice.hue)
    val Cloud = Color(Provenance.Cloud.hue)
}

val Grotesk = FontFamily(
    Font(R.font.hyle_grotesk_light, FontWeight.Light),
    Font(R.font.hyle_grotesk_regular, FontWeight.Normal),
    Font(R.font.hyle_grotesk_medium, FontWeight.Medium),
    Font(R.font.hyle_grotesk_bold, FontWeight.Bold),
)

/** Sizes that scale with the window, so the headline keeps the reference's proportions on any phone. */
@Immutable
data class Metrics(
    val widthDp: Float,
    val headline: TextUnit,
    val headlineLine: TextUnit,
    val tab: TextUnit,
    val row: TextUnit,
    val rowLine: TextUnit,
    val gutter: Dp,
    val wide: Boolean,
)

val LocalMetrics = staticCompositionLocalOf { metricsFor(400f) }

fun metricsFor(widthDp: Float): Metrics {
    val compactWidth = widthDp.coerceAtMost(600f)
    val h = (compactWidth * 0.1f).coerceIn(30f, 48f)
    return Metrics(
        widthDp = widthDp,
        headline = h.sp,
        headlineLine = (h * 1.14f).sp,
        tab = (h * 0.72f).sp,
        row = 18.sp,
        rowLine = 26.sp,
        gutter = if (widthDp >= 600f) 32.dp else 24.dp,
        wide = widthDp >= 840f,
    )
}

object Type {
    fun headline(m: Metrics) = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Normal, fontSize = m.headline, lineHeight = m.headlineLine, letterSpacing = (-0.5).sp)
    fun tab(m: Metrics) = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Bold, fontSize = m.tab, lineHeight = m.tab * 1.1f, letterSpacing = 0.sp)
    fun row(m: Metrics) = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Normal, fontSize = m.row, lineHeight = m.rowLine)
    val title = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Medium, fontSize = 28.sp, lineHeight = 32.sp, letterSpacing = (-0.3).sp)
    val heading = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Medium, fontSize = 20.sp, lineHeight = 26.sp)
    val body = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Normal, fontSize = 16.sp, lineHeight = 23.sp)
    val label = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Medium, fontSize = 14.sp, lineHeight = 18.sp, letterSpacing = 0.2.sp)
    val small = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Normal, fontSize = 13.sp, lineHeight = 17.sp)
    val caps = TextStyle(fontFamily = Grotesk, fontWeight = FontWeight.Bold, fontSize = 13.sp, lineHeight = 16.sp, letterSpacing = 1.2.sp)
    val mono = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 18.sp)
}

private fun scheme() = darkColorScheme(
    primary = Palette.Accent,
    onPrimary = Palette.OnAccent,
    secondary = Palette.Window,
    background = Palette.Field,
    onBackground = Palette.Ink,
    surface = Palette.Room,
    onSurface = Palette.RoomInk,
    surfaceVariant = Palette.RoomCard,
    onSurfaceVariant = Palette.RoomInkDim,
    surfaceContainer = Palette.RoomCard,
    surfaceContainerHigh = Palette.RoomCardRaised,
    surfaceContainerHighest = Palette.RoomCardHigh,
    outline = Palette.RoomHairline,
    error = Palette.Danger,
)

@Composable
fun MailTheme(content: @Composable () -> Unit) {
    val base = Typography()
    val typography = Typography(
        displayLarge = base.displayLarge.copy(fontFamily = Grotesk),
        headlineLarge = base.headlineLarge.copy(fontFamily = Grotesk),
        headlineMedium = base.headlineMedium.copy(fontFamily = Grotesk),
        titleLarge = base.titleLarge.copy(fontFamily = Grotesk),
        titleMedium = base.titleMedium.copy(fontFamily = Grotesk),
        bodyLarge = base.bodyLarge.copy(fontFamily = Grotesk),
        bodyMedium = base.bodyMedium.copy(fontFamily = Grotesk),
        bodySmall = base.bodySmall.copy(fontFamily = Grotesk),
        labelLarge = base.labelLarge.copy(fontFamily = Grotesk),
        labelMedium = base.labelMedium.copy(fontFamily = Grotesk),
        labelSmall = base.labelSmall.copy(fontFamily = Grotesk),
    )
    MaterialTheme(colorScheme = scheme(), typography = typography) {
        BoxWithConstraints {
            // Text that names no colour is on the sheet.
            CompositionLocalProvider(LocalMetrics provides metricsFor(maxWidth.value), LocalContentColor provides Palette.SheetInk) { content() }
        }
    }
}
