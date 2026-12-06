package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import java.time.ZoneId

/** The same synthetic device, gate, clock and completion checks for each model transport. */
internal class PhoneBenchmarkFixture(
    private val scenario: BenchmarkScenario,
    waitPolicy: BenchmarkWaitPolicy,
) : AutoCloseable {
    val clock = BenchmarkClock()
    val driver = ScriptedPhoneDriver(clock, scenario.initial, scenario.transitions, waitPolicy, scenario.screen)
    val tasks = PhoneTasks(clock = { clock.now })
    private var confirmations = 0
    private var userWait = 0L
    private var handoffs = 0
    private val confirmationRequests = mutableListOf<ConfirmRequest>()
    private val handoffRequests = mutableListOf<Pair<String, Long>>()
    private val gate = object : UserGate {
        override fun confirm(request: ConfirmRequest): Decision {
            // Each run owns a different task; compare the person's actual prompt and options.
            confirmationRequests += request.copy(owner = null)
            val index = confirmations++
            val delay = scenario.confirmationDelays.getOrElse(index) { 0L }
            userWait += delay
            clock.advance(delay, "user_wait")
            return scenario.confirmationDecisions.getOrElse(index) { Decision.ALLOW_APP_FOR_TASK }
        }
        override fun handoff(reason: String, timeoutMs: Long): HandoffResult {
            handoffRequests += reason to timeoutMs
            val handoff = scenario.handoffs.getOrNull(handoffs++) ?: error("Unexpected handoff")
            check(handoff.delayMs in 0..timeoutMs)
            userWait += handoff.delayMs
            clock.advance(handoff.delayMs, "user_wait")
            driver.afterUser(handoff.next)
            return handoff.result
        }
        override fun status(text: String?) {}
    }
    private val app = AppEntry(DeviceFrame.LABEL, PhoneAppIdentity(DeviceFrame.PACKAGE, 10001))
    private val system = object : SystemApi {
        override fun apps() = listOf(app)
        override fun isInstalled(pkg: String) = pkg == app.packageName
        override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = Either.Right(object : SystemLaunch {
            override val target = SystemTarget.Known(app)
            override val packageName = app.packageName
        })
        override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("No URL script")
        override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("No intent script")
        override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult {
            check(dispatch.commitStart())
            driver.launch()
            return SysResult(true, "Fixture open accepted.", plan.target)
        }
        override fun notify(title: String, text: String): SysResult = error("No notification script")
        override fun clipboardSet(text: String): SysResult = error("No clipboard script")
        override fun clipboardGet(): SysResult = error("No clipboard script")
    }
    val worker = SerialWorker("phone-benchmark", { clock.now }, { it.await(); true })
    val env = object : PhoneEnv {
        override fun enabled() = true
        // Keep the fixed single-action scripts as the historical control without automatic dismissal.
        override fun policies() = PhonePolicies(autoDismissEnabled = false)
        override fun isLocked() = false
        override fun nowMs() = clock.now
        override fun gate() = gate
        override fun driver(screen: PhoneScreen) = driver.takeIf { screen == scenario.screen }
        override fun a11yState() = A11yState.CONNECTED
        override fun backgroundUnavailable() = "No background fixture"
        override fun system() = system
        override fun zone() = ZoneId.of("UTC")
        override fun notifyFix(kind: String) = error("Unexpected unavailable device")
        override fun sleep(ms: Long) = clock.waitFor(ms)
    }
    val core = createCore(tasks)

    fun createCore(tasks: PhoneTasks) = PhoneCore(env, tasks, ActionLog(clock = { clock.now }), worker)

    fun finish(modelCalls: Int, outputChars: Long): BenchmarkRow {
        driver.assertFinished()
        check(confirmations >= scenario.confirmationDelays.size) { "An expected confirmation was not reached" }
        if (scenario.confirmationDecisions.isNotEmpty()) check(confirmations == scenario.confirmationDecisions.size)
        check(handoffs == scenario.handoffs.size) { "An expected handoff was not reached" }
        return BenchmarkRow(scenario.id, modelCalls, driver.screenReads, clock.waitMs, outputChars,
            userWait, clock.now - 1, confirmations, driver.captureNodes, driver.actions, handoffs,
            driver.ocrCalls, clock.deliveredEvents(), confirmationRequests.toList(), handoffRequests.toList(), clock.timeTotals())
    }

    override fun close() { worker.shutdown() }
}
