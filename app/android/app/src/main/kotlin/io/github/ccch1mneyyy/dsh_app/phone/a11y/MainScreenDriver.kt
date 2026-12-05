// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: the screen text format instead of JSON; fingerprints re-checked against a fresh
// capture; password fields marked rather than failing the screen; collect, open, numbered
// screenshots, tap_xy; blocking calls with time budgets.

package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.background.Reasons
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.R
import android.app.KeyguardManager
import android.content.Intent
import android.content.ClipData
import android.content.ClipboardManager
import android.graphics.Point
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import android.view.Display
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.view.inputmethod.EditorInfo
import io.github.ccch1mneyyy.dsh_app.phone.ActionDeadline
import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.Either
import io.github.ccch1mneyyy.dsh_app.phone.SkillReplayStep
import io.github.ccch1mneyyy.dsh_app.phone.SkillReplayPlan
import io.github.ccch1mneyyy.dsh_app.phone.SkillReplayPost
import io.github.ccch1mneyyy.dsh_app.phone.FocusInput
import io.github.ccch1mneyyy.dsh_app.phone.FocusObservation
import io.github.ccch1mneyyy.dsh_app.phone.PreparedInputFocus
import io.github.ccch1mneyyy.dsh_app.phone.Availability
import io.github.ccch1mneyyy.dsh_app.phone.CollectRejection
import io.github.ccch1mneyyy.dsh_app.phone.CollectResult
import io.github.ccch1mneyyy.dsh_app.phone.PhoneControl
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PendingSearchSubmit
import io.github.ccch1mneyyy.dsh_app.phone.PhoneDriver
import io.github.ccch1mneyyy.dsh_app.phone.NativeReference
import io.github.ccch1mneyyy.dsh_app.phone.PhoneRegistry
import io.github.ccch1mneyyy.dsh_app.phone.PhoneUnlocks
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.SensitiveWords
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.VisualScope
import io.github.ccch1mneyyy.dsh_app.phone.VisualTarget
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.DispatchTargetAdmission
import io.github.ccch1mneyyy.dsh_app.phone.runtime.LocalDismissCandidates
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhoneSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.SelectorResolution
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDispatch
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeStop
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaiter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * The main screen, read and driven through [PhoneA11yService]. Calls block (bridge worker
 * thread); observe stays under ~5 s, actions under ~15 s, collect under ~100 s. Only the
 * latest two snapshots' native ids are valid; every action re-reads the tree and uses
 * the original native identity to find the current target. Coordinates remain latest-only.
 */
internal class MainScreenDriver(private val service: PhoneA11yService, private val overlay: ControlOverlay) : PhoneDriver {
    override val screen = PhoneScreen.MAIN

    private val ownPackage: String = service.packageName

    /** 解除限制, read at each check: the person may lift or restore a rule between calls. */
    private val lifted: PhoneUnlocks get() = PhoneRegistry.unlocks()
    private val clock get() = service.clock
    private val actuator = Actuator(service, overlay)
    private val localOcr = MlKitLocalOcr.get(service.applicationContext)
    private val shooter = ScreenShooter(service, overlay, localOcr)
    private var actionDeadline = 0L
    private var actionBeforeImage: ImageObservation? = null
    private val power = service.getSystemService(PowerManager::class.java)
    private val keyguard = service.getSystemService(KeyguardManager::class.java)
    private val displays = service.getSystemService(DisplayManager::class.java)
    private val labels = ConcurrentHashMap<String, String>()

    /** Wall-clock form of a screenshot's system timestamp (only touched inside [lock]). */
    private val shotClock = SimpleDateFormat("HH:mm:ss", Locale.getDefault())
    private val lock = Any()
    private val runtimeWaits = RuntimeDriverWait()
    private val publications = MainScreenPublications<Snapshot>()
    private val latest: Snapshot? get() = publications.latest
    private val visual = MainVisualState(Any())
    private val focusLock = Any()
    private var focusCandidate: FocusCandidate? = null
    @Volatile private var focusRevision = 0L
    private val mainHandler = Handler(Looper.getMainLooper())

    /** Bumped by [abort] (stop, screen off): loops and waits started before it give up. */
    private val abortGen: Long get() = publications.generation

    private class Snapshot(
        val id: String,
        val screen: FormattedScreen,
        val packageName: String?,
        val appLabel: String?,
        val protectedPage: Boolean,
        val ownApp: Boolean,
        /** The front window hides its content from accessibility (data-sensitive page). */
        val hidden: Boolean,
        /** The window is there but nothing under it was readable (filtered subtree, page still drawing). */
        val unreadable: Boolean,
        val observation: ScreenObservation,
        /** Notes already shown on this app's previous screen (not repeated). */
        val noteKeys: Set<String>,
        val visualEvidence: MainVisualEvidence?,
        val readPackages: Set<String>,
        val runtimeKeys: List<String>,
        val runtimeComplete: Boolean,
        val targetComplete: Boolean,
        val mayOmitTargetWindows: Boolean,
        val treeNodeVisits: Long,
        val coordinateElements: List<ScreenElement>,
    ) {
        var focus: FocusObservation? = null
        @Volatile var ocrScreen: FormattedScreen? = null
        @Volatile var ocrConditionScreen: FormattedScreen? = null
        @Volatile var ocrOutput: LocalOcrVisual.Output? = null
        @Volatile var image: ImageObservation? = null
        // Null denotes an actual public image; only OCR-only coordinates depend on the ON epoch.
        @Volatile var ocrOnlyEpoch: Long? = null
    }

    private class NativeSnapshotReference(
        val issuer: MainScreenDriver,
        val generation: Long,
        val snapshot: Snapshot,
        val allowed: () -> Boolean,
    ) : NativeReference {
        override val screenId: String = snapshot.id
    }

    fun close() {
        abort()
        actuator.close()
        shooter.close()
    }

    fun abort() {
        synchronized(publications) {
            publications.abort()
            visual.invalidate()
        }
        clearFocusCandidate()
    }

    /** Main thread, so it runs ahead of any coordinate start queued behind the event. */
    fun windowChanged() { visual.windowChanged(); clearFocusCandidate() }

    // ---- PhoneDriver ------------------------------------------------------------------------------

    private fun published() = PhoneA11yService.instance === service && PhoneRegistry.mainDriver === this

    override fun availability(): Availability = (when {
        !published() ->
            // l10n:keep agent screen result
            Availability(false, "DSH 的无障碍服务没有连接。请用户到 系统设置 → 无障碍 里重新打开「DSH 手机操控」。", AppStrings.get(service, R.string.phone_availability_disconnected))
        // l10n:keep agent screen result
        !power.isInteractive -> Availability(false, "屏幕已关闭。DSH 只在亮屏、解锁时操作手机，请用户点亮并解锁。", AppStrings.get(service, R.string.phone_availability_screen_off))
        // l10n:keep agent screen result
        keyguard.isKeyguardLocked -> Availability(false, "手机已锁屏。请用户解锁后再继续。", AppStrings.get(service, R.string.phone_availability_locked))
        else -> Availability(true)
    }).also { if (!it.ok) abort() }

    override fun foregroundPackage(): String? {
        if (!availability().ok) return null
        val pkg = TreeCapture.foregroundPackage(service, screenBox())
        val id = latest?.id
        if (id == null || visual.scope(id)?.packageName != pkg) visual.observed(null, null)
        return pkg
    }

    override fun visualScope(screenId: String): VisualScope? = if (published()) visual.scope(screenId) else null

    private fun coordinateEpochCurrent(snap: Snapshot): Boolean =
        mainOcrEpochCurrent(snap.ocrOnlyEpoch, localOcr.enabledEpoch())

    override fun acceptVisualObservation(screenId: String) {
        val snap = latest
        if (published() && snap?.id == screenId && coordinateEpochCurrent(snap)) visual.accept(screenId)
    }

    override fun rejectVisualObservation(screenId: String) { visual.reject(screenId) }

    override fun coordinateTarget(action: PhoneAction.TapXY): VisualTarget? = synchronized(lock) {
        val snap = latest ?: return null
        if (snap.id != action.screenId ||
            !visual.imageAccepted(snap.id) || !coordinateEpochCurrent(snap) || !availability().ok) return null
        val image = snap.image ?: return null
        if (!image.isFresh(SystemClock.uptimeMillis())) return null
        val point = image.geometry.toScreen(action.x, action.y) ?: return null
        val unreadable = snap.unreadable || snap.coordinateElements.isEmpty()
        val pkg = snap.observation.packageAt(point.first, point.second)
        mainCoordinateSafetyTarget(snap.id, snap.coordinateElements, point.first, point.second, snap.ocrScreen)?.let {
            return VisualTarget(null, it.copy(packageName = pkg, appLabel = label(pkg)), unreadable = unreadable)
        }
        if (action.gesture == PhoneAction.CoordinateGesture.TAP) {
            val scope = visual.scope(snap.id)
            val node = snap.visualEvidence?.target(point.first, point.second)
            if (scope != null && node != null) return VisualTarget(scope, TargetInfo(snap.id, 0, "按钮",
                ScreenFormat.clip(ScreenMask.mask(node.text?.takeIf { it.isNotBlank() }
                    ?: node.description.orEmpty()), 160), scope.packageName, snap.appLabel,
                isPassword = false, isSecretField = false, isEditable = false, viewId = node.viewId), unreadable = unreadable)
        }
        // A point's app comes from its own captured window, including a usable empty canvas.
        // Null is an explicit unknown app; Core must not replace it with the foreground app.
        VisualTarget(null, TargetInfo(snap.id, 0, "坐标", "", pkg, label(pkg),
            isPassword = false, isSecretField = false, isEditable = false), unreadable = unreadable) // l10n:keep native role
    }

    override fun commitReturnedObservation(screenId: String): Boolean = synchronized(lock) {
        if (!published()) return false
        val snap = latest?.takeIf { it.id == screenId && !it.hidden } ?: return false
        publications.deliver(screenId, snap, nativeSnapshot(snap))
    }

    override fun nativeReference(screenId: String, allowed: () -> Boolean): NativeReference? = synchronized(lock) {
        if (!published() || !allowed()) return null
        // Read the source and its generation together; abort may run on the UI thread.
        synchronized(publications) {
            val snap = publications.returned(screenId) ?: return null
            NativeSnapshotReference(this, abortGen, snap, allowed)
        }
    }

    override fun runtimeFrame(screenId: String): RuntimeFrame? {
        if (!published()) return null
        val snap = numberedSnapshot(screenId, forAction = false) ?: return null
        return RuntimeFrame(toSnapshot(snap), snap.ocrConditionScreen ?: snap.ocrScreen ?: snap.screen, snap.runtimeKeys, snap.runtimeComplete,
            snap.observation.hasSecretFields, snap.treeNodeVisits, targetComplete = snap.targetComplete,
            mayOmitTargetWindows = snap.mayOmitTargetWindows)
    }

    override fun runtimeBaseline(): RuntimeFrame? = synchronized(lock) {
        if (Looper.myLooper() == Looper.getMainLooper() || !availability().ok) return null
        val cap = capture()
        try { runtimeCapture(cap, observation(cap)) } finally { cap.recycle() }
    }

    override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T): RuntimeDriverResult<T> =
        runtimeWaits.within(wait) {
            checkNotNull(runtimeWaits.current()).apply { recordEvents(0); recordNodes(0) }
            block()
        }

    override fun awaitRuntime(wait: RuntimeWait): RuntimeDispatch {
        fun await(): RuntimeDispatch = synchronized(lock) {
            if (Looper.myLooper() == Looper.getMainLooper())
                return RuntimeDispatch(PlanOutcome.STOPPED, message = "内部错误：不能在主线程等待屏幕。") // l10n:keep
            availability().let { if (!it.ok) return RuntimeDispatch(PlanOutcome.STOPPED, message = it.reason) }
            val scope = checkNotNull(runtimeWaits.current())
            val beforeWait = scope.waitMs
            val beforeEvents = scope.waitEventCount ?: 0
            val beforeNodes = scope.treeNodeVisits ?: 0
            val gen = abortGen
            // No pre-launch capture was retained. Only changes after this wait starts may
            // shorten the original 1,200 ms fallback, never differences from an old published page.
            fun stopped() = RuntimeDispatch(PlanOutcome.TIMEOUT, message = WAIT_DEADLINE_STOP.message,
                waitMs = scope.waitMs - beforeWait, waitedFor = scope.waitedFor,
                waitEventCount = (scope.waitEventCount ?: 0) - beforeEvents,
                treeNodeVisits = (scope.treeNodeVisits ?: 0) - beforeNodes)
            val cap = try {
                waitCapture(clock.count, null, gen, 1_200, 300,
                    fixedFallback = true, baselineOnFirstRead = true)
            } catch (e: InterruptedException) {
                if (deadlineWaitStopped(gen, scope)) return stopped()
                throw e
            }
            try {
                if (waitCancelled(gen, scope)) {
                    if (deadlineWaitStopped(gen, scope)) return stopped()
                    throw InterruptedException()
                }
                availability().let { if (!it.ok) return RuntimeDispatch(PlanOutcome.STOPPED, message = it.reason) }
                val snapshot = observeCaptured(cap, false, false, false, SystemClock.uptimeMillis(), gen)
                val frame = checkNotNull(runtimeFrame(snapshot.id)).copy(snapshot = snapshot)
                RuntimeDispatch(frame = frame, waitMs = scope.waitMs - beforeWait,
                    waitedFor = scope.waitedFor, candidates = scope.candidates,
                    waitEventCount = (scope.waitEventCount ?: 0) - beforeEvents,
                    treeNodeVisits = (scope.treeNodeVisits ?: 0) - beforeNodes,
                    yieldedForLocalAction = scope.yieldedForLocalAction)
            } finally { cap.recycle() }
        }
        // A surrounding action supplies the real step condition and total budget.
        return if (runtimeWaits.current() == null) withRuntimeWait(wait, ::await).value else await()
    }

    override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot = observe(detail, image, automaticImage = false)

    override fun observe(detail: Boolean, image: Boolean, automaticImage: Boolean): ScreenSnapshot = synchronized(lock) {
        val start = SystemClock.uptimeMillis()
        val generation = abortGen
        availability().let { if (!it.ok) return blank(it.reason!!) }
        val cap = capture()
        try { observeCaptured(cap, detail, image, automaticImage, start, generation) }
        finally { cap.recycle() }
    }

    /** Renders the final retained capture through the same OCR/privacy path as an ordinary read. */
    private fun observeCaptured(cap: Capture, detail: Boolean, image: Boolean, automaticImage: Boolean,
                                start: Long, generation: Long): ScreenSnapshot {
        if (cancelled(generation)) throw InterruptedException()
        val snap = publish(cap, detail)
        val publicImage = image || automaticImage && snap.screen.poorTree
        val text = StringBuilder(snap.screen.text)
        var bytes: ByteArray? = null
        var mime: String? = null
        var imageReadPackages: Set<String> = emptySet()
        var secure = false
        var localText = shooter.localTextWithoutFrame()
        var formatted: LocalOcrVisual.Output? = null
        val epoch = localOcr.enabledEpoch()
        val readLocal = snap.screen.poorTree && epoch != null && ocrAllowed(cap, snap, generation)
        if (snap.screen.poorTree && epoch != null && !readLocal) {
            localText = LocalOcrResult.Unavailable(LocalOcrResult.Reason.PRIVACY_UNVERIFIED)
        }
        if (publicImage || readLocal) {
            val left = OBSERVE_MS - (SystemClock.uptimeMillis() - start)
            when {
                // l10n:keep agent screen result
                snap.ownApp && !lifted.ownApp -> text.append("\n提示：DSH 自己的界面不截图。")
                // l10n:keep agent screen result
                ScreenFormat.index(cap.windows).any { it.fullText.contains("«银行卡") || it.fullText.contains("«身份证") } ->
                    // l10n:keep agent screen result
                    text.append("\n提示：本屏有银行卡号或身份证号，这次没有附截图。")
                // l10n:keep agent screen result
                left < 900 -> text.append("\n提示：读屏用时过长，这次没有附截图。")
                else -> {
                    val window = if (cap.windows.size == 1) cap.windows[0] else null
                    val secrets = secretFieldBounds(cap.windows)
                    val shot = shooter.shoot(window, cap.screen, snap.screen.elements, secrets, minOf(left - 300, 3_000),
                        image = publicImage,
                        readLocalText = readLocal,
                        localTextPrivacyAllowed = ocrAllowed(cap, snap, generation),
                        localTextCancelled = { !ocrAllowed(cap, snap, generation) || localOcr.enabledEpoch() != epoch },
                        readableTree = snap.observation.readableTree)
                    val completedTransitions = visual.transitions()
                    localText = when {
                        snap.screen.poorTree && epoch == null -> shooter.localTextWithoutFrame()
                        snap.screen.poorTree && !readLocal -> LocalOcrResult.Unavailable(LocalOcrResult.Reason.PRIVACY_UNVERIFIED)
                        else -> shot.localText
                    }
                    val current = snap.screen.poorTree && epoch != null && epoch == localOcr.enabledEpoch() &&
                        verifyOcrContext(cap, snap, generation, start + OBSERVE_MS)
                    val decoded = if (snap.screen.poorTree) shot.visualText() else null
                    if (current && SystemClock.uptimeMillis() < start + OBSERVE_MS &&
                        epoch == localOcr.enabledEpoch() && ocrAllowed(cap, snap, generation)) {
                        // ScreenShooter returns these bytes only after masking this recognized frame.
                        formatted = decoded?.copy(redactedImage = shot.bytes?.takeIf {
                            it.isNotEmpty() && shot.localText is LocalOcrResult.Recognized
                        })
                    }
                    secure = shot.secure
                    if (secure) visual.observed(null, null)
                    val candidate = if (shot.observation != null && (shot.bytes != null || formatted?.hasPoints == true))
                        imageCandidate(snap, cap, shot, completedTransitions, start + OBSERVE_MS) else null
                    if (shot.bytes != null && candidate != null) {
                        bytes = shot.bytes
                        mime = shot.mime
                        imageReadPackages = candidate
                        snap.ocrOnlyEpoch = null
                        snap.image = shot.observation
                        // l10n:keep agent screen result
                        text.append("\n截图上的数字是元素编号；tap_xy 用截图像素（${shot.geometry!!.width}×${shot.geometry.height}）。")
                        // l10n:keep agent screen result
                        shot.takenAtMillis?.let { text.append("\n截图时间：${shotClock.format(Date(it))}（系统截图时间戳，设备时钟）。") }
                    // l10n:keep agent screen result
                    } else if (formatted?.hasPoints == true && candidate != null) {
                        snap.image = shot.observation
                        snap.ocrOnlyEpoch = epoch
                    } else if (publicImage) text.append("\n提示：${shot.error ?: if (shot.bytes != null)
                        "截图期间窗口已变化，这次没有附截图，请重新读屏" else "截图失败"}。") // l10n:keep agent screenshot result
                    if (snap.image != null && window != null) {
                        formatted = formatted?.numbered((snap.screen.elements.maxOfOrNull { it.id } ?: 0) + 1,
                            window.id, snap.packageName, ocrNativeTargets(snap))
                    } else formatted = formatted?.readOnly()
                    formatted?.let { result ->
                        snap.ocrOutput = result
                        val conditions = result.appendTo(snap.screen)
                        snap.ocrConditionScreen = conditions
                        if (result.elements.isNotEmpty()) snap.ocrScreen = conditions
                    }
                }
            }
        }
        if (snap.screen.poorTree) text.append("\n").append(formatted?.text ?: LocalOcrBoundary.message(localText))
        if (cancelled(generation)) throw InterruptedException()
        return ScreenSnapshot(snap.id, text.toString(), snap.appLabel, snap.packageName, secure, snap.screen.poorTree, bytes, mime,
            readPackages = snap.readPackages, focus = snap.focus,
            imageReadPackages = imageReadPackages, hidden = snap.hidden)
            .let { formatted?.publish(it, snap.screen.text) ?: it }
    }

    private fun ocrAllowed(cap: Capture, snap: Snapshot, gen: Long): Boolean =
        !cancelled(gen) && availability().ok && latest === snap && visual.scope(snap.id) != null &&
            Build.VERSION.SDK_INT >= 34 && cap.windows.size == 1 && cap.visualComplete &&
            cap.keyboardShown == false && !snap.ownApp && !snap.protectedPage && !snap.hidden &&
            !cap.truncated && !cap.partial && !unavailable(cap) && secretFieldBounds(cap.windows).isEmpty() &&
            PhoneControl.peek()?.policies()?.denyPackages?.let { snap.packageName != null && snap.packageName !in it } == true

    private fun verifyOcrContext(cap: Capture, snap: Snapshot, gen: Long, deadline: Long): Boolean {
        if (!ocrAllowed(cap, snap, gen)) return false
        val left = deadline - SystemClock.uptimeMillis()
        if (left <= 0) return false
        val check = capture(minOf(CAPTURE_MS, left))
        return try { SystemClock.uptimeMillis() < deadline && ocrAllowed(check, snap, gen) &&
            observation(check).reusableCoordinates(snap.observation) }
        finally { check.recycle() }
    }

    private class FocusCandidate(
        val snapshot: Snapshot, val element: ScreenElement, val node: AccessibilityNodeInfo,
        val token: FocusObservation, val revision: Long, val generation: Long,
        val selectionStart: Int, val selectionEnd: Int, val inputType: Int,
    )

    @Suppress("DEPRECATION")
    private fun releaseFocusNode(node: AccessibilityNodeInfo) {
        if (Build.VERSION.SDK_INT < 33) node.recycle()
    }

    private fun clearFocusCandidate() {
        val old = synchronized(focusLock) {
            focusRevision++
            focusCandidate.also { focusCandidate = null }
        }
        old?.let { releaseFocusNode(it.node) }
    }

    /** The saved copy is an identity witness only: never refresh it or perform actions on it. */
    @Suppress("DEPRECATION")
    private fun replaceFocusCandidate(cap: Capture, snap: Snapshot) {
        clearFocusCandidate()
        if (snap.hidden || snap.unreadable || cap.partial || cap.truncated ||
            unavailable(cap) || !published()) return
        val revision = focusRevision
        val gen = cap.driverGeneration ?: return
        val candidate = try {
            val el = snap.screen.elements.filter { it.kind == ElementKind.INPUT &&
                cap.native(it.ref)?.isFocused == true }.singleOrNull() ?: return
            val node = cap.native(el.ref) ?: return
            if (ownNotification(cap, el.bounds) || !focusNodeMatches(cap, el, node) || el.password || el.secret) return
            val start = node.textSelectionStart
            val end = node.textSelectionEnd
            if (start < 0 || end < 0 || node.inputType == android.text.InputType.TYPE_NULL) return
            FocusCandidate(snap, el, AccessibilityNodeInfo.obtain(node), FocusObservation(el.id),
                revision, gen, start, end, node.inputType)
        } catch (_: Exception) { return }
        val kept = synchronized(focusLock) {
            if (revision != focusRevision || gen != abortGen || !published()) false else {
                focusCandidate = candidate
                snap.focus = candidate.token
                true
            }
        }
        if (!kept) releaseFocusNode(candidate.node)
    }

    private fun focusNodeMatches(cap: Capture, el: ScreenElement, node: AccessibilityNodeInfo): Boolean {
        if (cap.partial || cap.truncated || unavailable(cap) || cap.windows.firstOrNull()?.id != el.windowId ||
            !node.isFocused || !node.isEditable || !node.isEnabled || !node.isVisibleToUser || node.isPassword ||
            node.windowId != el.windowId || node.packageName?.toString() != el.packageName ||
            node.viewIdResourceName == null || node.viewIdResourceName != el.viewId) return false
        val root = cap.windows.firstOrNull()?.root?.let { cap.native(it.ref) } ?: return false
        val focus = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        return try { focus == node && focus.windowId == el.windowId } finally { releaseFocusNode(focus) }
    }

    override fun prepareFocusInput(screenId: String): Either<String, FocusInput> {
        if (Looper.myLooper() == Looper.getMainLooper())
            return Either.Left(FOCUS_UNAVAILABLE)
        val candidate = synchronized(focusLock) {
            val current = focusCandidate
            if (current == null || current.snapshot.id != screenId || !current.token.committed) null
            else current.also { focusCandidate = null } // Transfer the sole saved copy to this execution.
        } ?: return Either.Left(FOCUS_UNAVAILABLE)
        var transferred = false
        try {
            synchronized(lock) {
                if (!focusCurrent(candidate) || !availability().ok) return Either.Left(FOCUS_CHANGED)
                if (Build.VERSION.SDK_INT >= 33) {
                    val capture = FutureTask { service.captureFocusInput() }
                    if (!mainHandler.post(capture)) return Either.Left(FOCUS_UNAVAILABLE)
                    val input = try { capture.get(2_000, TimeUnit.MILLISECONDS) }
                        finally { capture.cancel(false) }
                    if (input != null) {
                        // A changed captured editor does not authorize switching input paths.
                        if (!input.currentBeforeDispatch() || !verifyFocus(candidate, input))
                            return Either.Left(FOCUS_CHANGED)
                        transferred = true
                        return Either.Right(MainFocusInput(candidate, input))
                    }
                }
                // No IME commit was attempted. Never overwrite the clipboard to probe paste support.
                val cap = capture()
                try {
                    val node = freshFocusNode(cap, candidate) ?: return Either.Left(FOCUS_CHANGED)
                    if (!pasteAdvertised(node)) return Either.Left(FOCUS_UNAVAILABLE)
                } finally { cap.recycle() }
                transferred = true
                return Either.Right(MainClipboardInput(candidate))
            }
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            return Either.Left(FOCUS_CHANGED)
        } catch (_: Exception) {
            return Either.Left(FOCUS_UNAVAILABLE)
        } finally { if (!transferred) releaseFocusNode(candidate.node) }
    }

    private fun focusCurrent(candidate: FocusCandidate): Boolean =
        published() && !cancelled(candidate.generation) && latest === candidate.snapshot &&
            focusRevision == candidate.revision

    @android.annotation.TargetApi(33)
    private fun verifyFocus(candidate: FocusCandidate, input: FocusCapturedInput33): Boolean {
        if (!focusCurrent(candidate) || !input.currentBeforeDispatch() || !availability().ok) return false
        val unlocks = lifted
        if ((candidate.element.packageName == ownPackage || candidate.snapshot.ownApp) && !unlocks.ownApp ||
            candidate.snapshot.protectedPage && !unlocks.systemPages) return false
        val witness = input.snapshot
        if (witness.editor.packageName != candidate.element.packageName ||
            witness.editor.inputType != candidate.inputType || witness.selectionStart != candidate.selectionStart ||
            witness.selectionEnd != candidate.selectionEnd || witness.editor.fieldId == 0 ||
            witness.editor.fieldId == android.view.View.NO_ID) return false
        val resourceName = try { service.packageManager.getResourcesForApplication(witness.editor.packageName!!)
            .getResourceName(witness.editor.fieldId) } catch (_: Exception) { return false }
        if (resourceName != candidate.element.viewId) return false
        val cap = capture()
        try { return freshFocusNode(cap, candidate) != null && input.currentBeforeDispatch() }
        finally { cap.recycle() }
    }

    /** Returned node is owned by this fresh capture, never the saved identity copy. */
    private fun freshFocusNode(cap: Capture, candidate: FocusCandidate,
                               sameSelection: Boolean = true): AccessibilityNodeInfo? {
        if (!focusCurrent(candidate) || !availability().ok) return null
        val titles = cap.windows.mapNotNull { it.title } +
            ProtectedPages.titleTexts(cap.windows.firstOrNull()?.root, cap.screen.height)
        if ((cap.ownAppInFront || cap.packageName == ownPackage) && !lifted.ownApp ||
            isProtectedPage(service, cap.packageName, titles) && !lifted.systemPages) return null
        val matching = ScreenFormat.index(cap.windows).filter { it.kind == ElementKind.INPUT &&
            it.windowId == candidate.element.windowId && it.fingerprint == candidate.element.fingerprint }
            .singleOrNull() ?: return null
        if (ownNotification(cap, matching.bounds)) return null
        val node = cap.native(matching.ref) ?: return null
        if (node != candidate.node || !focusNodeMatches(cap, candidate.element, node) ||
            node.inputType != candidate.inputType || sameSelection &&
            (node.textSelectionStart != candidate.selectionStart || node.textSelectionEnd != candidate.selectionEnd)) return null
        val classified = ScreenFormat.format(ScreenInput("focus-check", candidate.snapshot.appLabel,
            cap.packageName, cap.screen.width, cap.screen.height, cap.keyboardShown, cap.windows))
            .elements.singleOrNull { it.ref == matching.ref } ?: return null
        return node.takeIf { !classified.password && !classified.secret && focusCurrent(candidate) && availability().ok }
    }

    private fun pasteAdvertised(node: AccessibilityNodeInfo): Boolean =
        node.actionList.any { it.id == AccessibilityNodeInfo.ACTION_PASTE }

    private fun focusNodeSample(node: AccessibilityNodeInfo): FocusReadback.Sample? {
        val text = if (node.isShowingHintText) "" else node.text?.toString().orEmpty()
        if (text.length > 4096) return null
        return FocusReadback.Sample(text, node.textSelectionStart, node.textSelectionEnd, 0)
    }

    private inner class MainClipboardInput(private val candidate: FocusCandidate) : FocusInput {
        private val ownership = Any()
        private var closed = false
        private var used = false
        override val method = FocusInput.Method.CLIPBOARD
        override val target: TargetInfo = info(candidate.snapshot.id, candidate.element)
        override fun close() = synchronized(ownership) {
            if (!closed) { closed = true; releaseFocusNode(candidate.node) }
        }

        override fun perform(text: String, allowed: () -> Boolean): ActionResult = synchronized(ownership) {
            if (closed || used) return ActionResult(false, FOCUS_CHANGED)
            used = true
            // 0 queued, 1 invocation claimed, 2 returned, 3 cancelled before invocation.
            // No callback takes ownership/Main locks; a running timed-out write may still finish.
            val clipboard = AtomicInteger(0)
            var pasteAttempted = false
            var write: FutureTask<Boolean>? = null
            fun uncertain(): ActionResult {
                // Seal the queued write before classifying the result: a race cannot turn
                // a reported not-started result into a later clipboard invocation.
                clipboard.compareAndSet(0, 3)
                write?.cancel(false)
                return ActionResult(false, when {
                pasteAttempted -> "已尝试一次粘贴，效果未核实；不要重复输入或改用其他方式。" // l10n:keep agent focus result
                clipboard.get() == 2 -> "系统剪贴板已被覆盖，未派发粘贴；请核对当前焦点，不要自动重试。" // l10n:keep agent focus result
                clipboard.get() == 1 -> "系统剪贴板写入已开始，结果未知，未派发粘贴；不要自动重试。" // l10n:keep agent focus result
                else -> FOCUS_CHANGED
                })
            }
            try {
                synchronized(lock) {
                    actionDeadline = SystemClock.uptimeMillis() + 30_000L
                    actionBeforeImage = null
                    if (!allowed() || !focusCurrent(candidate) || !availability().ok || !awaitInputIdle())
                        return uncertain()
                    val beforeCap = capture()
                    val before = try {
                        val node = freshFocusNode(beforeCap, candidate) ?: return uncertain()
                        if (!pasteAdvertised(node)) return uncertain()
                        focusNodeSample(node) ?: return uncertain()
                    } finally { beforeCap.recycle() }
                    if (!focusSampleMatchesSelection(before, candidate.selectionStart, candidate.selectionEnd) ||
                        !allowed() || !focusCurrent(candidate) || SystemClock.uptimeMillis() >= actionDeadline)
                        return uncertain()
                    val task = FutureTask {
                        if (!allowed() || !focusCurrent(candidate) || !availability().ok ||
                            SystemClock.uptimeMillis() >= actionDeadline || !clipboard.compareAndSet(0, 1)) false
                        else {
                            service.getSystemService(ClipboardManager::class.java)
                                .setPrimaryClip(ClipData.newPlainText("DSH", text))
                            clipboard.set(2)
                            true
                        }
                    }
                    write = task
                    if (!mainHandler.post(task)) return uncertain()
                    val remaining = minOf(3_000L, actionDeadline - SystemClock.uptimeMillis())
                    if (remaining <= 0 || !task.get(remaining, TimeUnit.MILLISECONDS)) return uncertain()
                    if (!allowed() || !focusCurrent(candidate) || SystemClock.uptimeMillis() >= actionDeadline)
                        return uncertain()
                    val pasteCap = capture()
                    val dispatchObservation = beforeRuntimeDispatch(pasteCap)
                    val events = clock.count
                    try {
                        val node = freshFocusNode(pasteCap, candidate) ?: return uncertain()
                        if (!pasteAdvertised(node) || !allowed() || !focusCurrent(candidate) ||
                            SystemClock.uptimeMillis() >= actionDeadline) return uncertain()
                        pasteAttempted = true
                        if (!node.performAction(AccessibilityNodeInfo.ACTION_PASTE)) return uncertain()
                    } finally { pasteCap.recycle() }
                    if (!allowed() || !focusCurrent(candidate) || SystemClock.uptimeMillis() >= actionDeadline)
                        return uncertain()
                    val afterCap = capture()
                    val afterText = try { freshFocusNode(afterCap, candidate, sameSelection = false)?.let(::focusNodeSample) }
                        finally { afterCap.recycle() }
                    val result = FocusReadback.compare(before, afterText, text)
                    if (!allowed() || !focusCurrent(candidate) || SystemClock.uptimeMillis() >= actionDeadline)
                        return uncertain()
                    val message = if (result.kind == FocusReadback.Kind.LOCAL_CONSISTENT)
                        "剪贴板已覆盖并尝试一次粘贴；有限回读局部一致，不证明输入因果或业务成功。旧剪贴板未备份或恢复。" // l10n:keep agent focus result
                    else "剪贴板已覆盖并尝试一次粘贴，有限回读未确认一致；不要重发或换输入方式。旧剪贴板未备份或恢复。" // l10n:keep agent focus result
                    return after(events, candidate.snapshot, candidate.generation, message,
                        previousImage = null, ok = result.kind == FocusReadback.Kind.LOCAL_CONSISTENT,
                        beforeDispatch = dispatchObservation)
                }
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
                return uncertain()
            } catch (_: Exception) {
                return uncertain()
            } finally {
                // Losing this CAS forbids a queued task from beginning. State 1 remains unknown.
                clipboard.compareAndSet(0, 3)
                write?.cancel(false)
                close()
            }
        }
    }

    @android.annotation.TargetApi(33)
    private inner class MainFocusInput(
        private val candidate: FocusCandidate, private val input: FocusCapturedInput33,
    ) : FocusInput {
        private val ownership = Any()
        private var closed = false
        private var used = false
        override val target: TargetInfo = info(candidate.snapshot.id, candidate.element)

        override fun close() = synchronized(ownership) {
            if (!closed) { closed = true; releaseFocusNode(candidate.node) }
        }

        override fun perform(text: String, allowed: () -> Boolean): ActionResult = synchronized(ownership) {
            if (closed || used) return ActionResult(false, FOCUS_CHANGED)
            used = true
            try {
                synchronized(lock) {
                    actionDeadline = SystemClock.uptimeMillis() + 30_000L
                    actionBeforeImage = null
                    if (!allowed() || !focusCurrent(candidate) || !availability().ok || !awaitInputIdle() ||
                        !allowed() || !verifyFocus(candidate, input)) return ActionResult(false, FOCUS_CHANGED)
                    val before = input.readBounded(actionDeadline)
                    if (!focusSampleMatchesSelection(before, candidate.selectionStart, candidate.selectionEnd) ||
                        !allowed() || SystemClock.uptimeMillis() >= actionDeadline || !verifyFocus(candidate, input) ||
                        !allowed() || SystemClock.uptimeMillis() >= actionDeadline ||
                        !input.currentBeforeDispatch()) return ActionResult(false, FOCUS_CHANGED)
                    val events = clock.count
                    input.commitOnce(text)
                    val afterText = if (allowed() && focusCurrent(candidate)) input.readBounded(actionDeadline) else null
                    val result = if (focusCurrent(candidate) && input.sameEditor() && allowed())
                        FocusReadback.compare(before, afterText, text) else FocusReadback.Result(FocusReadback.Kind.UNKNOWN, false)
                    // l10n:keep agent focus result
                    val message = when (result.kind) {
                        FocusReadback.Kind.LOCAL_CONSISTENT -> if (result.absoluteAlignment)
                            "已尝试一次焦点输入；有限回读的局部文字与光标位置一致，不表示业务成功，也不证明输入因果。"
                        else "已尝试一次焦点输入；按当前光标对齐的局部文字一致，原绝对位置未核实，不表示业务成功。"
                        FocusReadback.Kind.LOCAL_DIFFERENT -> "已尝试一次焦点输入；有限回读与预期局部形状不同，可能已产生效果，不要重发或切换输入方式。"
                        FocusReadback.Kind.UNKNOWN -> FOCUS_UNKNOWN
                    }
                    if (!allowed() || !focusCurrent(candidate) || SystemClock.uptimeMillis() >= actionDeadline)
                        return ActionResult(false, FOCUS_UNKNOWN)
                    return after(events, candidate.snapshot, candidate.generation, message,
                        previousImage = null, ok = result.kind == FocusReadback.Kind.LOCAL_CONSISTENT)
                }
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
                return ActionResult(false, if (input.attempted) FOCUS_UNKNOWN else FOCUS_CHANGED)
            } catch (_: Exception) {
                return ActionResult(false, if (input.attempted) FOCUS_UNKNOWN else FOCUS_CHANGED)
            } finally { close() }
        }
    }

    override fun prepareSkillReplayStep(step: SkillReplayStep): Either<String, SkillReplayPlan> = synchronized(lock) {
        val relation = io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRoute.Step(
            io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRoute.Op.SELECT_OPTION, "app1", PhoneScreen.MAIN,
            "navigation", "bottom-tabs", io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRoute.Value.OptionLiteral("more"),
            io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRoute.Post.OptionSelected)
        if (step.relation != relation || Looper.myLooper() == Looper.getMainLooper() || !availability().ok)
            return Either.Left("当前页面不能核实这条公共路线，未执行。") // l10n:keep
        val cap = capture(typed = true)
        try {
            val observed = MarkorNavigation.selectedObservation(service, cap, step.app)
                ?: return Either.Left("当前应用或导航页面不符合已核路线，未执行。") // l10n:keep
            val snap = publish(cap, detail = false)
            val satisfied = observed.selected == "nav_more"
            val el = if (satisfied) null else {
                if (!observed.moreCanClick) return Either.Left("当前更多选项不可直接操作，未执行。") // l10n:keep
                val hit = ScreenFormat.index(cap.windows).singleOrNull { it.ref == observed.moreRef }
                    ?: return Either.Left("当前路线目标不唯一，未执行。") // l10n:keep
                snap.screen.elements.singleOrNull { it.fingerprint == hit.fingerprint }
                    ?: return Either.Left("当前路线目标没有唯一可核对编号，未执行。") // l10n:keep
            }
            if (!typedCurrent(cap)) return Either.Left("窗口已变化，未建立路线步骤。") // l10n:keep
            Either.Right(NavigationReplayPlan(step, observed.windowId, snap, el, satisfied, abortGen))
        } finally { cap.recycle() }
    }

    private inner class NavigationReplayPlan(private val step: SkillReplayStep, private val window: Int,
        private val original: Snapshot, element: ScreenElement?, override val alreadySatisfied: Boolean,
        private val generation: Long) : SkillReplayPlan {
        private var used = false
        private var closed = false
        override val before: ScreenSnapshot = toSnapshot(original)
        override val target: TargetInfo? = element?.let { info(original.id, it) }
        @Volatile override var attempted: Boolean = false
            private set
        @Volatile override var post: SkillReplayPost = SkillReplayPost.UNKNOWN
            private set
        override fun close() = synchronized(lock) { closed = true }
        override fun perform(allowed: () -> Boolean): ActionResult = synchronized(lock) {
            if (closed || used) return ActionResult(false, "原路线步骤已使用或失效，没有再次操作。") // l10n:keep
            used = true
            actionDeadline = SystemClock.uptimeMillis() + 30_000L
            actionBeforeImage = null
            if (cancelled(generation) || !allowed() || !availability().ok || !awaitInputIdle() || !allowed())
                return ActionResult(false, "原路线步骤已停止，没有继续操作。") // l10n:keep
            val cap = capture(typed = true)
            try {
                val observed = MarkorNavigation.selectedObservation(service, cap, step.app)
                    ?.takeIf { it.windowId == window }
                    ?: return ActionResult(false, "原路线应用、页面或窗口已改变，没有操作。") // l10n:keep
                val snap = publish(cap, detail = false)
                val app = MarkorNavigation.App(step.app.uid, step.app.version, step.app.updated, step.app.signers)
                val navigation = MarkorNavigation.Before(app, observed)
                if (observed.selected == "nav_more") {
                    if (!allowed() || cancelled(generation) || !typedCurrent(cap)) return ActionResult(false, "原路线步骤已停止或窗口已变化。") // l10n:keep
                    post = SkillReplayPost.SATISFIED
                    return ActionResult(true, "更多已选中；本步没有再次点击，仅核验该公开选中状态。", // l10n:keep
                        toSnapshot(snap), navigationWitness = io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillNavigationWitness(
                            app.uid, app.version, app.updated, app.signers))
                }
                if (alreadySatisfied) return ActionResult(false, "准备后选中状态改变，没有把只读核验改成点击。") // l10n:keep
                val hit = ScreenFormat.index(cap.windows).singleOrNull { it.ref == observed.moreRef }
                    ?: return ActionResult(false, "原路线目标不唯一，没有操作。") // l10n:keep
                val el = snap.screen.elements.singleOrNull { it.fingerprint == hit.fingerprint }
                    ?: return ActionResult(false, "原路线目标不可核对，没有操作。") // l10n:keep
                val node = cap.native(hit.ref) ?: return ActionResult(false, "原路线目标不可读取，没有操作。") // l10n:keep
                refuseWrite(Resolved(snap, el, cap, node, hit))?.let { return it }
                if (!observed.moreCanClick || !node.isEnabled || !allowed() || cancelled(generation) || !typedCurrent(cap))
                    return ActionResult(false, "原路线目标或权限改变，没有操作。") // l10n:keep
                val dispatchObservation = beforeRuntimeDispatch(cap)
                val events = clock.count
                attempted = true
                val accepted = node.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                // One actual NODE request only. False may be an in-flight timeout; no fallback/retry.
                after(events, snap, generation,
                    if (accepted) "已尝试选择更多；以下核对仅针对公开选中状态。" else "节点请求未确认，可能已有作用，不要重试。", // l10n:keep
                    ok = accepted, navigation = navigation, navigationPost = { post = it },
                    beforeDispatch = dispatchObservation)
            } finally { cap.recycle() }
        }
    }

    override fun target(screenId: String, elementId: Int): TargetInfo? =
        (resolveTarget(screenId, elementId) as? Either.Right)?.value

    override fun resolveTarget(screenId: String, elementId: Int): Either<ActionResult, TargetInfo> =
        resolveNumberedTarget(screenId, elementId, null)

    override fun resolveTarget(screenId: String, elementId: Int, direction: PhoneAction.Direction): Either<ActionResult, TargetInfo> =
        resolveNumberedTarget(screenId, elementId, direction)

    private fun resolveNumberedTarget(screenId: String, elementId: Int, direction: PhoneAction.Direction?): Either<ActionResult, TargetInfo> = synchronized(lock) {
        fun stale() = Either.Left(ActionResult(false, "", staleSnapshot = true))
        val snap = numberedSnapshot(screenId) ?: return stale()
        val el = (snap.ocrScreen ?: snap.screen).element(elementId) ?: return stale()
        if (!availability().ok) return stale()
        if (el.coordinate != null) {
            if (!visual.imageAccepted(snap.id) || !coordinateEpochCurrent(snap) ||
                snap.image?.isFresh(SystemClock.uptimeMillis()) != true) return stale()
            return Either.Right(info(screenId, el))
        }
        val cap = capture()
        try {
            when (val matched = selectTarget(cap, el)) {
                is DispatchTargetMatch.Result.Found -> {
                    val hit = matched.target.indexed
                    val element = matched.target.element
                    val node = cap.native(hit.ref)
                    val nativeListScroll = direction != null && runtimeWaits.current()?.request?.dispatchSelector == null &&
                        el.kind == ElementKind.LIST && hit.kind == ElementKind.LIST && node != null &&
                        actuator.hasNativeScroll(element.scroll, element.horizontal, direction)
                    if (ProtectedPages.ownNotificationBlocksTarget(cap.windows, ownPackage, hit.ref, hit.bounds, nativeListScroll))
                        return Either.Left(ActionResult(false, OWN_NOTIFICATION).beforeWrite())
                    val target = info(screenId, element).copy(elementId = elementId)
                    Either.Right(if (target.isEditable && node != null)
                        target.copy(isSearchField = isSearchInput(node, target.packageName)) else target)
                }
                else -> Either.Left(ActionResult(false, DispatchTargetMatch.refusal(matched, el.label.ifEmpty { el.role }),
                    toSnapshot(publish(cap, false)), targetMatchRefused = true,
                    targetMatchAmbiguous = matched is DispatchTargetMatch.Result.Ambiguous,
                    targetMatchCandidates = (matched as? DispatchTargetMatch.Result.Ambiguous)?.candidates.orEmpty()))
            }
        } finally { cap.recycle() }
    }

    /** Uses the already captured/refreshed node and the existing same-editor IME observation. */
    private fun isSearchInput(node: AccessibilityNodeInfo, packageName: String?): Boolean {
        val editor = if (node.isFocused) service.focusInputObservation.editorFor(packageName,
            node.viewIdResourceName, node.windowId) { pkg, field ->
            try { service.packageManager.getResourcesForApplication(pkg).getResourceName(field) }
            catch (_: Exception) { null }
        } else null
        val imeSearch = editor != null &&
            editor.imeOptions and EditorInfo.IME_MASK_ACTION == EditorInfo.IME_ACTION_SEARCH
        return NativeSearchInput.matches(node, imeSearch)
    }

    /** [el] as the core and the gate see it. */
    private fun info(screenId: String, el: ScreenElement) = TargetInfo(
        screenId = screenId, elementId = el.id, role = el.role, label = el.ocrText ?: el.label,
        packageName = el.packageName, appLabel = label(el.packageName), isPassword = el.password,
        isSecretField = el.secret, isEditable = el.editable, viewId = el.viewId,
        inputLabel = el.label.takeIf { el.editable && it.isNotBlank() },
        coordinate = el.coordinate,
    )

    override fun perform(action: PhoneAction): ActionResult = perform(action) { !overlay.paused }

    override fun perform(action: PhoneAction, allowed: () -> Boolean): ActionResult = perform(action, allowed, null)

    override fun perform(action: PhoneAction, allowed: () -> Boolean,
                         coordinateAdmission: ((() -> Boolean) -> Boolean)?): ActionResult =
        perform(action, allowed, coordinateAdmission) { true }

    /** Capture on the bridge worker; queued dispatches must not look up its thread-local scope. */
    private fun captureActionDeadline() = ActionDeadline(
        runtimeWaits.current()?.request?.deadlineElapsedMs, SystemClock::elapsedRealtime)

    override fun perform(action: PhoneAction, allowed: () -> Boolean,
                         coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                         actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult {
        // l10n:keep agent screen result
        if (Looper.myLooper() == Looper.getMainLooper()) return ActionResult(false, "内部错误：手机动作不能在主线程执行。").beforeWrite()
        val gen = abortGen
        val deadline = captureActionDeadline()
        synchronized(lock) {
            actionDeadline = SystemClock.uptimeMillis() + 30_000L // PhoneCore default action budget; worker interruption remains authoritative.
            availability().let { if (!it.ok) return ActionResult(false, it.reason!!).beforeWrite() }
            // l10n:keep agent screen result
            if (!allowed()) return ActionResult(false, "用户在悬浮条上按了暂停。等用户点「继续」后再操作，不要换别的方式绕过。").beforeWrite()
            // l10n:keep agent screen result
            if (!awaitInputIdle()) return ActionResult(false, "用户正在悬浮条上输入插话，稍等再操作。").beforeWrite()
            if (cancelled(gen)) throw InterruptedException()
            // Editing may have held this invocation for seconds after its first admission check.
            refuseHalted(allowed)?.let { return it.beforeWrite() }
            actionBeforeImage = null
            val previous = latest
            if (action !is PhoneAction.TapXY && previous?.screen?.poorTree == true &&
                (action is PhoneAction.Key || action.screenId == previous.id)) {
                val remaining = actionDeadline - SystemClock.uptimeMillis()
                if (remaining > 0) {
                    val beforeCap = capture(minOf(CAPTURE_MS, remaining))
                    try {
                        refuseRuntimeSensitive(beforeCap)?.let { return it.beforeWrite() }
                        if (ocrAllowed(beforeCap, previous, gen) && observation(beforeCap).sameContext(previous.observation)) {
                            actionBeforeImage = captureVerificationShot(beforeCap)?.observation
                        }
                    } finally { beforeCap.recycle() }
                }
            }
            // Recheck after this extra read; element handlers still resolve and gate just before input.
            if (cancelled(gen)) throw InterruptedException()
            refuseHalted(allowed)?.let { return it.beforeWrite() }
            return when (action) {
                is PhoneAction.Key -> key(action, gen, allowed, deadline)
                is PhoneAction.Tap -> tap(action, gen, allowed, actionSourcesAllowed, deadline)
                is PhoneAction.Type -> type(action, gen, allowed, deadline)
                is PhoneAction.Scroll -> scroll(action, gen, allowed, actionSourcesAllowed, deadline)
                is PhoneAction.TapXY -> tapXY(action, gen, allowed, actionSourcesAllowed, coordinateAdmission, deadline)
            }
        }
    }

    override fun open(target: PhoneAppIdentity): ActionResult {
        val packageName = target.packageName
        // l10n:keep agent screen result
        if (Looper.myLooper() == Looper.getMainLooper()) return ActionResult(false, "内部错误：手机动作不能在主线程执行。")
        val deadline = captureActionDeadline()
        synchronized(lock) {
            availability().let { if (!it.ok) return ActionResult(false, it.reason!!) }
            // l10n:keep agent screen result
            if (packageName == ownPackage && !lifted.ownApp) return ActionResult(false, "DSH 自己不需要打开。")
            val name = label(packageName) ?: packageName
            val intent = service.packageManager.getLaunchIntentForPackage(packageName)
                // l10n:keep agent screen result
                ?: return ActionResult(false, "没找到「$name」，或它没有可以打开的界面。可以先用 apps 查一下包名。")
            val actual = try { service.packageManager.resolveActivity(intent, 0)?.activityInfo } catch (_: Exception) { null }
            if (actual == null) return ActionResult(false, Reasons.of("targetIdentityUnavailable"))
            if (actual.packageName != packageName || actual.applicationInfo.uid != target.uid)
                return ActionResult(false, Reasons.of("targetIdentityChanged"))
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
            val gen = abortGen
            beforeRuntimeDispatch()?.let { return it }
            val before = clock.count
            if (cancelled(gen)) throw InterruptedException()
            if (!deadline.permits()) return ActionResult(false, ACTION_DEADLINE, deadlineReached = true)
            try { service.startActivity(intent) } catch (e: Exception) {
                // l10n:keep agent screen result
                return ActionResult(false, "打开「$name」失败：${e.message ?: e.javaClass.simpleName}")
            }
            val frontWaitStarted = clock.nowMs()
            val frontCapture = try {
                waitCapture(before, null, gen, 800, 400,
                    timeoutMs = 6_000, expect = { it.packageName == packageName }, runtimeCondition = false)
            } catch (e: InterruptedException) {
                if (deadlineWaitStopped(gen))
                    return ActionResult(false, "已请求打开「$name」，但本次操作已到截止时间，未能确认前台界面。") // l10n:keep
                throw e
            }
            val frontWaitMs = (clock.nowMs() - frontWaitStarted).coerceAtLeast(0)
            val front = frontCapture.packageName
            val snap = if (!availability().ok) {
                frontCapture.recycle()
                null
            } else {
                val cap = if (front == packageName) {
                    frontCapture.recycle()
                    try {
                        waitCapture(clock.count, null, gen, 800, 400, unfinishedMs = 1_600)
                    } catch (e: InterruptedException) {
                        if (deadlineWaitStopped(gen)) return ActionResult(true, "已打开「$name」。") // l10n:keep
                        throw e
                    }
                } else frontCapture
                try { toSnapshot(publish(cap, false)) } finally { cap.recycle() }
            }
            // l10n:keep agent screen result
            return if (front == packageName) ActionResult(true, "已打开「$name」。", snap)
            // l10n:keep agent screen result
            else ActionResult(false, "已请求打开「$name」，但等待 $frontWaitMs 毫秒后它仍没有到前台（现在是「${label(front) ?: front ?: "未知"}」）。", snap)
        }
    }

    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult =
        collect(screenId, listElementId, maxPages, until) { !overlay.paused }

    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?, allowed: () -> Boolean): CollectResult =
        collect(screenId, listElementId, maxPages, until, allowed) { true }

    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                         allowed: () -> Boolean, canRead: (String?) -> Boolean): CollectResult =
        collect(screenId, listElementId, maxPages, until, allowed, canRead) { true }

    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                         allowed: () -> Boolean, canRead: (String?) -> Boolean,
                         scrollSourcesAllowed: (Set<String>) -> Boolean): CollectResult {
        // l10n:keep agent screen result
        if (Looper.myLooper() == Looper.getMainLooper()) return CollectResult(emptyList(), 0, "内部错误：不能在主线程执行", null, rejection = CollectRejection.UNAVAILABLE)
        val dispatchDeadline = captureActionDeadline()
        val callScope = runtimeWaits.current()
        synchronized(lock) {
            availability().let { if (!it.ok) return CollectResult(emptyList(), 0, it.reason!!, null, rejection = CollectRejection.UNAVAILABLE) }
            val snap = numberedSnapshot(screenId)
            if (snap == null) {
                // l10n:keep agent screen result
                return CollectResult(emptyList(), 0, "屏幕编号 $screenId 已过期，请先看新屏幕再 collect", observeQuiet(), rejection = CollectRejection.INVALID_TARGET)
            }
            // l10n:keep agent screen result
            if (snap.ownApp && !lifted.ownApp) return CollectResult(emptyList(), 0, "这是 DSH 自己的界面，不读取", null, rejection = CollectRejection.READ_REFUSED)
            var el = snap.screen.element(listElementId)
                // l10n:keep agent screen result
                ?: return CollectResult(emptyList(), 0, "屏幕 $screenId 里没有编号 $listElementId", null, rejection = CollectRejection.INVALID_TARGET)
            if (el.kind != ElementKind.LIST) {
                el = el.listId?.let { snap.screen.element(it) }
                    // l10n:keep agent screen result
                    ?: return CollectResult(emptyList(), 0, "[$listElementId] 不是列表，也不在列表里", null, rejection = CollectRejection.INVALID_TARGET)
            }
            val pages = maxPages.coerceIn(1, 30)
            val wanted = until?.trim()?.takeIf { it.isNotEmpty() }
            val gen = abortGen
            val deadline = SystemClock.uptimeMillis() + COLLECT_MS
            val items = CollectedItems()
            val readPackages = LinkedHashSet<String>()
            var sourceDenied = false
            // l10n:keep agent screen result
            var stop = "未能读取列表"
            var read = 0
            var misses = 0
            var direction = if (el.horizontal) PhoneAction.Direction.RIGHT else PhoneAction.Direction.DOWN
            var pending: Capture? = null
            val request = callScope?.request
            var needsBaseline = request?.onBeforeDispatch != null || request?.onExistingDispatchCapture != null
            var follower: ScreenFormat.ListFollower? = null
            try { while (true) {
                if (cancelled(gen) || !allowed()) { stop = "本任务已暂停或停止"; break } // l10n:keep agent result
                val waitScope = runtimeWaits.current()
                if (waitScope?.request?.timeoutMs != null && waitScope.limit(COLLECT_MS) == 0L) {
                    stop = "等待超时"; break // l10n:keep agent result
                }
                val cap = pending?.also { pending = null } ?: capture()
                try {
                    refuseRuntimeSensitive(cap)?.let {
                        return CollectResult(items.list(), read, it.message, it.screen, readPackages.toSet(),
                            rejection = CollectRejection.READ_REFUSED)
                    }
                    if (needsBaseline) { beforeRuntimeDispatch(cap); needsBaseline = false }
                    // Nothing readable in front: this says "cannot read" instead of blaming the list.
                    if (unavailable(cap)) {
                        // l10n:keep agent screen result
                        stop = "这一屏读不到内容（可能受敏感视图策略限制）"
                        break
                    }
                    var initialTarget: SelectedTarget? = null
                    val indexed = ScreenFormat.index(cap.windows)
                    val complete = cap.targetComplete && runtimeComplete(cap)
                    val list = if (follower == null) {
                        // The first required read also verifies the original native container.
                        // Area overlap is only useful for following that container after a scroll.
                        val matched = if (request?.dispatchSelector == null && !ScreenFormat.hasListSource(cap.windows, el))
                            DispatchTargetMatch.Result.Missing
                        else selectTarget(cap, el, scrollToList = true, indexed = indexed)
                        val chosen = (matched as? DispatchTargetMatch.Result.Found)?.target
                            ?.takeIf { it.element.kind == ElementKind.LIST }
                        if (chosen == null) {
                            val failure = matched.takeUnless { it is DispatchTargetMatch.Result.Found }
                                ?: DispatchTargetMatch.Result.Missing
                            return CollectResult(items.list(), read,
                                DispatchTargetMatch.refusal(failure, el.label.ifEmpty { el.role }),
                                toSnapshot(publish(cap, false)), readPackages.toSet(),
                                rejection = if (failure is DispatchTargetMatch.Result.Ambiguous)
                                    CollectRejection.TARGET_AMBIGUOUS else CollectRejection.TARGET_NOT_FOUND)
                        }
                        el = chosen.element
                        direction = if (el.horizontal) PhoneAction.Direction.RIGHT else PhoneAction.Direction.DOWN
                        follower = ScreenFormat.ListFollower(chosen.indexed, indexed, complete)
                        initialTarget = chosen
                        chosen.indexed
                    } else follower.follow(indexed, complete)
                    if (list == null) {
                        stop = if (cap.truncated || cap.partial) {
                            // l10n:keep agent screen result
                            "页面只读了一部分，无法确认列表是否到底"
                        } else {
                            // l10n:keep agent screen result
                            "无法确认仍是原列表（界面变了）"
                        }
                        break
                    }
                    val source = cap.windows.firstOrNull { it.id == list.windowId }?.packageName
                    if (!canRead(source)) {
                        sourceDenied = true
                        stop = "本页内容不允许读取" // l10n:keep agent screen result
                        break
                    }
                    source?.let(readPackages::add)
                    initialTarget?.let { chosen ->
                        // Literal collect may have selected a child first; record the actual container.
                        val actual = if (waitScope?.request?.dispatchSelector != null)
                            canonicalTarget(cap, chosen.indexed) else chosen
                        if (actual.resolved != null) waitScope?.request?.onDispatchTargetObserved?.invoke(
                            info(screenId, actual.element).copy(selectorRecordable = actual.recordable,
                                selectorResolved = actual.resolved, selectorResolvedRecordable = actual.resolvedRecordable,
                                selectorReadPackages = actual.readPackages))
                    }
                    val page = items.readPage(list.itemTexts, wanted, cap.truncated || cap.partial)
                    if (list.itemTexts.isNotEmpty()) read++
                    if (page.stopReason != null) { stop = page.stopReason; break }
                    if (list.itemTexts.isEmpty()) {
                        // l10n:keep agent screen result
                        stop = "列表没有可读条目，无法确认是否到底"
                        break
                    }
                    // l10n:keep agent screen result
                    if (page.found) { stop = "找到了「$wanted」"; break }
                    // l10n:keep agent screen result
                    if (items.chars > COLLECT_CHARS) { stop = "内容太多，先停在这里"; break }
                    // l10n:keep agent screen result
                    if (read > 1 && page.added == 0) { if (++misses >= 2) { stop = "没有读到更多条目，可能已经到底"; break } } else misses = 0
                    // l10n:keep agent screen result
                    if (read >= pages) { stop = "达到页数上限（$pages 页）"; break }
                    // l10n:keep agent screen result
                    if (cancelled(gen)) { stop = "已停止"; break }
                    // l10n:keep agent screen result
                    if (!allowed()) { stop = "本任务已暂停或停止"; break }
                    if (!canRead(source)) {
                        sourceDenied = true
                        stop = "本页内容不允许读取" // l10n:keep agent screen result
                        break
                    }
                    // l10n:keep agent screen result
                    if (SystemClock.uptimeMillis() > deadline) { stop = "超时"; break }
                    // l10n:keep agent screen result
                    val node = cap.native(list.ref) ?: run { stop = "列表不见了（界面变了）"; null } ?: break
                    // Without a node action, scrolling can use a gesture across another known window.
                    val scrollSources = cap.windows.mapNotNull { it.packageName }.toSet()
                    // Reading DSH's own screens may be allowed; paging them is a gesture on DSH and never is.
                    if (cap.ownAppInFront || ownPackage in scrollSources || source == SafetyRules.OWN_PACKAGE ||
                        SafetyRules.isOwnCollectPackage(node.packageName?.toString(), ownPackage)) {
                        stop = SafetyRules.OWN_APP_NO_PAGING
                        break
                    }
                    val overlapsOwnRow = ProtectedPages.ownNotificationIn(cap.windows, ownPackage, list.bounds)
                    if (overlapsOwnRow && (!actuator.hasNativeScroll(el.scroll, el.horizontal, direction) ||
                            !nativeNotificationListAllowsScroll(cap, node, list.bounds))) {
                        stop = OWN_NOTIFICATION
                        break
                    }
                    if (!scrollSourcesAllowed(scrollSources)) {
                        sourceDenied = true
                        stop = "当前页面来源不允许滚动" // l10n:keep agent screen result
                        break
                    }
                    val before = clock.count
                    val out = actuator.scroll(node, el.scroll, el.horizontal, list.bounds, cap.screen, direction, dispatchDeadline) { native ->
                        if (!notificationScrollAllowed(list.bounds, native, overlapsOwnRow) || cancelled(gen) || !allowed()) false
                        else if (!canRead(source) || !scrollSourcesAllowed(scrollSources)) {
                            sourceDenied = true
                            false
                        } else true
                    }
                    // l10n:keep agent screen result
                    if (!out.accepted) {
                        if (dispatchDeadline.blocked) {
                            callScope?.recordStop(WAIT_DEADLINE_STOP)
                            stop = ACTION_DEADLINE
                        } else stop = "系统没有接受滚动，无法确认是否到底" // l10n:keep
                        break
                    }
                    val wait = CollectionWaitPolicy(misses > 0)
                    pending = try {
                        waitCapture(before, observation(cap), gen, wait.firstMs, wait.quietMs,
                            timeoutMs = wait.timeoutMs, allowEarlyStable = wait.allowEarlyStable, runtimeCondition = false)
                    } catch (e: InterruptedException) {
                        if (!deadlineWaitStopped(gen)) throw e
                        stop = WAIT_DEADLINE_STOP.message!!
                        break
                    }
                } finally { cap.recycle() }
            } } finally { pending?.recycle() }
            return CollectResult(items.list(), read, stop,
                if (!sourceDenied && !deadlineWaitStopped(gen) && !cancelled(gen) && allowed()) {
                    if (runtimeWaits.current()?.request?.condition != null) awaitRuntime(runtimeWaits.current()!!.request).frame?.snapshot
                    else observeQuiet()
                } else null, readPackages.toSet(), deadlineReached = dispatchDeadline.blocked)
        }
    }

    // ---- actions ----------------------------------------------------------------------------------

    private class Resolved(val snap: Snapshot, val el: ScreenElement, val cap: Capture, val node: AccessibilityNodeInfo, val found: IndexedElement)
    private class SelectedTarget(val element: ScreenElement, val indexed: IndexedElement, val recordable: Boolean? = null,
                                 val resolved: PlanSelector.Literal? = null, val resolvedRecordable: Boolean? = null,
                                 val readPackages: Set<String> = emptySet())

    /** A public selector from this same capture is metadata, not another native target match. */
    private fun canonicalTarget(cap: Capture, selected: IndexedElement): SelectedTarget {
        val native = SelectedTarget(selected.element, selected)
        if (!cap.targetComplete || !runtimeComplete(cap)) return native
        val frame = runtimeCapture(cap, observation(cap))
        val current = frame.formatted
        if (!frame.complete || !frame.targetComplete || current.hidden != 0) return native
        val emitted = current.elements.singleOrNull { it.ref == selected.ref && it.windowId == selected.windowId }
            ?: return native
        val bound = PhoneSelector.resolve(PlanSelector.Id(frame.snapshot.id, emitted.id), current, frame.snapshot.id)
            as? SelectorResolution.Found ?: return native
        if (bound.element.id != emitted.id) return native
        return SelectedTarget(selected.element, selected, bound.recordable, bound.resolved, bound.recordable,
            frame.snapshot.readPackages + listOfNotNull(frame.snapshot.packageName))
    }

    /** Literal actions use the real selector grammar on this capture; numbered actions retain identity. */
    private fun selectTarget(cap: Capture, previous: ScreenElement, scrollToList: Boolean = false,
                             indexed: List<IndexedElement> = ScreenFormat.index(cap.windows)): DispatchTargetMatch.Result<SelectedTarget> {
        val literal = runtimeWaits.current()?.request?.dispatchSelector
        if (literal != null) {
            val frame = runtimeCapture(cap, observation(cap))
            val current = frame.formatted
            val complete = frame.complete && frame.targetComplete && current.hidden == 0
            return when (val found = PhoneSelector.resolve(literal, current, complete = complete)) {
                SelectorResolution.NotFound -> DispatchTargetMatch.Result.Missing
                is SelectorResolution.Ambiguous -> DispatchTargetMatch.Result.Ambiguous(found.candidates.size,
                    found.candidates, incomplete = !complete)
                is SelectorResolution.Found -> {
                    val selected = if (scrollToList && found.element.kind != ElementKind.LIST)
                        found.element.listId?.let(current::element) ?: found.element else found.element
                    val hit = indexed.singleOrNull { it.ref == selected.ref && it.windowId == selected.windowId }
                    if (hit == null) DispatchTargetMatch.Result.Missing
                    else {
                        val bound = PhoneSelector.resolve(PlanSelector.Id(frame.snapshot.id, found.element.id),
                            current, frame.snapshot.id) as SelectorResolution.Found
                        DispatchTargetMatch.Result.Found(SelectedTarget(selected, hit, found.recordable,
                            bound.resolved, bound.recordable, frame.snapshot.readPackages + listOfNotNull(frame.snapshot.packageName)))
                    }
                }
            }
        }
        return when (val matched = DispatchTargetMatch.resolve(previous.dispatchIdentity, previous.bounds, indexed,
            previousMatchCount = previous.dispatchIdentityCount,
            previousComplete = previous.dispatchCaptureComplete, currentComplete = cap.targetComplete && runtimeComplete(cap),
            identity = { it.element.dispatchIdentity }, bounds = { it.bounds }, exact = { it.fingerprint == previous.fingerprint })) {
            is DispatchTargetMatch.Result.Found -> DispatchTargetMatch.Result.Found(canonicalTarget(cap, matched.target))
            is DispatchTargetMatch.Result.Ambiguous -> matched
            is DispatchTargetMatch.Result.Replaced -> DispatchTargetMatch.Result.Replaced(matched.label)
            DispatchTargetMatch.Result.Missing -> {
                if (previous.dispatchIdentity != null && previous.dispatchIdentityCount > 0)
                    runtimeWaits.current()?.request?.onNativeTargetMissing?.invoke()
                DispatchTargetMatch.Result.Missing
            }
        }
    }

    /** A recent native element, re-verified against a fresh capture; or the refusal. */
    private fun resolve(screenId: String, elementId: Int, typedNavigation: Boolean = false, scrollToList: Boolean = false): Any {
        val snap = numberedSnapshot(screenId)
        if (snap == null) {
            val previous = latest
            val now = observeQuiet()
            // l10n:keep agent screen result
            val msg = if (previous == null) "还没有读过屏幕，先用 screen 看一下。"
            // l10n:keep agent screen result
            else "屏幕编号 $screenId 过期了（最新 ${now?.id ?: previous.id}），没有执行。按新屏幕的编号来。"
            return ActionResult(false, msg, now)
        }
        val el = snap.screen.element(elementId)
            // l10n:keep agent screen result
            ?: return ActionResult(false, "屏幕 $screenId 里没有编号 $elementId（共 ${snap.screen.elements.size} 项）。")
        while (true) {
            if (Thread.currentThread().isInterrupted) throw InterruptedException()
            val request = runtimeWaits.current()?.request
            if (request?.remainingMs()?.let { it <= 0 } == true)
                return ActionResult(false, ACTION_DEADLINE, deadlineReached = true)
            val cap = capture(typed = typedNavigation && el.packageName == MarkorNavigation.PACKAGE)
            val matched = selectTarget(cap, el, scrollToList)
            val chosen = (matched as? DispatchTargetMatch.Result.Found)?.target
            val hit = chosen?.indexed
            val node = hit?.let { cap.native(it.ref) }
            val localChanged = request?.localDismissAction == true &&
                LocalDismissCandidates.find(runtimeCapture(cap, observation(cap)))?.fingerprint != el.fingerprint
            if (hit == null || node == null || localChanged) {
                val now = try { publish(cap, false).let { toSnapshot(it) } } finally { cap.recycle() }
                val failure = matched.takeUnless { it is DispatchTargetMatch.Result.Found } ?: DispatchTargetMatch.Result.Missing
                return ActionResult(false, DispatchTargetMatch.refusal(failure, el.label.ifEmpty { el.role }), now, targetMatchRefused = true,
                    targetMatchAmbiguous = failure is DispatchTargetMatch.Result.Ambiguous,
                    targetMatchCandidates = (failure as? DispatchTargetMatch.Result.Ambiguous)?.candidates.orEmpty())
            }
            val actual = info(screenId, chosen.element).copy(
                isSearchField = chosen.element.editable && isSearchInput(node, chosen.element.packageName),
                selectorRecordable = chosen.recordable,
                selectorResolved = chosen.resolved, selectorResolvedRecordable = chosen.resolvedRecordable,
                selectorReadPackages = chosen.readPackages)
            val admission = try { request?.onDispatchTarget?.invoke(actual) }
                catch (error: Throwable) { cap.recycle(); throw error }
            when (admission) {
                DispatchTargetAdmission.RECHECK -> { cap.recycle(); continue }
                DispatchTargetAdmission.REFUSE -> {
                    val now = try { toSnapshot(publish(cap, false)) } finally { cap.recycle() }
                    return ActionResult(false, "当前目标未获得执行授权，没有执行。", now) // l10n:keep
                }
                else -> {
                    try { request?.onDispatchTargetObserved?.invoke(actual) }
                    catch (error: Throwable) { cap.recycle(); throw error }
                    return Resolved(snap, chosen.element, cap, node, hit)
                }
            }
        }
    }

    private fun ownNotification(cap: Capture, bounds: Box): Boolean =
        ProtectedPages.ownNotificationAt(cap.windows, ownPackage, bounds.centerX, bounds.centerY)

    private fun refuseWrite(r: Resolved, nativeSecret: Boolean = false): ActionResult? {
        if (ownNotification(r.cap, r.found.bounds)) return ActionResult(false, OWN_NOTIFICATION)
        refuseRuntimeSensitive(r.cap)?.let { return it }
        val lifted = lifted
        return when {
            // l10n:keep agent screen result
            (r.el.packageName == ownPackage || r.cap.ownAppInFront) && !lifted.ownApp -> ActionResult(false, "这是 DSH 自己的界面，不操作。")
            // l10n:keep agent screen result
            isProtectedPage(service, r.cap.packageName, r.cap.windows.mapNotNull { it.title } +
                ProtectedPages.titleTexts(r.cap.windows.firstOrNull()?.root, r.cap.screen.height)) && !lifted.systemPages -> ActionResult(false, "此页限制点击和输入。可继续读屏，列表可尝试 scroll。需点击或输入时用 handoff 交给用户。")
            // l10n:keep agent screen result
            (r.el.password || r.el.secret || nativeSecret) && !lifted.secretFields -> ActionResult(false, "这是密码 / 验证码一类的输入框，DSH 不替用户点或填。请用 handoff 让用户自己来。")
            else -> null
        }
    }

    private fun tap(a: PhoneAction.Tap, gen: Long, allowed: () -> Boolean,
                    actionSourcesAllowed: (Set<String>) -> Boolean, deadline: ActionDeadline): ActionResult {
        val res = resolve(a.screenId, a.elementId, typedNavigation = !a.long)
        val r = res as? Resolved ?: return (res as ActionResult).beforeWrite()
        try {
            refuseWrite(r, nativeSecret = r.node.isPassword || r.node.isEditable && isSecretField(r.node))?.let { return it.beforeWrite() }
            if (r.el.kind == ElementKind.LIST && !(if (a.long) r.node.isLongClickable else r.node.isClickable)) {
                // l10n:keep agent screen result
                return ActionResult(false, "[${a.elementId}] 是列表本身，不能点。看更多用 scroll，整理全部条目用 collect。").beforeWrite()
            }
            val sources = r.cap.windows.mapNotNull { it.packageName }.toSet()
            refuseHalted { allowed() && actionSourcesAllowed(sources) }?.let { return it.beforeWrite() }
            var navigation = if (!a.long) MarkorNavigation.before(service, r.cap, r.found.ref)
                ?.takeIf { typedCurrent(r.cap) } else null
            val dispatchObservation = beforeRuntimeDispatch(r.cap, observeDispatch = true)
            var admittedTap: ScreenObservation? = null
            val before = clock.count
            var refusalScreen: ScreenSnapshot? = null
            val localDismiss = runtimeWaits.current()?.request?.localDismissAction == true
            val admission = MainTapAdmission(
                localDismiss = localDismiss,
                target = r.el, nativeTarget = r.node, originalSources = sources,
                withCapture = { accept ->
                    val fresh = capture()
                    try {
                        val current = observation(fresh)
                        val frame = runtimeCapture(fresh, current)
                        val target = LocalDismissCandidates.find(frame)
                        val owned = target != null && (ownNotification(fresh, target.bounds) ||
                            ownNotification(fresh, r.el.bounds.intersect(r.cap.screen)))
                        val permitted = !owned && accept(frame, target?.let { fresh.native(it.ref) })
                        if (permitted) admittedTap = current else refusalScreen = toSnapshot(publish(fresh, false))
                        permitted
                    } finally { fresh.recycle() }
                },
                allowed = { currentSources -> !cancelled(gen) && allowed() && actionSourcesAllowed(currentSources) },
            )
            val out = actuator.click(r.node, r.el.bounds, r.cap.screen, a.long, deadline) { native ->
                val admitted = admission.permits(native)
                if (admitted && admittedTap == null) admittedTap = dispatchObservation
                if (!typedCurrent(r.cap)) navigation = null
                if (!admitted || localDismiss || native != null && native.packageName?.toString() != ProtectedPages.SYSTEM_UI &&
                    r.el.packageName != ProtectedPages.SYSTEM_UI) admitted
                else {
                    val fresh = capture()
                    try {
                        val bounds = if (native == null) r.el.bounds.intersect(r.cap.screen)
                            else {
                                val hit = locate(fresh, r.el) ?: return@click false
                                if (fresh.native(hit.ref) != r.node) return@click false
                                hit.bounds
                            }
                        !ownNotification(fresh, bounds) && !cancelled(gen) && allowed() &&
                            actionSourcesAllowed(fresh.windows.mapNotNull { it.packageName }.toSet())
                    } finally { fresh.recycle() }
                }
            }
            if (!out.accepted && !out.attempted && !deadline.blocked)
                return undispatchedMainTap(a.long, refusalScreen)
            val what = short(r.el.label.ifEmpty { r.el.role })
            // l10n:keep agent screen result
            if (!out.accepted) return after(before, r.snap, gen,
                "系统未确认这次${if (a.long) "长按" else "点击"}「$what」完成，可能已有部分效果；请先核对新屏幕，不要直接重试。", ok = false,
                beforeDispatch = dispatchObservation, dispatchDeadline = deadline,
                numberedTap = true, admittedTap = admittedTap)
            // l10n:keep agent screen result
            return after(before, r.snap, gen, "已提交${if (a.long) "长按" else "点击"}「$what」。",
                navigation = navigation.takeIf { out.via == Actuator.Via.NODE },
                beforeDispatch = dispatchObservation, dispatchDeadline = deadline,
                numberedTap = true, admittedTap = admittedTap)
        } finally { r.cap.recycle() }
    }

    private fun type(a: PhoneAction.Type, gen: Long, allowed: () -> Boolean, deadline: ActionDeadline): ActionResult {
        val res = resolve(a.screenId, a.elementId)
        val r = res as? Resolved ?: return (res as ActionResult).beforeWrite()
        return try { typeResolved(a, r, gen, allowed, deadline) } finally { r.cap.recycle() }
    }

    /** Reacquire the original native node. A matching label/id alone cannot move the submission. */
    private fun submitTarget(snap: Snapshot, original: ScreenElement, witness: AccessibilityNodeInfo,
                             sameFingerprint: Boolean): Resolved? {
        val cap = capture()
        var kept = false
        try {
            if (unavailable(cap) || cap.packageName != original.packageName ||
                cap.windows.firstOrNull()?.id != original.windowId) return null
            val hit = ScreenFormat.index(cap.windows).singleOrNull { indexed ->
                indexed.kind == ElementKind.INPUT && indexed.windowId == original.windowId &&
                    cap.native(indexed.ref) == witness
            } ?: return null
            if (ownNotification(cap, hit.bounds)) return null
            val node = cap.native(hit.ref) ?: return null
            if (!node.refresh() || !node.isEditable || !node.isEnabled || !node.isVisibleToUser ||
                node.windowId != original.windowId || node.packageName?.toString() != original.packageName ||
                node.viewIdResourceName != original.viewId) return null
            val current = ScreenFormat.format(ScreenInput(snap.id, snap.appLabel, cap.packageName,
                cap.screen.width, cap.screen.height, cap.keyboardShown, cap.windows)).elements
                .singleOrNull { it.ref == hit.ref } ?: return null
            if (sameFingerprint && current.fingerprint != original.fingerprint) return null
            val titles = cap.windows.mapNotNull { it.title } +
                ProtectedPages.titleTexts(cap.windows.firstOrNull()?.root, cap.screen.height)
            if (isProtectedPage(service, cap.packageName, titles) && !lifted.systemPages) return null
            kept = true
            return Resolved(snap, current, cap, node, hit)
        } finally { if (!kept) cap.recycle() }
    }

    private fun clearScrollWindowCache(): Boolean =
        Build.VERSION.SDK_INT in 34..37 && runCatching { service.clearCache() }.getOrDefault(false)

    private fun nativeNotificationListAllowsScroll(cap: Capture, native: AccessibilityNodeInfo?, area: Box): Boolean {
        if (native == null || cap.partial || cap.truncated) return false
        val covered = !cap.targetComplete
        if (covered && !ProtectedPages.completeFullScreenShade(cap.windows, native.windowId, cap.screen)) return false
        val ref = cap.natives.indexOf(native)
        if (ref < 0 || cap.natives.lastIndexOf(native) != ref) return false
        if (!ProtectedPages.nativeNotificationListAllowsScroll(cap.windows, ownPackage, ref, area)) return false
        // A small heads-up can be absent from the content tree. Only a window in front of this list can cover it.
        if (!clearScrollWindowCache()) return false
        return try {
            val windows = service.windows
            val receiver = windows.singleOrNull { it.id == native.windowId && it.type == AccessibilityWindowInfo.TYPE_SYSTEM }
                ?: return false
            val bounds = Rect()
            if (covered) {
                receiver.getBoundsInScreen(bounds)
                if (!bounds.contains(cap.screen.left, cap.screen.top, cap.screen.right, cap.screen.bottom)) return false
            }
            val areaOnScreen = Rect()
            cap.natives[ref].getBoundsInScreen(areaOnScreen)
            if (areaOnScreen.isEmpty) return false
            windows.none { window ->
                window.id != receiver.id && (covered || window.type == AccessibilityWindowInfo.TYPE_SYSTEM) &&
                    window.layer >= receiver.layer &&
                    run {
                        window.getBoundsInScreen(bounds)
                        Rect.intersects(bounds, areaOnScreen) && cap.windows.none { it.id == window.id && it.packageName != null && it.root != null }
                    }
            }
        } catch (_: Throwable) { false }
    }

    private fun notificationScrollAllowed(area: Box, native: AccessibilityNodeInfo? = null,
                                          verifyList: Boolean = false): Boolean {
        // A shade or heads-up can appear after the capture. Where the window cache can be cleared,
        // check the fresh window list (cheap) and read the tree only when a system window covers
        // the scroll area; elsewhere the cached list may be stale, so always read the tree.
        val target = Rect(area.left, area.top, area.right, area.bottom)
        val liveWindows = clearScrollWindowCache()
        val systemOver = try {
            val bounds = Rect()
            service.windows.any { window ->
                window.type == AccessibilityWindowInfo.TYPE_SYSTEM &&
                    run { window.getBoundsInScreen(bounds); Rect.intersects(bounds, target) }
            }
        } catch (_: Throwable) { true }
        if (liveWindows && !systemOver) return !verifyList
        var treeCacheCleared = false
        val fresh = capture(onCacheStatus = { treeCacheCleared = it })
        try {
            if (verifyList || ProtectedPages.ownNotificationIn(fresh.windows, ownPackage, area)) {
                return liveWindows && treeCacheCleared && nativeNotificationListAllowsScroll(fresh, native, area)
            }
            // Notifications live in System UI. An incomplete read there may have missed one, also
            // when its root could not be read at all; an app's own truncated tree cannot hide one.
            return fresh.targetComplete ||
                !systemOver && fresh.windows.none { it.packageName == ProtectedPages.SYSTEM_UI } ||
                liveWindows && treeCacheCleared && nativeNotificationListAllowsScroll(fresh, native, area)
        } finally { fresh.recycle() }
    }

    private fun notificationTargetCurrent(r: Resolved): Boolean {
        if (r.el.packageName != ProtectedPages.SYSTEM_UI && r.node.packageName?.toString() != ProtectedPages.SYSTEM_UI) return true
        val fresh = capture()
        try {
            val hit = locate(fresh, r.el) ?: return false
            return fresh.native(hit.ref) == r.node && !ownNotification(fresh, hit.bounds)
        } finally { fresh.recycle() }
    }

    private fun submitFocusMatches(r: Resolved): Boolean {
        if (!r.node.isFocused || !r.node.isEditable || !r.node.isEnabled || !r.node.isVisibleToUser) return false
        val root = r.cap.windows.firstOrNull()?.root?.let { r.cap.native(it.ref) } ?: return false
        val focus = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        return try { focus == r.node && focus.windowId == r.el.windowId } finally { releaseFocusNode(focus) }
    }

    @Suppress("DEPRECATION")
    private fun pendingSearchSubmit(a: PhoneAction.Type, r: Resolved, gen: Long,
                                    deadline: ActionDeadline, allowed: () -> Boolean, inputApplied: Boolean): ActionResult {
        val publicationId = latest?.id ?: return ActionResult(false,
            (if (inputApplied) "文字已输入，尚未提交。" else "尚未输入或提交。") + SUBMIT_CHANGED) // l10n:keep agent input receipt
        val pending = MainSearchSubmit(a.copy(requiresSearchSubmit = null), r.snap, r.el,
            AccessibilityNodeInfo.obtain(r.node), r.node.inputType, gen,
            (actionDeadline - SystemClock.uptimeMillis()).coerceAtLeast(0L), deadline, publicationId, allowed, inputApplied)
        return ActionResult(false,
            if (inputApplied) "文字已输入，搜索焦点已变化，等待确认原输入框的提交。" // l10n:keep agent input receipt
            else "搜索输入状态已变化，等待确认原输入框的输入和提交。", // l10n:keep agent input receipt
            pendingSearchSubmit = pending)
    }

    private inner class MainSearchSubmit(
        private val action: PhoneAction.Type,
        private val snapshot: Snapshot,
        private val element: ScreenElement,
        private val witness: AccessibilityNodeInfo,
        private val inputType: Int,
        private val generation: Long,
        private val remainingBudget: Long,
        private val deadline: ActionDeadline,
        private val publicationId: String,
        private val originalAllowed: () -> Boolean,
        override val inputApplied: Boolean,
    ) : PendingSearchSubmit {
        private var closed = false
        private var used = false
        override val target = info(snapshot.id, element).copy(elementId = action.elementId, isSearchField = false)
        private fun refused(reason: String, deadlineReached: Boolean = false) = ActionResult(false,
            (if (inputApplied) "文字已输入，尚未提交。" else "尚未输入或提交。") + reason, // l10n:keep agent input receipt
            deadlineReached = deadlineReached)
        override fun close() = synchronized(this) {
            if (!closed) { closed = true; releaseFocusNode(witness) }
        }
        override fun perform(allowed: () -> Boolean): ActionResult = synchronized(this) {
            if (closed || used) return refused(SUBMIT_CHANGED)
            used = true
            synchronized(lock) {
                val activeAllowed = { originalAllowed() && allowed() }
                if (!activeAllowed() || cancelled(generation) || latest?.id != publicationId || !availability().ok)
                    return refused(SUBMIT_CHANGED)
                // Core's userWait pauses the active budget; the original absolute deadline still applies.
                actionDeadline = SystemClock.uptimeMillis() + remainingBudget
                if (remainingBudget <= 0L || !deadline.permits())
                    return refused(ACTION_DEADLINE, deadlineReached = true).beforeWrite(!inputApplied)
                val fresh = submitTarget(snapshot, element, witness, sameFingerprint = true)
                    ?: return refused(SUBMIT_CHANGED)
                try {
                    if (fresh.node.inputType != inputType) return refused(SUBMIT_CHANGED)
                    typeResolved(action, fresh, generation, activeAllowed, deadline, inputApplied)
                } finally { fresh.cap.recycle() }
            }
        }
    }

    private fun typeResolved(a: PhoneAction.Type, r: Resolved, gen: Long, allowed: () -> Boolean,
                             deadline: ActionDeadline, inputApplied: Boolean = false): ActionResult {
        refuseWrite(r, isSecretField(r.node))?.let { return it.beforeWrite(!inputApplied) }
        if (r.el.kind != ElementKind.INPUT || !r.node.isEditable) {
            // l10n:keep agent screen result
            return ActionResult(false, "[${a.elementId}]「${short(r.el.label)}」不是输入框：先点它，等输入框出现再输入。").beforeWrite(!inputApplied)
        }
        // l10n:keep agent screen result
        if (r.node.isPassword && !lifted.secretFields) return ActionResult(false, "这是密码框，DSH 不代填。请用 handoff 让用户自己输入。").beforeWrite(!inputApplied)
        // l10n:keep agent screen result
        if (a.text.length > 2_000) return ActionResult(false, "一次最多输入 2000 字。").beforeWrite(!inputApplied)
        val preparedFocus = PreparedInputFocus(a.requiresPreparedFocus)
        fun focusCurrent() = preparedFocus.permits { r.node.refresh() && r.node.isFocused }
        fun focusChanged() = ActionResult(false,
            (if (inputApplied) "文字已输入，" else "") + "焦点已变，没有继续输入或提交；请核对新屏幕。") // l10n:keep
        if (!focusCurrent()) return focusChanged().beforeWrite(!inputApplied)
        if (a.submit && a.requiresSearchSubmit?.invoke() == true && !isSearchInput(r.node, r.el.packageName))
            return pendingSearchSubmit(a, r, gen, deadline, allowed, inputApplied = false)
        refuseHalted(allowed)?.let { return it.beforeWrite(!inputApplied) }
        val inputType = r.node.inputType
        val dispatchObservation = beforeRuntimeDispatch(r.cap, observeDispatch = !a.submit && r.node.isFocused)
        val before = clock.count
        if (inputApplied) {
            // Retain the existing formatting/event-text rules without replacing this input a second time.
            if ((r.node.isShowingHintTextCompat() && a.text.isNotEmpty()) ||
                readBackMatch(readBackText(r.node), a.text, ignoreSpaces = false) == ReadBackMatch.DIFFERENT)
                return ActionResult(false, SUBMIT_CHANGED)
            if (!submitFocusMatches(r)) {
                if (a.requiresPreparedFocus) return focusChanged()
                if (!notificationTargetCurrent(r) || cancelled(gen) || !allowed() || !deadline.permits() ||
                    !r.node.performAction(AccessibilityNodeInfo.ACTION_FOCUS))
                    return ActionResult(false, SUBMIT_CHANGED)
            }
        } else if (!actuator.setText(r.node, a.text, deadline) { notificationTargetCurrent(r) && !cancelled(gen) && allowed() && focusCurrent() }) {
            if (preparedFocus.changed) return focusChanged()
            // l10n:keep agent screen result
            return after(before, r.snap, gen,
                "输入未获系统确认，输入、焦点或点击可能已产生部分效果；请先核对新屏幕，不要重复输入。", ok = false, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
        }
        // Preserve word and line boundaries when submitting, while tolerating display spacing.
        val got = readBack(r.node, a.text, gen, ignoreSpaces = !a.submit)
        val name = short(r.el.label.ifEmpty { "输入框" }) // l10n:keep agent screen result
        val match = readBackMatch(got, a.text, ignoreSpaces = !a.submit)
        if (match == ReadBackMatch.DIFFERENT || match == ReadBackMatch.UNKNOWN) {
            return after(before, r.snap, gen, readBackMismatch(got, info(r.snap.id, r.el),
                currentSecret = got != null && isSecretField(r.node)), ok = false, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
        }
        var message = typedNote(name, match)
        if (a.submit) {
            if (!allowed() || cancelled(gen)) return ActionResult(false, "$message 但本任务已暂停或停止，没有提交。") // l10n:keep agent result
            val fresh = submitTarget(r.snap, r.el, r.node, sameFingerprint = false)
                ?: return ActionResult(false, "$message $SUBMIT_CHANGED")
            try {
                refuseWrite(fresh, isSecretField(fresh.node))?.let { return it.copy(message = "$message ${it.message}") }
                val currentText = readBackText(fresh.node)
                if ((fresh.node.isShowingHintTextCompat() && a.text.isNotEmpty()) ||
                    readBackMatch(currentText, a.text, ignoreSpaces = false) == ReadBackMatch.DIFFERENT)
                    return after(before, r.snap, gen,
                        readBackMismatch(currentText, info(r.snap.id, fresh.el), currentSecret = isSecretField(fresh.node)),
                        ok = false, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
                val sameInput = fresh.el.fingerprint == r.el.fingerprint && fresh.node.inputType == inputType &&
                    submitFocusMatches(fresh)
                val sameSearch = sameInput && inputType != android.text.InputType.TYPE_NULL &&
                    focusNodeMatches(fresh.cap, fresh.el, fresh.node) && !isSecretField(fresh.node) &&
                    isSearchInput(fresh.node, fresh.el.packageName)
                if (a.requiresSearchSubmit?.invoke() == true && !sameSearch)
                    return pendingSearchSubmit(a, fresh, gen, deadline, allowed, inputApplied = true)
                val id = if (Build.VERSION.SDK_INT >= 30) AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id else -1
                val submitted = sameInput && id >= 0 && fresh.node.actionList.any { it.id == id } &&
                    notificationTargetCurrent(fresh) && !cancelled(gen) && allowed() && deadline.permits() && fresh.node.performAction(id)
                if (submitted) message += "已提交键盘上的发送 / 搜索操作。" // l10n:keep agent screen result
                else return after(before, r.snap, gen,
                    "$message 但键盘提交未获系统确认；不要重复输入或提交，请先核对新屏幕。", // l10n:keep agent screen result
                    ok = false, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
            } finally { fresh.cap.recycle() }
        }
        return after(before, r.snap, gen, message, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
    }

    private fun scroll(a: PhoneAction.Scroll, gen: Long, allowed: () -> Boolean,
                       actionSourcesAllowed: (Set<String>) -> Boolean, deadline: ActionDeadline): ActionResult {
        val snap = numberedSnapshot(a.screenId)?.takeIf { a.elementId != null || latest?.id == a.screenId }
        val dirWord = when (a.direction) {
            // l10n:keep agent screen result
            PhoneAction.Direction.DOWN -> "向下"; PhoneAction.Direction.UP -> "向上"
            // l10n:keep agent screen result
            PhoneAction.Direction.LEFT -> "向左"; PhoneAction.Direction.RIGHT -> "向右"
        }
        // The element to scroll: the given one (or its list), else the biggest list on screen.
        var targetId: Int? = a.elementId
        if (targetId != null && snap != null && snap.id == a.screenId) {
            val el = snap.screen.element(targetId)
            if (el != null && el.kind != ElementKind.LIST) targetId = el.listId ?: targetId
        } else if (targetId == null && snap != null && snap.id == a.screenId) {
            targetId = snap.screen.elements.filter { it.kind == ElementKind.LIST }.maxByOrNull { it.bounds.area }?.id
        }
        if (targetId == null) {
            // l10n:keep agent screen result
            if (snap == null || latest?.id != a.screenId) return ActionResult(false, "屏幕编号 ${a.screenId} 已过期，请先看新屏幕再滚动。", observeQuiet())
            val cap = capture()
            try {
                refuseRuntimeSensitive(cap)?.let { return it }
                // l10n:keep agent screen result
                if (cap.ownAppInFront && !lifted.ownApp) return ActionResult(false, "这是 DSH 自己的界面，不操作。")
                // l10n:keep agent screen result
                if (unavailable(cap)) return ActionResult(false, "这一屏读不到内容（可能受敏感视图策略限制），不盲滑。请 handoff。", toSnapshot(publish(cap, false)))
                // l10n:keep agent screen result
                val current = observation(cap)
                if (!current.reusableCoordinates(snap.observation)) {
                    val reason = if (current.hasSecretFields || snap.observation.hasSecretFields)
                        "当前或上次观察含密码 / 验证码 / 支付框，不按坐标滑动。请 handoff 交给用户。" // l10n:keep agent safety result
                    else "无法确认当前界面仍与上一屏一致，没有滚动。请先看新屏幕。" // l10n:keep agent screen result
                    return ActionResult(false, reason, toSnapshot(publish(cap, false)))
                }
                val sources = cap.windows.mapNotNull { it.packageName }.toSet()
                refuseHalted { allowed() && actionSourcesAllowed(sources) }?.let { return it }
                val screen = cap.screen
                val area = Box(screen.left, screen.top + screen.height / 5, screen.right,
                    screen.bottom - screen.height / 6)
                if (ProtectedPages.ownNotificationIn(cap.windows, ownPackage, area)) return ActionResult(false, OWN_NOTIFICATION)
                beforeRuntimeDispatch(cap, current, observeDispatch = true)
                val before = clock.count
                val out = actuator.scroll(null, 0, a.direction == PhoneAction.Direction.LEFT || a.direction == PhoneAction.Direction.RIGHT,
                    area, screen, a.direction, deadline) {
                    notificationScrollAllowed(area) && !cancelled(gen) && allowed() && actionSourcesAllowed(sources)
                }
                // l10n:keep agent screen result
                if (!out.accepted) return after(before, snap, gen,
                    "系统未确认滑动完成，可能已有部分效果；请先核对新屏幕，不要直接重试。", scrolled = true, ok = false, beforeDispatch = current, dispatchDeadline = deadline)
                // l10n:keep agent screen result
                return after(before, snap, gen, "已提交${dirWord}滑动屏幕。", scrolled = true, beforeDispatch = current, dispatchDeadline = deadline)
            } finally { cap.recycle() }
        }
        val res = resolve(a.screenId, targetId, scrollToList = true)
        val r = res as? Resolved ?: return res as ActionResult
        try {
            refuseRuntimeSensitive(r.cap)?.let { return it }
            // l10n:keep agent screen result
            if ((r.el.packageName == ownPackage || r.cap.ownAppInFront) && !lifted.ownApp) return ActionResult(false, "这是 DSH 自己的界面，不操作。")
            val overlapsOwnRow = ProtectedPages.ownNotificationIn(r.cap.windows, ownPackage, r.el.bounds)
            if (overlapsOwnRow && (!actuator.hasNativeScroll(r.el.scroll, r.el.horizontal, a.direction) ||
                    !nativeNotificationListAllowsScroll(r.cap, r.node, r.el.bounds))) return ActionResult(false, OWN_NOTIFICATION)
            // Without a matching node action, scroll uses a screen gesture within these bounds.
            val sources = r.cap.windows.mapNotNull { it.packageName }.toSet()
            refuseHalted { allowed() && actionSourcesAllowed(sources) }?.let { return it }
            val dispatchObservation = beforeRuntimeDispatch(r.cap, observeDispatch = true)
            val before = clock.count
            val out = actuator.scroll(r.node, r.el.scroll, r.el.horizontal, r.el.bounds, r.cap.screen, a.direction, deadline) { native ->
                notificationScrollAllowed(r.el.bounds, native, overlapsOwnRow) && !cancelled(gen) && allowed() && actionSourcesAllowed(sources)
            }
            // l10n:keep agent screen result
            if (!out.accepted) return after(before, r.snap, gen,
                "系统未确认${dirWord}滚动完成，无法确认是否到底；可能已有部分效果，不要直接重试。", scrolled = true, ok = false, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
            // l10n:keep agent screen result
            val list = if (r.el.kind != ElementKind.LIST) "" else
                if (runtimeWaits.current()?.request?.dispatchSelector == null) "列表 [$targetId]" else "列表"
            // l10n:keep agent screen result
            return after(before, r.snap, gen, "已提交${dirWord}滚动$list。", scrolled = true, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
        } finally { r.cap.recycle() }
    }

    private fun key(a: PhoneAction.Key, gen: Long, allowed: () -> Boolean, deadline: ActionDeadline): ActionResult {
        beforeRuntimeDispatch()?.let { return it }
        val before = clock.count
        // l10n:keep agent screen result
        if (!actuator.global(a.key, deadline) { !cancelled(gen) && allowed() })
            return ActionResult(false, if (deadline.blocked) ACTION_DEADLINE else "系统没有执行这个按键。",
                deadlineReached = deadline.blocked)
        val what = when (a.key) {
            // l10n:keep agent screen result
            PhoneAction.GlobalKey.BACK -> "已提交返回键操作。"
            // l10n:keep agent screen result
            PhoneAction.GlobalKey.HOME -> "已提交回到桌面的按键操作。"
            // l10n:keep agent screen result
            PhoneAction.GlobalKey.RECENTS -> "已提交打开最近任务的按键操作。"
            // l10n:keep agent screen result
            PhoneAction.GlobalKey.NOTIFICATIONS -> "已提交打开通知栏的按键操作。"
        }
        return after(before, latest, gen, what, dispatchDeadline = deadline)
    }

    private fun tapXY(a: PhoneAction.TapXY, gen: Long, allowed: () -> Boolean,
                      actionSourcesAllowed: (Set<String>) -> Boolean, coordinateAdmission: ((() -> Boolean) -> Boolean)?, deadline: ActionDeadline): ActionResult {
        val snap = latest
        if (snap == null || snap.id != a.screenId) {
            val now = observeQuiet()
            // l10n:keep agent screen result
            return ActionResult(false, "屏幕编号 ${a.screenId} 已过期，坐标对不上了。请重新 screen 加 image 再点。", now)
        }
        // l10n:keep agent screen result
        if (snap.hidden) return ActionResult(false, "这一屏读不到内容（可能受敏感视图策略限制），不盲点。请 handoff。", observeQuiet())
        // l10n:keep agent screen result
        val image = snap.image?.takeIf { visual.imageAccepted(snap.id) && coordinateEpochCurrent(snap) }
            ?: return ActionResult(false, "屏幕 ${a.screenId} 没有已通过本次过滤的截图。坐标操作要先用 screen 加 image 拿一张实际保留的截图。")
        val geometry = image.geometry
        val originalPoint = geometry.toScreen(a.x, a.y)
        val originalTarget = if (a.gesture == PhoneAction.CoordinateGesture.TAP && snap.ocrOnlyEpoch == null &&
            a.originalMainScope != null && a.originalMainScope === visual.scope(snap.id))
            originalPoint?.let { snap.visualEvidence?.target(it.first, it.second) } else null
        // l10n:keep agent screen result
        if (!image.isFresh(SystemClock.uptimeMillis()) && originalTarget == null) return ActionResult(false, "截图已超过 ${image.ttlMs / 1_000} 秒，没有点击。请重新 screen 加 image 再点。", observeQuiet())
        val swipe = a.gesture == PhoneAction.CoordinateGesture.SWIPE
        val secretPath = image.secretBounds.any {
            it.intersectsSegment(a.x, a.y, if (swipe) a.x2 ?: a.x else a.x, if (swipe) a.y2 ?: a.y else a.y)
        }
        if (secretPath && !lifted.secretFields)
            return ActionResult(false, "截图手势经过已遮罩的密码 / 验证码区域，不代操作。请交给用户。") // l10n:keep agent safety result
        val point = originalPoint
            // l10n:keep agent screen result
            ?: return ActionResult(false, "坐标 (${a.x}, ${a.y}) 不在这张截图里（${geometry.width}×${geometry.height}）。")
        // l10n:keep agent screen result
        if (snap.ownApp && !lifted.ownApp) return ActionResult(false, "这是 DSH 自己的界面，不操作。")
        // l10n:keep agent screen result
        if (snap.protectedPage && !lifted.systemPages) return ActionResult(false, "此页限制坐标操作。可继续读屏，列表可尝试 scroll。需点击或输入时用 handoff 交给用户。")
        val end = if (a.gesture == PhoneAction.CoordinateGesture.SWIPE) {
            if (a.durationMs !in 100..2_000) return ActionResult(false, "滑动时长须为 100–2000 毫秒。") // l10n:keep
            geometry.toScreen(a.x2 ?: -1, a.y2 ?: -1)
                ?: return ActionResult(false, "滑动终点不在截图内。") // l10n:keep
        } else null
        val beforeImage: ImageObservation
        var dispatchObservation: ScreenObservation
        var nativeSecretPath: Boolean
        var coordinateRevision = clock.coordinateRevision
        var verificationShot: Shot? = null
        var renewalSources: Set<String>? = null
        var renewalEvents = clock.count
        // Events after this read trigger one fresh local check on main, outside the Tasks lock.
        var transitions = visual.transitions()
        val cap = capture()
        var sources = cap.windows.mapNotNull { it.packageName }.toSet()
        try {
            // l10n:keep agent screen result
            if (cap.hiddenWindowTitle != null) return ActionResult(false, "这一屏读不到内容（可能受敏感视图策略限制），不盲点。请 handoff。", toSnapshot(publish(cap, false)))
            if (ProtectedPages.ownNotificationAt(cap.windows, ownPackage, point.first, point.second,
                    end?.first ?: point.first, end?.second ?: point.second)) return ActionResult(false, OWN_NOTIFICATION)
            val current = observation(cap)
            nativeSecretPath = current.secretFieldsOnPath(snap.observation, point.first, point.second,
                end?.first ?: point.first, end?.second ?: point.second)
            if (!coordinatePageAllowed(cap) || !current.reusableCoordinates(snap.observation, point, end, lifted.secretFields)) {
                val reason = if (nativeSecretPath && !lifted.secretFields)
                    "坐标手势经过密码 / 验证码 / 支付框，或秘密框范围不明，不代操作。请 handoff 交给用户。" // l10n:keep agent safety result
                else "截图目标附近或当前应用已变化，没有点击。请重新看屏幕。" // l10n:keep agent screen result
                return ActionResult(false, reason, toSnapshot(publish(cap, false)))
            }
            val shot = captureVerificationShot(cap)
            verificationShot = shot
            val currentImage = shot?.observation
            if (cancelled(gen)) throw InterruptedException()
            // Only this existing verification image may continue the same ordinary native tap.
            // Preparing it never changes the old image's time, publication or source policy.
            if (originalTarget != null && a.originalMainScope === visual.currentScope() &&
                visualEvidence(cap)?.target(point.first, point.second) == originalTarget &&
                cap.imageTransitions == visual.transitions() && renewalEvents == clock.count &&
                shot?.viewport?.contains(point.first, point.second) == true)
                renewalSources = ImageReadSources.knownPackages(cap, shot, ownPackage)
            val now = SystemClock.uptimeMillis()
            // l10n:keep agent screen result
            if (currentImage == null || !currentImage.isFresh(now) || currentImage.capturedUptimeMs < image.capturedUptimeMs ||
                !image.isFresh(now) && renewalSources == null) {
                val refreshed = publish(cap, false)
                return ActionResult(false,
                    "截图已过期或无法重新截图，没有点击。请重新 screen 加 image 再点。",
                    toSnapshot(refreshed).copy(secure = refreshed.hidden || shot?.secure == true))
            }
            beforeImage = currentImage
            dispatchObservation = beforeRuntimeDispatch(cap, current, observeDispatch = true)
        } finally { cap.recycle() }
        if (cancelled(gen)) throw InterruptedException()
        // A dispatched gesture consumes the coordinates even if its callback or verification fails.
        if (!coordinateEpochCurrent(snap) || !visual.consume(snap.id)) return ActionResult(false, "本次截图已失效，没有执行。请用 screen(image:true) 重新查看主屏，收到新截图后核对目标。") // l10n:keep agent result
        snap.image = null
        val before = clock.count
        var dispatchScope = visual.currentScope()
        val waitScope = runtimeWaits.current()
        val admission = coordinateAdmission ?: { claim: () -> Boolean -> allowed() && claim() }
        fun renewedImageCurrent(now: Long) = renewalSources != null && beforeImage.isFresh(now) &&
            a.originalMainScope === visual.currentScope()
        val revalidate = {
            val now = SystemClock.uptimeMillis()
            if (abortGen != gen || !published() || !availability().ok ||
                !image.isFresh(now) && !renewedImageCurrent(now)) false
            else {
                val revision = clock.coordinateRevision
                var rechecked = false
                val recheck = {
                    rechecked = true
                    val left = actionDeadline - SystemClock.uptimeMillis()
                    if (left <= 0 || deadline.permits() == false) false
                    else {
                        val freshEvents = clock.count
                        val fresh = capture(minOf(CAPTURE_MS, left))
                        try {
                            // The worker's invocation scope is captured before posting; main has no thread-local scope.
                            waitScope?.recordNodes(fresh.visitedNodes.toLong())
                            val current = observation(fresh)
                            nativeSecretPath = current.secretFieldsOnPath(snap.observation, point.first, point.second,
                                end?.first ?: point.first, end?.second ?: point.second)
                            val currentSources = fresh.windows.mapNotNull { it.packageName }.toSet()
                            renewalSources?.let { packages ->
                                val currentPackages = verificationShot?.let { ImageReadSources.knownPackages(fresh, it, ownPackage) }
                                if (a.originalMainScope !== visual.currentScope() ||
                                    visualEvidence(fresh)?.target(point.first, point.second) != originalTarget ||
                                    currentPackages == null || !packages.containsAll(currentPackages) ||
                                    freshEvents != clock.count) renewalSources = null
                                else renewalEvents = freshEvents
                            }
                            if (ProtectedPages.ownNotificationAt(fresh.windows, ownPackage, point.first, point.second,
                                    end?.first ?: point.first, end?.second ?: point.second) || !coordinatePageAllowed(fresh) ||
                                !current.reusableCoordinates(snap.observation, point, end, lifted.secretFields) ||
                                !actionSourcesAllowed(currentSources)) false
                            else {
                                dispatchObservation = beforeRuntimeDispatch(fresh, current, observeDispatch = true,
                                    wait = waitScope?.request)
                                sources = currentSources
                                coordinateRevision = revision
                                clock.coordinateRevision == revision
                            }
                        } finally { fresh.recycle() }
                    }
                }
                val checked = visual.revalidateCoordinates(transitions, image.readableTree, recheck)
                    ?.takeIf { rechecked || ProtectedPages.SYSTEM_UI !in sources || recheck() }
                if (checked == null) false
                else if (!rechecked && revision != coordinateRevision && !recheck()) false
                else {
                    dispatchScope = visual.currentScope()
                    transitions = checked
                    clock.coordinateRevision == coordinateRevision
                }
            }
        }
        var gestureAttempted = false
        val start: (() -> Boolean) -> Boolean = { send ->
            actuator.coordinateStart({
                val now = SystemClock.uptimeMillis()
                val originalFresh = image.isFresh(now)
                published() && abortGen == gen && !overlay.editing && coordinateEpochCurrent(snap) &&
                    (originalFresh || renewedImageCurrent(now) && renewalEvents == clock.count) &&
                    clock.coordinateRevision == coordinateRevision &&
                    (!(secretPath || nativeSecretPath) || lifted.secretFields) &&
                    visual.isCurrent(dispatchScope, transitions) &&
                    actionSourcesAllowed(if (originalFresh) sources else sources + renewalSources.orEmpty())
            }, admission, deadline, revalidate) {
                gestureAttempted = true
                send()
            }
        }
        // l10n:keep agent screen result
        val accepted = when (a.gesture) {
            PhoneAction.CoordinateGesture.TAP -> actuator.tap(point.first, point.second, start = start)
            PhoneAction.CoordinateGesture.LONG -> actuator.tap(point.first, point.second, true, start)
            PhoneAction.CoordinateGesture.SWIPE -> actuator.swipe(point.first, point.second, end!!.first, end.second, a.durationMs, start)
        }
        if (!accepted) {
            val message = coordinateFailureMessage(gestureAttempted)
            if (!gestureAttempted) return ActionResult(false, message, deadlineReached = deadline.blocked)
            if (cancelled(gen)) return ActionResult(false, message)
            return after(before, snap, gen, message, previousImage = beforeImage, ok = false, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
        }
        // l10n:keep agent screen result
        val verb = when (a.gesture) { PhoneAction.CoordinateGesture.TAP -> "点击"; PhoneAction.CoordinateGesture.LONG -> "长按"; PhoneAction.CoordinateGesture.SWIPE -> "滑动" }
        return after(before, snap, gen, "已提交${verb}截图上的 (${a.x}, ${a.y})。", previousImage = beforeImage, beforeDispatch = dispatchObservation, dispatchDeadline = deadline)
    }

    /** Local comparison must not hide a newly protected page whose title lies outside the neighbourhood. */
    private fun coordinatePageAllowed(cap: Capture): Boolean {
        if (cap.hiddenWindowTitle != null) return false
        if (cap.ownAppInFront && !lifted.ownApp) return false
        val titles = cap.windows.mapNotNull { it.title } + ProtectedPages.titleTexts(cap.windows.firstOrNull()?.root, cap.screen.height)
        return lifted.systemPages || !isProtectedPage(service, cap.packageName, titles)
    }

    /** Waits for the UI to settle, reads the new screen (`+` marks) and says whether anything changed. */
    private fun after(before: Long, previous: Snapshot?, gen: Long, message: String, scrolled: Boolean = false, previousImage: ImageObservation? = actionBeforeImage, ok: Boolean = true,
                      navigation: MarkorNavigation.Before? = null, navigationPost: ((SkillReplayPost) -> Unit)? = null,
                      beforeDispatch: ScreenObservation? = null, dispatchDeadline: ActionDeadline? = null,
                      numberedTap: Boolean = false, admittedTap: ScreenObservation? = beforeDispatch): ActionResult {
        if (cancelled(gen)) throw InterruptedException()
        if (dispatchDeadline?.blocked == true) return ActionResult(ok, message, deadlineReached = true)
        val observations = ActionObservations(previous?.observation, beforeDispatch)
        val cap = try {
            waitCapture(before, observations.waitBaseline, gen, 1_500, 300,
                previousPoorTree = observations.previousPoorTree, typed = navigation != null,
                unfinishedMs = if (previousImage == null) 1_600 else 0)
        } catch (e: InterruptedException) {
            if (deadlineWaitStopped(gen)) return ActionResult(ok, message)
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "observation after an accepted action failed", e)
            // l10n:keep agent screen result
            return ActionResult(ok, "$message（没能读到新屏幕，无法追加验证；不要自动重试。）")
        }
        try {
            val snap = publish(cap, false)
            val old = observations.published
            val observation = snap.observation
            // A same-looking tree is not "nothing happened" when the app itself reported updates.
            val appReported = clock.contentChangedSince(observation.packageName, before)
            // Missing content still needs an explicit warning, even when app/window/IME changed.
            val effect = ScreenVerdict.effect(observations, observation, numberedTap, ok, scrolled, appReported, admittedTap)
            val canReuse = old != null && observation.comparableTo(old) && observation.sameContext(old) &&
                observation.keyboardShown == old.keyboardShown
            var ocrText = if (snap.screen.poorTree) "\n" + LocalOcrBoundary.message(shooter.localTextWithoutFrame()) else ""
            var nextImage: ImageObservation? = null
            var screenshotSecure = false
            val epoch = localOcr.enabledEpoch()
            val remaining = actionDeadline - SystemClock.uptimeMillis()
            val readLocal = snap.screen.poorTree && epoch != null && ocrAllowed(cap, snap, gen)
            if (snap.screen.poorTree && epoch != null && !readLocal) {
                ocrText = "\n" + LocalOcrBoundary.message(LocalOcrResult.Unavailable(LocalOcrResult.Reason.PRIVACY_UNVERIFIED))
            }
            val compareFrame = previousImage != null && !unavailable(cap) && !snap.ownApp &&
                !snap.protectedPage && old != null && observation.sameContext(old)
            try {
                if ((compareFrame || readLocal) && remaining > 300) {
                    val shot = shooter.shoot(cap.windows.singleOrNull(), cap.screen, emptyList(), emptyList(),
                        minOf(2_500, remaining - 300), image = false,
                        readLocalText = readLocal,
                        localTextPrivacyAllowed = readLocal,
                        localTextCancelled = { !ocrAllowed(cap, snap, gen) || localOcr.enabledEpoch() != epoch },
                        readableTree = observation.readableTree)
                    val completedTransitions = visual.transitions()
                    screenshotSecure = shot.secure
                    if (screenshotSecure) {
                        visual.observed(null, null)
                        ocrText = ""
                    }
                    if (compareFrame && !shot.secure && !cancelled(gen) && availability().ok) {
                        nextImage = shot.observation
                    }
                    val stillCurrent = !screenshotSecure && readLocal && verifyOcrContext(cap, snap, gen, actionDeadline)
                    if (stillCurrent && epoch != null && epoch == localOcr.enabledEpoch() &&
                        snap.screen.poorTree && shot.geometry != null && shot.viewport != null) {
                        var result = shot.visualText()!!
                        if (SystemClock.uptimeMillis() < actionDeadline && epoch == localOcr.enabledEpoch() &&
                            ocrAllowed(cap, snap, gen)) {
                            if (result.hasPoints && shot.observation != null &&
                                imageCandidate(snap, cap, shot, completedTransitions, actionDeadline) != null) {
                                snap.image = shot.observation
                                snap.ocrOnlyEpoch = epoch
                                result = result.numbered((snap.screen.elements.maxOfOrNull { it.id } ?: 0) + 1,
                                    cap.windows.single().id, snap.packageName, ocrNativeTargets(snap))
                            } else result = result.readOnly()
                            snap.ocrOutput = result
                            val conditions = result.appendTo(snap.screen)
                            snap.ocrConditionScreen = conditions
                            snap.ocrScreen = conditions.takeIf { result.elements.isNotEmpty() }
                            ocrText = "\n" + result.text
                        }
                    }
                }
            } catch (e: InterruptedException) { throw e } catch (_: Exception) {
                // Preserve the input attempt's original result; verification cannot turn it into success.
                snap.ocrScreen = null
                snap.ocrConditionScreen = null
                snap.ocrOutput = null
                ocrText = if (snap.screen.poorTree) "\n" + LocalOcrBoundary.message(
                    LocalOcrResult.Failed(LocalOcrResult.Failure.ENGINE)) else ""
                nextImage = null
            }
            val current = snap.ocrScreen ?: snap.screen
            val text = if (snap.focus != null || runtimeWaits.current()?.request?.fullResultScreen == true) current.text else ScreenDigest.text(previous?.id,
                previous?.ocrScreen ?: previous?.screen, snap.id, current,
                canReuse = canReuse, observationChanged = old != null && observation.changedFrom(old))
            val visualNote = if (previousImage == null) "" else {
                val change = nextImage?.changeFrom(previousImage) ?: VisualFrame.Change.UNAVAILABLE
                when (change) {
                    // l10n:keep agent screen result
                    VisualFrame.Change.CHANGED -> "（截图中有明显画面变化；这不代表目标操作已成功。）"
                    // l10n:keep agent screen result
                    VisualFrame.Change.UNCHANGED -> "（截图未见明显画面变化，无法验证这次操作；不要自动重复操作。）"
                    // l10n:keep agent screen result
                    VisualFrame.Change.UNAVAILABLE -> "（截图无法比较，不能验证这次操作；不要自动重复操作。）"
                }
            }
            val observedNavigation = if (ok && !snap.hidden && !screenshotSecure && !cancelled(gen))
                navigation?.let { MarkorNavigation.afterObservation(service, it, cap) }?.takeIf { typedCurrent(cap) } else null
            if (observedNavigation != null) navigationPost?.invoke(
                if (observedNavigation.selected == "nav_more") SkillReplayPost.SATISFIED else SkillReplayPost.DIFFERENT)
            val witness = if (observedNavigation?.selected == "nav_more") navigation?.app?.let {
                io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillNavigationWitness(it.uid, it.version, it.updated, it.signers)
            } else null
            return ActionResult(ok, message + effect.note + visualNote,
                toSnapshot(snap, if (snap.ocrScreen == null) text + ocrText else text).copy(secure = screenshotSecure),
                navigationWitness = witness, screenChanged = effect.screenChanged)
        } finally { cap.recycle() }
    }

    /** Verification frames stay local: no JPEG, no element numbering and no published observation. */
    private fun captureVerificationShot(cap: Capture): Shot? {
        val window = cap.windows.singleOrNull()
        val remaining = actionDeadline - SystemClock.uptimeMillis()
        if (remaining <= 0) return null
        val shot = shooter.shoot(window, cap.screen, emptyList(), emptyList(), minOf(2_500, remaining), image = false,
            localTextCancelled = { !published() || Thread.currentThread().isInterrupted },
            readableTree = !unavailable(cap) && !cap.truncated && !cap.partial && ScreenFormat.index(cap.windows).isNotEmpty())
        if (shot.secure) visual.observed(null, null)
        return shot
    }

    /** Retains only the final capture; intermediate observations never change published ids or focus. */
    private fun waitCapture(
        before: Long,
        previous: ScreenObservation?,
        gen: Long,
        firstMs: Long,
        quietMs: Long,
        timeoutMs: Long = 3_000,
        previousPoorTree: Boolean = false,
        typed: Boolean = false,
        unfinishedMs: Long = 0,
        expect: ((Capture) -> Boolean)? = null,
        allowEarlyStable: Boolean = true,
        runtimeCondition: Boolean = true,
        fixedFallback: Boolean = false,
        baselineOnFirstRead: Boolean = false,
    ): Capture {
        var cap: Capture? = null
        var progressed = false
        var baseline = previous
        var firstRead = true
        var condition: ConditionCheck? = null
        var privateFrame: RuntimeFrame? = null
        val scope = runtimeWaits.current()
        val expected = scope?.request?.condition?.takeIf { runtimeCondition }
        val limit = scope?.limit(if (expected != null) RuntimeDriverWait.DEFAULT_CONDITION_MS else timeoutMs) ?: timeoutMs
        val extra = if (scope == null) unfinishedMs else if (scope.request.timeoutMs != null) 0L
            else minOf(unfinishedMs, (scope.request.remainingMs() - limit).coerceAtLeast(0))
        val start = clock.nowMs()
        val end = start + limit + extra
        val localAction = scope?.request?.onLocalAction?.takeIf { runtimeCondition }
        fun frame(observed: ScreenObservation): RuntimeFrame =
            privateFrame ?: runtimeCapture(cap!!, observed).also { privateFrame = it }
        val waitStartedAtEvent = clock.count
        try {
            val waited = RuntimeWaiter(clock).await(
                since = before, firstMs = firstMs, quietMs = quietMs, timeoutMs = limit, start = start,
                cancelled = { waitCancelled(gen, scope) },
                read = {
                    val readBudget = if (scope == null) CAPTURE_MS
                        else minOf(CAPTURE_MS, (end - clock.nowMs()).coerceAtLeast(1))
                    val next = capture(readBudget, typed)
                    cap?.recycle()
                    cap = next
                    privateFrame = null
                    observation(next).also { current ->
                        if (firstRead && baselineOnFirstRead) baseline = current
                        firstRead = false
                        progressed = allowEarlyStable && baseline?.let { !current.sameState(it) } == true
                    }
                },
                ready = { !cap!!.partial && !cap!!.truncated && !looksUnfinished(cap!!, it, previousPoorTree) },
                same = { a, b -> a.sameState(b) },
                changed = { progressed },
                expect = if (expect == null && expected == null) null else { observed: ScreenObservation ->
                    if (expect?.invoke(cap!!) == false) false else if (expected == null) true else {
                        condition = expected(frame(observed))
                        condition != ConditionCheck.Pending
                    }
                }, unfinishedMs = extra, fixedFallback = fixedFallback,
                yieldForLocalAction = localAction?.let { detect -> { observed -> detect(frame(observed)) } },
                refreshIncomplete = scope != null && runtimeCondition,
            )
            scope?.record(waited.waitMs, waited.waitedFor, (condition as? ConditionCheck.Ambiguous)?.candidates.orEmpty())
            if (waited.yieldedForLocalAction) scope?.recordLocalActionYield()
            return cap!!
        } catch (e: Throwable) {
            cap?.recycle()
            throw e
        } finally { scope?.recordEvents(clock.count - waitStartedAtEvent) }
    }

    private fun beforeRuntimeDispatch(cap: Capture, observed: ScreenObservation = observation(cap),
                                      observeDispatch: Boolean = false,
                                      wait: RuntimeWait? = runtimeWaits.current()?.request): ScreenObservation {
        val baseline = wait?.onBeforeDispatch
        val passive = if (observeDispatch) wait?.onDispatchObservation else null
        val captured = wait?.onExistingDispatchCapture
        if (baseline != null || passive != null || captured != null) {
            val frame = runtimeCapture(cap, observed)
            baseline?.invoke(frame)
            captured?.invoke(frame)
            passive?.invoke(frame)
        }
        return observed
    }

    /** Preserve the existing on-demand baseline read, retaining its capture until admission. */
    private fun beforeRuntimeDispatch(): ActionResult? {
        val accept = runtimeWaits.current()?.request?.onBeforeDispatch ?: return null
        if (Looper.myLooper() == Looper.getMainLooper() || !availability().ok) {
            accept(null)
            return null
        }
        val cap = capture()
        try {
            refuseRuntimeSensitive(cap)?.let { return it }
            accept(runtimeCapture(cap, observation(cap)))
            return null
        } finally { cap.recycle() }
    }

    /** Uses the full captured tree, independently of the old target or rendered-page budget. */
    private fun refuseRuntimeSensitive(cap: Capture): ActionResult? {
        val scope = runtimeWaits.current() ?: return null
        if (!scope.request.shouldStopForSensitive(cap.hiddenWindowTitle != null)) return null
        val message = "当前应用隐藏了无障碍内容，已停止计划。请交回用户。" // l10n:keep
        scope.recordStop(RuntimeStop(PlanOutcome.SENSITIVE, message))
        return ActionResult(false, message, toSnapshot(publish(cap, false)))
    }

    private fun runtimeKeys(cap: Capture, observed: ScreenObservation): List<String> = buildList {
        add(cap.packageName.orEmpty()); add(cap.screen.toString()); add(cap.keyboardShown.toString())
        add(cap.hiddenWindowTitle.toString()); add(cap.unreadableWindowTitle.toString())
        add(cap.partial.toString()); add(cap.truncated.toString())
        for (window in cap.windows) {
            add(window.id.toString()); add(window.kind.name); add(window.packageName.orEmpty())
            add(window.title.orEmpty()); add(window.bounds.toString())
        }
        addAll(observed.elements)
    }

    private fun runtimeComplete(cap: Capture) = !unavailable(cap) && !cap.partial && !cap.truncated &&
        cap.packageName != null && cap.windows.isNotEmpty() && cap.windows.all { it.root != null }

    /** Conditions see only this capture, without advancing ids, focus, or the task observation ledger. */
    private fun runtimeCapture(cap: Capture, observed: ScreenObservation): RuntimeFrame {
        val snap = formatCapture(cap, false, "${screen.prefix}0", observed)
        return RuntimeFrame(toSnapshot(snap), snap.screen, snap.runtimeKeys, snap.runtimeComplete,
            observed.hasSecretFields, snap.treeNodeVisits, targetComplete = snap.targetComplete,
            mayOmitTargetWindows = snap.mayOmitTargetWindows)
    }

    private fun looksUnfinished(cap: Capture, observed: ScreenObservation, previousPoorTree: Boolean): Boolean =
        cap.hiddenWindowTitle == null &&
            (cap.windows.isEmpty() || (observed.poorTree && !previousPoorTree))

    /** Classifies the current native node's metadata without another platform read. */
    private fun isSecretField(node: AccessibilityNodeInfo): Boolean {
        val hint = ScreenFormat.clean(node.hintText?.toString())
            ?: if (node.isShowingHintTextCompat()) ScreenFormat.clean(node.text?.toString()) else null
        return node.isPassword || SensitiveWords.secretHit(
            hint, node.contentDescription?.toString(), node.viewIdResourceName,
        ) != null
    }

    /** Polls refreshed content; null means refresh failed. The 1.5 s limit does not bound a platform call. */
    private fun readBack(node: AccessibilityNodeInfo, expected: String, gen: Long, ignoreSpaces: Boolean): String? {
        val deadline = SystemClock.uptimeMillis() + 1_500
        var got: String? = null
        while (true) {
            if (!node.refresh()) return null
            got = readBackText(node)
            val match = readBackMatch(got, expected, ignoreSpaces)
            if (match == ReadBackMatch.SAME || match == ReadBackMatch.FORMATTED ||
                SystemClock.uptimeMillis() > deadline || cancelled(gen)) return got
            clock.pause(100) { cancelled(gen) }
        }
    }

    private fun readBackText(node: AccessibilityNodeInfo): String =
        if (node.isShowingHintTextCompat()) "" else node.text?.toString().orEmpty()
            .ifEmpty { service.eventTexts.text(node).orEmpty() } // fields that show their text only in events

    private fun AccessibilityNodeInfo.isShowingHintTextCompat() = android.os.Build.VERSION.SDK_INT >= 26 && isShowingHintText

    private fun awaitInputIdle(): Boolean {
        val deadline = SystemClock.uptimeMillis() + 8_000
        while (overlay.editing) {
            if (SystemClock.uptimeMillis() > deadline) return false
            clock.pause(150)
        }
        return true
    }

    // ---- snapshots --------------------------------------------------------------------------------

    /** Debug-only, read-only material; never publishes a model snapshot or performs input. */
    internal fun navigationMaterial(): NavigationMaterials.Result {
        val deadline = SystemClock.uptimeMillis() + 8_000L
        val gen = abortGen
        if (!published() || !availability().ok || cancelled(gen)) return NavigationMaterials.Unavailable("unavailable")
        val installed = MarkorNavigation.installed(service)
            ?: return NavigationMaterials.Unavailable("installation_unverified")
        if (SystemClock.uptimeMillis() >= deadline || cancelled(gen)) return NavigationMaterials.Unavailable("unavailable")
        val cap = capture(minOf(CAPTURE_MS, deadline - SystemClock.uptimeMillis()), typed = true)
        try {
            val window = cap.windows.singleOrNull() ?: return NavigationMaterials.Unavailable("incomplete")
            if (cap.packageName != MarkorNavigation.PACKAGE || window.packageName != MarkorNavigation.PACKAGE)
                return NavigationMaterials.Unavailable("app_mismatch")
            if (window.kind != WindowKind.APP || window.root == null || cap.partial || cap.truncated ||
                !cap.visualComplete || cap.keyboardShown != false || cap.hiddenWindowTitle != null ||
                cap.unreadableWindowTitle != null || cap.ownAppInFront || cap.systemInFront)
                return NavigationMaterials.Unavailable("incomplete")
            val nodes = NavigationMaterials.project(window.root, installed.second) { node ->
                cap.native(node.ref)?.actionList?.take(33)?.map { it.id }
            } ?: return NavigationMaterials.Unavailable("limit")
            if (MarkorNavigation.installed(service) != installed)
                return NavigationMaterials.Unavailable("installation_unverified")
            if (!typedCurrent(cap) || cancelled(gen) || SystemClock.uptimeMillis() >= deadline)
                return NavigationMaterials.Unavailable("changed")
            val transitions = cap.typedTransitions
            val events = cap.typedEvents
            val app = installed.first
            val fields = mapOf("packageName" to MarkorNavigation.PACKAGE,
                "installation" to mapOf("uid" to app.uid, "version" to app.version,
                    "updated" to app.updated, "signingDigest" to app.signers),
                "capture" to mapOf("partial" to cap.partial, "truncated" to cap.truncated,
                    "visualComplete" to cap.visualComplete, "keyboardShown" to cap.keyboardShown, "typedCurrent" to true),
                "window" to mapOf("id" to window.id, "kind" to "app", "bounds" to NavigationMaterials.bounds(window.bounds)),
                "nodes" to nodes)
            return NavigationMaterials.Sample(fields) {
                published() && !cancelled(gen) && SystemClock.uptimeMillis() < deadline &&
                    transitions != null && transitions == visual.transitions() && events == clock.count
            }
        } finally { cap.recycle() }
    }

    private fun typedCurrent(cap: Capture): Boolean = cap.typedTransitions?.let {
        published() && it == visual.transitions() && cap.typedEvents == clock.count
    } == true

    private fun capture(timeoutMs: Long = CAPTURE_MS, typed: Boolean = false, onCacheStatus: ((Boolean) -> Unit)? = null): Capture {
        val generation = abortGen
        val imageTransitions = visual.transitions()
        val transitions = imageTransitions.takeIf { typed }
        val events = if (typed) clock.count else null
        // Cache invalidation is a qualification input, not an assertion of an atomic WMS snapshot.
        val fresh = Build.VERSION.SDK_INT in 34..37 && runCatching { service.clearCache() }.getOrDefault(false)
        onCacheStatus?.invoke(fresh)
        try {
            return TreeCapture.capture(service, screenBox(), ownPackage, timeoutMs, transitions.takeIf { fresh }, events.takeIf { fresh }, imageTransitions, generation).also { cap ->
                runtimeWaits.current()?.recordNodes(cap.visitedNodes.toLong())
                val window = cap.windows.singleOrNull()
                val titles = cap.windows.mapNotNull { it.title } + ProtectedPages.titleTexts(window?.root, cap.screen.height)
                val known = fresh && published() && cap.visualComplete && window?.kind == WindowKind.APP &&
                    !cap.ownAppInFront && !cap.systemInFront && cap.keyboardShown == false &&
                    !unavailable(cap) && secretFieldBounds(cap.windows).isEmpty() &&
                    !isProtectedPage(service, cap.packageName, titles)
                val current = synchronized(publications) {
                    if (generation != abortGen) false else {
                        visual.observed(if (known) cap.visualWindowId else null, if (known) cap.packageName else null)
                        true
                    }
                }
                if (!current) {
                    cap.recycle()
                    throw InterruptedException()
                }
            }
        } catch (e: Throwable) {
            synchronized(publications) { if (generation == abortGen) visual.observed(null, null) }
            throw e
        }
    }

    private fun visualEvidence(cap: Capture): MainVisualEvidence? = cap.windows.singleOrNull()?.let {
        MainVisualEvidence(it, cap.screen, cap.visualComplete, cap.visualOcclusions)
    }

    private fun ocrNativeTargets(snap: Snapshot): List<LocalOcrVisual.NativeTarget> =
        snap.screen.elements.mapNotNull { element ->
            val bounds = element.bounds
            val ordinary = snap.visualEvidence?.target(bounds.centerX, bounds.centerY) ?: return@mapNotNull null
            if (ordinary.bounds != VisualBounds(bounds.left, bounds.top, bounds.right, bounds.bottom)) null
            else LocalOcrVisual.NativeTarget(element.windowId, element.packageName,
                element.label, element.fullText, bounds)
        }

    private fun unavailable(cap: Capture) = WindowContent.unavailable(cap.hiddenWindowTitle != null, cap.unreadableWindowTitle != null, cap.windows)

    /** Events during capture invalidate its source metadata; later events may recheck that same image scope. */
    private fun imageCandidate(snap: Snapshot, cap: Capture, shot: Shot,
                               completedTransitions: Long, deadline: Long): Set<String>? {
        val capturedTransitions = cap.imageTransitions ?: return null
        val packages = ImageReadSources.knownPackages(cap, shot, ownPackage) ?: return null
        val accepted = visual.candidate(snap.id, capturedTransitions, snap.observation.readableTree,
            packages, completedTransitions) {
            val remaining = deadline - SystemClock.uptimeMillis()
            if (remaining <= 0 || !published()) null
            else TreeCapture.imagePackages(service, cap.screen, minOf(CAPTURE_MS, remaining), shot, ownPackage)?.let { (current, visits) ->
                runtimeWaits.current()?.recordNodes(visits.toLong())
                current
            }
        }
        return packages.takeIf { accepted }
    }

    private fun observation(cap: Capture) = ScreenObservation(
        cap.packageName, cap.windows, cap.screen, cap.keyboardShown, unavailable(cap), cap.truncated || cap.partial,
        ScreenFormat.observationKeys(cap.windows), cap.visualOcclusions, cap.imagePackages,
    )

    private fun locate(cap: Capture, el: ScreenElement): IndexedElement? =
        ScreenFormat.index(cap.windows).singleOrNull { it.fingerprint == el.fingerprint }

    /** Private conditions and the final published screen use the same formatting limits and notes. */
    private fun formatCapture(cap: Capture, detail: Boolean, id: String,
                              observed: ScreenObservation = observation(cap)): Snapshot {
        val pkg = cap.packageName
        val appLabel = label(pkg)
        val titles = cap.windows.mapNotNull { it.title } + ProtectedPages.titleTexts(cap.windows.firstOrNull()?.root, cap.screen.height)
        val protectedPage = isProtectedPage(service, pkg, titles)
        // Advisory notes are not repeated on consecutive screens of the same app.
        // Capture completeness is current state and must be present on every frame.
        val seen = if (latest?.packageName == pkg) latest?.noteKeys ?: emptySet() else emptySet()
        val notes = mutableListOf<Pair<String, String>>()
        fun note(key: String, text: String) { if (key !in seen) notes += key to text }
        val lifted = lifted
        // l10n:keep agent screen result
        if (cap.ownAppInFront && !lifted.ownApp) note("ownApp", "提示：这是 DSH 自己的界面，DSH 不操作它。")
        // l10n:keep agent screen result
        if (protectedPage && !lifted.systemPages) note("protected", "提示：可继续读屏，列表可尝试 scroll。需点击或输入时用 handoff 交给用户。")
        // l10n:keep agent screen result
        if (cap.truncated) notes += "truncated" to "提示：页面元素太多，只读了一部分。"
        // l10n:keep agent screen result
        if (cap.partial) notes += "partial" to "提示：部分窗口或元素读不到，当前观测不完整。"
        if (cap.hiddenWindowTitle != null) {
            val name = cap.hiddenWindowTitle.takeIf { it.isNotBlank() }?.let { "「$it」" } ?: ""
            // l10n:keep agent screen result
            note("hidden", "提示：当前无法读取前台页面${name}（可能受敏感视图策略限制）。读不到也点不了，需要就 handoff。")
        // l10n:keep agent screen result
        } else if (cap.unreadableWindowTitle != null) {
            val name = cap.unreadableWindowTitle.takeIf { it.isNotBlank() }?.let { "「$it」" } ?: ""
            // l10n:keep agent screen result
            note("unreadable", "提示：当前无法读取这一屏${name}的有效内容。可用 screen 加 image 获取截图，再经确认使用 tap_xy；没有可用截图时请 handoff。")
        // l10n:keep agent screen result
        } else if (cap.windows.isEmpty()) note("empty", "提示：读不到前台界面（可能是锁屏、安全页面或系统界面）。")
        val previous = latest?.takeIf { it.packageName == pkg }?.screen?.keys
        fun format(notes: List<Pair<String, String>>) = ScreenFormat.format(
            ScreenInput(
                screenId = id, appLabel = appLabel, packageName = pkg,
                screenWidth = cap.screen.width, screenHeight = cap.screen.height, keyboardShown = cap.keyboardShown,
                windows = cap.windows, detail = detail, previousKeys = previous, notes = notes.map { it.second },
                unreadable = cap.unreadableWindowTitle != null,
                captureComplete = cap.targetComplete && runtimeComplete(cap),
            ),
        )
        var formatted = format(notes)
        var noteKeys = notes.map { it.first }.toSet()
        // Such inputs still read 「不可代填」 (their fingerprints must not change with the setting):
        // say once, on the screens that have one, that the person allowed filling them.
        if (lifted.secretFields && "secretFields" !in seen && formatted.elements.any { it.password || it.secret }) {
            // l10n:keep agent screen result
            notes += "secretFields" to "提示：用户已允许 DSH 填写密码和验证码，标着「不可代填」的输入框也可以输入。"
            noteKeys = noteKeys + "secretFields"
            formatted = format(notes)
        }
        return Snapshot(
            id, formatted, pkg, appLabel, protectedPage, cap.ownAppInFront,
            cap.hiddenWindowTitle != null, cap.unreadableWindowTitle != null, observed, noteKeys,
            visualEvidence(cap), cap.windows.mapNotNull { it.packageName }.toSet(),
            runtimeKeys(cap, observed), runtimeComplete(cap), cap.targetComplete, cap.mayOmitTargetWindows, cap.visitedNodes.toLong(),
            ScreenFormat.index(cap.windows).map { it.element },
        )
    }

    /** Old ids carry native identity and condition metadata, never a visual or focus capability. */
    private fun nativeSnapshot(s: Snapshot) = Snapshot(
        s.id, s.screen, s.packageName, s.appLabel, s.protectedPage, s.ownApp, s.hidden,
        s.unreadable, s.observation, s.noteKeys, null, s.readPackages, s.runtimeKeys,
        s.runtimeComplete, targetComplete = s.targetComplete, mayOmitTargetWindows = s.mayOmitTargetWindows,
        treeNodeVisits = s.treeNodeVisits, coordinateElements = emptyList(),
    )

    private fun numberedSnapshot(screenId: String, forAction: Boolean = true): Snapshot? {
        val reference = runtimeWaits.current()?.request?.nativeReference
        if (reference != null) {
            if (reference.screenId == screenId) {
                val retained = reference as? NativeSnapshotReference ?: return null
                if (retained.issuer !== this || retained.generation != abortGen || !published() || !retained.allowed())
                    return null
                return retained.snapshot
            }
            // A supplied action reference is exclusive; new readback frames use the ordinary cache.
            if (forAction) return null
        }
        val current = latest?.takeIf { it.id == screenId }
        val native = publications.returned(screenId)
        if (native != null) return current ?: native
        return current.takeIf { !forAction || runtimeWaits.current()?.request?.allowPrivateTargets == true }
    }

    /** Formats [cap] as the next snapshot (`s<n>`) and makes it the latest. */
    private fun publish(cap: Capture, detail: Boolean): Snapshot {
        val id = "${PhoneScreen.MAIN.prefix}${counter.incrementAndGet()}"
        val snap = formatCapture(cap, detail, id)
        synchronized(publications) {
            if (!publications.publish(cap.driverGeneration, snap)) throw InterruptedException()
            visual.publish(id)
        }
        replaceFocusCandidate(cap, snap)
        return snap
    }

    private fun toSnapshot(s: Snapshot, text: String = (s.ocrScreen ?: s.screen).text) =
        ScreenSnapshot(s.id, text, s.appLabel, s.packageName, hidden = s.hidden, poorTree = s.screen.poorTree, readPackages = s.readPackages, focus = s.focus)
            .let { s.ocrOutput?.publish(it, s.screen.text) ?: it }

    /** A fresh text snapshot for an action result; null when the screen can't be read now. */
    private fun observeQuiet(): ScreenSnapshot? {
        if (!availability().ok) return null
        return try {
            val cap = capture()
            try { toSnapshot(publish(cap, false)) } finally { cap.recycle() }
        } catch (e: InterruptedException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "observe failed", e)
            null
        }
    }

    // l10n:keep agent screen result
    private fun blank(reason: String): ScreenSnapshot {
        return ScreenSnapshot("${PhoneScreen.MAIN.prefix}0", "屏幕读不到：$reason", null, null) // l10n:keep agent screen result
    }

    private fun screenBox(): Box {
        val p = Point()
        @Suppress("DEPRECATION")
        displays.getDisplay(Display.DEFAULT_DISPLAY)?.getRealSize(p)
        return Box(0, 0, p.x.coerceAtLeast(1), p.y.coerceAtLeast(1))
    }

    private fun label(pkg: String?): String? {
        if (pkg == null) return null
        labels[pkg]?.let { return it }
        val name = try {
            val pm = service.packageManager
            pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
        } catch (_: Exception) { return null }
        labels[pkg] = name
        return name
    }

    private fun cancelled(gen: Long) = abortGen != gen || Thread.currentThread().isInterrupted

    /** Freeze the absolute-deadline cause at the existing budget check, before any unwind. */
    private fun waitCancelled(gen: Long, scope: RuntimeDriverWait.Scope?): Boolean {
        if (cancelled(gen)) return true
        if (scope == null || scope.request.remainingMs() > 0) return false
        val deadline = scope.request.deadlineElapsedMs
        if (scope.stop == null && deadline != null && SystemClock.elapsedRealtime() >= deadline)
            scope.recordStop(WAIT_DEADLINE_STOP)
        return true
    }

    private fun deadlineWaitStopped(gen: Long, scope: RuntimeDriverWait.Scope? = runtimeWaits.current()) =
        !cancelled(gen) && scope?.stop === WAIT_DEADLINE_STOP

    private fun short(s: String, max: Int = 24) = ScreenFormat.clip(s, max)

    companion object {
        private const val OWN_NOTIFICATION = "这是 DSH 自己的通知或回复框，请由用户操作。" // l10n:keep agent result
        private const val TAG = "DshA11y"
        // l10n:keep agent screen result
        private const val ACTION_DEADLINE = "本次操作已到截止时间，没有继续派发新的动作。"
        // Identity records this exact cause at an existing cancellation checkpoint.
        private val WAIT_DEADLINE_STOP = RuntimeStop(PlanOutcome.TIMEOUT, "本次操作已到截止时间。") // l10n:keep
        // l10n:keep agent focus result
        private const val FOCUS_UNAVAILABLE = "当前没有本任务已返回且可核对的焦点输入框，或系统不支持原焦点连接；请先由用户聚焦后重新读屏。"
        // l10n:keep agent focus result
        private const val FOCUS_CHANGED = "原焦点、选区或任务状态已变化，未提交输入；请重新读屏，不会自动改靶。"
        // l10n:keep agent focus result
        private const val SUBMIT_CHANGED = "原输入目标、内容或任务状态已变化，没有继续提交；请核对原输入框，不要重复输入或自动提交。" // l10n:keep agent input receipt
        private const val FOCUS_UNKNOWN = "已尝试一次焦点输入，但有限回读不足以确认结果；可能已产生效果，不要重发或切换输入方式。"


        /**
         * A `type` whose read-back differs from what was typed. An ordinary input says what it
         * holds now; a password or code field ([SafetyRules.isSecretTarget], as for the log's ••••)
         * never does: the tool result goes to the model.
         */
        internal fun readBackMismatch(got: String?, target: TargetInfo, currentSecret: Boolean = false): String {
            // l10n:keep agent screen result
            if (got == null) return "已输入，但未能确认当前输入框内容。没有重试，也没有提交；请看新屏幕决定下一步。"
            // l10n:keep agent screen result
            val now = if (currentSecret || SafetyRules.isSecretTarget(target)) "这是密码 / 验证码框，框里的内容不回传"
            // l10n:keep agent screen result
            else "框里现在是" + ScreenMask.mask(got).let { if (it.isEmpty()) "空" else "「${ScreenFormat.clip(it, 40)}」" }
            // l10n:keep agent screen result
            return "已输入，但回读不一致：$now。没有重试，也没有提交；请看新屏幕决定下一步。"
        }

        /** Asked again right before each physical dispatch: a pause or stop can land while the target resolves. */
        internal fun refuseHalted(allowed: () -> Boolean): ActionResult? =
            if (allowed()) null else ActionResult(false, "本任务已暂停或停止，没有继续操作。") // l10n:keep agent result

        /** Process-wide: a reconnected service must never hand out an id the model still holds. */
        private val counter = java.util.concurrent.atomic.AtomicInteger()
        private const val OBSERVE_MS = 4_800L
        private const val CAPTURE_MS = 2_000L
        private const val COLLECT_MS = 100_000L
        private const val COLLECT_CHARS = 60_000
    }
}

/** Null belongs to a published image; OCR-only evidence must retain exactly its original ON epoch. */
internal fun mainOcrEpochCurrent(observationEpoch: Long?, enabledEpoch: Long?): Boolean =
    observationEpoch == null || observationEpoch == enabledEpoch

internal enum class ReadBackMatch { SAME, FORMATTED, EMPTY, DIFFERENT, UNKNOWN }

/**
 * How a `type` read-back compares with the requested text; null means the node could not be
 * refreshed. Submitted text keeps word and line boundaries, but padding and repeated spaces
 * do not make an otherwise matching read-back fail.
 */
internal fun readBackMatch(got: String?, expected: String, ignoreSpaces: Boolean = true): ReadBackMatch = when {
    got == null -> ReadBackMatch.UNKNOWN
    got == expected -> ReadBackMatch.SAME
    got.isEmpty() -> ReadBackMatch.EMPTY
    typedForm(got, ignoreSpaces) == typedForm(expected, ignoreSpaces) -> ReadBackMatch.FORMATTED
    else -> ReadBackMatch.DIFFERENT
}

/** Fields reformat what they get (138 0013 8000, 12×3, full-width digits); compare without that. */
private fun typedForm(s: String, ignoreSpaces: Boolean): String = buildString {
    for ((i, c) in s.withIndex()) {
        // Invisible marks such as U+200E; the joiners U+200C/U+200D change what is shown, so they count.
        if (Character.getType(c) == Character.FORMAT.toInt() && c != '‌' && c != '‍') continue
        if (!ignoreSpaces && c in "\n\r\u000B\u000C\u0085\u2028\u2029") {
            // A CRLF is one line break; every other vertical separator stands on its own.
            if (c != '\r' || s.getOrNull(i + 1) != '\n') append('\n')
            continue
        }
        if (c.isWhitespace()) {
            if (!ignoreSpaces && isNotEmpty() && last() != ' ') append(' ')
            continue
        }
        append(when (c) {
            in '\uFF01'..'\uFF5E' -> c - 0xFEE0
            '\u2212', '\u2010', '\u2011' -> '-'
            '\u00D7' -> '*'
            '\u00F7' -> '/'
            else -> c
        })
    }
}.trim(' ')

/** What `type` says before any submit, for a read-back that did not contradict the text. */
internal fun typedNote(name: String, match: ReadBackMatch): String = when (match) {
    // l10n:keep agent screen result
    ReadBackMatch.SAME -> "已在「$name」输入，回读一致。"
    // l10n:keep agent screen result
    ReadBackMatch.FORMATTED -> "已在「$name」输入，回读一致（应用调整了写法）。"
    // vivo's calculator display reads "" while showing 12+30: empty is "cannot see", not "nothing there".
    // l10n:keep agent screen result
    else -> "已在「$name」输入，但读回来是空的：这个应用可能不把框里的字交给读屏（比如计算器的显示屏），无法确认内容。不要重复输入，能截图就截图核对。"
}

/** Bind the bounded original-wrapper sample to the observed absolute node/F1 selection. */
internal fun focusSampleMatchesSelection(sample: FocusReadback.Sample?, start: Int, end: Int): Boolean {
    if (sample == null || sample.offset < 0 || start < 0 || end < 0 || sample.text.length > 4096 ||
        sample.selectionStart !in 0..sample.text.length || sample.selectionEnd !in 0..sample.text.length) return false
    fun boundary(at: Int): Boolean = when (at) {
        0 -> sample.text.isEmpty() || !Character.isLowSurrogate(sample.text[0])
        sample.text.length -> !Character.isHighSurrogate(sample.text[at - 1])
        else -> !(Character.isHighSurrogate(sample.text[at - 1]) && Character.isLowSurrogate(sample.text[at]))
    }
    return boundary(sample.selectionStart) && boundary(sample.selectionEnd) &&
        sample.offset.toLong() + sample.selectionStart == start.toLong() &&
        sample.offset.toLong() + sample.selectionEnd == end.toLong()
}
