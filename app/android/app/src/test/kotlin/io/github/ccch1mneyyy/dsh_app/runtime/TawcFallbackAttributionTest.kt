package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.IOException
import org.junit.Assert.*
import org.junit.Test

class TawcFallbackAttributionTest {
    private fun classify(lines: List<String>, ready: Long? = null, code: Int = 1) =
        CrashClassifier.classify(code, ready, 50_000, 123, lines, safeMode = false, directEngine = false)

    @Test fun preLaunchCommonErrorsNeverBlameTawcroot() {
        val stalePid = IllegalStateException("cannot remove stale runtime pid file")
        val cleanupLeft = IllegalStateException("runtime cleanup incomplete; stop the engine and retry")
        val bindFailed = IOException("Cannot assign requested address")

        for (err in listOf(stalePid, cleanupLeft, bindFailed)) {
            assertFalse(SafePolicy.tawcStartExceptionFailed(err, tawc = true, launchAttempted = false))
        }
        assertFalse(SafePolicy.tawcStartExceptionFailed(bindFailed, tawc = false, launchAttempted = true))
    }

    @Test fun tawcrootSpecificLaunchExceptionsTriggerFallbackUnlessDiskIsFull() {
        val execDenied = IOException("Cannot run program \"libtawcroot.so\": error=13, Permission denied")
        assertTrue(SafePolicy.tawcStartExceptionFailed(execDenied, tawc = true, launchAttempted = true))

        val noSpaceDirect = IOException("write failed: ENOSPC (No space left on device)")
        val noSpaceWrapped = RuntimeException("dev-view failed", IOException("No space left on device"))
        assertTrue(CrashClassifier.isNoSpaceError(noSpaceDirect))
        assertTrue(CrashClassifier.isNoSpaceError(noSpaceWrapped))
        assertFalse(SafePolicy.tawcStartExceptionFailed(noSpaceDirect, tawc = true, launchAttempted = true))
        assertFalse(SafePolicy.tawcStartExceptionFailed(noSpaceWrapped, tawc = true, launchAttempted = true))
    }

    @Test fun earlyProcessFailuresFallBackExceptNoSpaceAndRecognizedDshFatals() {
        val seccompKill = classify(emptyList(), code = CrashClassifier.SIGSYS_EXIT)
        val execFailed = classify(listOf("/bin/sh: 1: exec: /usr/local/bin/dsh: Permission denied"), code = 126)
        val silentExit = classify(emptyList(), code = 139)

        assertTrue(SafePolicy.tawcLaunchFailed(seccompKill, tawc = true, launchAttempted = true))
        assertTrue(SafePolicy.tawcLaunchFailed(execFailed, tawc = true, launchAttempted = true))
        assertTrue(SafePolicy.tawcLaunchFailed(silentExit, tawc = true, launchAttempted = true))

        assertFalse(SafePolicy.tawcLaunchFailed(seccompKill, tawc = true, launchAttempted = false))
        assertFalse(SafePolicy.tawcLaunchFailed(seccompKill, tawc = false, launchAttempted = true))

        val noSpace = classify(listOf("ENOSPC: no space left on device"), code = 1)
        val pluginFatal = classify(listOf("dsh: startup failed: plugin missing"), code = 1)
        val envFatal = classify(listOf("Error: dsh: launch-only variable PATH in .env"), code = 1)
        val heapOom = classify(
            listOf("FATAL ERROR: Reached heap limit Allocation failed - JavaScript heap out of memory"),
            code = 134,
        )

        assertEquals(FailureKind.NO_SPACE, noSpace.kind)
        assertEquals(FailureKind.STARTUP_FAILED, pluginFatal.kind)
        assertEquals(FailureKind.STARTUP_FAILED, envFatal.kind)
        assertEquals(FailureKind.STARTUP_FAILED, heapOom.kind)

        assertFalse(SafePolicy.tawcLaunchFailed(noSpace, tawc = true, launchAttempted = true))
        assertFalse(SafePolicy.tawcLaunchFailed(pluginFatal, tawc = true, launchAttempted = true))
        assertFalse(SafePolicy.tawcLaunchFailed(envFatal, tawc = true, launchAttempted = true))
        assertFalse(SafePolicy.tawcLaunchFailed(heapOom, tawc = true, launchAttempted = true))
    }
}
