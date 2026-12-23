package dev.aarso.mail.app.ui.settings

import android.content.Context
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import dev.aarso.mail.app.ui.LocalApp
import dev.aarso.mail.app.ui.LocalBridge
import dev.aarso.mail.app.ui.components.SectionLabel
import dev.aarso.mail.app.ui.components.SolidButton
import dev.aarso.mail.app.ui.components.TextAction
import dev.aarso.mail.app.ui.theme.Palette
import dev.aarso.mail.app.ui.theme.ThemeColors
import dev.aarso.mail.app.ui.theme.ThemeFile
import dev.aarso.mail.app.ui.theme.Type
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What came out of the file the person picked. */
internal sealed interface PickedTheme {
    data class Theme(val theme: ThemeFile, val text: String) : PickedTheme
    data class Problem(val reason: String) : PickedTheme
}

/**
 * Colours from a theme file. A file is never put on straight away: its name, both halves and its
 * whole text show first, and it is used only after "Use it".
 */
@Composable
fun ThemeSettings() {
    val g = LocalApp.current.graph
    val bridge = LocalBridge.current
    val scope = rememberCoroutineScope()
    val s by g.settings.collectAsState()
    val active = remember(s.themeJson) { ThemeFile.parseOrNull(s.themeJson) }
    var picked by remember { mutableStateOf<PickedTheme?>(null) }

    SectionLabel("Look")
    Text(active?.let { "Theme: ${it.name}" } ?: "The app's own colours", style = Type.body)
    Text("Colours can come from a file. One made for Fotoz, Runout or Fylz works too.", style = Type.small.copy(color = Palette.SheetInkDim))
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        TextAction("Choose a theme file", Palette.Navy, {
            // Any type: a .json file arrives under several names depending on who serves it.
            scope.launch { bridge.pickDocuments(arrayOf("*/*"), multiple = false).firstOrNull()?.let { picked = readTheme(g.context, it) } }
        })
        if (active != null) TextAction("Use the app's own", Palette.Navy, { g.updateSettings { it.copy(themeJson = "") } })
    }
    picked?.let { p ->
        ThemePreview(p, onUse = { text -> g.updateSettings { it.copy(themeJson = text) }; picked = null }, onClose = { picked = null })
    }
}

@Composable
internal fun ThemePreview(picked: PickedTheme, onUse: (String) -> Unit, onClose: () -> Unit) {
    when (picked) {
        is PickedTheme.Problem -> {
            Text("That file can't be used. ${picked.reason}", style = Type.small.copy(color = Palette.Danger), modifier = Modifier.padding(top = 6.dp))
            TextAction("Close", Palette.Navy, onClose)
        }
        is PickedTheme.Theme -> {
            Text(picked.theme.name, style = Type.heading, modifier = Modifier.padding(top = 10.dp, bottom = 8.dp))
            Swatches(picked.theme.dark)
            Swatches(picked.theme.light)
            if (picked.theme.hardToRead) Text("Some text may be hard to read in these colours.", style = Type.small, modifier = Modifier.padding(top = 8.dp))
            Text(
                picked.text, style = Type.mono.copy(color = Palette.SheetInk), softWrap = false,
                modifier = Modifier.padding(vertical = 10.dp).fillMaxWidth().heightIn(max = 240.dp).background(Palette.SheetRaised)
                    .verticalScroll(rememberScrollState()).horizontalScroll(rememberScrollState()).padding(12.dp),
            )
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                SolidButton("Use it", { onUse(picked.text) })
                TextAction("Cancel", Palette.Navy, onClose)
            }
        }
    }
}

/** One half's eight colours, side by side. The text below lists them, so screen readers skip this. */
@Composable
private fun Swatches(c: ThemeColors) {
    Row(Modifier.fillMaxWidth().border(1.dp, Palette.Hairline).clearAndSetSemantics {}) {
        listOf(c.background, c.surface, c.surfaceVariant, c.onBackground, c.onSurface, c.primary, c.secondary, c.tertiary).forEach {
            Box(Modifier.weight(1f).height(28.dp).background(Color(it)))
        }
    }
}

private suspend fun readTheme(context: Context, uri: Uri): PickedTheme = withContext(Dispatchers.IO) {
    val read = runCatching {
        context.contentResolver.openInputStream(uri)?.use { input ->
            // One byte past the limit is enough to know it is too large.
            val bytes = ByteArray(ThemeFile.MAX_BYTES + 1)
            var size = 0
            while (size < bytes.size) {
                val n = input.read(bytes, size, bytes.size - size)
                if (n < 0) break
                size += n
            }
            String(bytes, 0, size, Charsets.UTF_8).removePrefix("\uFEFF") to size
        }
    }.getOrNull()
    when {
        read == null -> PickedTheme.Problem("It couldn't be opened.")
        read.second > ThemeFile.MAX_BYTES -> PickedTheme.Problem("It is too large to be a theme file.")
        else -> when (val result = ThemeFile.parse(read.first)) {
            is ThemeFile.Result.Valid -> PickedTheme.Theme(result.theme, read.first)
            is ThemeFile.Result.Invalid -> PickedTheme.Problem(result.reason)
        }
    }
}
