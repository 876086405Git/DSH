package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait

/** Optional private pre-action facts, consumed only after the original coordinate ACK is verified. */
internal object BackgroundCoordinateBaseline {
    fun valid(expected: PhoneAppIdentity, value: (String) -> Any?): Boolean {
        if (value(Proto.COORDINATE_BEFORE_VERSION) != 1 ||
            !TargetIdentity.receipt(expected, value(Proto.TARGET_IDENTITY_VERSION), value(Proto.PKG), value(Proto.TARGET_UID)) ||
            value(Proto.TREE_COMPLETE) != true || value(Proto.ELEMENT_OVERFLOW) != 0 ||
            value(Proto.SECURE) != false || value(Proto.FRAME_NOT_READY) != false ||
            value(Proto.PORTRAIT) !is Boolean ||
            value(Proto.KEYBOARD_UP)?.let { it !is Boolean } == true) return false
        val count = (value(Proto.COUNT) as? Int)?.takeIf { it in 0..600 } ?: return false
        for (key in listOf(Proto.A_ROLE, Proto.A_LABEL, Proto.A_STATES, Proto.A_VIEW_ID, Proto.A_INPUT_LABEL)) {
            val array = value(key) as? Array<*> ?: return false
            val required = key == Proto.A_ROLE || key == Proto.A_LABEL || key == Proto.A_STATES
            if (array.size != count || array.any { it !is String && (it != null || required) }) return false
        }
        for (key in listOf(Proto.A_FLAGS, Proto.A_REGION, Proto.A_INDENT))
            if ((value(key) as? IntArray)?.size != count) return false
        if ((value(Proto.A_BOUNDS) as? IntArray)?.size != count * 4) return false
        return true
    }

    /** Malformed attachments do not erase a verified ACK. The callback is late,
     * but its facts were captured before injection; this is comparison evidence, not admission. */
    fun <T> accept(wait: RuntimeWait?, expected: PhoneAppIdentity, attachment: () -> T?,
                   value: (T, String) -> Any?, frame: (T) -> RuntimeFrame) {
        val active = wait?.onBeforeDispatch
        val passive = wait?.onDispatchObservation
        if (active == null && passive == null) return
        var captured: T? = null
        val before = try {
            attachment()?.takeIf { payload -> valid(expected) { key -> value(payload, key) } }
                ?.also { captured = it }?.let(frame)
        } catch (error: InterruptedException) { throw error } catch (_: Exception) { null }
        active?.invoke(before)
        if (passive != null) {
            val observation = try {
                val payload = captured
                if (before == null || payload == null) null else
                    BackgroundDispatchObservation.readPackages(expected.packageName, value(payload, Proto.DISPATCH_READ_PACKAGES))
                        ?.let { sources ->
                            if (sources == before.snapshot.readPackages) before
                            else before.copy(snapshot = before.snapshot.copy(readPackages = sources))
                        }
            } catch (error: InterruptedException) { throw error } catch (_: Exception) { null }
            passive(observation)
        }
    }
}
