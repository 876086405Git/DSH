package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class SystemAppFactsTest {
    @Test fun signerOrderAndDuplicateCertificatesDoNotChangeTheSetIdentity() {
        val first = byteArrayOf(1, 2, 3)
        val second = byteArrayOf(4, 5, 6)
        val digest = currentSignerDigest(listOf(first, second))
        assertEquals(digest, currentSignerDigest(listOf(second, first, first.copyOf())))
        assertTrue(checkNotNull(digest).matches(Regex("[0-9a-f]{64}")))
    }

    @Test fun aChangedCurrentSignerDoesNotMatchThePreviousSignerSet() {
        val old = byteArrayOf(1, 2, 3)
        val current = byteArrayOf(4, 5, 6)
        assertNotEquals(currentSignerDigest(listOf(old)), currentSignerDigest(listOf(current)))
        assertNotEquals(currentSignerDigest(listOf(current)), currentSignerDigest(listOf(old, current)))
    }

    @Test fun missingOrUnreadableCertificatesRemainUnknown() {
        assertNull(currentSignerDigest(emptyList()))
        assertNull(currentSignerDigest(listOf(byteArrayOf())))
        assertNull(currentSignerDigest(listOf(byteArrayOf(1), byteArrayOf())))
    }
}
