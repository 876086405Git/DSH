package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import org.junit.Assert.*
import org.junit.Test

class BackgroundNativeGrantsTest {
    private val app = PhoneAppIdentity("example.reader", 10001)
    private val other = PhoneAppIdentity("example.other", 10002)
    private val profile = PhoneAppIdentity(app.packageName, 1010001)

    private fun onDisplay(): BackgroundNativeGrants = BackgroundNativeGrants().also { grants ->
        val first = grants.beginLaunch(null, grants::revoke)
        grants.finishLaunch(first, 7, app)
    }

    @Test fun reopeningTheConfirmedDisplayRestoresOnlyTheAlreadyBoundSameApp() {
        val grants = onDisplay()
        val old = checkNotNull(grants.issue(app))
        val otherApp = checkNotNull(grants.issue(other))
        val otherProfile = checkNotNull(grants.issue(profile))
        repeat(2) {
            val launch = grants.beginLaunch(app, grants::revoke)
            assertFalse(grants.allows(old))
            assertNull(grants.issue(app))
            grants.finishLaunch(launch, 7, app)
            assertTrue(grants.allows(old))
            assertFalse(grants.allows(otherApp))
            assertFalse(grants.allows(otherProfile))
        }
    }

    @Test fun changedDisplayAppOrUnreadableResultDiscardsOldReferences() {
        for ((id, shown) in listOf(null to app, 8 to app, 7 to other, 7 to profile, 7 to null)) {
            val grants = onDisplay()
            val old = checkNotNull(grants.issue(app))
            val launch = grants.beginLaunch(app, grants::revoke)
            grants.finishLaunch(launch, id, shown)
            assertFalse(grants.allows(old))
        }
    }

    @Test fun revokedOrSupersededLaunchNeverRestoresAnOlderReference() {
        for (superseded in listOf(false, true)) {
            val grants = onDisplay()
            val old = checkNotNull(grants.issue(app))
            val launch = grants.beginLaunch(app, grants::revoke)
            if (superseded) {
                val next = grants.beginLaunch(other, grants::revoke)
                grants.finishLaunch(next, 7, other)
            } else grants.revoke()
            grants.finishLaunch(launch, 7, app)
            assertFalse(grants.allows(old))
        }
    }

    @Test fun theFirstOpenAfterARevocationCannotReusePreFailureDisplayEvidence() {
        val grants = onDisplay()
        val failed = grants.beginLaunch(app, grants::revoke)
        assertNull(grants.issue(app))
        grants.revoke()
        assertNull(grants.issue(app))
        grants.finishLaunch(failed, 7, app)
        val unconfirmed = checkNotNull(grants.issue(app))
        val first = grants.beginLaunch(app, grants::revoke)
        grants.finishLaunch(first, 7, app)
        assertFalse(grants.allows(unconfirmed))
        val confirmed = checkNotNull(grants.issue(app))
        val second = grants.beginLaunch(app, grants::revoke)
        grants.finishLaunch(second, 7, app)
        assertTrue(grants.allows(confirmed))
        assertFalse(grants.allows(unconfirmed))
    }

    @Test fun anUnpinnedOrDifferentOriginalAppCannotInheritBindings() {
        val grants = onDisplay()
        val old = checkNotNull(grants.issue(app))
        val launch = grants.beginLaunch(null, grants::revoke)
        grants.finishLaunch(launch, 7, app)
        assertFalse(grants.allows(old))
    }
}
