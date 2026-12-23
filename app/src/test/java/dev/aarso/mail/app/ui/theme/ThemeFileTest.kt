package dev.aarso.mail.app.ui.theme

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemeFileTest {

    /** Pond, as the theme maker at asystemofcells.dev/themes/maker saves it. */
    private val pond = """
        { "version": 1, "name": "Pond", "colors": {
          "light": { "primary": "#2F6B4F", "secondary": "#4F7A8C", "tertiary": "#8A6D1F", "background": "#F5F8F4",
                     "surface": "#FFFFFF", "surfaceVariant": "#E6EDE6", "onBackground": "#16201B", "onSurface": "#16201B" },
          "dark":  { "primary": "#8FD9B0", "secondary": "#8FC1D6", "tertiary": "#E3C36B", "background": "#0A1210",
                     "surface": "#111C18", "surfaceVariant": "#1C2A25", "onBackground": "#E6F2EB", "onSurface": "#E6F2EB" } } }
    """.trimIndent()

    private fun valid(raw: String) = (ThemeFile.parse(raw) as ThemeFile.Result.Valid).theme
    private fun reason(raw: String) = (ThemeFile.parse(raw) as ThemeFile.Result.Invalid).reason

    @Test
    fun `reads the name and both halves`() {
        val t = valid(pond)
        assertEquals("Pond", t.name)
        assertEquals(0xFF2F6B4F.toInt(), t.light.primary)
        assertEquals(0xFF1C2A25.toInt(), t.dark.surfaceVariant)
        assertFalse(t.hardToRead)
    }

    @Test
    fun `extra fields are left alone`() {
        assertEquals("Pond", valid(pond.replaceFirst("{", "{ \"author\": \"Sam\", \"license\": \"CC0-1.0\",")).name)
    }

    @Test
    fun `alpha is kept on text and accents but never on a ground`() {
        val t = valid(pond.replace("#16201B", "#8016201B").replace("#F5F8F4", "#00F5F8F4"))
        assertEquals(0x8016201B.toInt(), t.light.onSurface)
        assertEquals(0xFFF5F8F4.toInt(), t.light.background)
    }

    @Test
    fun `every refusal names what is wrong`() {
        assertTrue(reason("not a theme").contains("JSON"))
        assertTrue(reason("").contains("JSON"))
        assertTrue(reason("{}").contains("version"))
        assertTrue(reason(pond.replace("\"version\": 1", "\"version\": 2")).contains("version 2"))
        assertTrue(reason(pond.replace("\"Pond\"", "\"  \"")).contains("name"))
        assertTrue(reason("""{ "version": 1, "name": "x" }""").contains("colors"))
        assertTrue(reason(pond.replace("\"dark\"", "\"night\"")).contains("colors.dark"))
        assertTrue(reason(pond.replace("\"tertiary\": \"#8A6D1F\",", "")).contains("colors.light.tertiary"))
        for (bad in listOf("#123", "8A6D1F", "gold", "#8A6D1FF", "")) {
            assertTrue(bad, reason(pond.replace("#8A6D1F", bad)).contains("colors.light.tertiary"))
        }
        assertTrue(reason(pond.replace("\"#8A6D1F\"", "12")).contains("colors.light.tertiary"))
        assertTrue(reason(pond.replace("\"#8A6D1F\"", "null")).contains("colors.light.tertiary"))
    }

    @Test
    fun `a stored value that no longer reads gives no theme`() {
        assertNull(ThemeFile.parseOrNull(null))
        assertNull(ThemeFile.parseOrNull(""))
        assertNull(ThemeFile.parseOrNull("{broken"))
        assertEquals("Pond", ThemeFile.parseOrNull(pond)?.name)
    }

    @Test
    fun `text that can't be read on its ground is noticed`() {
        assertTrue(valid(pond.replace("\"onSurface\": \"#E6F2EB\"", "\"onSurface\": \"#24332D\"")).hardToRead)
    }

    @Test
    fun `colour arithmetic`() {
        val black = 0xFF000000.toInt()
        val white = 0xFFFFFFFF.toInt()
        assertEquals(21.0, contrast(black, white), 0.001)
        assertEquals(black, mix(black, white, 0f))
        assertEquals(white, mix(black, white, 1f))
        assertEquals(0xFF808080.toInt(), mix(black, white, 0.5f))
        assertEquals(white, inkOn(0xFF1F3354.toInt()))
        assertEquals(0xFF111114.toInt(), inkOn(0xFF8FD9B0.toInt()))
    }
}
