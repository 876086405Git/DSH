package io.github.ccch1mneyyy.dsh_app.files.saf

import org.junit.Assert.*
import org.junit.Test

class SafDocumentsUiPolicyTest {
    private fun candidate(name: String, exported: Boolean = true, system: Boolean = true) =
        SafDocumentsUiPolicy.Candidate("example.$name", "example.$name.Documents", exported, system)

    @Test fun onlyExportedSystemCandidatesReceiveRootRequests() {
        val hidden = candidate("hidden", exported = false)
        val thirdParty = candidate("thirdparty", system = false)
        val neither = candidate("neither", exported = false, system = false)
        val system = candidate("system")
        val attempts = mutableListOf<SafDocumentsUiPolicy.Candidate>()
        val result = SafDocumentsUiPolicy.open(
            query = { listOf(hidden, thirdParty, neither, system) },
            openRoot = { attempts += it },
        )
        assertTrue(result)
        assertEquals(listOf(system), attempts)
    }

    @Test fun rootFailuresContinueInQueryOrderAndSuccessStopsFurtherAttempts() {
        val missing = candidate("missing")
        val denied = candidate("denied")
        val available = candidate("available")
        val later = candidate("later")
        val attempts = mutableListOf<SafDocumentsUiPolicy.Candidate>()
        val result = SafDocumentsUiPolicy.open(
            query = { listOf(missing, denied, available, later) },
            openRoot = {
                attempts += it
                when (it) {
                    missing -> throw IllegalStateException("No activity accepts this request")
                    denied -> throw SecurityException("Activity launch denied")
                }
            },
        )
        assertTrue(result)
        assertEquals(listOf(missing, denied, available), attempts)
    }

    @Test fun failedRootRequestsReturnFalseSoCallerShowsManualGuide() {
        val first = candidate("first")
        val second = candidate("second")
        val attempts = mutableListOf<SafDocumentsUiPolicy.Candidate>()
        val result = SafDocumentsUiPolicy.open(
            query = { listOf(first, second) },
            openRoot = { attempts += it; throw SecurityException("Unavailable") },
        )
        assertFalse(result)
        assertEquals(listOf(first, second), attempts)
    }

    @Test fun emptyOrIneligibleOrFailingQueriesReturnFalse() {
        val attempts = mutableListOf<SafDocumentsUiPolicy.Candidate>()
        assertFalse(SafDocumentsUiPolicy.open(query = { emptyList() }, openRoot = { attempts += it }))
        assertFalse(
            SafDocumentsUiPolicy.open(
                query = { listOf(candidate("private", exported = false), candidate("ordinary", system = false)) },
                openRoot = { attempts += it },
            ),
        )
        assertFalse(
            SafDocumentsUiPolicy.open(
                query = { throw SecurityException("Package query denied") },
                openRoot = { attempts += it },
            ),
        )
        assertTrue(attempts.isEmpty())
    }
}
