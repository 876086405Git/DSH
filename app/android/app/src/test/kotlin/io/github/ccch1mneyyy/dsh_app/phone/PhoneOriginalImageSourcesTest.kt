package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

/** Real Core, filter/cache, worker and owner ledger; snapshots and physical admission are ports. */
class PhoneOriginalImageSourcesTest {
    private class Fixture(val screen: PhoneScreen = PhoneScreen.MAIN) : AutoCloseable {
        val tasks = PhoneTasks()
        private val ledger = PhoneTaskObservations(tasks)
        val imageSources = linkedSetOf(APP, IMAGE_ONLY)
        var snapshot = ScreenSnapshot("${screen.prefix}1", "ordinary page", "Example", APP,
            image = byteArrayOf(1), imageMime = "image/jpeg", readPackages = setOf(APP),
            imageReadPackages = imageSources)
        var provideFrame = true
        var ocrTarget = false
        var nativeSources = setOf(APP)
        var policy = PhonePolicies(denyPackages = emptyList())
        var confirm: () -> Decision = { Decision.ALLOW_ONCE }
        var confirmations = 0
        var sourceChecks = 0
        var sends = 0
        var received: PhoneAction? = null
        private fun target(id: String, coordinate: Pair<Int, Int>? = null) = TargetInfo(id, 1,
            "按钮", "ordinary", APP, "Example", isPassword = false, isSecretField = false,
            isEditable = false, coordinate = coordinate)

        private val physical = object : PhoneDriver {
            override val screen = this@Fixture.screen
            override fun availability() = Availability(true)
            override fun foregroundPackage() = APP
            override fun observe(detail: Boolean, image: Boolean) = snapshot
            override fun runtimeFrame(screenId: String): RuntimeFrame? = if (!provideFrame) null else
                RuntimeFrame(snapshot.copy(image = null, imageMime = null),
                    FormattedScreen("ordinary page", emptyList(), 0, false, emptySet(), 0), emptyList(), complete = true)
            override fun target(screenId: String, elementId: Int) =
                this@Fixture.target(screenId, (10 to 20).takeIf { ocrTarget })
            override fun coordinateTarget(action: PhoneAction.TapXY) = VisualTarget(null, this@Fixture.target(action.screenId))
            override fun perform(action: PhoneAction): ActionResult = error("source callback required")
            override fun perform(action: PhoneAction, allowed: () -> Boolean,
                                 coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                                 actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult {
                received = action
                val admission = coordinateAdmission ?: { claim: () -> Boolean -> allowed() && claim() }
                val accepted = admission {
                    sourceChecks++
                    actionSourcesAllowed(nativeSources)
                }
                if (!accepted) return ActionResult(false, "not admitted")
                sends++
                return ActionResult(true, "synthetic send")
            }
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
            override fun open(target: PhoneAppIdentity) = error("unused")
        }
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = policy
            override fun isLocked() = false
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { confirmations++; return this@Fixture.confirm() }
                override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("unused")
                override fun status(text: String?) {}
            }
            override fun driver(screen: PhoneScreen) = physical
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) = ledger.bind(physical, owner)
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "unused"
            override fun system(): SystemApi = error("unused")
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
            override fun sleep(ms: Long) {}
        }, tasks, ActionLog())

        fun read() = core.call(PhoneToolCatalog.SCREEN,
            mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to true))
        fun tap() = core.call(PhoneToolCatalog.TAP_XY,
            mapOf("observation" to snapshot.id, "x" to 10, "y" to 20))
        fun denyAtConfirmation(pkg: String) {
            confirm = { policy = policy.copy(denyPackages = listOf(pkg)); Decision.ALLOW_ONCE }
        }
        fun assertOneClaim(output: ToolOutput, sent: Boolean) {
            assertEquals(output.text, !sent, output.isError)
            assertEquals(1, confirmations)
            assertEquals(1, sourceChecks)
            assertEquals(if (sent) 1 else 0, sends)
        }
        override fun close() { core.worker.shutdown() }
    }

    @Test fun originalImageSourcesAreCopiedBeforeConfirmationWaits() = Fixture().use { f ->
        assertNotNull(f.read().image)
        f.confirm = {
            // Deliberate mutable-source unit control: the action must retain the already-public set.
            f.imageSources.remove(IMAGE_ONLY)
            f.policy = f.policy.copy(denyPackages = listOf(IMAGE_ONLY))
            Decision.ALLOW_ONCE
        }
        f.assertOneClaim(f.tap(), sent = false)
    }

    @Test fun normalizedOcrTapUsesTheOriginalPublicImageSources() = Fixture().use { f ->
        f.ocrTarget = true
        assertNotNull(f.read().image)
        f.denyAtConfirmation(IMAGE_ONLY)
        val result = f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to f.snapshot.id, "id" to 1))
        assertTrue(f.received is PhoneAction.TapXY)
        f.assertOneClaim(result, sent = false)
    }

    @Test fun currentNativeSourcesAreStillCheckedAlongsideTheOriginalImage() = Fixture().use { f ->
        assertNotNull(f.read().image)
        f.nativeSources = setOf(APP, "current.native")
        f.denyAtConfirmation("current.native")
        f.assertOneClaim(f.tap(), sent = false)
    }

    @Test fun absentPublicImageMissingFrameAndBackgroundKeepExistingAdmission() {
        for (kind in listOf("text-only", "no-frame", "background")) {
            Fixture(if (kind == "background") PhoneScreen.BACKGROUND else PhoneScreen.MAIN).use { f ->
                if (kind == "text-only") f.snapshot = f.snapshot.copy(image = null, imageMime = null)
                if (kind == "no-frame") f.provideFrame = false
                val output = f.read()
                assertFalse(kind, output.isError)
                assertEquals(kind, kind != "text-only", output.image != null)
                f.denyAtConfirmation(IMAGE_ONLY)
                f.assertOneClaim(f.tap(), sent = true)
            }
        }
        // The port has no Main visual-receipt guard. These are compatibility controls, not proof
        // that actual Main can send without its accepted image or lose a usable image's cache.
    }

    @Test fun anUnrelatedRevocationDoesNotDiscardTheConfirmedAction() = Fixture().use { f ->
        assertNotNull(f.read().image)
        f.denyAtConfirmation("unrelated.package")
        f.assertOneClaim(f.tap(), sent = true)
    }

    companion object {
        private const val APP = "example.app"
        private const val IMAGE_ONLY = "image.only"
    }
}
