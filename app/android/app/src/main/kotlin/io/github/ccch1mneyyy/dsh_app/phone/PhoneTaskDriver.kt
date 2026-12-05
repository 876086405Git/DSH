package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDispatch
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait

/** Only ids actually returned to this task lifetime may be used by its model. No image is retained. */
class PhoneTaskObservations(private val tasks: PhoneTasks) {
    private data class Seen(val driver: PhoneDriver, val id: String?, val owner: PhoneTasks.Owner,
                            val previousId: String? = null, val context: Any = Any(), val returnedId: String? = null)
    private data class ObservationScope(val driver: PhoneDriver, val owner: PhoneTasks.Owner, val wait: RuntimeWait)
    // Core may obtain another wrapper for the same driver inside an existing invocation.
    private val observationScope = ThreadLocal<ObservationScope?>()
    private class Reference(val driver: PhoneDriver, val owner: PhoneTasks.Owner,
                            val native: NativeReference, val allowed: () -> Boolean) : NativeReference {
        override val screenId get() = native.screenId
    }
    private val seen = mutableMapOf<PhoneScreen, Seen>()

    fun bind(driver: PhoneDriver, owner: PhoneTasks.Owner): PhoneDriver = object : PhoneDriver by driver {
        init {
            tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val value = seen[driver.screen]
                    if (value == null || value.driver !== driver || value.owner.taskId != owner.taskId ||
                            value.owner.lifecycle != owner.lifecycle) {
                        seen[driver.screen] = Seen(driver, null, owner)
                        tasks.syncVisualScope(owner, driver.screen, null)
                    }
                }
            }
        }
        private val reference = ThreadLocal<Reference?>()
        // Guarded by seen. Only this wrapper's own last observation may need late physical cleanup.
        private var observedVisualId: String? = null
        private fun current() {
            if (!tasks.isCurrent(owner) || Thread.currentThread().isInterrupted) throw InterruptedException()
        }
        private fun taskAllowed(bound: Reference? = reference.get(), admittedContext: Any? = null): Boolean {
            var accepted = false
            tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val value = seen[driver.screen]
                    accepted = !tasks.isPaused && value != null && value.driver === driver &&
                        value.owner.taskId == owner.taskId && value.owner.lifecycle == owner.lifecycle &&
                        (admittedContext == null || value.context === admittedContext)
                }
            }
            return accepted && (bound == null || referenceAllowed(bound))
        }
        private fun referenceAllowed(bound: Reference): Boolean = bound.driver === driver &&
            bound.owner.taskId == owner.taskId && bound.owner.lifecycle == owner.lifecycle && bound.allowed()

        private fun observationWait(): RuntimeWait? = observationScope.get()?.takeIf {
            it.driver === driver && it.owner.taskId == owner.taskId && it.owner.lifecycle == owner.lifecycle
        }?.wait
        private fun <T> withObservationScope(wait: RuntimeWait, block: () -> T): T {
            val previous = observationScope.get()
            observationScope.set(ObservationScope(driver, owner, wait))
            return try { block() } finally {
                if (previous == null) observationScope.remove() else observationScope.set(previous)
            }
        }
        private fun observationContext(id: String, recent: Boolean = false, privateTarget: Boolean = false): Any? {
            var context: Any? = null
            tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val value = seen[driver.screen]
                    if (value != null && value.driver === driver &&
                        (if (recent) value.returnedId == id || value.previousId == id || privateTarget && value.id == id
                         else value.id == id && (value.returnedId == id || privateTarget)) &&
                        value.owner.taskId == owner.taskId && value.owner.lifecycle == owner.lifecycle)
                        context = value.context
                }
            }
            return context
        }
        private fun owns(id: String, recent: Boolean = false, action: Boolean = false,
                         privateFrame: Boolean = false): Boolean {
            val bound = reference.get()
            if (recent && bound != null && (action || bound.screenId == id))
                return bound.screenId == id && referenceAllowed(bound)
            return observationContext(id, recent,
                privateFrame || observationWait()?.allowPrivateTargets == true) != null
        }
        private fun remember(snapshot: ScreenSnapshot): ScreenSnapshot {
            if (Thread.currentThread().isInterrupted) throw InterruptedException()
            // Same order as reads: Tasks -> observation ledger, with owner check and write together.
            var accepted = false
            tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val previous = seen[driver.screen]?.takeIf { it.driver === driver &&
                        it.owner.taskId == owner.taskId && it.owner.lifecycle == owner.lifecycle }
                    if (previous != null) {
                        observedVisualId = snapshot.id.takeUnless { snapshot.hidden }
                        if (snapshot.hidden) seen[driver.screen] = Seen(driver, null, owner)
                        else {
                            seen[driver.screen] = previous.copy(id = snapshot.id)
                        }
                        tasks.syncVisualScope(owner, driver.screen, if (snapshot.hidden) null else driver.visualScope(snapshot.id))
                        accepted = true
                    }
                }
            }
            if (!accepted) throw InterruptedException()
            return snapshot
        }
        private fun result(result: ActionResult): ActionResult {
            current()
            result.screen?.let(::remember)
            return result
        }
        override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
            current()
            return try { remember(driver.observe(detail, image)) } finally { syncCurrentScope() }
        }
        override fun observe(detail: Boolean, image: Boolean, automaticImage: Boolean): ScreenSnapshot {
            current()
            return try { remember(driver.observe(detail, image, automaticImage)) } finally { syncCurrentScope() }
        }
        override fun runtimeFrame(screenId: String): RuntimeFrame? {
            current()
            if (!owns(screenId, recent = true, privateFrame = true)) return null
            // Driver state is read outside Tasks/ledger locks, as with target resolution.
            val frame = driver.runtimeFrame(screenId)
            current()
            return frame?.takeIf { it.snapshot.id == screenId && owns(screenId, recent = true, privateFrame = true) }
        }
        override fun commitReturnedObservation(screenId: String): Boolean {
            if (!tasks.isCurrent(owner) || Thread.currentThread().isInterrupted) return false
            val original = observationContext(screenId, privateTarget = true) ?: return false
            // As with target resolution, a physical driver lock must not be entered under Tasks/ledger locks.
            // Delivery still consumes a public slot when native storage is unavailable; grant issuance remains separate.
            driver.commitReturnedObservation(screenId)
            var committed = false
            tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val value = seen[driver.screen]
                    if (value != null && value.driver === driver && value.id == screenId &&
                        value.owner.taskId == owner.taskId && value.owner.lifecycle == owner.lifecycle &&
                        value.context === original) {
                        seen[driver.screen] = value.copy(returnedId = screenId,
                            previousId = if (value.returnedId == screenId) value.previousId else value.returnedId)
                        committed = true
                    }
                }
            }
            return committed
        }
        override fun returnedObservationContext(screenId: String): Any? = observationContext(screenId, recent = true)
        override fun replaceObservationContext(screenId: String, previousContext: Any): Boolean {
            var replaced = false
            tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val value = seen[driver.screen]
                    if (value != null && value.driver === driver && value.id == screenId &&
                        value.owner.taskId == owner.taskId && value.owner.lifecycle == owner.lifecycle &&
                        value.context === previousContext) {
                        seen[driver.screen] = Seen(driver, screenId, owner)
                        // A newly readable capture does not inherit any confirmation from the revoked context.
                        tasks.syncVisualScope(owner, driver.screen, null)
                        tasks.syncVisualScope(owner, driver.screen, driver.visualScope(screenId))
                        replaced = true
                    }
                }
            }
            return replaced
        }
        override fun nativeReference(screenId: String, allowed: () -> Boolean): NativeReference? {
            current()
            val original = observationContext(screenId, recent = true) ?: return null
            fun live(): Boolean {
                var matched = false
                tasks.runIfCurrent(owner) {
                    synchronized(seen) {
                        val value = seen[driver.screen]
                        matched = !tasks.isPaused && value != null && value.driver === driver &&
                            value.owner.taskId == owner.taskId && value.owner.lifecycle == owner.lifecycle &&
                            value.context === original
                    }
                }
                return matched && !Thread.currentThread().isInterrupted && allowed()
            }
            if (!live()) return null
            val native = driver.nativeReference(screenId, ::live) ?: return null
            current()
            return if (native.screenId == screenId && live()) Reference(driver, owner, native, ::live) else null
        }
        override fun forgetObservations() {
            // A retired wrapper cannot revoke a replacement driver's or owner's observation.
            tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val value = seen[driver.screen]
                    if (value != null && value.driver === driver && value.owner.taskId == owner.taskId &&
                        value.owner.lifecycle == owner.lifecycle) {
                        seen[driver.screen] = Seen(driver, null, owner)
                        tasks.syncVisualScope(owner, driver.screen, null)
                    }
                }
            }
        }
        override fun runtimeBaseline(): RuntimeFrame? {
            current()
            if (!taskAllowed()) throw InterruptedException()
            return try { driver.runtimeBaseline().also { current(); if (!taskAllowed()) throw InterruptedException() } }
            finally { syncCurrentScope() }
        }
        private fun ownedWait(wait: RuntimeWait, bound: Reference? = null) = wait.copy(
            nativeReference = bound?.native,
            remainingMs = { if (taskAllowed(bound) && !Thread.currentThread().isInterrupted) wait.remainingMs() else 0L },
            condition = wait.condition?.let { condition -> { frame: RuntimeFrame ->
                current()
                if (!taskAllowed(bound)) throw InterruptedException()
                condition(frame)
            } },
            onBeforeDispatch = wait.onBeforeDispatch?.let { accept -> { frame: RuntimeFrame? ->
                current()
                if (!taskAllowed(bound)) throw InterruptedException()
                accept(frame)
            } },
            onLocalAction = wait.onLocalAction?.let { detect -> { frame: RuntimeFrame ->
                current()
                if (!taskAllowed(bound)) throw InterruptedException()
                detect(frame).also { current(); if (!taskAllowed(bound)) throw InterruptedException() }
            } },
        )
        override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T): RuntimeDriverResult<T> {
            current()
            if (!taskAllowed()) throw InterruptedException()
            val request = wait
            val bound = request.nativeReference?.let { it as? Reference
                ?: throw InterruptedException() }
            if (bound != null && !referenceAllowed(bound)) throw InterruptedException()
            val previous = reference.get()
            if (bound == null) reference.remove() else reference.set(bound)
            return try {
                withObservationScope(request) {
                    driver.withRuntimeWait(ownedWait(request, bound), block).also { current() }
                }
            } finally {
                if (previous == null) reference.remove() else reference.set(previous)
                syncCurrentScope()
            }
        }
        override fun awaitRuntime(wait: RuntimeWait): RuntimeDispatch? {
            current()
            if (!taskAllowed()) throw InterruptedException()
            val request = wait
            return try {
                withObservationScope(request) {
                    val result = driver.awaitRuntime(ownedWait(request))
                    current()
                    result?.frame?.snapshot?.let(::remember)
                    result
                }
            } finally { syncCurrentScope() }
        }
        private fun visualPublication(screenId: String, accept: Boolean) {
            current()
            if (!tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val value = seen[driver.screen]
                    if (value != null && value.driver === driver && value.id == screenId &&
                        value.owner.taskId == owner.taskId && value.owner.lifecycle == owner.lifecycle) {
                        // Memory only; Tasks -> ledger -> driver state.
                        if (accept) driver.acceptVisualObservation(screenId) else driver.rejectVisualObservation(screenId)
                        tasks.syncVisualScope(owner, driver.screen, driver.visualScope(screenId))
                        if (!accept) observedVisualId = null
                    } else if (!accept && value != null && value.driver !== driver &&
                        value.owner.taskId == owner.taskId && value.owner.lifecycle == owner.lifecycle &&
                        observedVisualId == screenId) {
                        observedVisualId = null
                        driver.rejectVisualObservation(screenId)
                    }
                }
            }) throw InterruptedException()
        }
        override fun acceptVisualObservation(screenId: String) = visualPublication(screenId, true)
        override fun rejectVisualObservation(screenId: String) = visualPublication(screenId, false)
        private fun syncCurrentScope() {
            tasks.runIfCurrent(owner) {
                synchronized(seen) {
                    val value = seen[driver.screen]
                    if (value == null || value.driver === driver && value.owner.taskId == owner.taskId &&
                            value.owner.lifecycle == owner.lifecycle) {
                        tasks.syncVisualScope(owner, driver.screen, value?.id?.let(driver::visualScope))
                    }
                }
            }
        }
        override fun visualScope(screenId: String): VisualScope? {
            current()
            return if (owns(screenId)) driver.visualScope(screenId) else null
        }
        override fun coordinateTarget(action: PhoneAction.TapXY): VisualTarget? {
            current()
            if (!owns(action.screenId)) return null
            val target = try { driver.coordinateTarget(action) } finally { syncCurrentScope() }
            current()
            return target?.takeIf { owns(action.screenId) && (it.scope == null || driver.visualScope(action.screenId) == it.scope) }
        }
        override fun target(screenId: String, elementId: Int): TargetInfo? {
            current()
            return try { if (owns(screenId, recent = true, action = true)) driver.target(screenId, elementId) else null } finally { syncCurrentScope() }
        }
        override fun resolveTarget(screenId: String, elementId: Int): Either<ActionResult, TargetInfo> =
            resolveOwnedTarget(screenId) { driver.resolveTarget(screenId, elementId) }

        override fun resolveTarget(screenId: String, elementId: Int, direction: PhoneAction.Direction): Either<ActionResult, TargetInfo> =
            resolveOwnedTarget(screenId) { driver.resolveTarget(screenId, elementId, direction) }

        private fun resolveOwnedTarget(screenId: String, lookup: () -> Either<ActionResult, TargetInfo>): Either<ActionResult, TargetInfo> {
            current()
            return try {
                if (!owns(screenId, recent = true, action = true)) Either.Left(ActionResult(false, "", staleSnapshot = true))
                else when (val resolved = lookup()) {
                    is Either.Left -> Either.Left(result(resolved.value))
                    is Either.Right -> resolved.also { current() }
                }
            } finally { syncCurrentScope() }
        }
        override fun prepareFocusInput(screenId: String): Either<String, FocusInput> {
            current()
            if (!owns(screenId)) return Either.Left("这个屏幕编号不属于本任务的当前观察，请重新 screen。") // l10n:keep agent focus result
            // Capturing nodes or an input connection must never run under Tasks or ledger locks.
            val prepared = driver.prepareFocusInput(screenId)
            if (prepared is Either.Left) { current(); syncCurrentScope(); return prepared }
            val original = (prepared as Either.Right).value
            var handedOff = false
            try {
                syncCurrentScope()
                current()
                if (!owns(screenId))
                    return Either.Left("准备输入期间观察已经改变，没有输入；请重新 screen。") // l10n:keep agent focus result
                val bound = object : FocusInput by original {
                    override fun perform(text: String, allowed: () -> Boolean): ActionResult {
                        current()
                        if (!owns(screenId)) return ActionResult(false, "原焦点观察已经改变，没有输入；请重新 screen。") // l10n:keep agent focus result
                        return try {
                            result(original.perform(text) { taskAllowed() && owns(screenId) && allowed() })
                        } finally { syncCurrentScope() }
                    }
                }
                handedOff = true
                return Either.Right(bound)
            } finally {
                if (!handedOff) original.close()
            }
        }
        override fun prepareSkillReplayStep(step: SkillReplayStep): Either<String, SkillReplayPlan> {
            current()
            if (!taskAllowed()) return Either.Left("当前任务已暂停，未准备路线动作。") // l10n:keep
            val prepared = driver.prepareSkillReplayStep(step)
            if (prepared is Either.Left) { current(); syncCurrentScope(); return prepared }
            val original = (prepared as Either.Right).value
            var handedOff = false
            try {
                current()
                if (!taskAllowed()) return Either.Left("当前任务已暂停，未准备路线动作。") // l10n:keep
                val bound = object : SkillReplayPlan by original {
                    override val dispatchUncertain: Boolean get() = original.dispatchUncertain
                    override fun perform(allowed: () -> Boolean): ActionResult {
                        current()
                        return try {
                            val value = original.perform { taskAllowed() && allowed() }
                            current()
                            value // Private route evidence is not a model-returned observation/ledger grant.
                        }
                        finally { syncCurrentScope() }
                    }
                }
                handedOff = true
                return Either.Right(bound)
            } finally { if (!handedOff) original.close() }
        }
        override fun perform(action: PhoneAction): ActionResult = perform(action) { true }
        override fun perform(action: PhoneAction, allowed: () -> Boolean): ActionResult =
            perform(action, allowed, null) { true }
        override fun perform(action: PhoneAction, allowed: () -> Boolean,
                             coordinateAdmission: ((() -> Boolean) -> Boolean)?): ActionResult =
            perform(action, allowed, coordinateAdmission) { true }
        override fun perform(action: PhoneAction, allowed: () -> Boolean,
                             coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                             actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult {
            current()
            val recent = action is PhoneAction.Tap || action is PhoneAction.Type ||
                action is PhoneAction.Scroll && action.elementId != null
            val bound = reference.get()
            val admittedContext = if (recent && bound == null) observationContext(action.screenId, recent = true,
                privateTarget = observationWait()?.allowPrivateTargets == true) else null
            if (recent && bound == null && admittedContext == null || bound != null && !recent ||
                action !is PhoneAction.Key && !owns(action.screenId, recent, action = true)) {
                // l10n:keep agent observation ownership result
                return ActionResult(false, "这个屏幕编号不属于本任务的当前观察。请本任务重新 screen，不要使用另一对话的编号。")
            }
            return try {
                result(driver.perform(action, { taskAllowed(bound, admittedContext) && allowed() }, { claim ->
                    var committed = false
                    tasks.runIfCurrent(owner) {
                        if (!tasks.isPaused && taskAllowed(bound, admittedContext) && allowed())
                            committed = coordinateAdmission?.invoke(claim) ?: claim()
                    }
                    committed
                }, { sources -> taskAllowed(bound, admittedContext) && actionSourcesAllowed(sources) }))
            } finally { syncCurrentScope() }
        }
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult =
            collect(screenId, listElementId, maxPages, until) { true }
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?, allowed: () -> Boolean): CollectResult =
            collect(screenId, listElementId, maxPages, until, allowed) { true }
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                             allowed: () -> Boolean, canRead: (String?) -> Boolean): CollectResult =
            collect(screenId, listElementId, maxPages, until, allowed, canRead) { true }
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                             allowed: () -> Boolean, canRead: (String?) -> Boolean,
                             scrollSourcesAllowed: (Set<String>) -> Boolean): CollectResult {
            current()
            val bound = reference.get()
            val admittedContext = if (bound == null) observationContext(screenId, recent = true,
                privateTarget = observationWait()?.allowPrivateTargets == true) else null
            if (bound == null && admittedContext == null || !owns(screenId, recent = true, action = true))
                return CollectResult(emptyList(), 0, "屏幕编号不属于本任务，请重新 screen", null, rejection = CollectRejection.INVALID_TARGET) // l10n:keep agent observation ownership result
            return try {
                val result = driver.collect(screenId, listElementId, maxPages, until,
                    { taskAllowed(bound, admittedContext) && allowed() },
                    { pkg -> taskAllowed(bound, admittedContext) && canRead(pkg) },
                    { sources -> taskAllowed(bound, admittedContext) && scrollSourcesAllowed(sources) })
                current()
                result.screen?.let(::remember)
                result
            } finally { syncCurrentScope() }
        }
        override fun open(target: PhoneAppIdentity): ActionResult = open(target) { true }
        override fun open(target: PhoneAppIdentity, allowed: () -> Boolean): ActionResult {
            current()
            return try { result(driver.open(target) { taskAllowed() && allowed() }) } finally { syncCurrentScope() }
        }
        override fun foregroundPackage(): String? {
            current()
            return try { driver.foregroundPackage() } finally { syncCurrentScope() }
        }
    }
}
