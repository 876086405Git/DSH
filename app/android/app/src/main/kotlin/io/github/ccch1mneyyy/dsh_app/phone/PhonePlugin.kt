package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.root.RootAccessGate
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundPreview
import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillDrafts
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillReplaySelections
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillReplayApps
import io.github.ccch1mneyyy.dsh_app.phone.trace.PhoneTraceSelfCheck
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController
import io.github.ccch1mneyyy.dsh_app.runtime.PhoneSkillBundleReader
import io.github.ccch1mneyyy.dsh_app.phone.a11y.OverlayPrefs
import io.github.ccch1mneyyy.dsh_app.notify.LiveActivity
import io.github.ccch1mneyyy.dsh_app.phone.background.PrivilegedActionGate
import io.github.ccch1mneyyy.dsh_app.phone.trace.PhoneTraceChannel
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.concurrent.Executors

/**
 * Flutter bridge for phone control: MethodChannel `dsh/phone`, EventChannel `dsh/phone/events`.
 * Anything that may block runs off the main thread.
 */
class PhonePlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler, EventChannel.StreamHandler, PluginRegistry.NewIntentListener {
    private lateinit var methods: MethodChannel
    private lateinit var settingsObservingChannel: MethodChannel
    private lateinit var operatorChannel: MethodChannel
    private var operatorClient: PhoneOperatorBridge.Client? = null
    private lateinit var events: EventChannel
    private lateinit var previewEvents: EventChannel
    private var messenger: BinaryMessenger? = null
    private var traceMethodChannel: MethodChannel? = null
    private val previewOwner = Any()
    private val settingsObserverOwner = Any()
    private var settingsObserving = false
    private var previewTaskId: Long? = null
    private var previewSink: EventChannel.EventSink? = null
    private var previewLifecycleRegistered = false
    private val previewLifecycle = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityPaused(host: Activity) {
            if (activity?.activity === host) boundControl?.removePreviewConsumerIfInitialized(previewOwner)
        }
        override fun onActivityResumed(host: Activity) {
            if (activity?.activity === host) attachPreviewConsumer()
        }
        override fun onActivityCreated(host: Activity, state: Bundle?) {}
        override fun onActivityStarted(host: Activity) {}
        override fun onActivityStopped(host: Activity) {}
        override fun onActivitySaveInstanceState(host: Activity, state: Bundle) {}
        override fun onActivityDestroyed(host: Activity) {}
    }
    private lateinit var appContext: Context
    private var boundControl: PhoneControl? = null
    private var companion: CompanionPhoneBridge? = null
    private var companionScreen: CompanionScreenBridge? = null
    private var traceChannel: PhoneTraceChannel? = null
    private var activity: ActivityPluginBinding? = null
    private var sink: ((Map<String, Any?>) -> Unit)? = null
    private var sinkGen = 0L
    private val main = Handler(Looper.getMainLooper())
    private val io by lazy { Executors.newSingleThreadExecutor { r -> Thread(r, "dsh-phone-plugin").apply { isDaemon = true } } }
    private val controlIo by lazy { Executors.newSingleThreadExecutor { r -> Thread(r, "dsh-phone-control").apply { isDaemon = true } } }
    @Volatile private var promptOwner = Any()
    @Volatile private var attached = false
    @Volatile private var skillClient: PhoneSkillDrafts.Client? = null
    private class SkillInspection(val client: PhoneSkillDrafts.Client, val epoch: Long,
        val origin: RuntimeController.PhoneSkillOrigin, val bundle: PhoneSkillBundleReader.Read.Accepted,
        val choices: List<PhoneSkillReplayApps.Choice>)
    private var skillInspection: SkillInspection? = null
    private var skillSelectionRequest = Any()
    private val privilegedActions = PrivilegedActionGate()

    private val control: PhoneControl get() = ensureControl()

    private fun bindControl(ctrl: PhoneControl): PhoneControl {
        boundControl?.let { return it }
        boundControl = ctrl
        skillClient = ctrl.skillDrafts.attachClient()
        companion = CompanionPhoneBridge(ctrl, main, io, controlIo) { attached }
        if (settingsObserving) ctrl.setSettingsObserving(settingsObserverOwner, true)
        activity?.activity?.let { ctrl.prompts.attachActivity(promptOwner, it) }
        return ctrl
    }

    private fun ensureControl(): PhoneControl =
        boundControl ?: bindControl(PhoneControl.get(appContext))

    private fun ensureCompanionScreen(): CompanionScreenBridge {
        companionScreen?.let { return it }
        val target = checkNotNull(messenger)
        return CompanionScreenBridge(appContext, ensureControl(), target).also { companionScreen = it }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        // Register in-memory activity visibility tracking before MainActivity.onResume() so lazy PhoneControl never misses foreground state.
        (appContext as? Application)?.let(AppVisibility::register)
        messenger = binding.binaryMessenger
        promptOwner = Any()
        attached = true
        methods = MethodChannel(binding.binaryMessenger, "dsh/phone").also { it.setMethodCallHandler(this) }
        settingsObservingChannel = MethodChannel(binding.binaryMessenger, SETTINGS_OBSERVING_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method != "setSettingsObserving") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val observing = call.argument<Boolean>("observing") == true
                settingsObserving = observing
                if (observing) {
                    val existing = boundControl ?: PhoneControl.peek()
                    if (existing != null) {
                        bindControl(existing).setSettingsObserving(settingsObserverOwner, true)
                    } else {
                        io.execute {
                            val ctrl = PhoneControl.get(appContext)
                            main.post {
                                if (attached) {
                                    bindControl(ctrl)
                                    ctrl.setSettingsObserving(settingsObserverOwner, settingsObserving)
                                }
                            }
                        }
                    }
                } else {
                    (boundControl ?: PhoneControl.peek())?.setSettingsObserving(settingsObserverOwner, false)
                }
                result.success(null)
            }
        }
        attachOperator(binding)
        attachCompanionScreenLazy(binding)
        attachTraceLazy(binding)
        events = EventChannel(binding.binaryMessenger, "dsh/phone/events").also { it.setStreamHandler(this) }
        previewEvents = EventChannel(binding.binaryMessenger, "dsh/phone/preview").also { channel ->
            channel.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    boundControl?.removePreviewConsumerIfInitialized(previewOwner)
                    previewTaskId = null
                    previewSink = null
                    val taskId = ((arguments as? Map<*, *>)?.get("taskId") as? Number)?.toLong()
                    if (taskId == null || taskId <= 0) {
                        events.error("invalid_task", "A current task ID is required", null)
                        return
                    }
                    if (!previewLifecycleRegistered) {
                        (appContext as Application).registerActivityLifecycleCallbacks(previewLifecycle)
                        previewLifecycleRegistered = true
                    }
                    previewTaskId = taskId
                    previewSink = events
                    attachPreviewConsumer()
                }
                override fun onCancel(arguments: Any?) {
                    boundControl?.removePreviewConsumerIfInitialized(previewOwner)
                    previewTaskId = null
                    previewSink = null
                }
            })
        }
        // Only warm PhoneControl/kept channels off-main when Phone Control is enabled.
        PhoneControl.prewarmIfEnabled(appContext) { ctrl ->
            main.post { if (attached) bindControl(ctrl) }
        }
    }

    private fun attachCompanionScreenLazy(binding: FlutterPlugin.FlutterPluginBinding) {
        val target = binding.binaryMessenger
        target.setMessageHandler(COMPANION_SCREEN_CHANNEL) { message, reply ->
            if (!attached) {
                reply.reply(null)
                return@setMessageHandler
            }
            var realHandler: BinaryMessenger.BinaryMessageHandler? = null
            val capture = object : BinaryMessenger by target {
                override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {
                    if (channel == COMPANION_SCREEN_CHANNEL) realHandler = handler
                    target.setMessageHandler(channel, handler)
                }
            }
            companionScreen = CompanionScreenBridge(appContext, ensureControl(), capture)
            val handler = realHandler
            if (handler != null) handler.onMessage(message, reply) else reply.reply(null)
        }
    }

    private fun attachTraceLazy(binding: FlutterPlugin.FlutterPluginBinding) {
        val target = binding.binaryMessenger
        val channel = MethodChannel(target, TRACE_CHANNEL)
        traceMethodChannel = channel
        channel.setMethodCallHandler { call, result ->
            if (!attached) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val ctrl = ensureControl()
            traceMethodChannel = null
            val real = PhoneTraceChannel(target, main, ctrl.traceIo, ctrl::traceRecords, ctrl.traceSelfCheck::read)
            traceChannel = real
            // Dispatch this first call through the exact same trace logic.
            if (call.method !in setOf("list", "read", "readSelfCheck")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val idKey = if (call.method == "readSelfCheck") "run_handle" else "trace_id"
            val id = (call.arguments as? Map<*, *>)?.get(idKey) as? String
            if (call.method != "list" && id == null) {
                result.error("invalid_trace", "A trace ID is required", null)
                return@setMethodCallHandler
            }
            ctrl.traceIo.execute {
                val value = runCatching {
                    if (call.method == "readSelfCheck") ctrl.traceSelfCheck.read(checkNotNull(id))
                    else {
                        val records = ctrl.traceRecords()
                        if (call.method == "list") records.map { record -> record.filterKeys { it in TRACE_SUMMARY } }
                        else records.firstOrNull { it["trace_id"] == id }
                    }
                }
                main.post {
                    if (attached) value.fold(result::success) { result.error("trace_read_failed", "Could not read phone counters", null) }
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        sinkGen++
        settingsObserving = false
        settingsObservingChannel.setMethodCallHandler(null)
        val ctrl = boundControl
        boundControl = null
        if (ctrl != null) {
            ctrl.setSettingsObserving(settingsObserverOwner, false)
            ctrl.stopSelfChecks(promptOwner)
            operatorClient?.let { ctrl.operatorBridge.detach(it) }
            skillClient?.let { ctrl.skillReplaySelections.retireClient(it); ctrl.skillDrafts.retireClient(it) }
            ctrl.removePreviewConsumerIfInitialized(previewOwner)
            ctrl.cancelUnwantedBackgroundPendingIfInitialized()
            ctrl.prompts.detachOwner(promptOwner)
            sink?.let { ctrl.removeSink(it) }
        }
        operatorClient = null
        operatorChannel.setMethodCallHandler(null)
        companion?.detach()
        companion = null
        companionScreen?.close() ?: messenger?.setMessageHandler(COMPANION_SCREEN_CHANNEL, null)
        companionScreen = null
        traceChannel?.close()
        traceChannel = null
        traceMethodChannel?.setMethodCallHandler(null)
        traceMethodChannel = null
        messenger = null
        skillSelectionRequest = Any()
        skillInspection = null
        skillClient = null
        if (previewLifecycleRegistered) {
            (appContext as Application).unregisterActivityLifecycleCallbacks(previewLifecycle)
            previewLifecycleRegistered = false
        }
        previewTaskId = null
        previewSink = null
        previewEvents.setStreamHandler(null)
        activity?.removeOnNewIntentListener(this)
        activity = null
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding
        binding.addOnNewIntentListener(this)
        val intent = binding.activity.intent
        val existing = boundControl ?: PhoneControl.peek()
            ?: if (intent?.action == PHONE_PROMPT_ACTION) PhoneControl.get(appContext) else null
        if (existing != null) {
            val ctrl = bindControl(existing)
            ctrl.prompts.attachActivity(promptOwner, binding.activity)
            if (intent != null) ctrl.prompts.handleOpenIntent(intent)
        }
        attachPreviewConsumer()
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        val ctrl = boundControl
        ctrl?.stopTraceSelfCheckIfInitialized(promptOwner)
        ctrl?.removePreviewConsumerIfInitialized(previewOwner)
        activity?.removeOnNewIntentListener(this)
        ctrl?.prompts?.attachActivity(promptOwner, null)
        activity = null
    }

    private fun attachPreviewConsumer() {
        val taskId = previewTaskId ?: return
        val events = previewSink ?: return
        val host = activity?.activity ?: return
        if (attached && AppVisibility.isResumed(host)) {
            control.preview.addConsumer(previewOwner, taskId, BackgroundPreview.ConsumerKind.APP_DIALOG) { events.success(it) }
        }
    }

    override fun onNewIntent(intent: Intent): Boolean {
        if (!attached) return false
        val existing = boundControl ?: PhoneControl.peek()
        val ctrl = when {
            existing != null -> bindControl(existing)
            intent.action == PHONE_PROMPT_ACTION -> ensureControl()
            else -> return false
        }
        return ctrl.prompts.handleOpenIntent(intent)
    }

    /** Runs [block] on the plugin thread and answers on the main thread. */
    private fun async(result: MethodChannel.Result, shortControl: Boolean = false, block: () -> Any?) {
        (if (shortControl) controlIo else io).execute {
            val value = try {
                Result.success(block())
            } catch (e: Throwable) {
                Result.failure(e)
            }
            complete(result, value)
        }
    }

    /** Both async control work and the status capture lane finish on the original main handler. */
    private fun complete(result: MethodChannel.Result, value: Result<Any?>) {
        main.post {
            value.fold(
                onSuccess = { result.success(it) },
                onFailure = { result.error("phone_failed", it.message ?: it.javaClass.simpleName, null) },
            )
        }
    }

    private fun startActivity(intent: Intent): Boolean {
        val host = activity?.activity
        return try {
            if (host != null) host.startActivity(intent) else appContext.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun attachOperator(binding: FlutterPlugin.FlutterPluginBinding) {
        val channel = MethodChannel(binding.binaryMessenger, "dsh/phone/operator")
        val client = object : PhoneOperatorBridge.Client {
            override fun start(arguments: Map<String, Any?>, complete: (Any?) -> Unit) {
                main.post {
                    val bridge = boundControl?.operatorBridge
                    val id = arguments.getValue("invocation") as String
                    val remaining = if (attached && operatorClient === this && bridge != null) bridge.startBudgetMs(this, id) else null
                    if (remaining == null) {
                        complete(null)
                        return@post
                    }
                    try {
                        val current = arguments + ("deadlineRemainingMs" to remaining)
                        channel.invokeMethod("operatorStart", current, object : MethodChannel.Result {
                            override fun success(value: Any?) = complete(value)
                            override fun notImplemented() = complete(null)
                            override fun error(code: String, message: String?, details: Any?) = complete(null)
                        })
                    } catch (_: RuntimeException) { complete(null) }
                }
            }
            override fun cancel(invocation: String) {
                main.post { channel.invokeMethod("operatorCancel", mapOf("invocation" to invocation)) }
            }
        }
        operatorClient = client
        operatorChannel = channel
        channel.setMethodCallHandler { call, result ->
            // Register once after Dart has installed its handler. A cold engine must not read a screen.
            if (call.method == "operatorReady") {
                val ready = attached && operatorClient === client && call.argument<Boolean>("ready") != false
                if (ready) ensureControl().operatorBridge.attach(client)
                else (boundControl ?: PhoneControl.peek())?.operatorBridge?.detach(client)
                result.success(ready)
                return@setMethodCallHandler
            }
            if (call.method != "operatorStep" && call.method != "operatorAbort") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bridge = ensureControl().operatorBridge
            val id = call.argument<String>("invocation")
            if (call.method == "operatorAbort") {
                result.success(id != null && bridge.abort(client, id))
                return@setMethodCallHandler
            }
            val name = call.argument<String>("name")
            val args = call.argument<Map<String, Any?>>("arguments")
            if (id == null || name == null || args == null) { result.error("invalid_step", null, null); return@setMethodCallHandler }
            bridge.step(client, id, name, args) { value ->
                val output = PhoneOperatorBridge.output(value, name)
                main.post { result.success(output) }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method.startsWith("companionPhone")) {
            ensureControl()
            if (companion?.handle(call, result) == true) return
        }
        when (call.method) {
            "companionScreenState" -> {
                val screen = ensureCompanionScreen()
                val args = call.arguments as? Map<*, *>
                if (args?.get("op") == "finish") async(result) { screen.state(args) }
                else result.success(screen.state(args))
            }
            "companionScreenSample" -> {
                val screen = ensureCompanionScreen()
                async(result) { screen.sample(call.arguments as? Map<*, *>) }
            }
            "status" -> {
                val existing = boundControl ?: PhoneControl.peek()
                if (existing != null) {
                    bindControl(existing).status { complete(result, it) }
                } else {
                    io.execute {
                        val ctrl = PhoneControl.get(appContext)
                        main.post { if (attached) bindControl(ctrl) }
                        ctrl.status { complete(result, it) }
                    }
                }
            }
            "setCompanionSessions" -> result.success(control.setCompanionSessions((call.arguments as? Map<*, *>)?.get("ids")))
            "androidShellStatus" -> async(result, shortControl = true) { control.shell.status() }
            "configureAndroidShell" -> {
                val args = call.arguments as? Map<*, *>
                val enabled = args?.get("enabled") as? Boolean
                val backend = args?.get("backend") as? String
                if (args?.keys != setOf("enabled", "backend") || enabled == null || backend !in setOf("shizuku", "adb", "root")) {
                    result.success(mapOf("ok" to false, "errorCode" to "invalidArguments"))
                } else if (enabled && !control.isEnabled()) {
                    result.success(mapOf("ok" to false, "errorCode" to "disabled"))
                } else if (enabled && backend == "root" && !RootAccessGate.get(appContext).refresh().unlocked) {
                    result.success(mapOf("ok" to false, "errorCode" to "rootPluginRequired"))
                } else async(result, shortControl = true) { control.shell.configure(enabled, backend!!) }
            }
            "androidShellRequestPermission" -> async(result) { control.shell.requestShizukuPermission() }
            "androidShellStartPairing" -> async(result) { control.shell.startAdbPairing() }
            "androidShellPair" -> {
                val args = call.arguments as? Map<*, *>
                val code = args?.get("code") as? String
                val port = args?.get("port") as? Int
                if (args == null || args.keys.any { it !in setOf("code", "port") } || code == null ||
                    args["port"] != null && port == null) result.success(mapOf("ok" to false, "errorCode" to "invalidArguments"))
                else async(result) { control.shell.pairAdb(code, port) }
            }
            "androidShellConnect" -> {
                val args = call.arguments as? Map<*, *>
                val port = args?.get("port") as? Int
                if (call.arguments != null && (args == null || args.keys.any { it != "port" } ||
                    args["port"] != null && port == null)) result.success(mapOf("ok" to false, "errorCode" to "invalidArguments"))
                else async(result) { control.shell.connect(port) }
            }
            "androidShellStop" -> { control.shell.cancelAll(); result.success(true) }
            "acknowledgeTaskInterruption" -> async(result) {
                (call.argument<Any?>("batchToken") as? String)?.let(control::acknowledgeTaskInterruption) == true
            }
            "retryTaskInterruptionStorage" -> async(result) { control.retryTaskInterruptionStorage() }
            "startPhoneSelfCheck", "phoneSelfCheckStatus", "cancelPhoneSelfCheck" -> selfCheckCall(call, result)
            "startPhoneTraceSelfCheck", "cancelPhoneTraceSelfCheck" -> traceSelfCheckCall(call, result)
            "setBackgroundParallelLimit" -> async(result, shortControl = true) {
                val args = call.arguments as? Map<*, *>
                control.setBackgroundParallelLimit(if (args != null && args.keys == setOf("limit")) args["limit"] else null)
            }
            "setBackgroundViewport" -> async(result, shortControl = true) {
                val args = call.arguments as? Map<*, *>
                control.background.setBackgroundViewport(if (args != null && args.keys == setOf("preset")) args["preset"] else null)
            }
            "skills.list", "skills.get", "skills.setLearn", "skills.accept", "skills.discard", "skills.save",
            "skills.previewImport", "skills.importMarkdown", "skills.removeScript", "skills.renameScriptParameter",
            "skills.setEnabled", "skills.restore", "skills.delete" -> control.skillsCall(call.method, call.arguments) { value ->
                main.post { result.success(value) }
            }
            "inspectSkillReplay" -> inspectSkillReplay(call, result)
            "prepareSkillReplay" -> prepareSkillReplay(call, result)
            "discardSkillReplay" -> {
                val args = call.arguments as? Map<*, *>
                val id = args?.get("invocation") as? String
                val client = skillClient
                val removed = client != null && args?.keys == setOf("invocation") && id != null &&
                    control.skillReplaySelections.discard(client, id)
                result.success(if (removed) mapOf("kind" to "discarded") else replayRejected("stale"))
            }
            "setBackgroundPreview" -> result.success(control.preview.setEnabled(call.argument<Boolean>("enabled") == true))
            "setBackgroundKeep" -> {
                val selected = call.argument<String>("mode").orEmpty()
                val enabled = call.argument<Boolean>("enabled") == true
                control.stopSelfChecks()
                val (ticket, failure) = control.background.changeKeep(selected, enabled)
                if (ticket == null) result.success(control.background.keepFailure(failure!!))
                else async(result, shortControl = true) { control.background.saveKeep(ticket) }
            }
            // A newer choice drops a queued grant: it must not run through whatever is chosen then.
            "grantSecureSettings" -> {
                val live = stillWanted(privilegedActions.snapshot())
                async(result) {
                    when {
                        !live() -> cancelledSelection()
                        control.background.rootGrantSelected() -> control.background.grantRootSecureSettings()
                        else -> control.grantSecureSettings(live)
                    }
                }
            }
            "setEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") == true
                if (!enabled) {
                    control.stopSelfChecks()
                    privilegedActions.select()
                    val cleared = control.background.clearKeep()
                    controlIo.execute { control.background.saveKeep(cleared) }
                    control.background.cancelRootSelection()
                }
                if (enabled) {
                    async(result) { control.background.preparePhoneEnable() && control.setEnabled(true) }
                } else {
                    dispatchPhoneDisable(controlIo, io, { control.setEnabled(false) }, {
                        control.background.setBackgroundMode("off")["ok"] == true
                    }) { complete(result, it) }
                }
            }
            "openAccessibilitySettings" -> result.success(startActivity(control.accessibilitySettingsIntent()))
            "openAppDetails" -> result.success(startActivity(control.appDetailsIntent()))
            "testScreen" -> async(result) { control.testScreen() }
            "setBackgroundMode" -> {
                val mode = call.argument<String>("mode") ?: "off"
                control.stopSelfChecks()
                val live = stillWanted(privilegedActions.select())
                // A mode intent revokes keep before it waits behind any older long operation.
                control.background.clearKeepForMode(mode)?.let { cleared ->
                    controlIo.execute { control.background.saveKeep(cleared) }
                }
                if (mode != "root") control.background.cancelRootSelection()
                async(result) { if (live()) control.background.setBackgroundMode(mode, live) else cancelledSelection() }
            }
            "requestShizukuPermission" -> {
                val live = stillWanted(privilegedActions.snapshot())
                val provider = call.argument<String>("provider")
                async(result) { live() && control.background.requestShizukuPermission(provider) }
            }
            "prepareRoot" -> {
                val live = stillWanted(privilegedActions.select())
                control.background.cancelUnwantedPending()
                async(result) { if (live()) control.background.prepareRoot(live) else cancelledSelection() }
            }
            "adbStartPairing" -> async(result) { control.background.adbStartPairing() }
            "adbPair" -> async(result) {
                val code = call.argument<String>("code")?.trim().orEmpty()
                if (code.isEmpty()) mapOf("ok" to false, "reason" to AppStrings.get(appContext, R.string.pairing_enter_code_error)) else control.background.adbPair(code, call.argument<Int>("port"))
            }
            "adbConnect" -> {
                val live = stillWanted(privilegedActions.snapshot())
                async(result) { control.background.adbConnect(call.argument<Int>("port"), live) }
            }
            "getPolicies" -> async(result) { control.policiesMap() }
            "setPolicies" -> async(result) { control.setPolicies(call.arguments as? Map<*, *>) }
            "actionLog" -> result.success(control.log.toMaps(call.argument<Int>("limit") ?: 100))
            // l10n:keep agent stop reason
            "stopTask" -> result.success(if (call.hasArgument("taskId") && taskId(call) == null) false
                else control.stopTask("用户在 App 里停止", taskId(call)))
            "parkedBackgroundDisplay" -> result.success(taskId(call)?.let(control::parkedDisplay))
            "localSessionRemoved", "localTurnStarted" -> {
                val launch = when (val value = call.argument<Any>("launch")) {
                    is Int -> value.toLong()
                    is Long -> value
                    else -> -1L
                }
                val session = PhoneCaller.identifier(call.argument<Any>("sessionId"))
                val original = promptOwner
                async(result) { attached && original === promptOwner && launch >= 0 && session != null &&
                    if (call.method == "localSessionRemoved") control.localSessionRemoved(launch, session) else control.localTurnStarted(launch, session) }
            }
            "takeOverBackgroundTask" -> {
                val id = taskId(call)
                if (id == null || id <= 0L) result.success(mapOf("state" to "notMoved", "reason" to "invalidTaskId"))
                else controlIo.execute {
                    try { control.takeOverBackgroundTask(id) { value -> complete(result, Result.success(value)) } }
                    catch (e: Exception) { complete(result, Result.failure(e)) }
                }
            }
            "retryTaskCleanup" -> async(result) { taskId(call)?.let(control::retryTaskCleanup) == true }
            "resumeTask" -> result.success(taskId(call)?.let(control::resumeTask) == true)
            "pauseTask" -> result.success(taskId(call)?.let { control.pauseTask(it, call.argument<Boolean>("paused") == true) } == true)
            "finishTask" -> finishTask(call, result)
            "presentPrompt" -> {
                val owner = promptOwner
                val request = EnginePhonePrompt.parse(call.arguments as? Map<*, *>)
                if (!attached) result.success(PhonePrompts.unavailable("stale"))
                else if (request == null) result.success(PhonePrompts.unavailable("invalid"))
                else control.prompts.present(request, owner, { attached && promptOwner === owner }) {
                    if (attached && promptOwner === owner) result.success(it)
                }
            }
            "cancelPrompt" -> {
                val id = call.argument<String>("requestId")
                result.success(id != null && id.length in 1..200 && control.prompts.cancel(id))
            }
            // 设置 → 手机操控 → 悬浮条: {idleOpacity 0.3–1, autoCollapse, edgeGlow, systemIsland}; a showing overlay follows at once.
            "overlayPrefs" -> result.success(OverlayPrefs.read(appContext).toMap())
            "setOverlayPrefs" -> result.success(OverlayPrefs.write(appContext, call.arguments as? Map<*, *>).toMap())
            // Whether the phone has its own island for the task (「用系统灵动岛显示」 shows only then). Off the main thread: a binder call on HyperOS.
            "systemIsland" -> async(result) { LiveActivity.islandSupport(appContext) }
            // {packages}: each installed app's name and icon (PNG, 96 px, unmasked) for the skills page; missing apps are left out.
            "appInfo" -> async(result) { PhoneAppInfo.read(appContext, call.argument<List<String>>("packages").orEmpty()) }
            // {sessionId, text}: what DSH last said in the conversation driving the phone, for the island's card; null text forgets it.
            "setPhoneThought" -> {
                val session = call.argument<String>("sessionId")?.takeIf { it.length in 1..200 }
                if (session != null) PhoneThoughts.set(session, call.argument<String>("text"))
                result.success(session != null)
            }
            else -> result.notImplemented()
        }
        if (call.method == "setBackgroundMode" || call.method == "adbConnect" || call.method == "requestShizukuPermission") {
            boundControl?.emitStatus()
        }
    }

    /** Only this local attachment can admit a run; physical work has its own coordinator worker. */
    private fun selfCheckCall(call: MethodCall, result: MethodChannel.Result) {
        val owner = promptOwner
        val live = { attached && promptOwner === owner }
        if (!live()) { result.success(control.selfCheck.refused(PhoneSelfCheckReport.Reason.RETIRED)); return }
        val args = call.arguments as? Map<*, *>
        val valid = when (call.method) {
            "phoneSelfCheckStatus" -> call.arguments == null
            "startPhoneSelfCheck" -> args != null && args["v"] is Int && args["v"] == 1 &&
                (args.keys == setOf("v") || args.keys == setOf("v", "profile") &&
                    PhoneSelfCheckReport.Profile.parse(args["profile"]) != null)
            else -> args != null && args.keys == setOf("v", "runHandle") && args["v"] is Int &&
                args["v"] == 1 && args["runHandle"] is String
        }
        if (!valid) { result.success(control.selfCheck.refused(PhoneSelfCheckReport.Reason.INVALID_ARGUMENTS)); return }
        val value = when (call.method) {
            "startPhoneSelfCheck" -> {
                val host = activity?.activity
                if (host == null || !AppVisibility.isResumed(host))
                    control.selfCheck.refused(PhoneSelfCheckReport.Reason.UNAVAILABLE)
                else control.selfCheck.start(owner, live,
                    PhoneSelfCheckReport.Profile.parse(args?.get("profile")) ?: PhoneSelfCheckReport.Profile.PROBE_B,
                    { activity?.activity?.takeIf { live() && AppVisibility.isResumed(it) } })
            }
            "phoneSelfCheckStatus" -> control.selfCheck.status()
            else -> control.selfCheck.cancel(checkNotNull(args)["runHandle"] as String)
        }
        result.success(value)
    }

    private fun traceSelfCheckCall(call: MethodCall, result: MethodChannel.Result) {
        val owner = promptOwner
        val args = call.arguments as? Map<*, *>
        val start = call.method == "startPhoneTraceSelfCheck"
        if (args == null || args["v"] !is Int || args["v"] != 1 ||
            args.keys != (if (start) setOf("v") else setOf("v", "run_handle")) ||
            !start && args["run_handle"] !is String) {
            result.success(PhoneTraceSelfCheck.refused("invalid")); return
        }
        val host = activity?.activity
        val live = { attached && promptOwner === owner && host != null && activity?.activity === host && AppVisibility.isResumed(host) }
        result.success(if (start) {
            if (live()) control.startTraceSelfCheck(owner, live) else PhoneTraceSelfCheck.refused("unavailable")
        } else control.traceSelfCheck.cancel(owner, args["run_handle"] as String))
    }

    /** Capture this attachment, never borrow the Client from a newer engine when queued work runs. */
    private fun replayRejected(reason: String): Map<String, Any?> = mapOf("kind" to "rejected", "reason" to reason)

    private fun skillReplayLive(value: SkillInspection): Boolean = attached && skillClient === value.client &&
        control.skillDrafts.clientCurrent(value.client) && control.skillDrafts.currentEpoch() == value.epoch &&
        value.origin.runtime.phoneSkillOriginCurrent(value.origin)

    private fun inspectSkillReplay(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *>
        val name = args?.get("skillId") as? String
        val ctrl = ensureControl()
        val client = skillClient
        val host = activity?.activity
        skillInspection = null
        val request = Any().also { skillSelectionRequest = it }
        if (args?.keys != setOf("skillId") || name == null || !Regex("phone-task-[a-f0-9]{32}").matches(name)) {
            result.success(replayRejected("invalid")); return
        }
        if (!attached || client == null || host == null || !AppVisibility.isResumed(host)) {
            result.success(replayRejected("unavailable")); return
        }
        val runtime = RuntimeController.get(appContext)
        val origin = runtime.capturePhoneSkillOrigin()
        val epoch = ctrl.skillDrafts.currentEpoch()
        if (origin == null) { result.success(replayRejected("stale")); return }
        runtime.readPhoneSkillBundle(origin, name, null, PhoneSkillReplayApps.descriptors) { read ->
            if (read !is PhoneSkillBundleReader.Read.Accepted) {
                result.success(replayRejected("unsupported")); return@readPhoneSkillBundle
            }
            controlIo.execute {
                val choices = PhoneSkillReplayApps.choices(appContext, read.route.descriptorId)
                val summary = PhoneSkillReplayApps.summary(read.route)
                main.post {
                    val inspection = SkillInspection(client, epoch, origin, read, choices)
                    if (skillSelectionRequest !== request || !skillReplayLive(inspection)) {
                        result.success(replayRejected("stale"))
                    } else if (choices.isEmpty() || summary == null) {
                        result.success(replayRejected("unsupported"))
                    } else {
                        skillInspection = inspection
                        result.success(mapOf("kind" to "available", "revision" to read.route.revision,
                            "summary" to summary, "apps" to choices.map { choice -> mapOf(
                                "packageName" to choice.app.packageName, "uid" to choice.app.uid, "label" to choice.label) }))
                    }
                }
            }
        }
    }

    private fun prepareSkillReplay(call: MethodCall, result: MethodChannel.Result) {
        val request = PhoneSkillReplaySelections.Request.parse(call.arguments)
        val inspection = skillInspection
        val host = activity?.activity
        if (request == null) { result.success(replayRejected("invalid")); return }
        if (inspection == null || host == null || !AppVisibility.isResumed(host) || !skillReplayLive(inspection) ||
            inspection.bundle.route.skillName != request.name || inspection.bundle.route.revision != request.revision) {
            result.success(replayRejected("stale")); return
        }
        val selected = inspection.choices.singleOrNull { it.app.packageName == request.packageName && it.app.uid == request.uid }
        if (selected == null) { result.success(replayRejected("unsupported")); return }
        val ticket = Any().also { skillSelectionRequest = it }
        val runtime = inspection.origin.runtime
        runtime.readPhoneSkillBundle(inspection.origin, request.name, request.revision, PhoneSkillReplayApps.descriptors) { read ->
            if (read !is PhoneSkillBundleReader.Read.Accepted || read.routeSha256 != inspection.bundle.routeSha256 ||
                read.skillSha256 != inspection.bundle.skillSha256 || read.draftRevision != inspection.bundle.draftRevision) {
                result.success(replayRejected("stale")); return@readPhoneSkillBundle
            }
            if (SkillReplaySupport.screen(read.route) == null) {
                result.success(replayRejected("unsupported")); return@readPhoneSkillBundle
            }
            controlIo.execute {
                val now = PhoneSkillReplayApps.choices(appContext, read.route.descriptorId)
                    .singleOrNull { it.app == selected.app }
                main.post {
                    if (skillSelectionRequest !== ticket || !skillReplayLive(inspection)) {
                        result.success(replayRejected("stale"))
                    } else if (now == null) result.success(replayRejected("app_changed"))
                    else {
                        val drafts = control.skillDrafts
                        val originalClient = inspection.client
                        val originalEpoch = inspection.epoch
                        val originalOrigin = inspection.origin
                        val pending = control.skillReplaySelections.prepare(originalClient, originalEpoch,
                            { drafts.clientCurrent(originalClient) && drafts.currentEpoch() == originalEpoch &&
                                runtime.phoneSkillOriginCurrent(originalOrigin) }, request, read, now.app)
                        result.success(if (pending == null) replayRejected("busy") else mapOf("kind" to "ready",
                            "invocation" to pending.invocation, "revision" to request.revision,
                            "parameterNames" to emptyList<String>()))
                    }
                }
            }
        }
    }

    private fun taskId(call: MethodCall): Long? = when (val id = call.argument<Any>("taskId")) {
        is Int -> id.toLong().takeIf { it > 0 }
        is Long -> id.takeIf { it > 0 }
        else -> null
    }

    private fun cancelledSelection(): Map<String, Any?> =
        mapOf("ok" to false, "reason" to AppStrings.get(appContext, R.string.background_selection_cancelled))

    /** Whether the UI action that took [ticket] still counts when the worker reaches it. */
    private fun stillWanted(ticket: Long): () -> Boolean = { attached && privilegedActions.current(ticket) }

    /**
     * `finishTask {taskId, sessionId?, host?, reopen}`: the linked turn ended. Closes the
     * overlay; with [reopen] and the app in the background, brings it forward on that conversation
     * and waits up to 3 seconds to see its real host resumed. Answers also include `notified`
     * and `current`: closed remains a fact if a successor retires delayed return permission.
     * `busy` — not closed while a phone call runs (not proof of ownership); `opened` — the app
     * is on screen now; `launched` — the start adapter returned true, not proof of visibility.
     */
    private fun finishTask(call: MethodCall, result: MethodChannel.Result) {
        val pluginOwner = promptOwner
        val rawTask = call.argument<Any>("taskId")
        val taskId = when (rawTask) { is Int -> rawTask.toLong(); is Long -> rawTask; else -> null }?.takeIf { it > 0 }
        val session = call.argument<String>("sessionId")?.takeIf { it.isNotEmpty() }
        val host = call.argument<String>("host")
        val returnSession = if (call.argument<Boolean>("appOnly") == true) null else session
        val reopen = call.argument<Boolean>("reopen") == true
        val runId = call.argument<String>("runId")
        val rawGeneration = call.argument<Any>("generation")
        val generation = when (rawGeneration) { is Int -> rawGeneration.toLong(); is Long -> rawGeneration; else -> null }
        io.execute {
            if (!attached || promptOwner !== pluginOwner) {
                main.post { result.success(mapOf("closed" to false, "busy" to false, "opened" to false,
                    "launched" to false, "notified" to false, "current" to false, "reason" to "stale")) }
                return@execute
            }
            val state = taskId?.let(control::taskState)
            val matches = taskId != null && (control.taskSession(taskId) == null || control.taskSession(taskId) == session)
            val scope = if (matches) taskId?.let {
                if (control.taskSession(it) != null) {
                    if (runId != null && generation != null) control.completedTask(it, runId, generation) else null
                } else runCatching { control.finishTaskScope(it) }.getOrNull()
            } else null
            val closed = scope != null
            val busy = !closed && taskId != null && control.taskBusy(taskId)
            val waitingOwner = scope ?: if (matches) state?.activeOwner(taskId) else null
            main.post {
                PhoneTaskReturn(
                    current = { attached && promptOwner === pluginOwner && waitingOwner != null && taskId != null && control.taskOwnerCurrent(taskId, waitingOwner) },
                    visible = control.prompts::appResumed,
                    launch = { control.reopen(returnSession, host) },
                    notify = { taskId != null && control.notificationGate.notifyFinished(taskId, returnSession, host) },
                    schedule = { delay, block -> main.postDelayed(block, delay) },
                    clock = SystemClock::elapsedRealtime,
                ).start(closed, busy, reopen, result::success)
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        val gen = ++sinkGen
        val existing = boundControl ?: PhoneControl.peek()
        if (existing != null) {
            attachSink(bindControl(existing), events)
        } else {
            io.execute {
                val ctrl = PhoneControl.get(appContext)
                main.post {
                    if (attached && gen == sinkGen) {
                        attachSink(bindControl(ctrl), events)
                    }
                }
            }
        }
    }

    private fun attachSink(ctrl: PhoneControl, events: EventChannel.EventSink) {
        sink?.let { ctrl.removeSink(it) }
        val s: (Map<String, Any?>) -> Unit = { events.success(it) }
        sink = s
        ctrl.addSink(s)
    }

    override fun onCancel(arguments: Any?) {
        sinkGen++
        sink?.let { boundControl?.removeSink(it) }
        sink = null
    }

    companion object {
        private const val PHONE_PROMPT_ACTION = "io.github.ccch1mneyyy.dsh_app.phone.OPEN_PROMPT"
        private const val SETTINGS_OBSERVING_CHANNEL = "dsh/phone/settings_observing"
        private const val COMPANION_SCREEN_CHANNEL = "dsh/companion_screen/state"
        private const val TRACE_CHANNEL = "dsh/phone/trace"
        private val TRACE_SUMMARY = setOf("trace_id", "task_id", "start_ms", "end_ms", "completed", "call_count",
            "calls_truncated", "waits_truncated", "persisted", "storage_error")
    }

}
