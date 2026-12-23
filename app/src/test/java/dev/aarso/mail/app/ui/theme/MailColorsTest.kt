package dev.aarso.mail.app.ui.theme

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MailColorsTest {

    private val pond = ThemeFile(
        "Pond",
        light = ThemeColors(
            primary = 0xFF2F6B4F.toInt(), secondary = 0xFF4F7A8C.toInt(), tertiary = 0xFF8A6D1F.toInt(),
            background = 0xFFF5F8F4.toInt(), surface = 0xFFFFFFFF.toInt(), surfaceVariant = 0xFFE6EDE6.toInt(),
            onBackground = 0xFF16201B.toInt(), onSurface = 0xFF16201B.toInt(),
        ),
        dark = ThemeColors(
            primary = 0xFF8FD9B0.toInt(), secondary = 0xFF8FC1D6.toInt(), tertiary = 0xFFE3C36B.toInt(),
            background = 0xFF0A1210.toInt(), surface = 0xFF111C18.toInt(), surfaceVariant = 0xFF1C2A25.toInt(),
            onBackground = 0xFFE6F2EB.toInt(), onSurface = 0xFFE6F2EB.toInt(),
        ),
    )

    @After
    fun ownColours() = Palette.wear(null)

    @Test
    fun `the field wears the dark half and the sheet the light one`() {
        Palette.wear(pond)
        assertEquals(Color(pond.dark.background), Palette.Field)
        assertEquals(Color(pond.dark.surface), Palette.Room)
        assertEquals(Color(pond.light.background), Palette.Sheet)
        assertEquals(Color(pond.light.primary), Palette.Navy)
        Palette.wear(null)
        assertEquals(Color(0xFF000000), Palette.Field)
        assertEquals(Color(0xFFFFFFFF), Palette.Sheet)
        assertEquals(Color(0xFFFFFFFF), Palette.on(Palette.Navy))
    }

    @Test
    fun `text reads on every ground made from the file`() {
        Palette.wear(pond)
        val pairs = listOf(
            Palette.Ink to Palette.Field, Palette.InkDim to Palette.Field, Palette.Window to Palette.Room,
            Palette.RoomInk to Palette.RoomCardHigh, Palette.RoomInkDim to Palette.Room, Palette.OnRoomInk to Palette.RoomInk,
            Palette.OnAccent to Palette.Accent, Palette.OpenTabInk to Palette.OpenTab.last(), Palette.OtherTabInk to Palette.OtherTab.first(),
            Palette.SheetInk to Palette.Select, Palette.SheetInkRead to Palette.Sheet, Palette.SheetInkDim to Palette.Sheet,
            Palette.Navy to Palette.Sheet, Palette.on(Palette.Navy) to Palette.Navy, Palette.on(Palette.SheetInk) to Palette.SheetInk,
            Palette.on(Palette.Danger) to Palette.Danger,
        )
        for ((ink, ground) in pairs) assertTrue("$ink on $ground", contrast(ink.toArgb(), ground.toArgb()) >= 4.5)
    }
}
