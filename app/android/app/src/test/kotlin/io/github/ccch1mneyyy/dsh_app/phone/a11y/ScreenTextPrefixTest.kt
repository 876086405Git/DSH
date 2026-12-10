package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.assertEquals
import org.junit.Test

class ScreenTextPrefixTest {
    private val pair = "🐋"

    @Test fun crossingPairStopsBeforeItsHighSurrogate() {
        val prefix = "x".repeat(2999)
        assertEquals(prefix, screenTextPrefix(prefix + pair, 3000))
        val firstLine = "字".repeat(2998) + "\n"
        assertEquals(firstLine, screenTextPrefix(firstLine + pair + "next", 3000))
    }

    @Test fun aWholePairAtOrBeforeTheBudgetSurvives() {
        val fits = "x".repeat(2998) + pair
        assertEquals(fits, screenTextPrefix(fits, 3000))
        assertEquals(fits, screenTextPrefix(fits + "next", 3000))
        assertEquals(pair + "x".repeat(2998), screenTextPrefix(pair + "x".repeat(3000), 3000))
    }

    @Test fun plainTextUsesTheEntireBudgetWithoutAMarker() {
        assertEquals("", screenTextPrefix("", 3000))
        assertEquals("first\nsecond", screenTextPrefix("first\nsecond", 3000))
        assertEquals("x".repeat(3000), screenTextPrefix("x".repeat(3001), 3000))
        assertEquals("", screenTextPrefix(pair, 0))
    }
}
