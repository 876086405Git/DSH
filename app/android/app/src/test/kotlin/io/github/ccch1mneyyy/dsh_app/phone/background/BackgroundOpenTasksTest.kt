package io.github.ccch1mneyyy.dsh_app.phone.background

import org.junit.Assert.assertEquals
import org.junit.Test

class BackgroundOpenTasksTest {
    private val id = 42
    private val own = BackgroundOpenTasks.Row(12, id, "example.app", "example.app", 10123, true, true, "own")
    private val other = BackgroundOpenTasks.Row(20, id, "other.app", "other.app", 10300, true, true, "other")

    private fun select(vararg rows: BackgroundOpenTasks.Row, users: Map<Int, Int> = rows.associate { it.id to 0 }) =
        BackgroundOpenTasks.select(id, "example.app", 10123, 0, users, rows.asList())

    @Test fun selectsTheFrontmostMatchingInstanceAndPreservesItsTaskId() {
        assertEquals(BackgroundOpenTasks.Found(12, true, "own"), select(own))
        assertEquals(BackgroundOpenTasks.Found(13, false, "own"), select(other, own.copy(id = 13), own))
        assertEquals(BackgroundOpenTasks.Absent, select(other))
        assertEquals(BackgroundOpenTasks.Absent, select())
    }

    @Test fun beingListedFirstDoesNotMeanThatATaskIsShowing() {
        assertEquals(BackgroundOpenTasks.Found(12, false, "own"), select(own.copy(focused = false)))
        assertEquals(BackgroundOpenTasks.Found(12, false, "own"), select(own.copy(visible = false)))
    }

    @Test fun requiresACompleteSingleDisplayRoster() {
        assertEquals(BackgroundOpenTasks.Unconfirmed, select(own, users = mapOf(12 to 0, 18 to 0)))
        assertEquals(BackgroundOpenTasks.Unconfirmed, select(own, users = emptyMap()))
        assertEquals(BackgroundOpenTasks.Unconfirmed, select(own, own))
        assertEquals(BackgroundOpenTasks.Unconfirmed, select(own.copy(display = 0)))
        assertEquals(BackgroundOpenTasks.Unconfirmed, select(own.copy(token = null)))
        assertEquals(BackgroundOpenTasks.Unconfirmed, select(other.copy(basePackage = null)))
    }

    @Test fun distinguishesOtherProfilesFromAnUnverifiedLocalTask() {
        val copy = own.copy(id = 31, uid = 1010123)
        assertEquals(BackgroundOpenTasks.Absent, select(copy, users = mapOf(31 to 10)))
        assertEquals(BackgroundOpenTasks.Found(12, false, "own"), select(copy, own, users = mapOf(31 to 10, 12 to 0)))
        assertEquals(BackgroundOpenTasks.IdentityChanged, select(own.copy(uid = 10124)))
        // An unreadable uid is not compared; package, user, display and token still are.
        assertEquals(BackgroundOpenTasks.Found(12, true, "own"), select(own.copy(uid = null)))
        assertEquals(BackgroundOpenTasks.Unconfirmed, select(own.copy(uid = null, token = null)))
        assertEquals(BackgroundOpenTasks.IdentityChanged, select(own.copy(basePackage = "other.app")))
        assertEquals(BackgroundOpenTasks.IdentityChanged, select(own.copy(topPackage = "other.app")))
    }
}
