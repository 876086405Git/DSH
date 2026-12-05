package io.github.ccch1mneyyy.dsh_app.phone.background

import org.junit.Assert.*
import org.junit.Test

class OwnedTaskHandoffTest {
    private val source = OwnedTaskHandoff.Root(7, 1, "owned.app", Any())
    private val complete = BackgroundTaskHandoff(HandoffMoveState.MOVED, source.packageName)

    @Test fun onlyAHomogeneousSingleLeafRootCanBeTransferredAsAWhole() {
        assertTrue(OwnedTaskHandoff.isSingleLeaf(7, 1, intArrayOf(7), intArrayOf(1)))
        assertFalse(OwnedTaskHandoff.isSingleLeaf(7, 1, intArrayOf(7, 9), intArrayOf(1, 1)))
        assertFalse(OwnedTaskHandoff.isSingleLeaf(7, 1, intArrayOf(7, 9), intArrayOf(1, 10)))
        assertFalse(OwnedTaskHandoff.isSingleLeaf(7, 1, intArrayOf(9), intArrayOf(1)))
        assertFalse(OwnedTaskHandoff.isSingleLeaf(7, 1, intArrayOf(7), intArrayOf(10)))
        assertFalse(OwnedTaskHandoff.isSingleLeaf(7, 1, null, intArrayOf(1)))
        assertFalse(OwnedTaskHandoff.isSingleLeaf(7, 1, intArrayOf(7), intArrayOf()))
    }

    @Test fun onlyTheSameCurrentOwnerTaskCanMove() {
        for (changed in listOf(null, source.copy(id = 8), source.copy(user = 2),
            source.copy(packageName = "changed.app"), source.copy(token = Any()))) {
            val handoff = OwnedTaskHandoff()
            var reads = 0
            val result = handoff.transfer({ if (++reads == 1) source else changed },
                { fail("source identity changed"); false }, { fail("no move was sent"); null })
            assertEquals(HandoffMoveState.NOT_MOVED, result.state)
            assertNull(result.packageName)
        }
    }

    @Test fun lostReplyCannotMoveTheNextTaskAndRecoveryOnlyReadsTheBoundIdentity() {
        val handoff = OwnedTaskHandoff()
        var moves = 0
        var onMain = false
        fun request() = handoff.transfer({ source }, {
            assertEquals(source, it)
            moves++
            throw IllegalStateException("reply lost")
        }, {
            assertEquals(source, it)
            complete.takeIf { onMain }
        })
        assertEquals(HandoffMoveState.UNCONFIRMED, request().state)
        onMain = true
        assertEquals(complete, request())
        assertEquals(HandoffMoveState.UNCONFIRMED, handoff.unavailable().state)
        assertEquals(1, moves)
    }

    @Test fun aReleasedOrUnadmittedOwnerCannotCreateAScopeAndHandoffFencesBusiness() {
        val table = OwnerScopes<Any, String>()
        fun enter(owner: String, opening: Boolean = false, release: Boolean = false, handoff: Boolean = false) =
            table.enter(owner, opening, false, release, handoff) { Any() }
        fun take(entry: OwnerScopes.Entry<Any, String>) = (entry as OwnerScopes.Entry.Acquired).record
        assertTrue(enter("missing", handoff = true) is OwnerScopes.Entry.Refused)
        val first = take(enter("A", opening = true))
        table.leave(first)
        val other = take(enter("B", opening = true))
        table.leave(other)
        table.leave(take(enter("A", release = true))) // occupied display was retained
        assertTrue(enter("A") is OwnerScopes.Entry.Refused)
        table.leave(take(enter("A", handoff = true)))
        table.leave(take(enter("B")))
        table.leave(take(enter("A", release = true)), "receipt")
        assertTrue(enter("A", handoff = true) is OwnerScopes.Entry.Refused)
    }
}
