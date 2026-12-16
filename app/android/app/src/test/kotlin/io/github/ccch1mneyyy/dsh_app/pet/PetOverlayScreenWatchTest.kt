package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.*
import org.junit.Test

class PetOverlayScreenWatchTest {
    @Test fun screenWatchRequiresEnabledOrCompanionResident() {
        assertFalse(petOverlayNeedsScreenWatch(enabled = false, companionResident = false))
        assertTrue(petOverlayNeedsScreenWatch(enabled = true, companionResident = false))
        assertTrue(petOverlayNeedsScreenWatch(enabled = false, companionResident = true))
        assertTrue(petOverlayNeedsScreenWatch(enabled = true, companionResident = true))
    }

    @Test fun receiverGateRegistersAndUnregistersIdempotently() {
        var registers = 0
        var unregisters = 0
        val gate = ReceiverRegistrationGate(
            register = { registers++ },
            unregister = { unregisters++ },
        )

        gate.setRegistered(false)
        assertFalse(gate.registered)
        assertEquals(0, registers)
        assertEquals(0, unregisters)

        gate.setRegistered(true)
        gate.setRegistered(true)
        assertTrue(gate.registered)
        assertEquals(1, registers)
        assertEquals(0, unregisters)

        gate.setRegistered(false)
        gate.setRegistered(false)
        assertFalse(gate.registered)
        assertEquals(1, registers)
        assertEquals(1, unregisters)

        gate.setRegistered(true)
        assertTrue(gate.registered)
        assertEquals(2, registers)
        assertEquals(1, unregisters)
    }
}
