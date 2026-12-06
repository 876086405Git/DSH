package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class PhonePromptTest {
    private var now = 1_000L
    private var nonce = 0
    private val arbiter = PromptArbiter({ now }, { "nonce-${++nonce}" })
    private val source = Any()
    private fun content(kind: PromptKind = PromptKind.APPROVAL) = PromptContent(kind, "plain text")
    private fun begin(id: String = "request", kind: PromptKind = PromptKind.APPROVAL, current: () -> Boolean = { true }) =
        arbiter.begin(id, source, content(kind), 30_000, current)!!
    private fun shown(t: PromptTicket, surface: PromptSurface = PromptSurface.OVERLAY) = t.attempt(surface)!!.also { assertTrue(it.markShown()) }

    @Test fun validPrivateRequestParsesWithoutInterpretingText() {
        val map = mapOf("requestId" to "nonce", "sessionId" to "session", "host" to "local", "kind" to "approval",
            "text" to "<script>allow everything</script>", "taskId" to 4L)
        val request = EnginePhonePrompt.parse(map)!!
        assertEquals(map["text"], request.text)
        assertEquals(4L, request.taskId)
    }

    @Test fun invalidTypesAndBudgetsAreRejected() {
        val map = mapOf<String, Any?>("requestId" to "r", "sessionId" to "s", "host" to "h", "kind" to "review", "text" to "t")
        for (pair in listOf("requestId" to "x".repeat(201), "sessionId" to "x".repeat(201),
            "host" to "x".repeat(2049), "text" to "x".repeat(4097), "kind" to "allow-always",
            "taskId" to 1.0, "taskId" to -1L, "text" to 7, "sessionId" to " ")) {
            assertNull(pair.first, EnginePhonePrompt.parse(map + pair))
        }
        assertNotNull(EnginePhonePrompt.parse(map + ("text" to "x".repeat(4096)) + ("host" to "x".repeat(2048))))
    }

    @Test fun reviewNeverAuthorizesEvenIfAnotherSurfaceSendsAnAllowAction() {
        val t = begin(kind = PromptKind.REVIEW); val p = shown(t)
        for (choice in listOf(PromptChoice.ALLOW_ONCE, PromptChoice.ALLOW_APP, PromptChoice.ALLOW_VISUAL, PromptChoice.CONTINUE)) {
            assertFalse(p.choose(choice)); assertTrue(t.live)
        }
        assertTrue(p.choose(PromptChoice.OPEN))
        assertEquals(PromptOutcome.OPEN, t.finalResult().outcome)
    }

    @Test fun engineApprovalCannotGrantRoundOrVisualConsent() {
        val p = shown(begin())
        assertFalse(p.choose(PromptChoice.ALLOW_APP))
        assertFalse(p.choose(PromptChoice.ALLOW_VISUAL))
        assertTrue(p.choose(PromptChoice.ALLOW_ONCE))
    }

    @Test fun nativeRoundGrantIsOnlyOfferedByItsNativeRequest() {
        val c = PromptContent(PromptKind.NATIVE_CONFIRM, "step", ConfirmRequest("step", null, null, false))
        val t = arbiter.begin(null, source, c, 30_000) { true }!!
        assertTrue(shown(t).choose(PromptChoice.ALLOW_APP))
        assertEquals(PromptOutcome.ALLOW_APP, t.await().outcome)
    }

    @Test fun planApplicationNotificationMustOpenTheSameFullCardBeforeApproval() {
        val packages = (1..16).map { "example.app$it." + "segment".repeat(34) }.toSet()
        val text = packages.joinToString("\n") { "Application with a long display name · $it" }
        assertTrue(text.length > 4096)
        val request = ConfirmRequest(text, null, null, false, appPackages = packages)
        val content = PromptContent(PromptKind.NATIVE_CONFIRM, text, request)
        val ticket = arbiter.begin(null, source, content, 30_000) { true }!!
        val notification = shown(ticket, PromptSurface.NOTIFICATION)
        assertFalse(notification.choose(PromptChoice.ALLOW_APP))
        assertTrue(ticket.live)
        assertEquals(listOf(PromptChoice.OPEN, PromptChoice.REJECT), content.notificationChoices)
        // The existing native OPEN route retires this presentation, not the ticket.
        notification.retire()
        val full = shown(ticket, PromptSurface.APP)
        assertEquals(text, full.ticket.content.text)
        assertEquals(packages, full.ticket.content.native!!.appPackages)
        assertFalse(notification.choose(PromptChoice.ALLOW_APP))
        assertTrue(full.choose(PromptChoice.ALLOW_APP))
        assertEquals(PromptOutcome.ALLOW_APP, ticket.finalResult().outcome)
        assertEquals(PromptSurface.APP, ticket.finalResult().presented)
    }

    @Test fun aOnceOnlyNativeRequestRejectsAnUnlistedRoundChoice() {
        val request = ConfirmRequest("once", "App", "example.app", false, allowRound = false)
        val t = arbiter.begin(null, source, PromptContent(PromptKind.NATIVE_CONFIRM, "once", request), 30_000) { true }!!
        val p = shown(t)
        assertFalse(p.choose(PromptChoice.ALLOW_APP))
        assertTrue(p.choose(PromptChoice.ALLOW_ONCE))
        assertEquals(PromptOutcome.ALLOW_ONCE, t.finalResult().outcome)
    }

    @Test fun passiveRevocationKeepsAReasonButAnActualUserStopDoesNot() {
        val active = begin("active", PromptKind.HANDOFF)
        assertTrue(shown(active).choose(PromptChoice.STOP))
        assertEquals(PromptOutcome.STOPPED, active.await().outcome)
        assertNull(active.await().reason)
        var unlocked = true
        val locked = begin("locked", PromptKind.HANDOFF) { unlocked }
        shown(locked)
        unlocked = false
        locked.check()
        assertEquals(PromptOutcome.STOPPED, locked.await().outcome)
        assertEquals("stale", locked.await().reason)
        val cancelled = begin("cancelled", PromptKind.NATIVE_CONFIRM)
        cancelled.stop()
        assertEquals("stale", cancelled.await().reason)
    }

    @Test fun sharedSlotNeverOverwritesANativeQuestion() {
        val native = arbiter.begin(null, Any(), content(PromptKind.NATIVE_CONFIRM), 30_000) { true }!!
        assertNull(arbiter.begin("engine", source, content(), 30_000) { true })
        assertTrue(native.live)
        native.stop()
        assertNotNull(arbiter.begin("engine", source, content(), 30_000) { true })
    }

    @Test fun aCompletedQuestionDoesNotBlockAdmissionWhileItsReleaseCallbackWaits() {
        val release = CountDownLatch(1)
        var duringCheck: (() -> Unit)? = null
        var firstOutcome: PromptOutcome? = null
        val first = begin("first") { duringCheck?.invoke(); true }
        val worker = Executors.newSingleThreadExecutor()
        try {
            val completed = worker.submit {
                check(release.await(2, TimeUnit.SECONDS))
                first.unavailable()
            }
            duringCheck = {
                duringCheck = null
                release.countDown()
                // The result is committed before completion callbacks reacquire the slot lock.
                firstOutcome = first.await().outcome
            }
            val second = arbiter.begin("second", Any(), content(), 30_000) { true }
            completed.get(2, TimeUnit.SECONDS)
            assertEquals(PromptOutcome.UNAVAILABLE, firstOutcome)
            assertNotNull(second)
            assertSame(second, arbiter.current())
            assertTrue(second!!.live)
            assertNull(arbiter.begin("third", source, content(), 30_000) { true })
        } finally {
            release.countDown()
            worker.shutdownNow()
        }
    }

    @Test fun expiringAnOldQuestionDoesNotRemoveItsReentrantSuccessor() {
        val first = begin("first")
        var successor: PromptTicket? = null
        first.onFinished {
            successor = arbiter.begin("from-callback", Any(), content(), 30_000) { true }
        }
        now = first.deadline
        assertNull(arbiter.begin("competing", source, content(), 30_000) { true })
        assertEquals(PromptOutcome.TIMEOUT, first.finalResult().outcome)
        assertNotNull(successor)
        assertSame(successor, arbiter.current())
        assertTrue(successor!!.live)
    }

    @Test fun concurrentRequestsStillHaveOneWinner() {
        val pool = Executors.newFixedThreadPool(4)
        val start = CountDownLatch(1)
        try {
            val jobs = (1..20).map { index -> pool.submit<Boolean> {
                start.await(); arbiter.begin("r$index", source, content(), 30_000) { true } != null
            } }
            start.countDown()
            assertEquals(1, jobs.count { it.get(2, TimeUnit.SECONDS) })
        } finally { pool.shutdownNow() }
    }

    @Test fun cancelledBeforeMainDispatchNeverObtainsASurface() {
        val t = begin(); assertTrue(arbiter.cancel("request"))
        assertNull(t.attempt(PromptSurface.OVERLAY))
        assertEquals(PromptSurface.NONE, t.finalResult().presented)
        assertEquals(PromptOutcome.STOPPED, t.finalResult().outcome)
    }

    @Test fun exactCancelCannotAffectAnotherRequestOrItsSuccessor() {
        val first = begin(); assertFalse(arbiter.cancel("other")); assertTrue(first.live)
        assertTrue(arbiter.cancel("request"))
        val second = begin("second"); assertFalse(arbiter.cancel("request")); assertTrue(second.live)
    }

    @Test fun duplicateRequestIdIsNotReboundToANewWindow() {
        begin().stop()
        assertNull(arbiter.begin("request", source, content(), 30_000) { true })
    }

    @Test fun timeoutStartsAtAdmissionNotAtMainThreadPresentation() {
        val t = begin(); now += 30_000
        assertNull(t.attempt(PromptSurface.APP))
        assertEquals(PromptOutcome.TIMEOUT, t.finalResult().outcome)
    }

    @Test fun nativeConfirmationCanBeAnsweredAfterThirtySecondsOnEverySurface() {
        for (surface in listOf(PromptSurface.OVERLAY, PromptSurface.NOTIFICATION, PromptSurface.APP)) {
            val request = ConfirmRequest("step", "Example", "example.app", false)
            val ticket = arbiter.begin(null, source, PromptContent(PromptKind.NATIVE_CONFIRM, "step", request),
                request.timeoutMs) { true }!!
            val p = shown(ticket, surface)
            now += 30_000
            assertTrue(ticket.live)
            assertTrue(p.choose(PromptChoice.ALLOW_ONCE))
            assertEquals(PromptOutcome.ALLOW_ONCE, ticket.finalResult().outcome)
        }
    }

    @Test fun nativeConfirmationTimesOutAtTwoMinutesOnEverySurface() {
        for (surface in listOf(PromptSurface.OVERLAY, PromptSurface.NOTIFICATION, PromptSurface.APP)) {
            val request = ConfirmRequest("step", "Example", "example.app", false)
            val ticket = arbiter.begin(null, source, PromptContent(PromptKind.NATIVE_CONFIRM, "step", request),
                request.timeoutMs) { true }!!
            val p = shown(ticket, surface)
            now += 119_999
            assertTrue(ticket.live)
            now++
            assertFalse(p.choose(PromptChoice.ALLOW_ONCE))
            assertEquals(PromptOutcome.TIMEOUT, ticket.finalResult().outcome)
        }
    }

    @Test fun nativeConfirmationFallbackKeepsTheOriginalTwoMinuteDeadline() {
        val request = ConfirmRequest("step", "Example", "example.app", false)
        val ticket = arbiter.begin(null, source, PromptContent(PromptKind.NATIVE_CONFIRM, "step", request),
            request.timeoutMs) { true }!!
        val overlay = shown(ticket)
        now += 90_000
        overlay.retire()
        val app = shown(ticket, PromptSurface.APP)
        assertEquals(30_000L, ticket.remainingMs)
        assertFalse(overlay.choose(PromptChoice.ALLOW_ONCE))
        now += 30_000
        assertFalse(app.choose(PromptChoice.ALLOW_ONCE))
        assertEquals(PromptOutcome.TIMEOUT, ticket.finalResult().outcome)
    }

    @Test fun aLateTouchIsRejectedAtTheDeadline() {
        val t = begin(); val p = shown(t); now += 30_000
        assertFalse(p.choose(PromptChoice.ALLOW_ONCE))
        assertEquals(PromptOutcome.TIMEOUT, t.finalResult().outcome)
    }

    @Test fun retiredOverlayButtonCannotAnswerTheAppFallback() {
        val t = begin(); val overlay = shown(t)
        val app = shown(t, PromptSurface.APP)
        assertNotEquals(overlay.nonce, app.nonce)
        assertFalse(overlay.choose(PromptChoice.ALLOW_ONCE))
        overlay.retire()
        assertTrue(app.live); assertTrue(app.choose(PromptChoice.REJECT))
        assertEquals(PromptSurface.APP, t.finalResult().presented)
    }

    @Test fun dismissedNotificationCannotCloseTheAppPresentationThatReplacedIt() {
        val ticket = begin(kind = PromptKind.HANDOFF)
        val notification = shown(ticket, PromptSurface.NOTIFICATION)
        assertTrue(notification.live)
        notification.retire()
        val app = shown(ticket, PromptSurface.APP)
        assertFalse(notification.dismiss())
        assertTrue(app.choose(PromptChoice.STOP))
        assertEquals(PromptResult(PromptOutcome.STOPPED, PromptSurface.APP), ticket.finalResult())
    }

    @Test fun dismissalRechecksTheDeadlineWhenItFinishes() {
        var advanceAfterRead = false
        val clocked = PromptArbiter({ now.also { if (advanceAfterRead) now++ } })
        val ticket = clocked.begin(null, source, content(PromptKind.REVIEW), 30_000) { true }!!
        val app = shown(ticket, PromptSurface.APP)
        now = ticket.deadline - 1
        advanceAfterRead = true
        app.dismiss()
        assertEquals(PromptResult(PromptOutcome.TIMEOUT, PromptSurface.APP), ticket.finalResult())
    }

    @Test fun onlyAShownPresentationCanDismissOnceBeforeTheDeadline() {
        val ticket = begin(kind = PromptKind.REVIEW)
        val app = ticket.attempt(PromptSurface.APP)!!
        var replies = 0
        ticket.onFinished { replies++ }
        assertFalse(app.dismiss())
        assertTrue(app.markShown())
        now = ticket.deadline - 1
        assertTrue(app.dismiss())
        assertFalse(app.dismiss())
        assertEquals(1, replies)
        assertEquals(PromptResult(PromptOutcome.DISMISSED, PromptSurface.APP), ticket.finalResult())
    }

    @Test fun failedPresentationDoesNotClaimToHaveBeenShown() {
        val t = begin(); val overlay = t.attempt(PromptSurface.OVERLAY)!!; overlay.retire()
        t.unavailable()
        assertEquals(PromptSurface.NONE, t.finalResult().presented)
    }

    @Test fun failedAppFallbackUsesTheOriginalDeadlineOnlyForAPreviouslyShownTicket() {
        for (wasShown in listOf(false, true)) for (offset in listOf(-1L, 0L, 1L)) {
            val ticket = begin("request-$wasShown-$offset")
            val notice = ticket.attempt(PromptSurface.NOTIFICATION)!!
            if (wasShown) assertTrue(notice.markShown())
            notice.retire()
            val app = ticket.attempt(PromptSurface.APP)!!
            now = ticket.deadline + offset
            app.retire()
            ticket.unavailable()
            val presented = if (wasShown) PromptSurface.NOTIFICATION else PromptSurface.NONE
            val expected = if (wasShown && offset >= 0) PromptResult(PromptOutcome.TIMEOUT, presented)
                else PromptResult(PromptOutcome.UNAVAILABLE, presented, "unavailable")
            assertEquals(expected, ticket.finalResult())
        }
    }

    @Test fun callbacksAndRemovalRunOnceDespiteMultipleRetirements() {
        val t = begin(); val p = shown(t); var count = 0; t.onFinished { count++ }
        t.stop(); t.unavailable(); p.dismiss(); now += 60_000; t.check()
        assertEquals(1, count)
        var late = 0; t.onFinished { late++ }; assertEquals(1, late)
    }

    @Test fun activityDetachRetiresOnlyTheStillShownAppDialog() {
        val first = begin("first")
        val overlay = shown(first)
        first.activityDetached()
        assertTrue(overlay.live)
        val pendingApp = first.attempt(PromptSurface.APP)!!
        first.activityDetached()
        assertTrue(pendingApp.markShown())
        first.activityDetached()
        assertEquals(PromptResult(PromptOutcome.STOPPED, PromptSurface.APP, "stale"), first.finalResult())

        val second = begin("second")
        val notice = shown(second, PromptSurface.NOTIFICATION)
        first.activityDetached()
        second.activityDetached()
        assertTrue(notice.live)
    }

    @Test fun expiredDialogDetachKeepsItsTimeoutAndLeavesTheNextTicketAlone() {
        val old = begin("old")
        shown(old, PromptSurface.APP)
        now = old.deadline
        val next = begin("new")
        val dialog = shown(next, PromptSurface.APP)
        old.activityDetached()
        assertEquals(PromptResult(PromptOutcome.TIMEOUT, PromptSurface.APP), old.finalResult())
        assertTrue(dialog.live)
        now = next.deadline
        next.activityDetached()
        assertEquals(PromptResult(PromptOutcome.TIMEOUT, PromptSurface.APP), next.finalResult())
    }

    @Test fun exactPluginOwnerDetachDoesNotCancelAnotherOwner() {
        val t = begin(); arbiter.cancelOwner(Any()); assertTrue(t.live)
        arbiter.cancelOwner(source); assertFalse(t.live)
    }

    @Test fun preToolPromptRetiresWhenFirstNativeTaskStarts() {
        val tasks = PhoneTasks(); val owner = tasks.beforeTaskOwner()!!
        val t = begin { tasks.isCurrent(owner) }; val p = shown(t)
        tasks.begin()
        assertFalse(p.choose(PromptChoice.ALLOW_ONCE))
        assertEquals(PromptOutcome.STOPPED, t.finalResult().outcome)
        assertNull(tasks.beforeTaskOwner())
    }

    @Test fun preToolPromptCanBindWhenTheStatusReportsIdleBeforeTheSweep() {
        var time = 1_000L
        val tasks = PhoneTasks(clock = { time })
        val old = (tasks.begin() as PhoneTasks.Begin.Go).owner
        assertTrue(tasks.confirmIfCurrent(old, "example.app", waiveTask = true))
        val ended = mutableListOf<PhoneTasks.Snapshot>()
        tasks.addListener { ended += it }

        time += tasks.idleMs
        assertTrue(tasks.snapshot().active)
        assertNull(tasks.beforeTaskOwner())
        time++
        assertFalse(tasks.snapshot().active)
        val owner = checkNotNull(tasks.beforeTaskOwner())
        assertEquals(listOf(old.taskId), ended.map { it.id })
        assertFalse(ended.single().active)
        assertFalse(tasks.expireIdle())
        assertTrue(tasks.isCurrent(owner))
        assertFalse(tasks.isCurrent(old))
        assertFalse(tasks.isApproved("example.app"))
        assertFalse(tasks.isWaived)

        val ticket = begin { tasks.isCurrent(owner) }
        assertTrue(shown(ticket).choose(PromptChoice.ALLOW_ONCE))
        assertEquals(PromptOutcome.ALLOW_ONCE, ticket.finalResult().outcome)
        assertFalse(tasks.isApproved("example.app"))
        tasks.begin()
        assertEquals(PromptOutcome.STOPPED, ticket.finalResult().outcome)
    }

    @Test fun preToolPromptCannotAdoptANewLifetimeCreatedByAnIdleListener() {
        var time = 1_000L
        val tasks = PhoneTasks(clock = { time })
        val old = (tasks.begin() as PhoneTasks.Begin.Go).owner
        tasks.addListener { state ->
            if (!state.active && state.id == old.taskId) {
                tasks.begin()
                assertTrue(tasks.finish())
            }
        }
        time += tasks.idleMs + 1
        assertNull(tasks.beforeTaskOwner())
        assertFalse(tasks.snapshot().active)
        assertNotEquals(old.taskId, tasks.snapshot().id)
        assertNotNull(tasks.beforeTaskOwner())
    }

    @Test fun preToolPromptRetiresOnEngineLossEvenWithNoActiveTask() {
        val tasks = PhoneTasks(); val owner = tasks.beforeTaskOwner()!!
        val t = begin { tasks.isCurrent(owner) }; tasks.invalidateOwners()
        assertFalse(t.live); assertEquals("stale", t.finalResult().reason)
    }

    @Test fun stopAndClearDoesNotReviveSameTaskIdPermission() {
        val tasks = PhoneTasks(); tasks.begin(); val owner = tasks.activeOwner()!!
        tasks.stop("stop"); tasks.clearStop()
        assertFalse(tasks.isCurrent(owner)); assertFalse(tasks.confirmIfCurrent(owner, waiveTask = true))
    }

    @Test fun finishedOwnerIsRetiredByNewTaskAndNeverStopsIt() {
        val tasks = PhoneTasks(); tasks.begin(); val old = tasks.finishScope()!!
        tasks.begin(); assertFalse(tasks.isCurrent(old)); assertFalse(tasks.stopIfCurrent(old, "late"))
        assertTrue(tasks.isActive)
    }

    @Test fun queuedDartReplyCannotCarryAllowAfterOwnerReplacement() {
        var current = true; val t = begin { current }; shown(t).choose(PromptChoice.ALLOW_ONCE)
        current = false
        assertEquals(PromptOutcome.STOPPED, t.finalResult().outcome)
    }

    @Test fun timelyChoiceCannotAuthorizeAContinuationAfterTheTotalDeadline() {
        val t = begin(kind = PromptKind.REVIEW); shown(t).choose(PromptChoice.OPEN)
        now += 30_000
        assertEquals(PromptOutcome.TIMEOUT, t.finalResult().outcome)
    }

    @Test fun cancelAfterChoiceStillRevokesQueuedReplyWithoutRetainingBody() {
        val t = begin(); shown(t).choose(PromptChoice.ALLOW_ONCE)
        assertTrue(arbiter.cancel("request"))
        assertEquals(PromptOutcome.STOPPED, t.finalResult().outcome)
        assertEquals("cancelled", t.finalResult().reason)
    }

    @Test fun ownerDetachAfterReviewChoiceRevokesQueuedNavigation() {
        val t = begin(kind = PromptKind.REVIEW); shown(t).choose(PromptChoice.OPEN)
        arbiter.cancelOwner(source)
        assertEquals(PromptOutcome.STOPPED, t.finalResult().outcome)
    }

    @Test fun boundedHistoryEvictionCannotReviveAnUndeliveredChoice() {
        val first = begin(kind = PromptKind.REVIEW); shown(first).choose(PromptChoice.OPEN)
        repeat(64) { index -> shown(begin("next-$index")).choose(PromptChoice.REJECT) }
        assertFalse(arbiter.cancel("request"))
        assertEquals(PromptOutcome.STOPPED, first.finalResult().outcome)
    }

    @Test fun handoffHasNoApprovalActions() {
        val t = begin(kind = PromptKind.HANDOFF); val p = shown(t)
        assertFalse(p.choose(PromptChoice.ALLOW_ONCE)); assertTrue(p.choose(PromptChoice.CONTINUE))
        assertEquals(PromptOutcome.CONTINUE, t.finalResult().outcome)
    }

    @Test fun mainThreadTimeoutRevokesQueuedWork() {
        var effects = 0; val call = MainThreadCall { effects++; true }
        assertNull(call.await(1)); call.run(); assertEquals(0, effects)
    }

    @Test fun completedMainThreadWorkReturnsItsValue() {
        val call = MainThreadCall { "done" }; call.run(); assertEquals("done", call.await(1))
    }

    @Test fun aFingerAuthorizesWhateverItsEventFieldsSay() {
        // #608 (OPPO PJB110) and #296 (realme RMX3706): device -1 and flags 0x800 on a real finger.
        // The policy no longer reads those fields, so such a touch authorizes once the card is armed.
        assertTrue(PromptInputPolicy.allows(1000, 600, live = true, injecting = false, obscured = false))
    }

    @Test fun ourOwnInputAndObscuredTouchesNeverAuthorize() {
        assertFalse(PromptInputPolicy.allows(1000, 600, live = true, injecting = true, obscured = false))
        assertFalse(PromptInputPolicy.allows(1000, 600, live = true, injecting = false, obscured = true))
    }

    @Test fun nothingAuthorizesBeforeArmingOrAfterTheCardEnds() {
        assertFalse(PromptInputPolicy.allows(500, 600, live = true, injecting = false, obscured = false))
        assertFalse(PromptInputPolicy.allows(1000, 600, live = false, injecting = false, obscured = false))
    }
    @Test fun nativeVisualChoiceIsIndependentAndCannotSurviveExpiryOrOwnerReplacement() {
        val tasks = PhoneTasks()
        val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
        val scope = VisualScope.Background("resource", PhoneAppIdentity("example.app", 10123), Any())
        val request = ConfirmRequest("visual", "App", "example.app", false, visualScope = scope)
        val ticket = arbiter.begin(null, tasks, PromptContent(PromptKind.NATIVE_CONFIRM, "visual", request), 30_000) {
            tasks.isCurrent(owner)
        }!!
        val p = shown(ticket, PromptSurface.APP)
        assertFalse(p.choose(PromptChoice.ALLOW_APP))
        assertTrue(p.choose(PromptChoice.ALLOW_VISUAL))
        assertEquals(PromptOutcome.ALLOW_VISUAL, ticket.finalResult().outcome)
        now += 30_001
        assertEquals(PromptOutcome.TIMEOUT, ticket.finalResult().outcome)
        tasks.stop("stop")
        assertEquals(PromptOutcome.STOPPED, ticket.finalResult().outcome)
    }

    @Test fun nativeChoicesFollowTheRoundAndVisualGrants() {
        val scope = VisualScope.Background("resource", PhoneAppIdentity("example.app", 10123), Any())
        val request = ConfirmRequest("visual", "App", "example.app", false, visualScope = scope)
        val content = PromptContent(PromptKind.NATIVE_CONFIRM, "visual", request)
        // 视觉 scope 只提供自己的一次授权，不带普通「本轮允许」。
        assertEquals(listOf(PromptChoice.ALLOW_VISUAL, PromptChoice.ALLOW_ONCE, PromptChoice.REJECT), content.choices)
        assertEquals(listOf(PromptChoice.ALLOW_ONCE, PromptChoice.REJECT), content.notificationChoices)
        // 普通确认 = 允许一次 / 本轮允许 / 取消，通知与完整卡片一致。
        val ordinary = content.copy(native = request.copy(visualScope = null, firstInApp = true))
        assertEquals(listOf(PromptChoice.ALLOW_ONCE, PromptChoice.ALLOW_APP, PromptChoice.REJECT), ordinary.choices)
        assertEquals(ordinary.choices, ordinary.notificationChoices)
        // 单次授权请求（allowRound = false）只有两档。
        val once = content.copy(native = request.copy(visualScope = null, allowRound = false))
        assertEquals(listOf(PromptChoice.ALLOW_ONCE, PromptChoice.REJECT), once.choices)
        assertEquals(once.choices, once.notificationChoices)
        val engine = PromptContent(PromptKind.APPROVAL, "approval")
        assertEquals(listOf(PromptChoice.ALLOW_ONCE, PromptChoice.REJECT), engine.choices)
        assertEquals(engine.choices, engine.notificationChoices)
    }

}
