package dev.aarso.mail.app

import dev.aarso.mail.app.ui.settings.PolicyText
import dev.aarso.mail.app.ui.settings.PolicyText.Kind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class PolicyTextTest {

    @Test fun `headings, wrapped paragraphs and bullets`() {
        val b = PolicyText.blocks("# Title\n\nOne\ntwo.\n\n## Part\n\n- a\n  more a\n- **b**\n")
        assertEquals(listOf(Kind.PARAGRAPH to "One two.", Kind.HEADING to "Part", Kind.ITEM to "a more a", Kind.ITEM to "**b**"), b.map { it.kind to it.text })
    }

    @Test fun `the policy that ships uses nothing the page cannot draw, and says what cloud models receive`() {
        val text = listOf("../docs/store/in-app/privacy-policy.md", "docs/store/in-app/privacy-policy.md").map(::File).first { it.exists() }.readText()
        val b = PolicyText.blocks(text)
        assertFalse("no tables, comments, links or other Markdown", b.any { it.text.contains(Regex("^\\||<!--|\\]\\(|^#|`")) })
        assertTrue("bold is always closed", b.all { it.text.split("**").size % 2 == 1 })
        assertTrue(text.contains("the text of your mail is sent to that provider"))
        assertTrue(text.contains("The list applies to every task that uses mail."))
    }
}
