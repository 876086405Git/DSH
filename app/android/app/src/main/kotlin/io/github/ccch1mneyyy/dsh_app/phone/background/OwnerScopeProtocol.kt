package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Bundle

/** The three real resource callers share the envelope, not their action/release decoders. */
internal object OwnerScopeProtocol {
    fun request(source: Bundle): Bundle = Bundle(source).apply { putInt(Proto.OWNER_SCOPE_VERSION, 1) }

    fun response(owner: String, source: Bundle): Bundle {
        check(matches(owner, source)) { Reasons.of("scopeIdentityUnavailable") }
        return Bundle(source).apply { remove(Proto.OWNER_SCOPE_VERSION); remove(Proto.SCOPE_ACCEPTED) }
    }

    fun first(io: BackgroundDisplayIo<PrivilegedChannel>, peer: PrivilegedChannel, request: Bundle,
              onScopedReply: (Bundle) -> Unit = {},
              admit: ((() -> Unit) -> Boolean) = { action -> action(); true }): Bundle {
        fun accepted(reply: Bundle): Boolean? {
            val result = OwnerScopeReply.first(io.owner, reply.get(Proto.OWNER_SCOPE_VERSION),
                reply.get(Proto.OWNER), reply.get(Proto.SCOPE_ACCEPTED), reply.get(Proto.OK))
            if (result == false && (reply.get(Proto.DISPLAY_ID) as? Int)?.let { it > 0 } == true) return null
            return result
        }
        val raw = io.startResource(peer, { beforeSend ->
            peer.execute(OwnerScopeProtocol.request(request)) { check(admit(beforeSend)) { Reasons.of("deviceUnavailable") } }
        }, ::accepted)
        if (matches(io.owner, raw)) onScopedReply(raw)
        if (accepted(raw) == null) io.seal()
        check(accepted(raw) != null) { Reasons.of("scopeIdentityUnavailable") }
        return response(io.owner, raw)
    }

    fun execute(peer: PrivilegedChannel, owner: String, source: Bundle, beforeSend: () -> Unit = {}): Bundle =
        response(owner, peer.execute(request(source), beforeSend))

    /** RELEASE of one owner's screen; true only when the service confirmed it. */
    fun release(peer: PrivilegedChannel, owner: String, displayObserved: Boolean): Boolean {
        val reply = peer.execute(request(Bundle().apply {
            putString(Proto.OP, Proto.OP_RELEASE)
            putString(Proto.OWNER, owner)
            putInt(Proto.RELEASE_RECEIPT, 1)
        }))
        if (!matches(owner, reply) || reply.containsKey(Proto.SCOPE_ACCEPTED)) return false
        if (reply.get(Proto.OK) != true || reply.get(Proto.RELEASE_RECEIPT) != 1 || reply.containsKey(Proto.ERROR)) return false
        return if (reply.containsKey("neverCreated")) {
            !displayObserved && reply.get("neverCreated") == true && !reply.containsKey("released") && !reply.containsKey(Proto.TASK_SCOPE_EMPTY)
        } else {
            reply.get("released") == true && reply.get(Proto.TASK_SCOPE_EMPTY) == true
        }
    }

    private fun matches(owner: String, source: Bundle): Boolean = OwnerScopeReply.matches(owner, source.get(Proto.OWNER_SCOPE_VERSION), source.get(Proto.OWNER))
}
