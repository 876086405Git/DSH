package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.Availability
import io.github.ccch1mneyyy.dsh_app.phone.CollectResult
import io.github.ccch1mneyyy.dsh_app.phone.CollectRejection
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PendingSearchSubmit
import io.github.ccch1mneyyy.dsh_app.phone.NativeReference
import io.github.ccch1mneyyy.dsh_app.phone.PhoneDriver
import io.github.ccch1mneyyy.dsh_app.phone.PhoneRegistry
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.VisualScope
import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ImageGeometry
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ImageObservation
import io.github.ccch1mneyyy.dsh_app.phone.a11y.LocalOcrBoundary
import io.github.ccch1mneyyy.dsh_app.phone.a11y.LocalOcrResult
import io.github.ccch1mneyyy.dsh_app.phone.a11y.LocalOcrVisual
import io.github.ccch1mneyyy.dsh_app.phone.a11y.MlKitLocalOcr
import io.github.ccch1mneyyy.dsh_app.phone.VisualTarget
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDispatch
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeStop
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.DispatchTargetAdmission

/**
 * BACKGROUND [PhoneDriver] (screen ids `b<n>`): reads and drives the trusted virtual display
 * through its original privileged channel. [BackgroundControl] seals this driver on cleanup
 * and retains its resource until release is confirmed. UI selection never routes operations.
 * All calls are serialised by the bridge; this class never retries a dispatched action.
 */
class BackgroundDisplay internal constructor(
    private val channelProvider: () -> PrivilegedChannel?,
    private val mayUse: () -> Boolean,
    private val admitUse: ((() -> Unit) -> Boolean),
    private val viewport: BackgroundPolicy.Viewport = BackgroundPolicy.Viewport.PORTRAIT,
    private val onResourceReady: (PrivilegedChannel) -> Unit = {},
    private val localOcr: MlKitLocalOcr? = null,
    private val localOcrAllowed: (PhoneAppIdentity) -> Boolean = { false },
    private val installedPackage: String = SafetyRules.OWN_PACKAGE,
    private val elapsedRealtime: () -> Long = SystemClock::elapsedRealtime,
) : PhoneDriver {

    private val resourceIo = BackgroundDisplayIo<PrivilegedChannel>()
    internal val ownerToken: String get() = resourceIo.owner
    @Volatile private var displayObserved = false

    private fun recordDisplay(reply: Bundle): Bundle {
        // CREATE writes this ID immediately after allocation, even if launching the app later fails.
        if ((reply.get(Proto.DISPLAY_ID) as? Int)?.let { it > 0 } == true) displayObserved = true
        return reply
    }

    private fun scopedCall(peer: PrivilegedChannel, request: Bundle, beforeSend: () -> Unit = {}): Bundle =
        recordDisplay(OwnerScopeProtocol.execute(peer, ownerToken, request, beforeSend))

    internal fun seal() { resourceIo.seal(); coordinateImage.invalidateScope() }
    /** Called after the original worker drained. Discard all local action/observation state. */
    internal fun parkSealed(): Boolean {
        if (!resourceIo.previewClosed() || resourceIo.peer() == null) return false
        clearSnapshot()
        currentTarget = null
        openedTarget = null
        return true
    }
    internal fun previewAvailable(peer: PrivilegedChannel): Boolean = resourceIo.previewAvailable(peer)
    internal fun previewClosed(): Boolean = resourceIo.previewClosed()
    internal fun tryPreview(request: Bundle): Bundle? = resourceIo.tryPreview { peer ->
        peer.tryExecute(OwnerScopeProtocol.request(request))?.let { recordDisplay(OwnerScopeProtocol.response(ownerToken, it)) }
    }

    override val screen: PhoneScreen = PhoneScreen.BACKGROUND

    // The app the model last saw on top (what it opened, or what a later read showed). Actions are
    // addressed to it; every read follows the screen as it actually is.
    @Volatile private var currentTarget: PhoneAppIdentity? = null
    // The app the last open asked for, only to tell the model when the screen shows another one.
    @Volatile private var openedTarget: PhoneAppIdentity? = null
    private var coordinateSupported = false
    private var afterVisualSupported = false
    private var navigationSupported = false
    private var runtimeWaitSupported = false
    private val coordinateImage = BackgroundCoordinateImage()
    private var coordinateOcrEpoch: Long? = null
    private var counter = 0
    private var previousLabels: Set<String> = emptySet()
    private val runtimeWaits = RuntimeDriverWait()
    private val parentReadDeadlineStop = RuntimeStop(PlanOutcome.TIMEOUT, Reasons.of("deadlineReached"))
    private class ParentReadDeadline : InterruptedException()
    private data class ActionWait(val before: RuntimeFrame?, val firstMs: Long)
    private val actionWaits = ThreadLocal<ActionWait?>()
    private val collecting = ThreadLocal<Boolean>()
    private data class Observation(val frame: RuntimeFrame, val elements: List<Element>, val response: Bundle?) {
        val id get() = frame.snapshot.id
    }
    @Volatile private var latest: Observation? = null
    private data class NativeScreen(val frame: RuntimeFrame, val elements: List<Element>, val target: PhoneAppIdentity) {
        val id get() = frame.snapshot.id
    }
    @Volatile private var numberedScreens = emptyList<NativeScreen>()
    @Volatile private var currentNativeScreen: NativeScreen? = null
    private val nativeGrants = BackgroundNativeGrants()
    private class NativeScreenReference(val issuer: BackgroundDisplay, val grant: BackgroundNativeGrants.Grant,
                                        val screen: NativeScreen, val allowed: () -> Boolean) : NativeReference {
        override val screenId get() = screen.id
    }

    private fun referenceAllowed(reference: NativeReference?): Boolean = reference == null ||
        reference is NativeScreenReference && reference.issuer === this && nativeGrants.allows(reference.grant) &&
            !resourceIo.previewClosed() && reference.allowed()

    private fun nativeScreen(screenId: String, forAction: Boolean = true): NativeScreen? {
        if (resourceIo.previewClosed()) return null
        val reference = runtimeWaits.current()?.request?.nativeReference
        if (reference != null) {
            if (reference.screenId == screenId)
                return (reference as? NativeScreenReference)?.takeIf { referenceAllowed(it) }?.screen
            if (forAction) return null
        }
        return numberedScreens.firstOrNull { it.id == screenId }
            ?: currentNativeScreen?.takeIf { it.id == screenId &&
                (!forAction || runtimeWaits.current()?.request?.allowPrivateTargets == true) }
    }

    override fun commitReturnedObservation(screenId: String): Boolean {
        if (resourceIo.previewClosed()) return false
        return try {
            resourceIo.commitObservation {
                synchronized(nativeGrants) {
                    val screen = currentNativeScreen?.takeIf { it.id == screenId && latest?.id == screenId }
                        ?: return@synchronized false
                    numberedScreens = listOf(screen) + numberedScreens.filter { it.id != screenId }.take(1)
                    true
                }
            }
        } catch (error: IllegalStateException) {
            if (resourceIo.previewClosed()) false else throw error
        }
    }

    override fun nativeReference(screenId: String, allowed: () -> Boolean): NativeReference? {
        if (resourceIo.previewClosed() || !allowed()) return null
        return synchronized(nativeGrants) {
            val screen = numberedScreens.firstOrNull { it.id == screenId } ?: return null
            val grant = nativeGrants.issue(screen.target) ?: return null
            NativeScreenReference(this, grant, screen, allowed)
        }
    }

    private fun clearNativeScreens(keepBoundReferences: Boolean = false) = synchronized(nativeGrants) {
        numberedScreens = emptyList()
        currentNativeScreen = null
        if (!keepBoundReferences) nativeGrants.revoke()
    }

    override fun runtimeFrame(screenId: String): RuntimeFrame? {
        if (resourceIo.previewClosed()) return null
        val reference = runtimeWaits.current()?.request?.nativeReference
        if (reference?.screenId == screenId) return nativeScreen(screenId, forAction = false)?.frame
        return latest?.frame?.takeIf { it.snapshot.id == screenId }
            ?: nativeScreen(screenId, forAction = false)?.frame
    }

    override fun runtimeBaseline(): RuntimeFrame? = baselineCapture()?.second

    private fun baselineCapture(): Pair<Bundle, RuntimeFrame>? {
        if (currentTarget == null) return null
        return try {
            val response = readRuntimeResponse(invalidateOnFailure = false) ?: return null
            response to privateRuntimeFrame(response)
        }
        catch (error: InterruptedException) { Thread.currentThread().interrupt(); throw error }
        catch (_: Exception) { null } // Missing evidence cannot create a new refusal or an old-frame baseline.
    }

    private fun runtimeBeforeDispatch(op: String? = null): ActionResult? {
        if (collecting.get() == true) return null
        val scope = runtimeWaits.current() ?: return null
        val deferred = runtimeWaitSupported && BackgroundRuntime.validRequest(op, true, 1)
        val captured = if (scope.request.onBeforeDispatch != null || deferred) baselineCapture() else null
        if (deferred) actionWaits.set(ActionWait(captured?.second, BackgroundRuntime.firstMs(checkNotNull(op))))
        val refused = BackgroundRuntime.beforeDispatch(scope.request, { captured },
            { it.second }, { publishRuntimeResponse(it.first) })
        if (parentReadStopped(scope)) return ActionResult(false,
            Reasons.of("deadlineReached", null, actionAttempted = false), deadlineReached = true)
        if (refused != null) scope.recordStop(RuntimeStop(PlanOutcome.SENSITIVE, refused.message))
        return refused
    }

    override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T): RuntimeDriverResult<T> {
        val previous = actionWaits.get()
        actionWaits.remove()
        try { return runtimeWaits.within(wait, block) }
        finally { if (previous == null) actionWaits.remove() else actionWaits.set(previous) }
    }

    override fun awaitRuntime(wait: RuntimeWait): RuntimeDispatch {
        fun await(): RuntimeDispatch {
            val scope = checkNotNull(runtimeWaits.current())
            val before = scope.waitMs
            if (scope.request.condition == null) {
                val snapshot = observeFrame(true, false, false)
                // Reuse this wait's existing observation; cleanup alone must not start polling.
                runtimePostRead(latest?.response)
                if (scope.stop === parentReadDeadlineStop) {
                    if (!parentReadStopped(scope)) throw InterruptedException()
                    return RuntimeDispatch(PlanOutcome.TIMEOUT, message = parentReadDeadlineStop.message,
                        waitMs = scope.waitMs - before, waitedFor = scope.waitedFor)
                }
                return RuntimeDispatch(frame = runtimeFrame(snapshot.id), waitMs = scope.waitMs - before,
                    waitedFor = scope.waitedFor, yieldedForLocalAction = scope.yieldedForLocalAction)
            }
            val observed = latest
            val response = runtimePostRead(observed?.response)
            if (scope.stop === parentReadDeadlineStop) {
                if (!parentReadStopped(scope)) throw InterruptedException()
                return RuntimeDispatch(PlanOutcome.TIMEOUT, message = parentReadDeadlineStop.message,
                    waitMs = scope.waitMs - before, waitedFor = scope.waitedFor)
            }
            val snapshot = if (response == null) latest?.frame?.snapshot
                else if (observed != null && response === observed.response) observed.frame.snapshot
                else publishRuntimeResponse(response)
            return RuntimeDispatch(frame = snapshot?.let { runtimeFrame(it.id) }, waitMs = scope.waitMs - before,
                waitedFor = scope.waitedFor, candidates = scope.candidates,
                yieldedForLocalAction = scope.yieldedForLocalAction)
        }
        return if (runtimeWaits.current() == null) withRuntimeWait(wait, ::await).value else await()
    }

    override fun availability(): Availability {
        if (Build.VERSION.SDK_INT < BackgroundPolicy.MIN_SDK)
            // l10n:keep agent screen protocol
            return Availability(false, "不打扰模式需要 Android 14 或更高版本")
        val channel = resourceIo.peer() ?: channelProvider()
        if (channel == null || !channel.alive())
            // l10n:keep agent screen protocol
            return Availability(false, "不打扰模式的特权通道未就绪")
        return Availability(true)
    }

    private fun channel(): PrivilegedChannel =
        // l10n:keep agent screen protocol
        resourceIo.peer() ?: channelProvider() ?: throw IllegalStateException("背景屏通道未就绪")

    override fun open(target: PhoneAppIdentity): ActionResult = open(target) { true }

    override fun open(target: PhoneAppIdentity, allowed: () -> Boolean): ActionResult {
        // The IO lane does not inherit the invocation's ThreadLocal runtime scope.
        val detailedPostRead = runtimeWaits.current()?.request?.onLocalAction != null
        val deadlineElapsedMs = runtimeWaits.current()?.request?.deadlineElapsedMs
        var launch: BackgroundNativeGrants.Launch? = null
        return try {
            if (allowed()) runtimeBeforeDispatch(Proto.OP_LAUNCH)?.let { return it }
            val response = resourceIo.call {
                if (!allowed()) throw NotAdmitted()
                resourceIo.commitObservation {
                    val sameApp = target.takeIf { currentTarget == it && resourceIo.peer() != null }
                    launch = nativeGrants.beginLaunch(sameApp, ::clearSnapshot)
                    currentTarget = target
                    openedTarget = target
                }
                check(mayUse()) { Reasons.of("deviceUnavailable") }
                val active = channel()
                val request = Bundle().apply {
                    putString(Proto.OP, Proto.OP_LAUNCH)
                    putInt(Proto.RELEASE_RECEIPT, 1)
                    putString(Proto.OWNER, ownerToken)
                    putTarget(this, target)
                    putInt(Proto.SHORT_SIDE, 720)
                    putString(Proto.VIEWPORT_PRESET, viewport.preset)
                    putBoolean(Proto.LOCAL_VISUAL, true)
                    putInt(Proto.WANT_IMAGE, 0)
                    if (detailedPostRead) putBoolean(Proto.DETAIL, true)
                    deadlineElapsedMs?.let { putLong(Proto.ACTION_DEADLINE_ELAPSED_MS, it) }
                }
                val response = if (resourceIo.peer() == null) {
                    // Optional features only: a missing field turns that feature off, never the screen.
                    val probe = active.execute(Bundle().apply { putString(Proto.OP, Proto.OP_PROBE) })
                    coordinateSupported = probe.get(Proto.BACKGROUND_COORDINATES) is Int &&
                        probe.getInt(Proto.BACKGROUND_COORDINATES) == 1
                    afterVisualSupported = BackgroundAfterVisual.supported(probe.get(Proto.AFTER_LOCAL_VISUAL))
                    navigationSupported = BackgroundNavigationProtocol.supported(probe.get(Proto.REPLAY_NAVIGATION))
                    runtimeWaitSupported = BackgroundRuntime.supported(probe.get(Proto.RUNTIME_WAIT))
                    check(mayUse() && !resourceIo.previewClosed()) { Reasons.of("deviceUnavailable") }
                    // The first request creates the screen and pins this peer before any transport write.
                    OwnerScopeProtocol.first(resourceIo, active, request, onScopedReply = { recordDisplay(it) }) { commit ->
                        admitUse {
                            if (!allowed()) throw NotAdmitted()
                            commit()
                        }
                    }
                } else scopedCall(active, request) {
                    check(admitUse {
                        if (!allowed()) throw NotAdmitted()
                        resourceIo.checkDispatch()
                    }) { Reasons.of("deviceUnavailable") }
                }
                onResourceReady(active)
                response
            }
            // Decode on the invocation thread: condition sampling must neither lose its scope nor re-enter the IO lane.
            val result = toResult(response, target, "已在后台屏打开") // l10n:keep agent screen protocol
            val confirmed = result.ok && TargetIdentity.backgroundOpenConfirmed(target,
                response.get(Proto.OK), response.get(Proto.BACKGROUND_OPEN_EVIDENCE), response.get(Proto.DISPLAY_ID),
                response.get(Proto.TARGET_IDENTITY_VERSION), response.get(Proto.PKG), response.get(Proto.TARGET_UID))
            val shown = currentNativeScreen?.takeIf { it.id == result.screen?.id }?.target
            nativeGrants.finishLaunch(checkNotNull(launch), (response.get(Proto.DISPLAY_ID) as? Int).takeIf { confirmed }, shown)
            result.copy(backgroundOpenConfirmed = confirmed)
        } catch (error: Throwable) {
            clearSnapshot()
            launch?.let { nativeGrants.finishLaunch(it, null, null) }
            if (resourceIo.peer() == null) resourceIo.seal()
            if (error is NotAdmitted) ActionResult(false, PhoneTasks.STOPPED_MESSAGE) else throw error
        }
    }

    override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot = observeFrame(detail, image, true)

    override fun observe(detail: Boolean, image: Boolean, automaticImage: Boolean): ScreenSnapshot =
        observeFrame(detail, image, true, automaticImage)

    private fun observeFrame(detail: Boolean, image: Boolean, requestLocalText: Boolean, automaticImage: Boolean = false,
                             referenceTarget: PhoneAppIdentity? = null, nativeRequest: Map<String, Any?>? = null,
                             checkRead: ((PhoneAppIdentity) -> Unit)? = null): ScreenSnapshot {
        coordinateImage.clear()
        val started = SystemClock.uptimeMillis()
        val ocrEpoch = if (requestLocalText) localOcr?.enabledEpoch() else null
        val target = referenceTarget ?: currentTarget ?: return idleSnapshot()
        val pixels = image || automaticImage || (ocrEpoch != null && coordinateSupported && localReadAllowed(target))
        val request = Bundle().apply {
            putString(Proto.OP, Proto.OP_OBSERVE)
            putString(Proto.OWNER, ownerToken)
            putTarget(this, target)
            putOpened(this)
            putBoolean(Proto.DETAIL, detail)
            putBoolean(Proto.WANT_IMAGE, pixels)
            if (pixels && coordinateSupported) putInt(Proto.BACKGROUND_COORDINATES, 1)
            putBoolean(Proto.LOCAL_VISUAL, true)
            nativeRequest?.let { targetFields(this, it) }
        }
        val response = try {
            if (checkRead != null) observeWithinBudget(request) { checkRead(target) }
            else resourceIo.call { scopedCall(channel(), request) }
        } catch (e: Exception) {
            clearSnapshot()
            throw e
        } ?: throw ParentReadDeadline()
        requireObservation(response.getBoolean(Proto.OK), response.getString(Proto.ERROR), response.getString(Proto.ERROR_DETAIL))
        val shown = shownApp(response, referenceTarget) ?: return emptySnapshot(response)
        // Local OCR follows the app actually read, under that app's own permission.
        val local = if (requestLocalText) readLocalText(response, shown, ocrEpoch, started) else null
        return ocrSnapshot(response, shown, false, image || (automaticImage && response.get(Proto.POOR) == true), local, ocrEpoch)
    }

    private fun ocrSnapshot(response: Bundle, target: PhoneAppIdentity, markNew: Boolean, image: Boolean,
                            result: LocalOcrVisual.Output?, ocrEpoch: Long?, runtimeAfter: Boolean = false): ScreenSnapshot {
        var local = result
        val epochCurrent = ocrEpoch == null || localOcr?.enabledEpoch() == ocrEpoch
        if (!epochCurrent && local != null) local = LocalOcrVisual.Output(
            LocalOcrBoundary.message(LocalOcrResult.Unavailable(
                if (localOcr?.enabled == false) LocalOcrResult.Reason.DISABLED else LocalOcrResult.Reason.CANCELLED)),
            local.sensitiveText, false, redactedBounds = local.redactedBounds, secretBounds = local.secretBounds,
            redactedImage = local.redactedImage)
        // Public images retain their original eligibility. The OCR-only token is committed
        // together with its exact observation, never after the resource publication gate.
        val onlyOcr = ocrEpoch.takeIf { !image && epochCurrent && local?.hasPoints == true }
        return snapshot(response, target, markNew = markNew, publishImage = image,
            localText = local, coordinatesAllowed = image || (epochCurrent && local?.hasPoints == true),
            ocrOnlyEpoch = onlyOcr, runtimeAfter = runtimeAfter)
    }

    private fun localReadAllowed(target: PhoneAppIdentity): Boolean = !Thread.currentThread().isInterrupted &&
        mayUse() && !resourceIo.previewClosed() && localOcrAllowed(target)

    /** The receipt is input evidence, never a claim that every pixel has no sensitive content. */
    private fun readLocalText(response: Bundle, target: PhoneAppIdentity, expectedEpoch: Long?,
                              started: Long): LocalOcrVisual.Output? {
        if (response.get(Proto.POOR) != true) return null
        fun diagnostic(reason: LocalOcrResult.Reason) = LocalOcrVisual.Output(
            LocalOcrBoundary.message(LocalOcrResult.Unavailable(reason)), false, false)
        if (!localReadAllowed(target)) return diagnostic(LocalOcrResult.Reason.PRIVACY_UNVERIFIED)
        val host = localOcr ?: return diagnostic(LocalOcrResult.Reason.NOT_INSTALLED)
        if (expectedEpoch == null || host.enabledEpoch() != expectedEpoch)
            return diagnostic(if (!host.enabled) LocalOcrResult.Reason.DISABLED else LocalOcrResult.Reason.CANCELLED)
        val receipt = if (coordinateSupported && response.get(Proto.OK) == true &&
            response.get(Proto.SECURE) == false && response.get(Proto.FRAME_NOT_READY) != true &&
            response.get(Proto.IMAGE_OMITTED) != true && response.get(Proto.COORDINATE_SCOPE_VERSION) is Int &&
            response.getInt(Proto.COORDINATE_SCOPE_VERSION) == 1 && response.get(Proto.COORDINATE_SCOPE_KNOWN) == true &&
            (response.get(Proto.DISPLAY_ID) as? Int)?.let { it >= 0 } == true &&
            TargetIdentity.receipt(target, response.get(Proto.TARGET_IDENTITY_VERSION), response.get(Proto.PKG), response.get(Proto.TARGET_UID))) {
            BackgroundCoordinateImage.Receipt.parse(response.get(Proto.BACKGROUND_COORDINATES),
                response.get(Proto.COORDINATE_OBSERVATION), response.get(Proto.COORDINATE_WIDTH), response.get(Proto.COORDINATE_HEIGHT))
        } else null
        val jpeg = response.getByteArray("imageBytes")
        if (receipt == null || jpeg == null || jpeg.isEmpty() || response.getString("imageMime") != "image/jpeg")
            return diagnostic(LocalOcrResult.Reason.PRIVACY_UNVERIFIED)
        val deadline = minOf(started + 4_800L, SystemClock.uptimeMillis() + 2_500L)
        val cancelled = { !localReadAllowed(target) || host.enabledEpoch() != expectedEpoch }
        val read = try { BackgroundLocalOcr.read(jpeg, receipt, host, deadline, cancelled) }
        catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return diagnostic(LocalOcrResult.Reason.CANCELLED)
        } catch (_: Exception) { BackgroundLocalOcr.Read(LocalOcrResult.Failed(LocalOcrResult.Failure.ENGINE), jpeg) }
        response.putByteArray("imageBytes", read.jpeg)
        if (read.jpeg == null) response.remove("imageMime")
        // An already returned result can contain a same-frame privacy fact. Preserve that
        // fact even if OFF/deadline now suppresses its text and points; no further SDK work.
        val output = LocalOcrVisual.format(read.text, receipt.width, receipt.height,
            VisualBounds(0, 0, receipt.width, receipt.height), ImageGeometry(0, 0, 1f, 1f, receipt.width, receipt.height))
            .copy(redactedImage = read.jpeg?.takeIf { it.isNotEmpty() && read.text is LocalOcrResult.Recognized })
        if (cancelled()) return diagnostic(if (!host.enabled) LocalOcrResult.Reason.DISABLED else LocalOcrResult.Reason.CANCELLED)
            .copy(sensitiveText = output.sensitiveText, redactedBounds = output.redactedBounds, secretBounds = output.secretBounds,
                redactedImage = output.redactedImage)
        if (SystemClock.uptimeMillis() >= deadline) return diagnostic(LocalOcrResult.Reason.DEADLINE)
            .copy(sensitiveText = output.sensitiveText, redactedBounds = output.redactedBounds, secretBounds = output.secretBounds,
                redactedImage = output.redactedImage)
        return output
    }

    private fun coordinateEpochCurrent(): Boolean {
        val token = coordinateOcrEpoch ?: return true
        if (localOcr?.enabledEpoch() == token) return true
        coordinateImage.clear()
        return false
    }

    override fun acceptVisualObservation(screenId: String) {
        if (coordinateEpochCurrent()) coordinateImage.accept(screenId)
    }
    override fun rejectVisualObservation(screenId: String) { coordinateImage.reject(screenId) }
    override fun visualScope(screenId: String): VisualScope? = coordinateImage.scope(screenId)
    override fun coordinateTarget(action: PhoneAction.TapXY): VisualTarget? {
        if (!coordinateEpochCurrent()) return null
        val scope = coordinateImage.acceptedScope(action.screenId) ?: return null
        if (latest?.elements.isNullOrEmpty()) return VisualTarget(null, TargetInfo(action.screenId, 0, "坐标", "", // l10n:keep native role
            scope.packageName, null, isPassword = false, isSecretField = false, isEditable = false), unreadable = true)
        if (action.gesture != PhoneAction.CoordinateGesture.TAP) return null
        coordinateImage.sensitiveTargetAt(action.screenId, action.x, action.y)?.let {
            return VisualTarget(scope, it.target(action.screenId, scope.packageName))
        }
        val index = coordinateImage.targetAt(action.screenId, action.x, action.y) ?: return null
        val target = target(action.screenId, index) ?: return null
        return VisualTarget(scope, target)
    }

    /** A failed read is not an empty snapshot; old element numbers are no longer actionable. */
    internal fun requireObservation(ok: Boolean, code: String?, detail: String?) {
        if (ok) return
        clearSnapshot()
        throw IllegalStateException(Reasons.of(code, detail))
    }

    /** The app a reply names as on top; null when the screen shows none. */
    private fun shownApp(response: Bundle, referenceTarget: PhoneAppIdentity? = null): PhoneAppIdentity? {
        val pkg = response.getString(Proto.PKG) ?: return null
        // An unreadable uid is not a different app: keep the one already known for this package.
        // Another package without any uid (task info and package lookup both failed) cannot be read.
        val uid = response.get(Proto.TARGET_UID)
        TargetIdentity.shown(pkg, uid)?.let { return it }
        val current = currentTarget?.takeIf { it.packageName == pkg }
        if (referenceTarget?.packageName == pkg) {
            // An ordinary read can reuse its requested package, except when known profiles disagree.
            check(uid == null && (current == null || current == referenceTarget) &&
                BackgroundObserveTarget.sourceMatches(referenceTarget, response::get)) {
                Reasons.of("targetIdentityUnavailable")
            }
            return referenceTarget
        }
        return current ?: throw IllegalStateException(Reasons.of("treeUnavailable"))
    }

    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult =
        collect(screenId, listElementId, maxPages, until) { true }

    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?, allowed: () -> Boolean): CollectResult =
        collect(screenId, listElementId, maxPages, until, allowed) { true }

    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                         allowed: () -> Boolean, canRead: (String?) -> Boolean): CollectResult {
        val previous = collecting.get()
        collecting.set(true)
        val result = try { collectPages(screenId, listElementId, maxPages, until, allowed, canRead) }
        finally { if (previous == null) collecting.remove() else collecting.set(previous) }
        val scope = runtimeWaits.current()
        if (previous == true || scope?.request?.condition == null || !allowed() ||
            result.stopReason !in setOf("listEnd", "pageLimit", "untilMatched", SafetyRules.OWN_APP_NO_PAGING)) return result
        val observed = if (result.screen == null) runtimePostRead(null)?.let(::publishRuntimeResponse)
            else awaitRuntime(scope.request).frame?.snapshot
        if (observed == null) return result
        return result.copy(screen = observed, readPackages = result.readPackages + observed.readPackages)
    }

    private fun collectPages(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                             allowed: () -> Boolean, canRead: (String?) -> Boolean): CollectResult {
        if (!allowed()) return CollectResult(emptyList(), 0, PhoneTasks.STOPPED_MESSAGE, null)
        val original = nativeScreen(screenId) ?: throw IllegalStateException(Reasons.of("staleSnapshot"))
        val reference = runtimeWaits.current()?.request?.nativeReference
        val activeAllowed = { allowed() && referenceAllowed(reference) }
        val scope = runtimeWaits.current()
        val checkRead = scope?.request?.deadlineElapsedMs?.let {
            { target: PhoneAppIdentity ->
                if (!canRead(target.packageName)) throw BackgroundCollect.ReadStopped(
                    "本页内容不允许读取", CollectRejection.READ_REFUSED) // l10n:keep agent collect result
                if (!activeAllowed()) throw BackgroundCollect.ReadStopped(PhoneTasks.STOPPED_MESSAGE)
            }
        }
        var firstRead = true
        return BackgroundCollect.collect(original.target, original.elements, listElementId, maxPages, until,
            activeAllowed, canRead,
            observe = { fields ->
                // A list beyond the compact prefix is read in detail on every page: a compact
                // page would keep showing the same first rows and end the list early.
                val first = firstRead
                val detail = listElementId > BackgroundTree.COMPACT_ELEMENT_LIMIT ||
                    first && (maxPages <= 1 || scope?.request?.onBeforeDispatch != null)
                firstRead = false
                val snapshot = try {
                    observeFrame(detail, false, false, referenceTarget = original.target.takeIf { first },
                        nativeRequest = fields, checkRead = checkRead)
                } catch (error: ParentReadDeadline) {
                    if (!parentReadStopped(scope)) throw error
                    throw BackgroundCollect.ReadStopped(Reasons.of("deadlineReached"), deadline = true)
                }
                val observed = checkNotNull(latest?.takeIf { it.id == snapshot.id })
                BackgroundCollect.Page(snapshot, observed.elements, checkNotNull(observed.response)::get)
            },
            scroll = { snapshot ->
                val child = scope?.request?.let(BackgroundCollect::followingWait)
                fun nextPage() = perform(PhoneAction.Scroll(snapshot.id, null, PhoneAction.Direction.DOWN)) {
                    activeAllowed() && canRead(snapshot.packageName)
                }
                if (child == null) nextPage() else withRuntimeWait(child, ::nextPage).value
            },
            beforeFirst = { page ->
                val fresh = runtimeFrame(page.snapshot.id)?.takeIf { it.snapshot.id == page.snapshot.id }
                val captured = fresh?.let { page.snapshot to it }
                val refused = BackgroundRuntime.beforeDispatch(scope?.request, { captured }, { it.second }, { it.first })
                if (parentReadStopped(scope)) ActionResult(false,
                    Reasons.of("deadlineReached", null, actionAttempted = false), deadlineReached = true) else refused
            },
            targetObserved = { page, selected ->
                val frame = runtimeFrame(page.snapshot.id)?.takeIf { it.snapshot.id == page.snapshot.id &&
                    it.complete && it.targetComplete && it.formatted.hidden == 0 }
                val canonical = frame?.let { current ->
                    io.github.ccch1mneyyy.dsh_app.phone.runtime.PhoneSelector.resolve(
                        io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector.Id(page.snapshot.id, selected.id),
                        current.formatted, page.snapshot.id) as? io.github.ccch1mneyyy.dsh_app.phone.runtime.SelectorResolution.Found
                }
                if (canonical?.element?.id == selected.id)
                    scope?.request?.onDispatchTargetObserved?.invoke(TargetInfo(screenId, selected.id, selected.role,
                        selected.label, selected.packageName, page.snapshot.appLabel, selected.isPassword,
                        selected.isSecretField, selected.isEditable, selected.viewId, selected.inputLabel,
                        selectorRecordable = canonical.recordable, selectorResolved = canonical.resolved,
                        selectorResolvedRecordable = canonical.recordable,
                        selectorReadPackages = page.snapshot.readPackages + listOfNotNull(page.snapshot.packageName)))
            }, nativeTargetMissing = { scope?.request?.onNativeTargetMissing?.invoke() })
    }

    override fun target(screenId: String, elementId: Int): TargetInfo? {
        val observed = latest
        if (observed?.id == screenId && runtimeWaits.current()?.request?.nativeReference == null && !resourceIo.previewClosed())
            observed.frame.formatted.element(elementId)?.takeIf { it.coordinate != null }?.let { region ->
            if (!coordinateEpochCurrent() || !coordinateImage.isAccepted(screenId)) return null
            return TargetInfo(screenId, region.id, region.role, region.ocrText ?: region.label,
                region.packageName, observed.frame.snapshot.appLabel, false, false, false,
                coordinate = region.coordinate)
        }
        val e = nativeScreen(screenId)?.elements?.getOrNull(elementId - 1) ?: return null
        return TargetInfo(
            screenId = screenId,
            elementId = elementId,
            role = e.role,
            label = e.label,
            packageName = e.packageName,
            appLabel = null,
            isPassword = e.isPassword,
            isSecretField = e.isSecretField,
            isEditable = e.isEditable,
            viewId = e.viewId,
            inputLabel = e.inputLabel,
            isSearchField = e.isSearchField,
        )
    }

    internal fun existingReplayTarget(app: PhoneAppIdentity): Boolean = mayUse() &&
        resourceIo.existingResource { currentTarget == app }

    override fun prepareSkillReplayStep(step: io.github.ccch1mneyyy.dsh_app.phone.SkillReplayStep):
        io.github.ccch1mneyyy.dsh_app.phone.Either<String, io.github.ccch1mneyyy.dsh_app.phone.SkillReplayPlan> {
        val relation = io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRoute.Step(
            io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRoute.Op.SELECT_OPTION, "app1", PhoneScreen.BACKGROUND,
            "navigation", "bottom-tabs", io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRoute.Value.OptionLiteral("more"),
            io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRoute.Post.OptionSelected)
        val target = currentTarget
        val peer = resourceIo.peer()
        if (step.relation != relation || target == null || peer == null || !navigationSupported ||
            target.packageName != step.app.packageName || target.uid != step.app.uid || !existingReplayTarget(target))
            return io.github.ccch1mneyyy.dsh_app.phone.Either.Left("原后台屏或公共导航能力不可用，未执行；不会另开应用或切到主屏。") // l10n:keep
        val request = navigationRequest(step, null)
        val parsed = checkNotNull(BackgroundNavigationProtocol.request(request.keySet(), request::get))
        val response = dispatch({ navigationCurrent(target, peer) }) {
            scopedCall(peer, request, it)
        } ?: return io.github.ccch1mneyyy.dsh_app.phone.Either.Left(PhoneTasks.STOPPED_MESSAGE)
        val facts = navigationFacts(response, target, parsed)
            ?: return io.github.ccch1mneyyy.dsh_app.phone.Either.Left("后台公共导航前读未获完整核验，未执行。") // l10n:keep
        return resourceIo.commitObservation {
            check(currentTarget == target && resourceIo.peer() === peer) { Reasons.of("foregroundChanged") }
            io.github.ccch1mneyyy.dsh_app.phone.Either.Right(BackgroundNavigationPlan(step, target, peer, facts))
        }
    }

    private fun navigationCurrent(target: PhoneAppIdentity, peer: PrivilegedChannel): Boolean =
        mayUse() && resourceIo.existingResource {
            it === peer && currentTarget == target
        }

    private fun navigationRequest(step: io.github.ccch1mneyyy.dsh_app.phone.SkillReplayStep,
                                  before: BackgroundNavigationProtocol.Facts?): Bundle = Bundle().apply {
        putString(Proto.OP, Proto.OP_REPLAY_NAVIGATION); putString(Proto.OWNER, ownerToken)
        putTarget(this, PhoneAppIdentity(step.app.packageName, step.app.uid))
        putInt(Proto.REPLAY_NAVIGATION, 1); putString("mode", if (before == null) "inspect" else "execute")
        putString("descriptorId", BackgroundNavigationProtocol.DESCRIPTOR); putString("option", "more")
        putLong("appVersion", step.app.version); putLong("appUpdated", step.app.updated); putString("appSigningDigest", step.app.signers)
        if (before != null) {
            putInt("expectedWindowId", before.window); putString("expectedSelected", before.selected)
            putString("expectedTargetLabel", before.label); putBoolean("readOnly", before.selected == "nav_more")
        }
    }

    private fun navigationFacts(response: Bundle, target: PhoneAppIdentity,
                                request: BackgroundNavigationProtocol.Request): BackgroundNavigationProtocol.Facts? {
        if (response.get(Proto.OK) != true || !TargetIdentity.receipt(target,
                response.get(Proto.TARGET_IDENTITY_VERSION), response.get(Proto.PKG), response.get(Proto.TARGET_UID))) return null
        val facts = response.get(Proto.NAVIGATION) as? Bundle ?: return null
        return BackgroundNavigationProtocol.facts(facts.keySet(), facts::get, request)
    }

    /** Private evidence only: no public screen, coordinate or focus publication or model ledger. */
    private fun navigationScreen(facts: BackgroundNavigationProtocol.Facts, target: PhoneAppIdentity): ScreenSnapshot =
        ScreenSnapshot("private-bg-${java.util.UUID.randomUUID()}", "后台公共导航：${facts.selected}", // l10n:keep
            null, target.packageName, readPackages = setOf(target.packageName))

    private inner class BackgroundNavigationPlan(private val step: io.github.ccch1mneyyy.dsh_app.phone.SkillReplayStep,
        private val originalTarget: PhoneAppIdentity, private val peer: PrivilegedChannel,
        private val inspected: BackgroundNavigationProtocol.Facts) : io.github.ccch1mneyyy.dsh_app.phone.SkillReplayPlan {
        private var used = false
        private var closed = false
        override val before = navigationScreen(inspected, originalTarget)
        override val alreadySatisfied = inspected.selected == "nav_more"
        override val target = if (alreadySatisfied) null else TargetInfo(before.id, 1, "按钮", inspected.label, // l10n:keep
            originalTarget.packageName, null, false, false, false, "${originalTarget.packageName}:id/nav_more")
        @Volatile override var attempted = false
            private set
        @Volatile override var dispatchUncertain = false
            private set
        @Volatile override var post = io.github.ccch1mneyyy.dsh_app.phone.SkillReplayPost.UNKNOWN
            private set
        override fun close() { synchronized(this) { closed = true } }
        override fun perform(allowed: () -> Boolean): ActionResult {
            synchronized(this) {
                if (used || closed) return ActionResult(false, "原后台路线步骤已使用或失效，没有再次操作。") // l10n:keep
                used = true
            }
            val request = navigationRequest(step, inspected)
            val parsed = checkNotNull(BackgroundNavigationProtocol.request(request.keySet(), request::get))
            val response = dispatch({ allowed() && navigationCurrent(originalTarget, peer) }) { beforeSend ->
                scopedCall(peer, request) {
                    beforeSend()
                    // Exact original transport admission. A read-only revalidation cannot click.
                    synchronized(this) {
                        check(!closed) { "Original navigation plan was closed" }
                        if (!alreadySatisfied) dispatchUncertain = true
                    }
                }
            } ?: return ActionResult(false, PhoneTasks.STOPPED_MESSAGE)
            val facts = navigationFacts(response, originalTarget, parsed)
                ?: return ActionResult(false, "后台路线回执不完整，结果未知；不要重复动作。") // l10n:keep
            attempted = facts.attempted
            dispatchUncertain = false // Only the complete matching typed receipt settles this fact.
            if (!allowed()) return ActionResult(false, PhoneTasks.STOPPED_MESSAGE)
            return resourceIo.commitObservation {
                check(currentTarget == originalTarget && resourceIo.peer() === peer) { Reasons.of("foregroundChanged") }
                synchronized(this) {
                    check(!closed) { "Original navigation plan was closed" }
                    post = if (facts.post == "satisfied") io.github.ccch1mneyyy.dsh_app.phone.SkillReplayPost.SATISFIED
                    else io.github.ccch1mneyyy.dsh_app.phone.SkillReplayPost.DIFFERENT
                ActionResult(true, "后台公共导航取得同请求后置核验；不证明应用外部业务成功。", // l10n:keep
                    navigationScreen(facts, originalTarget), navigationWitness =
                    io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillNavigationWitness(
                        step.app.uid, step.app.version, step.app.updated, step.app.signers))
                }
            }
        }
    }

    override fun perform(action: PhoneAction): ActionResult = perform(action) { true }

    override fun perform(action: PhoneAction, allowed: () -> Boolean): ActionResult =
        perform(action, allowed, null) { true }

    override fun perform(action: PhoneAction, allowed: () -> Boolean, coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                         actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult {
        // Capture on the invocation thread, including collect's internal scrolls.
        val deadlineElapsedMs = runtimeWaits.current()?.request?.deadlineElapsedMs
        val started = if (afterVisualSupported) SystemClock.uptimeMillis() else 0L
        val epoch = localOcr?.enabledEpoch()
        val reference = runtimeWaits.current()?.request?.nativeReference
        val activeAllowed = { allowed() && referenceAllowed(reference) }
        val elementId = when (action) {
            is PhoneAction.Tap -> action.elementId
            is PhoneAction.Type -> action.elementId
            is PhoneAction.Scroll -> action.elementId
            else -> null
        }
        val native = if (elementId != null) nativeScreen(action.screenId)
            ?: return ActionResult(false, Reasons.of("staleSnapshot"), staleSnapshot = true) else null
        val original = native?.elements
        if (original != null && original.getOrNull(checkNotNull(elementId) - 1) == null)
            return ActionResult(false, Reasons.of("elementMissing"))
        // An old number keeps its original package and UID even if another app was observed later.
        val target = native?.target ?: currentTarget
        // l10n:keep agent screen protocol
        if (target == null) return ActionResult(false, "后台屏还没有打开应用").beforeWrite()
        if (action is PhoneAction.Key && action.key != PhoneAction.GlobalKey.BACK) {
            // l10n:keep agent screen protocol
            return ActionResult(false, "后台屏不支持该系统键，未执行；请用返回或打开指定应用")
        }
        // Explicit element ids are checked by PhoneCore before perform; collect owns its internal scrolls.
        if (action is PhoneAction.Scroll && action.elementId == null && action.screenId != latest?.id) {
            return ActionResult(false, Reasons.of("staleSnapshot"), staleSnapshot = true)
        }
        if (action is PhoneAction.Scroll && collecting.get() == true &&
            SafetyRules.isOwnCollectPackage(target.packageName, installedPackage)) {
            return ActionResult(false, if (activeAllowed()) SafetyRules.OWN_APP_NO_PAGING else PhoneTasks.STOPPED_MESSAGE).beforeWrite()
        }
        val after = AfterRead(started, epoch, target, afterVisualSupported && epoch != null && localReadAllowed(target))
        val request = Bundle().apply {
            deadlineElapsedMs?.let { putLong(Proto.ACTION_DEADLINE_ELAPSED_MS, it) }
            if (after.requested) putInt(Proto.AFTER_LOCAL_VISUAL, 1)
            if (collecting.get() != true && runtimeWaits.current()?.request?.onLocalAction != null)
                putBoolean(Proto.DETAIL, true)
            putString(Proto.OWNER, ownerToken)
            putTarget(this, target)
            putOpened(this)
        }
        when (action) {
            is PhoneAction.Tap -> {
                request.putString(Proto.OP, Proto.OP_TAP)
                if (runtimeWaits.current()?.request?.localDismissAction == true) request.putInt(Proto.LOCAL_DISMISS, 1)
                request.putBoolean(Proto.LOCAL_VISUAL, true)
                request.putInt(Proto.ELEMENT, action.elementId)
                request.putBoolean(Proto.LONG, action.long)
                fingerprint(action.elementId, request, checkNotNull(original))
            }
            is PhoneAction.Type -> {
                request.putString(Proto.OP, Proto.OP_TEXT)
                request.putInt(Proto.ELEMENT, action.elementId)
                fingerprint(action.elementId, request, checkNotNull(original))
                request.putString(Proto.TEXT, action.text)
                request.putBoolean(Proto.SUBMIT, action.submit)
                if (action.requiresPreparedFocus) request.putBoolean(Proto.REQUIRE_PREPARED_FOCUS, true)
                // 解除限制 › 密码和验证码: the privileged side refuses such inputs unless told so.
                request.putBoolean(Proto.ALLOW_SECRET, PhoneRegistry.unlocks().secretFields)
            }
            is PhoneAction.Scroll -> {
                request.putString(Proto.OP, Proto.OP_SCROLL)
                request.putBoolean(Proto.LOCAL_VISUAL, true)
                request.putString(Proto.DIR, action.direction.name.lowercase())
                action.elementId?.let { id ->
                    request.putInt(Proto.ELEMENT, id)
                    fingerprint(id, request, checkNotNull(original))
                }
            }
            is PhoneAction.Key -> {
                request.putString(Proto.OP, Proto.OP_KEY)
                request.putString(Proto.DIR, "back")
            }
            is PhoneAction.TapXY -> return performCoordinates(action, target, activeAllowed, after, deadlineElapsedMs)
        }
        // l10n:keep agent screen protocol
        if (activeAllowed()) runtimeBeforeDispatch(checkNotNull(request.getString(Proto.OP)))?.let { return it }
        requestRuntimeWait(request)
        val passive = runtimeWaits.current()?.request?.takeIf { collecting.get() != true }
        val captureDispatch = passive?.onDispatchObservation != null && BackgroundDispatchObservation.requested(
            request.getString(Proto.OP), true, request.containsKey(Proto.ELEMENT), request.getBoolean(Proto.SUBMIT))
        if (captureDispatch) request.putBoolean(Proto.CAPTURE_DISPATCH_OBSERVATION, true)
        var response: Bundle
        while (true) {
            val authorization = passive?.dispatchTargetAuthorization?.invoke()
            if (authorization != null && passive?.onDispatchTarget != null) {
                request.putString(Proto.DISPATCH_TARGET_AUTHORIZATION, BackgroundDispatchTarget.authorization(
                    authorization.copy(target = authorization.target.copy(
                        packageName = authorization.target.packageName ?: target.packageName))))
                passive.dispatchSelector?.let { request.putString(Proto.DISPATCH_SELECTOR, BackgroundDispatchTarget.selector(it)) }
                request.putBoolean(Proto.ALLOW_SECRET, PhoneRegistry.unlocks().secretFields)
            }
            response = try {
                dispatch(activeAllowed) { beforeSend ->
                    val admittedRequest = OwnerScopeProtocol.request(request)
                    val reply = channel().execute(admittedRequest) {
                        beforeSend()
                        // Fill the copied envelope after channel waiting, before transport encoding.
                        if (action is PhoneAction.Type) admittedRequest.putBoolean(Proto.REQUIRE_SEARCH_SUBMIT,
                            action.requiresSearchSubmit?.invoke() == true)
                    }
                    recordDisplay(OwnerScopeProtocol.response(ownerToken, reply))
                }
            } catch (error: Exception) { clearSnapshot(); throw error }
                ?: return ActionResult(false, PhoneTasks.STOPPED_MESSAGE)
            if ((request.containsKey(Proto.DISPATCH_TARGET_AUTHORIZATION) || request.containsKey(Proto.DISPATCH_SELECTOR)) &&
                response.get(Proto.OK) == true && !BackgroundDispatchTarget.acknowledged(response::get, action.screenId)) {
                response.putBoolean(Proto.OK, false)
                response.putString(Proto.ERROR, "dispatchTargetUnverified")
                response.remove(Proto.DISPATCH_TARGET_FACTS)
            }
            val actualUid = response.get(Proto.TARGET_UID)
            if (!BackgroundDispatchTarget.recheck(response::get) ||
                !TargetIdentity.supported(response.get(Proto.TARGET_IDENTITY_VERSION)) ||
                actualUid != null && actualUid !is Int || !TargetIdentity.sameApp(
                    response.get(Proto.PKG) as? String, actualUid as? Int, target)) break
            val actual = response.getString(Proto.DISPATCH_TARGET_FACTS)?.let(BackgroundDispatchTarget::target)
                ?.takeIf { it.screenId == action.screenId && it.elementId == response.get(Proto.DISPATCH_TARGET_INDEX) }
                ?: break
            if (!activeAllowed()) break
            val admission = passive?.onDispatchTarget?.invoke(actual) ?: break
            if (admission == DispatchTargetAdmission.REFUSE) break
            if (admission == DispatchTargetAdmission.RECHECK && activeAllowed())
                runtimeBeforeDispatch(checkNotNull(request.getString(Proto.OP)))?.let { return it }
            // Nothing was sent: confirmation returns to normal admission and a new native capture.
            // No ACK, failed input, focus action, or unclassified reply enters this loop.
        }
        if (action is PhoneAction.Type && response.containsKey(Proto.PENDING_SEARCH_SUBMIT)) {
            val token = response.get(Proto.PENDING_SEARCH_SUBMIT) as? String
            val inputApplied = response.get(Proto.SEARCH_SUBMIT_INPUT_APPLIED) as? Boolean
            val metadata = response.getBundle(Proto.SEARCH_SUBMIT_TARGET)
            val element = metadata?.let { buildElements(it, markNew = false).singleOrNull() }
            val peer = resourceIo.peer()
            val publicationId = latest?.id
            if (response.get(Proto.OK) != true || shownApp(response) != target || token.isNullOrEmpty() ||
                inputApplied == null || element == null || !element.isEditable || peer == null || publicationId == null) {
                if (!token.isNullOrEmpty() && peer != null) discardSearchSubmit(peer, target, token)
                clearSnapshot()
                return ActionResult(false, Reasons.of("textTargetChanged", null,
                    textAccepted = response.get(Proto.ACCEPTED) == true))
            }
            val selected = response.getString(Proto.DISPATCH_TARGET_FACTS)?.let(BackgroundDispatchTarget::target)
            val actual = TargetInfo(action.screenId, action.elementId, element.role, element.label,
                target.packageName, this.target(action.screenId, action.elementId)?.appLabel, element.isPassword, element.isSecretField, true,
                viewId = element.viewId, inputLabel = element.inputLabel, isSearchField = false,
                selectorRecordable = selected?.selectorRecordable, selectorResolved = selected?.selectorResolved,
                selectorResolvedRecordable = selected?.selectorResolvedRecordable,
                selectorReadPackages = selected?.selectorReadPackages.orEmpty())
            return ActionResult(false,
                if (inputApplied) "文字已输入，搜索焦点已变化，等待确认原输入框的提交。" // l10n:keep agent input receipt
                else "搜索输入状态已变化，等待确认原输入框的输入和提交。", // l10n:keep agent input receipt
                pendingSearchSubmit = BackgroundSearchSubmit(peer, target, actual, token, inputApplied,
                    deadlineElapsedMs, after, publicationId, activeAllowed))
        }
        BackgroundDispatchObservation.attach(encode = {
            response.getString(Proto.DISPATCH_TARGET_FACTS)?.let(BackgroundDispatchTarget::target)
                ?.takeIf { it.screenId == action.screenId }
        }, publish = { passive?.onDispatchTargetObserved?.invoke(it) })
        BackgroundDispatchObservation.accept(passive, target, response.get(Proto.OK).takeIf { captureDispatch },
            attachment = { response.getBundle(Proto.DISPATCH_OBSERVATION) },
            value = { before, key -> before.get(key) }, frame = ::privateRuntimeFrame)
        val noInputFrame = response.get(Proto.OK) == false && response.get(Proto.ACTION_ATTEMPTED) == false &&
            response.getString(Proto.ERROR) in setOf("targetMatchRefused", "dispatchTargetRecheck")
        val optionalMissing = passive?.onNativeTargetMissing?.takeIf {
            reference != null && currentTarget == target && BackgroundDispatchTarget.missing(response::get) &&
                TargetIdentity.receipt(target, response.get(Proto.TARGET_IDENTITY_VERSION), response.get(Proto.PKG),
                    response.get(Proto.TARGET_UID)) &&
                response.get(Proto.TREE_COMPLETE) == true && response.get(Proto.SECURE) == false &&
                response.get(Proto.FRAME_NOT_READY) == false && BackgroundDispatchObservation.readableTree(target.packageName, response::get)
        }
        val result = toResult(response, target, "已在后台屏执行", textAction = action is PhoneAction.Type,
            after = after.takeUnless { noInputFrame }, keepBoundReferences = optionalMissing != null)
        if (optionalMissing != null) {
            var skipped = false
            try {
                val screen = result.screen
                if (screen != null && !screen.hidden && actionSourcesAllowed(screen.readPackages) &&
                    currentTarget == target && activeAllowed()) {
                    optionalMissing()
                    skipped = true
                }
            } finally {
                // A missing frame, failed policy check or retired reference cannot keep any old grant.
                if (!skipped) clearNativeScreens()
            }
        }
        return result
    }

    private fun discardSearchSubmit(peer: PrivilegedChannel, app: PhoneAppIdentity, token: String) {
        if (resourceIo.peer() !== peer) return
        runCatching { peer.tryExecute(OwnerScopeProtocol.request(Bundle().apply {
            putString(Proto.OP, Proto.OP_TEXT)
            putString(Proto.OWNER, ownerToken)
            putTarget(this, app)
            putString(Proto.PENDING_SEARCH_SUBMIT, token)
            putBoolean(Proto.SUBMIT, false)
        })) }
    }

    /** Only this original peer and input token may complete the interrupted submit. */
    private inner class BackgroundSearchSubmit(
        private val peer: PrivilegedChannel,
        private val app: PhoneAppIdentity,
        override val target: TargetInfo,
        private val token: String,
        override val inputApplied: Boolean,
        private val deadlineElapsedMs: Long?,
        private val after: AfterRead,
        private val publicationId: String,
        private val originalAllowed: () -> Boolean,
    ) : PendingSearchSubmit {
        private var closed = false
        private var used = false
        private var consumed = false
        private fun request(submit: Boolean) = Bundle().apply {
            putString(Proto.OP, Proto.OP_TEXT)
            putString(Proto.OWNER, ownerToken)
            putTarget(this, app)
            putOpened(this)
            putString(Proto.PENDING_SEARCH_SUBMIT, token)
            putBoolean(Proto.SUBMIT, submit)
            if (submit) {
                deadlineElapsedMs?.let { putLong(Proto.ACTION_DEADLINE_ELAPSED_MS, it) }
                putBoolean(Proto.ALLOW_SECRET, PhoneRegistry.unlocks().secretFields)
                requestRuntimeWait(this)
                if (after.requested) putInt(Proto.AFTER_LOCAL_VISUAL, 1)
            }
        }
        override fun close() {
            val discard = synchronized(this) {
                if (closed) return
                closed = true
                !consumed
            }
            // Core has finished the ordinary confirmation, including denial after text entry.
            BackgroundDispatchObservation.attach(encode = { target },
                publish = { runtimeWaits.current()?.request?.onDispatchTargetObserved?.invoke(it) })
            // Discard has no input action. A busy/lost channel leaves a single unusable witness
            // until the next owner operation or release; it can never replay an admitted result.
            if (discard) discardSearchSubmit(peer, app, token)
        }
        override fun perform(allowed: () -> Boolean): ActionResult = synchronized(this) {
            if (closed || used) return ActionResult(false, Reasons.of("textTargetChanged"))
            used = true
            val activeAllowed = { originalAllowed() && allowed() && latest?.id == publicationId &&
                currentTarget == app && resourceIo.existingResource { it === peer } }
            if (!activeAllowed())
                return ActionResult(false, Reasons.of("textTargetChanged", null, textAccepted = inputApplied))
            val request = request(submit = true)
            val reply = try {
                dispatch(activeAllowed) { beforeSend ->
                    scopedCall(peer, request) {
                        beforeSend()
                        consumed = true // An uncertain transport result is never retried or discarded as unsent.
                    }
                }
            } catch (error: Exception) { clearSnapshot(); throw error }
                ?: return ActionResult(false, if (inputApplied)
                    "输入框已接受文字请求，本次没有继续提交。请先核对，不要自动重复输入或提交。" // l10n:keep agent input receipt
                    else PhoneTasks.STOPPED_MESSAGE)
            // A refusal from the second RPC cannot withdraw the first RPC's accepted text.
            if (inputApplied) reply.putBoolean(Proto.ACCEPTED, true)
            toResult(reply, app, "已在原输入框提交", textAction = true, after = after) // l10n:keep agent input receipt
        }
    }

    /**
     * Input commits at its actual channel admission (client gate -> resource IO lock, as in [open]):
     * a pause, stop or seal while it waits for capacity sends nothing. Null means not allowed.
     */
    internal fun <T> dispatch(allowed: () -> Boolean, send: (beforeSend: () -> Unit) -> T): T? = try {
        resourceIo.call<T?> {
            if (!allowed()) return@call null
            send {
                if (!allowed()) throw NotAdmitted()
                resourceIo.checkDispatch()
            }
        }
    } catch (_: NotAdmitted) { null }

    private class NotAdmitted : RuntimeException()

    private fun performCoordinates(action: PhoneAction.TapXY, target: PhoneAppIdentity, allowed: () -> Boolean, after: AfterRead,
                                   deadlineElapsedMs: Long?): ActionResult {
        // l10n:keep agent coordinate protocol
        if (!coordinateSupported) return ActionResult(false, "当前后台通道不支持截图坐标，请更新并重新连接；未执行，也不会转到主屏。")
        if (!allowed()) return ActionResult(false, PhoneTasks.STOPPED_MESSAGE)
        if (!coordinateEpochCurrent()) return ActionResult(false, Reasons.of("staleSnapshot"), staleSnapshot = true)
        val swipe = action.gesture == PhoneAction.CoordinateGesture.SWIPE
        val secretPath = coordinateImage.secretAlong(action.screenId, action.x, action.y,
            if (swipe) action.x2 ?: action.x else action.x, if (swipe) action.y2 ?: action.y else action.y)
        if (secretPath && !PhoneRegistry.unlocks().secretFields)
            return ActionResult(false, "截图手势经过已遮罩的密码 / 验证码区域，不代操作。请交给用户。") // l10n:keep agent safety result
        var outOfBounds = false
        val gesture = action.gesture.name.lowercase()
        val image = coordinateImage.take(action.screenId) { candidate ->
            val points = BackgroundCoordinateRequest(candidate.nonce, gesture, action.x, action.y,
                action.x2, action.y2, action.durationMs.toInt())
            points.fits(candidate.width, candidate.height).also { outOfBounds = !it }
        } ?: return if (outOfBounds) {
            // l10n:keep agent coordinate protocol
            ActionResult(false, "坐标超出原截图范围；本次未执行，请修正坐标后重试。")
        } else {
            // l10n:keep agent coordinate protocol
            ActionResult(false, "没有本任务最近一次已返回图片的后台坐标凭据。请显式 screen(image:true, background:true) 后核对；仍无凭据请用元素操作或交给用户，不要盲点。")
        }
        val request = Bundle().apply {
            deadlineElapsedMs?.let { putLong(Proto.ACTION_DEADLINE_ELAPSED_MS, it) }
            if (after.requested) putInt(Proto.AFTER_LOCAL_VISUAL, 1)
            putString(Proto.OP, Proto.OP_COORDINATE)
            if (collecting.get() != true && runtimeWaits.current()?.request?.onLocalAction != null)
                putBoolean(Proto.DETAIL, true)
            putString(Proto.OWNER, ownerToken)
            putTarget(this, target)
            putInt(Proto.BACKGROUND_COORDINATES, 1)
            putString(Proto.COORDINATE_OBSERVATION, image.nonce)
            putString(Proto.GESTURE, gesture)
            putInt(Proto.X, action.x); putInt(Proto.Y, action.y)
            if (action.gesture == PhoneAction.CoordinateGesture.SWIPE) {
                putInt(Proto.X2, checkNotNull(action.x2)); putInt(Proto.Y2, checkNotNull(action.y2))
                putInt(Proto.DURATION_MS, action.durationMs.toInt())
            }
        }
        val response = try {
            dispatch({ allowed() && coordinateEpochCurrent() && (!secretPath || PhoneRegistry.unlocks().secretFields) }) {
                scopedCall(channel(), request, it)
            }
        } catch (_: Exception) {
            clearSnapshot()
            // The original lane never replays a request after a missing/throwing reply.
            return ActionResult(false, COORDINATE_UNKNOWN)
        } ?: return ActionResult(false, PhoneTasks.STOPPED_MESSAGE)
        val result = BackgroundCoordinateImage.Result.parse(image) { response.get(it) }
        if (result == null) { clearSnapshot(); return ActionResult(false, COORDINATE_UNKNOWN) }
        if (!result.ok) {
            clearSnapshot()
            // l10n:keep agent coordinate protocol
            val deadlineReached = response.getString(Proto.ERROR) == "deadlineReached"
            val message = if (deadlineReached) Reasons.of("deadlineReached", null, actionAttempted = result.attempted)
                else if (result.attempted) "后台坐标手势可能已经产生作用，但后续结果未确认。请用 screen(background:true) 核对后台屏，不要直接重试。" else
                    "后台坐标动作在注入前被拒绝，原观察不再可用。如需核对后台屏，请用 screen(image:true, background:true) 读取新观察。"
            return ActionResult(false, message, deadlineReached = deadlineReached)
        }
        // The peer copied these facts before injection. Set Changed's baseline before any
        // private postread; never issue a new read that would consume a coordinate nonce.
        BackgroundCoordinateBaseline.accept(runtimeWaits.current()?.request, target,
            attachment = { response.getBundle(Proto.COORDINATE_BEFORE) },
            value = { before, key -> before.get(key) }, frame = ::privateRuntimeFrame)
        val snap = try {
            afterSnapshot(response, after)
        } catch (error: Exception) {
            clearSnapshot()
            if (runtimeCondition() && !(error is ParentReadDeadline && parentReadStopped())) throw error
            null // The legacy gesture acknowledgement already exists.
        }
        if (snap == null) coordinateImage.invalidateScope()
        // l10n:keep agent coordinate protocol
        return ActionResult(true, "后台坐标手势已结束（不表示业务成功）" + backgroundVisualNote(result.change), snap)
    }

    override fun foregroundPackage(): String? = currentTarget?.packageName

    @Volatile private var handoffPreviouslySent = false

    /** Explicit human handoff. Only the originally pinned owner/peer may answer after sealing. */
    internal fun handoffToMain(allowed: () -> Boolean): BackgroundTaskHandoff {
        fun withoutNewWrite(reason: String) = BackgroundTaskHandoff(
            if (handoffPreviouslySent) HandoffMoveState.UNCONFIRMED else HandoffMoveState.NOT_MOVED, reason = reason)
        var result = withoutNewWrite("displayUnavailable")
        try {
            // Shares the ordered teardown lane after closing business admission. Returning false
            // keeps the peer and capacity pinned until a separate physical RELEASE is confirmed.
            resourceIo.release { peer ->
                result = withoutNewWrite("handoffCancelled")
                if (!allowed()) return@release false
                val reply = OwnerScopeProtocol.execute(peer, ownerToken, Bundle().apply {
                    putString(Proto.OP, Proto.OP_HANDOFF_TO_MAIN)
                    putString(Proto.OWNER, ownerToken)
                }) {
                    check(allowed()) // The original caller may be stopped while waiting for transport admission.
                    handoffPreviouslySent = true
                    result = BackgroundTaskHandoff(HandoffMoveState.UNCONFIRMED, reason = "handoffUnconfirmed")
                }
                if (reply.get(Proto.OK) == true) {
                    val state = HandoffMoveState.entries.find { it.wire == reply.get(Proto.HANDOFF_STATE) }
                    if (state != null) {
                        handoffPreviouslySent = state != HandoffMoveState.NOT_MOVED
                        result = BackgroundTaskHandoff(state,
                            reply.getString(Proto.FG_PKG)?.takeIf { state == HandoffMoveState.MOVED && it.isNotBlank() })
                    }
                }
                false
            }
        } catch (_: Exception) { /* Preserve uncertainty after a transport write. */ }
        return result
    }

    /** False: the screen may still exist on [peer]; the sealed screen remains available for a cleanup retry. */
    fun release(): Boolean {
        val acknowledged = try {
            resourceIo.release { pinned ->
                pinned.resourcesGone || OwnerScopeProtocol.release(pinned, ownerToken, displayObserved)
            }
        } catch (_: Exception) { false }
        // Once release starts no further observation can be committed, even if the screen still exists.
        clearSnapshot()
        currentTarget = null
        openedTarget = null
        return acknowledged
    }

    private fun fingerprint(elementId: Int, request: Bundle, original: List<Element>) {
        val e = original.getOrNull(elementId - 1) ?: return
        targetFields(request, BackgroundTargetMatch.request(e, original))
    }

    private fun targetFields(request: Bundle, fields: Map<String, Any?>) {
        for ((key, value) in fields) when (value) {
            is String -> request.putString(key, value)
            is Int -> request.putInt(key, value)
            is IntArray -> request.putIntArray(key, value)
        }
    }

    private fun putTarget(request: Bundle, target: PhoneAppIdentity) {
        request.putString(Proto.PKG, target.packageName)
        request.putInt(Proto.TARGET_IDENTITY_VERSION, 1)
        request.putInt(Proto.TARGET_UID, target.uid)
    }

    /** Reads and actions: the reply says where the opened app went when another one (or none) is on top. */
    private fun putOpened(request: Bundle) {
        openedTarget?.let { request.putString(Proto.OPENED_PKG, it.packageName) }
    }

    private fun clearSnapshot(keepBoundReferences: Boolean = false) {
        coordinateOcrEpoch = null
        coordinateImage.invalidateScope()
        coordinateImage.clear()
        latest = null
        previousLabels = emptySet()
        clearNativeScreens(keepBoundReferences)
    }

    private data class AfterRead(val started: Long, val epoch: Long?, val target: PhoneAppIdentity, val requested: Boolean)

    /** Never combine the old action receipt with a partial new observation. */
    private fun afterSnapshot(response: Bundle, read: AfterRead): ScreenSnapshot? {
        // A completed action consumes the old observation even when its postread is absent.
        coordinateImage.clear()
        coordinateOcrEpoch = null
        val after = if (read.requested && BackgroundAfterVisual.supported(response.get(Proto.AFTER_LOCAL_VISUAL)))
            response.get(Proto.AFTER_VISUAL) as? Bundle else null
        if (actionWaits.get() != null && collecting.get() != true) {
            // OCR and coordinate evidence must belong to the selected final frame, not the
            // peer's immediate post-action attachment. Private samples publish no ids/tokens.
            val selected = runtimePostRead(after?.takeIf { it.get(Proto.OK) == true } ?: response,
                pixels = read.requested) ?: run {
                    clearSnapshot()
                    return null
                }
            val target = shownApp(selected) ?: return publishEmptySnapshot(selected)
            val local = readLocalText(selected, target, read.epoch, read.started)
            return ocrSnapshot(selected, target, true, false, local, read.epoch)
        }
        val shown = if (after != null && after.get(Proto.OK) == true) shownApp(after) else null
        if (shown != null) {
            val observed = checkNotNull(after)
            val local = readLocalText(observed, shown, read.epoch, read.started)
            return ocrSnapshot(observed, shown, true, false, local, read.epoch, runtimeAfter = true)
        }
        // Legacy text remains readable; missing/unknown attachment never grants new coordinates.
        val reason = if (localOcr?.enabled == false) LocalOcrResult.Reason.DISABLED
            else LocalOcrResult.Reason.PRIVACY_UNVERIFIED
        val diagnostic = LocalOcrVisual.Output(LocalOcrBoundary.message(LocalOcrResult.Unavailable(reason)), false, false)
        val legacyShown = shownApp(response) ?: return null
        return if (response.containsKey(Proto.COUNT) || response.getBoolean(Proto.SECURE))
            snapshot(response, legacyShown, true, publishImage = false, localText = diagnostic,
                coordinatesAllowed = false, runtimeAfter = true) else null
    }

    private fun toResult(response: Bundle, target: PhoneAppIdentity, okMessage: String, textAction: Boolean = false,
                         after: AfterRead? = null, keepBoundReferences: Boolean = false): ActionResult {
        val ok = response.getBoolean(Proto.OK)
        val code = response.getString(Proto.ERROR)
        val attempted = response.get(Proto.ACTION_ATTEMPTED)
        val accepted = response.get(Proto.ACCEPTED)
        val undispatched = !ok && BackgroundRuntime.stoppedBeforeWrite(code, attempted, accepted)
        val matchRefused = undispatched && code == "targetMatchRefused"
        // An older peer can report a foreground change after focusing an editor, without an attempt bit.
        val reason = if (code == "foregroundChanged" && !undispatched && accepted != true) "inputRejected" else code
        val message = if (ok) okMessage + actionVisualNote(response.get(Proto.VISUAL_CHANGE)) else Reasons.of(
            reason, response.getString(Proto.ERROR_DETAIL),
            textAccepted = textAction && accepted == true,
            actionAttempted = if (accepted == true) true else attempted as? Boolean,
        )
        if (!ok && code == "staleSnapshot") {
            clearSnapshot()
            return ActionResult(false, message, staleSnapshot = undispatched)
        }
        if (!ok && code == "foregroundChanged") {
            clearSnapshot()
            val now = response.getString(Proto.FG_PKG)
            // l10n:keep agent target identity
            val detail = if (now == null) "后台屏上现在没有应用界面" else "后台屏上现在是 $now"
            return ActionResult(false, Reasons.withDetail(message, detail), staleSnapshot = undispatched)
        }
        if (!ok) clearSnapshot(keepBoundReferences)
        // The original request's ACK is independent of whether its postread may still publish.
        val prior = collecting.get()
        if (!ok) collecting.set(true) // A failed action never starts its success-condition wait.
        val snap = try {
            val observed = if (after != null) afterSnapshot(response, after)
                else if (response.containsKey(Proto.COUNT) || response.getBoolean(Proto.SECURE))
                    shownApp(response)?.let { snapshot(response, it, markNew = true, runtimeAfter = ok) }
                        ?: if (ok) emptySnapshot(response, runtimeAfter = true) else null
                else null
            observed ?: if (ok && runtimeCondition()) runtimePostRead(null)?.let(::publishRuntimeResponse) else null
        } catch (error: Exception) {
            clearSnapshot()
            if (runtimeCondition() && !(error is ParentReadDeadline && parentReadStopped())) throw error
            null // A legacy optional postread cannot rewrite the action ACK.
        } finally { if (prior == null) collecting.remove() else collecting.set(prior) }
        if (snap == null) coordinateImage.invalidateScope()
        return ActionResult(ok, message, snap,
            deadlineReached = !ok && attempted is Boolean && code == "deadlineReached",
            targetMatchRefused = matchRefused,
            targetMatchAmbiguous = matchRefused && response.get(Proto.DISPATCH_TARGET_AMBIGUOUS) == true,
            targetMatchCandidates = if (matchRefused && snap != null)
                BackgroundDispatchTarget.candidates(response.getString(Proto.DISPATCH_TARGET_CANDIDATES)) else emptyList()).apply {
                if (undispatched) beforeWrite()
            }
    }

    private fun actionVisualNote(value: Any?): String {
        val note = backgroundVisualNote(value)
        // The native receipt describes its first post-action frame, before App-side settling.
        return if (actionWaits.get() != null && note.isNotEmpty()) "；动作后首帧" + note.removePrefix("；") else note // l10n:keep
    }

    private fun snapshot(response: Bundle, target: PhoneAppIdentity, markNew: Boolean, publishImage: Boolean = true,
                         localText: LocalOcrVisual.Output? = null, coordinatesAllowed: Boolean = true,
                         ocrOnlyEpoch: Long? = null, runtimeAfter: Boolean = false): ScreenSnapshot {
        val selected = if (runtimeAfter) runtimePostRead(response) else response
        if (runtimeAfter && runtimeWaits.current()?.stop === parentReadDeadlineStop) throw ParentReadDeadline()
        if (selected != null && selected !== response) return publishRuntimeResponse(selected)
        return publishSnapshot(response, target, markNew, publishImage, localText, coordinatesAllowed, ocrOnlyEpoch)
    }

    private fun publishSnapshot(response: Bundle, target: PhoneAppIdentity, markNew: Boolean, publishImage: Boolean = true,
                                localText: LocalOcrVisual.Output? = null, coordinatesAllowed: Boolean = true,
                                ocrOnlyEpoch: Long? = null): ScreenSnapshot = resourceIo.commitObservation {
        // The app read is now the one actions go to; the per-app rules then apply to it.
        currentTarget = target
        coordinateOcrEpoch = null
        coordinateImage.clear()
        val id = "b${++counter}"
        val knownScope = response.get(Proto.COORDINATE_SCOPE_VERSION) == 1 &&
            response.get(Proto.COORDINATE_SCOPE_VERSION) is Int && response.get(Proto.COORDINATE_SCOPE_KNOWN) == true &&
            response.get(Proto.OK) == true && TargetIdentity.receipt(target,
                response.get(Proto.TARGET_IDENTITY_VERSION), response.get(Proto.PKG), response.get(Proto.TARGET_UID))
        coordinateImage.publishScope(id, knownScope, ownerToken, target)
        val pkg = target.packageName
        val appLabel = response.getString(Proto.APP_LABEL)?.let { BackgroundTree.cap(it) }
        val switched = shownNote(target, appLabel, response.getString(Proto.SHOWN_NOTE))
        if (response.getBoolean(Proto.SECURE)) {
            previousLabels = emptySet()
            // l10n:keep agent screen protocol
            val text = "屏幕 $id · 后台屏 · 应用隐藏了无障碍内容，已交还用户" + switched
            return@commitObservation ScreenSnapshot(id, text, appLabel, pkg, hidden = true, readPackages = setOf(pkg))
                .also { rememberRuntime(it, response, emptyList(), target) }
        }
        if (response.getBoolean(Proto.FRAME_NOT_READY)) {
            previousLabels = emptySet()
            // l10n:keep agent screen protocol
            val text = "屏幕 $id · 后台屏\n" + Reasons.of("frameNotReady") + switched
            return@commitObservation ScreenSnapshot(id, text, appLabel, pkg, secure = false, poorTree = true, readPackages = setOf(pkg))
                .also { rememberRuntime(it, response, emptyList(), target) }
        }
        val compactRuntime = runtimeWaitSupported && actionWaits.get() != null &&
            runtimeWaits.current()?.request?.let { it.condition == null && it.onLocalAction == null } == true
        val decoded = buildElements(response, markNew)
        val elements = if (compactRuntime) decoded.take(BackgroundTree.COMPACT_ELEMENT_LIMIT).map { it.copy(bounds = null) } else decoded
        val overflow = (response.get(Proto.ELEMENT_OVERFLOW) as? Int)?.takeIf {
            it >= 0 && response.get(Proto.COUNT) == decoded.size
        }
        // Preparation matches native bounds, but only for rows present in this public result.
        val targetElements = if (compactRuntime && runtimeWaits.current()?.request?.preparingInput == true)
            decoded.take(elements.size) else elements
        val poor = response.getBoolean(Proto.POOR)
        val portrait = response.getBoolean(Proto.PORTRAIT, true)
        val keyboardUp = response.getBoolean(Proto.KEYBOARD_UP, false)
        val detailed = response.containsKey(Proto.A_BOUNDS) && !compactRuntime
        var text = BackgroundTree.render(id, appLabel, portrait, keyboardUp, elements, background = true, poorTree = poor,
            overflow = overflow, omittedByHost = decoded.size - elements.size,
            detailed = detailed,
            treeComplete = response.get(Proto.TREE_COMPLETE) as? Boolean) + switched
        if (response.getBoolean(Proto.IMAGE_OMITTED)) {
            // l10n:keep agent screen protocol
            text += "\n（本页含敏感输入或控件树未完整读取，已省略截图；可继续使用已脱敏的文字信息）"
        }
        if (response.getBoolean(Proto.IMAGE_UNAVAILABLE)) {
            // l10n:keep agent screen protocol
            text += "\n提示：本次未取得可用截图，只有文字；不能使用 tap_xy 或 OCR。"
        }
        val nativeText = text
        previousLabels = elements.map { it.label }.filter { it.isNotEmpty() }.toSet()
        val image = if (response.getBoolean(Proto.IMAGE_OMITTED)) null else response.getByteArray("imageBytes")
        val coordinate = if (coordinatesAllowed && image != null && coordinateSupported) BackgroundCoordinateImage.Receipt.parse(
            response.get(Proto.BACKGROUND_COORDINATES), response.get(Proto.COORDINATE_OBSERVATION),
            response.get(Proto.COORDINATE_WIDTH), response.get(Proto.COORDINATE_HEIGHT)) else null
        val eligible = if (coordinate == null) emptyMap() else BackgroundCoordinateImage.targets(
            response.get(Proto.COORDINATE_TARGETS_VERSION), response.get(Proto.COORDINATE_TARGET_INDICES),
            response.get(Proto.COORDINATE_TARGET_BOUNDS), elements.size, coordinate.width, coordinate.height)
        val sensitive = if (coordinate == null) emptyList() else BackgroundCoordinateTarget.parse(
            response.get(Proto.COORDINATE_SENSITIVE_INDICES), response.get(Proto.COORDINATE_SENSITIVE_BOUNDS),
            response.get(Proto.COORDINATE_SENSITIVE_WORDS), coordinate.width, coordinate.height)
        coordinateImage.candidate(id, coordinate, eligible, sensitiveTargets = sensitive,
            secretBounds = localText?.secretBounds.orEmpty().map {
                VisualBounds(it.left, it.top, it.right, it.bottom)
            })
        coordinateOcrEpoch = ocrOnlyEpoch
        if (coordinate != null) {
            // l10n:keep agent coordinate protocol
            text += "\n截图坐标范围：${coordinate.width}×${coordinate.height}像素；仅在本次实际收到这张截图时使用；原图有可读原生控件树时图龄上限为${ImageObservation.TTL_MS / 1_000}秒，否则为${ImageObservation.UNREADABLE_TTL_MS / 1_000}秒，均从原截图采集时刻起算；每张图只供一次坐标手势；点击按目标及当前授权判断是否确认，敏感目标、长按和滑动仍按现有规则确认。"
        } else if (image != null && coordinateSupported) {
            // l10n:keep agent coordinate protocol
            text += "\n本次截图没有可用坐标凭据（窗口、隐私、几何或帧条件未满足）。请用元素操作或交给用户。"
        }
        val nativeOcrTargets = if (coordinate != null && localText != null) elements.mapNotNull { element ->
            val bounds = eligible[element.id] ?: return@mapNotNull null
            LocalOcrVisual.NativeTarget(0, pkg, element.label, element.label,
                io.github.ccch1mneyyy.dsh_app.phone.a11y.Box(bounds.left, bounds.top, bounds.right, bounds.bottom))
        } else emptyList()
        val shownLocal = if (coordinate != null) localText?.numbered(elements.size + 1, 0, pkg, nativeOcrTargets)
            else localText?.readOnly()
        if (shownLocal != null) text += "\n" + shownLocal.text
        val shownImage = image.takeIf { publishImage }
        val targetReadSources = if (response.get(Proto.ACTION_ATTEMPTED) == false &&
            response.getString(Proto.ERROR) in setOf("targetMatchRefused", "dispatchTargetRecheck"))
            BackgroundDispatchObservation.readPackages(pkg, response.get(Proto.DISPATCH_READ_PACKAGES)) else null
        return@commitObservation ScreenSnapshot(id, text, appLabel, pkg, secure = false, poorTree = poor,
            image = shownImage, imageMime = if (shownImage == null) null else response.getString("imageMime"),
            readPackages = targetReadSources ?: setOf(pkg)).let { shownLocal?.publish(it, nativeText) ?: it }
            .also { rememberRuntime(it, response, targetElements, target, shownLocal, nativeText) }
    }

    private fun runtimeCondition() = collecting.get() != true && runtimeWaits.current()?.request?.condition != null

    private fun runtimeWaiting() = collecting.get() != true && runtimeWaits.current()?.request?.let {
        it.condition != null || it.onLocalAction != null
    } == true

    private fun requestRuntimeWait(request: Bundle) {
        // Admission can resume after the pre-read check. Without this invocation's wait
        // state the peer must retain its original delay, even if it supports the capability.
        if (actionWaits.get() != null && runtimeWaitSupported && runtimeWaits.current() != null && collecting.get() != true &&
            BackgroundRuntime.validRequest(request.getString(Proto.OP), true, 1))
            request.putInt(Proto.RUNTIME_WAIT, 1)
    }

    /** Freeze a parent deadline only at an existing budget check, never in a later catch. */
    private fun runtimeRemaining(scope: RuntimeDriverWait.Scope, caller: Thread, checkAbsolute: Boolean = false): Long {
        val remaining = scope.request.remainingMs()
        val deadline = scope.request.deadlineElapsedMs
        if ((remaining <= 0 || checkAbsolute) && deadline != null && scope.stop == null && !caller.isInterrupted &&
            mayUse() && !resourceIo.previewClosed() && elapsedRealtime() >= deadline &&
            !caller.isInterrupted && mayUse() && !resourceIo.previewClosed()) scope.recordStop(parentReadDeadlineStop)
        return remaining
    }

    private fun parentReadStopped(scope: RuntimeDriverWait.Scope? = runtimeWaits.current(),
                                  caller: Thread = Thread.currentThread()): Boolean =
        scope?.stop === parentReadDeadlineStop && !caller.isInterrupted && mayUse() && !resourceIo.previewClosed()

    private fun readRuntimeResponse(invalidateOnFailure: Boolean = true, pixels: Boolean = false, allowPending: Boolean = false): Bundle? {
        val target = currentTarget ?: throw IllegalStateException("后台屏还没有打开应用") // l10n:keep
        val request = Bundle().apply {
            putString(Proto.OP, Proto.OP_OBSERVE); putString(Proto.OWNER, ownerToken)
            putTarget(this, target); putOpened(this)
            putBoolean(Proto.DETAIL, true); putBoolean(Proto.WANT_IMAGE, pixels)
            if (pixels && coordinateSupported) putInt(Proto.BACKGROUND_COORDINATES, 1)
            putBoolean(Proto.LOCAL_VISUAL, true)
        }
        val reply = observeWithinBudget(request) ?: return null
        return BackgroundRuntime.observation(reply, reply.getBoolean(Proto.OK), reply.getString(Proto.ERROR), allowPending) {
            if (invalidateOnFailure) requireObservation(reply.getBoolean(Proto.OK), reply.getString(Proto.ERROR), reply.getString(Proto.ERROR_DETAIL))
            else check(reply.getBoolean(Proto.OK)) { Reasons.of(reply.getString(Proto.ERROR), reply.getString(Proto.ERROR_DETAIL)) }
        }
    }

    private fun observeWithinBudget(request: Bundle, checkRead: (() -> Unit)? = null): Bundle? {
        val caller = Thread.currentThread()
        val scope = runtimeWaits.current()
        val requestScope = scope?.request
        var deniedActive: Boolean? = null
        fun active() = !caller.isInterrupted && scope?.let { runtimeRemaining(it, caller, checkAbsolute = checkRead != null) }?.let { it > 0 } != false &&
            scope?.stop !== parentReadDeadlineStop
        fun allowed(): Boolean {
            val running = active()
            val allowed = running && mayUse() && !resourceIo.previewClosed()
            if (!allowed && deniedActive == null) deniedActive = running
            return allowed
        }
        val reply = dispatch(::allowed) { beforeSend ->
            scopedCall(channel(), request) {
                if (checkRead != null && active()) checkRead()
                beforeSend()
            }
        } ?: if (requestScope?.deadlineElapsedMs != null) {
                // The failed admission already sampled its cause. Do not classify it using a later clock.
                if (deniedActive == false) {
                    if (parentReadStopped(scope, caller)) return null
                    throw InterruptedException()
                }
                throw IllegalStateException(Reasons.of("deviceUnavailable"))
            } else if (!active()) throw InterruptedException() else throw IllegalStateException(Reasons.of("deviceUnavailable"))
        if (!active()) {
            if (parentReadStopped(scope, caller)) return null
            throw InterruptedException()
        }
        check(mayUse() && !resourceIo.previewClosed()) { Reasons.of("deviceUnavailable") }
        return reply
    }

    private fun privateRuntimeFrame(reply: Bundle): RuntimeFrame {
        val target = shownApp(reply)
        val elements = if (reply.getBoolean(Proto.SECURE) || reply.getBoolean(Proto.FRAME_NOT_READY)) emptyList()
            else buildElements(reply, false)
        val snapshot = ScreenSnapshot("b0", "", reply.getString(Proto.APP_LABEL), target?.packageName,
            hidden = reply.getBoolean(Proto.SECURE), poorTree = reply.getBoolean(Proto.POOR),
            readPackages = setOfNotNull(target?.packageName))
        return runtimeMetadata(snapshot, reply, elements)
    }

    /** Private reads never advance b<n>, target state, coordinates or the task's observation ledger. */
    private fun runtimePostRead(initial: Bundle?, pixels: Boolean = false): Bundle? {
        if (collecting.get() == true) return initial
        val scope = runtimeWaits.current() ?: return initial
        if (parentReadStopped(scope)) return null
        if (scope.request.condition == null && actionWaits.get() == null && scope.request.onLocalAction == null) return initial
        val caller = Thread.currentThread()
        fun allowed() = if (scope.request.deadlineElapsedMs == null)
            mayUse() && !resourceIo.previewClosed() && scope.request.remainingMs() > 0 && !caller.isInterrupted
        else !caller.isInterrupted && mayUse() && !resourceIo.previewClosed() &&
            runtimeRemaining(scope, caller) > 0 && scope.stop !== parentReadDeadlineStop
        val action = actionWaits.get()
        var observed: Bundle? = null
        var frame: RuntimeFrame? = null
        fun frame(reply: Bundle): RuntimeFrame {
            if (reply !== observed) { observed = reply; frame = privateRuntimeFrame(reply) }
            return checkNotNull(frame)
        }
        val started = if (scope.request.deadlineElapsedMs == null) 0L else SystemClock.uptimeMillis()
        val waited = try { BackgroundRuntime.poll(initial, BackgroundRuntime.postReadLimit(scope, 3_000),
            { runtimeRemaining(scope, caller) },
            SystemClock::uptimeMillis, Thread::sleep, { !allowed() },
            read = { readRuntimeResponse(pixels = pixels, allowPending = scope.request.condition != null) },
            condition = scope.request.condition?.let { condition -> { reply -> condition(frame(reply)) } },
            firstMs = action?.firstMs ?: 250L,
            ready = { frame(it).complete && frame(it).formatted.hidden == 0 },
            same = { a, b -> BackgroundRuntime.same(privateRuntimeFrame(a), frame(b)) },
            changed = { reply -> BackgroundRuntime.changed(action?.before, frame(reply)) },
            yieldForLocalAction = scope.request.onLocalAction?.let { detect -> { reply -> detect(frame(reply)) } },
            settleWithoutCondition = action != null,
            refreshIncomplete = true)
        } catch (error: InterruptedException) {
            if (!parentReadStopped(scope, caller)) throw error
            scope.recordEvents(0)
            scope.record(SystemClock.uptimeMillis() - started, io.github.ccch1mneyyy.dsh_app.phone.runtime.WaitedFor.TIMEOUT)
            return null
        }
        scope.recordEvents(0) // The protocol has no accessibility-event source; samples are not events.
        scope.record(waited.waitMs, waited.waitedFor, waited.candidates)
        if (waited.yieldedForLocalAction) scope.recordLocalActionYield()
        return waited.value
    }

    private fun publishRuntimeResponse(response: Bundle): ScreenSnapshot {
        val target = shownApp(response) ?: return publishEmptySnapshot(response)
        val markNew = actionWaits.get() != null && runtimeWaits.current()?.request?.condition == null
        return publishSnapshot(response, target, markNew, publishImage = false, coordinatesAllowed = false)
    }

    private fun rememberRuntime(snapshot: ScreenSnapshot, response: Bundle, elements: List<Element>, target: PhoneAppIdentity?,
                                ocr: LocalOcrVisual.Output? = null, nativeText: String = snapshot.text) {
        val native = runtimeMetadata(snapshot.copy(text = nativeText, image = null, imageMime = null, focus = null,
            imageReadPackages = emptySet(), ocrPublication = null),
            response, elements)
        if (snapshot.hidden || target == null || response.get(Proto.FRAME_NOT_READY) == true) clearNativeScreens()
        else {
            val retained = NativeScreen(native, elements, target)
            currentNativeScreen = retained
        }
        val frame = native.copy(snapshot = snapshot,
            formatted = if (ocr != null) ocr.appendTo(native.formatted, snapshot.text) else native.formatted)
        latest = Observation(frame, elements, response)
    }

    private fun runtimeMetadata(snapshot: ScreenSnapshot, response: Bundle, elements: List<Element>): RuntimeFrame {
        val flags = response.getIntArray(Proto.A_FLAGS)
        val sourceTarget = response.get(Proto.DISPATCH_CLIPPED_SOURCE_TARGET) as? Int
        val clippedSources = BackgroundDispatchObservation.clippedSources(response.get(Proto.DISPATCH_CLIPPED_SOURCES))
        val facts = elements.mapIndexed { index, element ->
            val f = flags?.getOrNull(index) ?: 0
            BackgroundRuntime.Fact(element, f and Proto.FLAG_CLICKABLE != 0,
                f and Proto.FLAG_LONGCLICK != 0, f and Proto.FLAG_FOCUSED != 0,
                dismissDescriptionSafe = f and Proto.FLAG_DISMISS_DESCRIPTION_SAFE != 0,
                clippedSources = if (element.id == sourceTarget) clippedSources else emptyList())
        }
        val count = response.getInt(Proto.COUNT, 0)
        val overflow = (response.get(Proto.ELEMENT_OVERFLOW) as? Int)?.takeIf { it >= 0 }
        val nativeComplete = !response.containsKey(Proto.ELEMENT_MATCH_VERSION) ||
            BackgroundTargetMatch.native(count, response::get) != null
        val complete = overflow != null && response.get(Proto.TREE_COMPLETE) == true && response.get(Proto.FRAME_NOT_READY) != true &&
            nativeComplete &&
            elements.size == count && elements.all { it.bounds != null } && response.getStringArray(Proto.A_ROLE)?.size == count &&
            response.getStringArray(Proto.A_LABEL)?.size == count && flags?.size == count &&
            response.getIntArray(Proto.A_INDENT)?.size == count && response.getIntArray(Proto.A_BOUNDS)?.size == count * 4
        return BackgroundRuntime.frame(snapshot, facts, complete, overflow ?: 0,
            response.get(Proto.PORTRAIT) as? Boolean, response.get(Proto.KEYBOARD_UP) as? Boolean,
            singleWindow = response.get(Proto.COORDINATE_SCOPE_KNOWN) == true,
            nativeRead = if (elements.size == count && flags?.size == count &&
                response.getStringArray(Proto.A_ROLE)?.size == count && response.getStringArray(Proto.A_LABEL)?.size == count &&
                response.getStringArray(Proto.A_STATES)?.size == count && response.get(Proto.FRAME_NOT_READY) != true)
                BackgroundReadObservation.decode(response.get(Proto.NATIVE_READ), count) else null)
    }

    private fun buildElements(response: Bundle, markNew: Boolean): List<Element> =
        BackgroundElements.decode(response::get, markNew, previousLabels, response.containsKey(Proto.ELEMENT_MATCH_VERSION))

    /** A line when the app read is not the one opened: which app it is, and where the opened one went. */
    private fun shownNote(shown: PhoneAppIdentity, appLabel: String?, placement: String?): String {
        val opened = openedTarget ?: return ""
        if (opened.packageName == shown.packageName) return ""
        val name = appLabel?.let { "「$it」（${shown.packageName}）" } ?: shown.packageName
        // l10n:keep agent target identity
        return "\n注意：后台屏上现在是$name，不是当初打开的 ${opened.packageName}" + placementNote(placement) +
            // l10n:keep agent target identity
            "。上面的内容和元素属于现在这个应用，操作按它自己的规则确认。"
    }

    private fun placementNote(placement: String?): String = when (placement) {
        // l10n:keep agent target identity
        "leftDisplay" -> "；${openedTarget?.packageName} 已离开后台屏，现在在主屏上（可能已在主屏运行，或不支持在后台屏运行），可改在主屏操作，或请用户在主屏关掉它后重新打开"
        // l10n:keep agent target identity
        "closed" -> "；${openedTarget?.packageName} 已经退出，需要时重新打开"
        else -> ""
    }

    /** The screen has no app on top: say so, and where the opened app went. Nothing to act on. */
    private fun emptySnapshot(response: Bundle, runtimeAfter: Boolean = false): ScreenSnapshot {
        val selected = if (runtimeAfter) runtimePostRead(response) else response
        if (runtimeAfter && runtimeWaits.current()?.stop === parentReadDeadlineStop) throw ParentReadDeadline()
        return if (selected != null && selected !== response) publishRuntimeResponse(selected) else publishEmptySnapshot(response)
    }

    private fun publishEmptySnapshot(response: Bundle): ScreenSnapshot = resourceIo.commitObservation {
        coordinateImage.invalidateScope()
        coordinateImage.clear()
        coordinateOcrEpoch = null
        val id = "b${++counter}"
        previousLabels = emptySet()
        // l10n:keep agent target identity
        ScreenSnapshot(id, "屏幕 $id · 后台屏 · 现在没有应用界面" + placementNote(response.getString(Proto.SHOWN_NOTE)) +
            // l10n:keep agent target identity
            "。可以用 open 重新打开应用。", null, null).also { rememberRuntime(it, response, emptyList(), null) }
    }

    private fun idleSnapshot(): ScreenSnapshot {
        clearNativeScreens()
        coordinateImage.invalidateScope()
        coordinateImage.clear()
        val id = "b${++counter}"
        // l10n:keep agent screen protocol
        return ScreenSnapshot(id, "屏幕 $id · 后台屏 · 空闲，用 open 打开应用", null, null).also {
            latest = Observation(BackgroundRuntime.frame(it, emptyList(), false, 0, null, null), emptyList(), null)
        }
    }
    companion object {
        // l10n:keep agent coordinate protocol
        private const val COORDINATE_UNKNOWN = "后台坐标请求未获得可信回执，可能已产生作用。请用 screen(background:true) 核对后台屏，不要直接重试。"
    }
}
