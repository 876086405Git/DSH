package io.github.ccch1mneyyy.dsh_app.phone

/** One debuggable service binding owns its run; input extras cannot supply another run's identity. */
internal class PhoneProbeRun(
    private val sessions: PhoneTaskSessions,
    private val server: McpServer,
    private val launchLock: Any,
    private val currentLaunch: () -> Boolean,
    private val execute: (PhoneCallWork, (String) -> Unit) -> Unit,
    private val settle: (PhoneTaskSessions.Task) -> Unit,
) {
    private val session = java.util.UUID.randomUUID().toString()
    private val run = java.util.UUID.randomUUID().toString()
    private var calls = 0L
    @Volatile private var closed = false
    private val delivered = LinkedHashMap<String, PhoneProbeFacts>()

    fun call(command: PhoneProbeCommand): PhoneProbeReply {
        val caller = synchronized(this) {
            check(!closed)
            PhoneCaller(session, run, (++calls).toString(), runLifecycle = 1)
        }
        val captured = java.util.concurrent.atomic.AtomicReference<Pair<String, PhoneProbeFacts?>?>()
        val work = synchronized(launchLock) {
            check(!closed && currentLaunch())
            val call = McpServer.Dispatch.Call(caller.callId, command.tool, command.args, caller, server)
            sessions.nativeToolWork(call, exactPackage = command.tool == PhoneToolCatalog.OPEN) { line, output ->
                captured.set(line to output.probeFacts)
            }
        }
        val response = java.util.concurrent.CompletableFuture<String>()
        execute(work) { response.complete(it) }
        val line = response.get()
        val facts = captured.get()?.takeIf { it.first === line }?.second
        val reply = PhoneProbeReply.from(line).copy(facts = facts)
        if (facts != null && !reply.error) synchronized(this) {
            if (!closed) {
                delivered.remove(facts.id)
                delivered[facts.id] = facts
                if (delivered.size > 2) delivered.remove(delivered.keys.first())
            }
        }
        return reply
    }

    fun target(sid: String?, id: Int?): String? {
        if (sid == null || id == null || id <= 0 || !sid.matches(Regex("s[0-9]+"))) return null
        val facts = synchronized(this) { if (closed) null else delivered[sid] } ?: return null
        if (!currentLaunch()) return null
        val task = sessions.all().singleOrNull { it.sessionId == session && it.runId == run }
        return task?.core?.debugTargetRow(facts, id)
    }

    fun close(): Boolean {
        val started = synchronized(this) {
            if (closed) return false
            closed = true
            delivered.clear()
            calls > 0
        }
        if (started) {
            // The same lock orders the final live check before admission and this existing-record-only end.
            val task = synchronized(launchLock) { sessions.admitSkillEnd(session, run, "unknown", currentLaunch) }
            if (task != null) settle(task)
        }
        return started
    }
}
