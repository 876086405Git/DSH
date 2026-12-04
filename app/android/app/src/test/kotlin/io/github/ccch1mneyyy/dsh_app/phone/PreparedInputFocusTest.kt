package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

/** Exercises the same last gate called by both native drivers, without Android node substitutes. */
class PreparedInputFocusTest {
    @Test fun ordinaryTypingDoesNotReadOrRequireAnExistingFocus() {
        val gate = PreparedInputFocus(required = false)
        repeat(2) { assertTrue(gate.permits { error("ordinary TYPE must keep its existing focus behavior") }) }
        assertFalse(gate.changed)
    }

    @Test fun thePreparedInputMustStillBeFocusedAtThePhysicalAdmission() {
        val gate = PreparedInputFocus(required = true)
        var focused = true
        var checks = 0
        var writes = 0
        fun current() = focused.also { checks++ }
        assertTrue(gate.permits(::current)) // Earlier target/consent validation.
        focused = false // Another input acquired focus before the physical write.
        if (gate.permits(::current)) writes++
        assertEquals(0, writes)
        assertEquals(2, checks)
        assertTrue(gate.changed)
        println("R5_PREPARED_GATE moved checks=$checks writes=$writes changed=${gate.changed}")
    }

    @Test fun unchangedFocusAllowsOneWriteWithoutRestoringFocus() {
        val gate = PreparedInputFocus(required = true)
        var checks = 0
        var writes = 0
        fun current() = true.also { checks++ }
        assertTrue(gate.permits(::current))
        if (gate.permits(::current)) writes++
        assertEquals(1, writes)
        assertEquals(2, checks)
        assertFalse(gate.changed)
        println("R5_PREPARED_GATE stable checks=$checks writes=$writes changed=${gate.changed}")
    }

    @Test fun aFailedRefreshOrLostFocusCannotRecoverWithinTheSameDispatch() {
        val gate = PreparedInputFocus(required = true)
        assertFalse(gate.permits { false })
        assertTrue(gate.changed)
        assertFalse(gate.permits { error("a rejected dispatch must not adopt a later restored focus") })
    }

    @Test fun submitConsentCopiesKeepThePreparationConstraint() {
        val prepared = PhoneAction.Type("s7", 2, "text", submit = true,
            requiresSearchSubmit = { true }, requiresPreparedFocus = true)
        val resumed = prepared.copy(requiresSearchSubmit = null)
        assertEquals(prepared.screenId, resumed.screenId)
        assertEquals(prepared.elementId, resumed.elementId)
        assertTrue(resumed.requiresPreparedFocus)
        assertFalse(PreparedInputFocus(resumed.requiresPreparedFocus).permits { false })
        val ordinary = PhoneAction.Type("s7", 2, "text", submit = true).copy(requiresSearchSubmit = null)
        assertFalse(ordinary.requiresPreparedFocus)
    }
}
