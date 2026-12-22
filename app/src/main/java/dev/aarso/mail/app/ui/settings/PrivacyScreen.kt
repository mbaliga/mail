package dev.aarso.mail.app.ui.settings

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import dev.aarso.mail.app.ui.components.Page
import dev.aarso.mail.app.ui.theme.Type

/**
 * The privacy policy, readable without a network or an account. It is the published text itself
 * (docs/store/in-app/privacy-policy.md, packed as an asset), so the app and the web page cannot drift.
 */
@Composable
fun PrivacyScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val blocks = remember { PolicyText.blocks(context.assets.open("privacy-policy.md").bufferedReader().use { it.readText() }) }
    Page("Privacy policy", onBack) {
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp)) {
            for (b in blocks) when (b.kind) {
                PolicyText.Kind.HEADING -> Text(b.text, style = Type.heading, modifier = Modifier.padding(top = 26.dp, bottom = 4.dp))
                PolicyText.Kind.ITEM -> Row(Modifier.padding(top = 8.dp)) {
                    Text("•", style = Type.body, modifier = Modifier.width(18.dp))
                    Text(bold(b.text), style = Type.body)
                }
                PolicyText.Kind.PARAGRAPH -> Text(bold(b.text), style = Type.body, modifier = Modifier.padding(top = 12.dp))
            }
            Spacer(Modifier.height(48.dp))
        }
    }
}

private fun bold(text: String): AnnotatedString = buildAnnotatedString {
    text.split("**").forEachIndexed { i, part -> if (i % 2 == 1) withStyle(SpanStyle(fontWeight = FontWeight.Medium)) { append(part) } else append(part) }
}

/** The little Markdown the policy uses: headings, bullets, paragraphs and bold. The page title is the document's `#` line, so it is dropped. */
internal object PolicyText {
    enum class Kind { HEADING, ITEM, PARAGRAPH }
    data class Block(val kind: Kind, val text: String)

    fun blocks(markdown: String): List<Block> = markdown.split(Regex("\\n\\s*\\n")).flatMap { chunk ->
        val lines = chunk.lines().map { it.trim() }.filter { it.isNotEmpty() }
        val out = ArrayList<Block>()
        for (l in lines) when {
            l.startsWith("# ") -> Unit
            l.startsWith("## ") -> out += Block(Kind.HEADING, l.removePrefix("## "))
            l.startsWith("- ") -> out += Block(Kind.ITEM, l.removePrefix("- "))
            // A wrapped line belongs to the paragraph or bullet it continues.
            out.isNotEmpty() && out.last().kind != Kind.HEADING -> out[out.lastIndex] = out.last().let { it.copy(text = it.text + " " + l) }
            else -> out += Block(Kind.PARAGRAPH, l)
        }
        out
    }
}
