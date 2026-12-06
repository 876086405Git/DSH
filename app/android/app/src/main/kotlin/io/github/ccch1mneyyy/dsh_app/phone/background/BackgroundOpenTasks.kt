package io.github.ccch1mneyyy.dsh_app.phone.background

/** Select an existing task using only observations of the owned display. */
internal sealed interface BackgroundOpenTasks {
    data class Row(val id: Int, val display: Int, val basePackage: String?, val topPackage: String?, val uid: Int?,
                   val focused: Boolean, val visible: Boolean, val token: Any?)
    data class Found(val id: Int, val inFront: Boolean, val token: Any) : BackgroundOpenTasks
    data object Absent : BackgroundOpenTasks
    data object Unconfirmed : BackgroundOpenTasks
    data object IdentityChanged : BackgroundOpenTasks

    companion object {
        fun select(display: Int, pkg: String, uid: Int, targetUser: Int, users: Map<Int, Int>,
                   rows: List<Row>): BackgroundOpenTasks {
            val remaining = users.toMutableMap()
            var selected: Found? = null
            for ((i, row) in rows.withIndex()) {
                val user = remaining.remove(row.id) ?: return Unconfirmed
                if (row.display != display) return Unconfirmed
                if (user != targetUser) continue
                if (row.basePackage == null || row.topPackage == null) return Unconfirmed
                if (row.basePackage != pkg && row.topPackage != pkg) continue
                // As for a shown app, a uid that cannot be read is not compared.
                if (row.basePackage != pkg || row.topPackage != pkg || row.uid != null && row.uid != uid)
                    return IdentityChanged
                if (row.token == null) return Unconfirmed
                if (selected == null) selected = Found(row.id, i == 0 && row.focused && row.visible, row.token)
            }
            if (remaining.isNotEmpty()) return Unconfirmed
            return selected ?: Absent
        }
    }
}
