package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import java.util.WeakHashMap

/** Only a live run holds a grant strongly. No screen content is held in this registry. */
internal class BackgroundNativeGrants {
    class Grant(val app: PhoneAppIdentity)
    class Launch(val app: PhoneAppIdentity?, val display: Int?, val grants: List<Grant>) {
        internal var revoked = false
    }

    private val issued = WeakHashMap<Grant, Unit>()
    private var display: Int? = null
    private var pending: Launch? = null

    @Synchronized fun issue(app: PhoneAppIdentity): Grant? =
        if (pending == null) Grant(app).also { issued[it] = Unit } else null

    @Synchronized fun allows(grant: Grant) = pending == null && issued.containsKey(grant)

    @Synchronized fun revoke() {
        issued.clear()
        display = null
        pending?.revoked = true
    }

    @Synchronized fun beginLaunch(sameApp: PhoneAppIdentity?, clearSnapshot: () -> Unit): Launch {
        val launch = Launch(sameApp, display, issued.keys.filter { it.app == sameApp })
        clearSnapshot()
        pending = launch
        return launch
    }

    @Synchronized fun finishLaunch(launch: Launch, confirmedDisplay: Int?, shown: PhoneAppIdentity?) {
        if (pending !== launch) return
        pending = null
        if (launch.revoked) return
        display = confirmedDisplay
        if (confirmedDisplay != null && confirmedDisplay == launch.display && shown != null && shown == launch.app)
            launch.grants.forEach { issued[it] = Unit }
    }
}
