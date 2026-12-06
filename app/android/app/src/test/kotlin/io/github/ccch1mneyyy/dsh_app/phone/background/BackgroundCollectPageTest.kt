package io.github.ccch1mneyyy.dsh_app.phone.background

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BackgroundCollectPageTest {
    @Test fun multiPageCollectMatchesOnlyNewLabelsAndKeepsTheWholeMatchingPage() {
        val seen = linkedSetOf("old row")
        fun page(vararg labels: String) = labels.mapIndexed { index, label ->
            Element(index + 1, "text", label, Region.MIDDLE)
        }

        assertFalse(addBackgroundCollectPage(seen, page("old row", "", "Row BETA"), "Beta"))
        assertFalse(addBackgroundCollectPage(seen, page("old row", "Row BETA"), "Beta"))
        assertTrue(addBackgroundCollectPage(seen, page("Row BETA", "Row Beta", "trailing row"), "Beta"))
        assertEquals(listOf("old row", "Row BETA", "Row Beta", "trailing row"), seen.toList())
        assertFalse(addBackgroundCollectPage(seen, page("one more row"), null))
        assertEquals("one more row", seen.last())
    }
}
