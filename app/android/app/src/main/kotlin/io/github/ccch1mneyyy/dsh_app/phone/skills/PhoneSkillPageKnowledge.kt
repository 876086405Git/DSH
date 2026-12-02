package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json

/** Positive features observed together in one captured package context, not a unique page identity. */
internal object PhoneSkillPageKnowledge {
    const val MAX_BYTES = 32 * 1024
    private val fields = listOf("text", "desc", "view_id", "role")

    data class Group(val screen: String, val selectors: List<Map<String, String>>) {
        fun toMap() = mapOf("screen" to screen, "selectors" to selectors)
    }

    /** Only call for one admitted, finally sanitized step's native satisfied expectation.
     * Dropping input references, scope and index weakens existence; ancestor attributes stay out. */
    fun project(screen: String, expect: Any?): Group? {
        val root = expect as? Map<*, *> ?: return null
        if (root["all"] !is List<*>) return null
        val selectors = mutableListOf<Map<String, String>>()
        fun positive(value: Any?) {
            val condition = value as? Map<*, *> ?: return
            when {
                condition["all"] is List<*> -> (condition["all"] as List<*>).forEach(::positive)
                condition["exists"] is Map<*, *> -> {
                    val selector = condition["exists"] as Map<*, *>
                    val flat = fields.mapNotNull { field -> (selector[field] as? String)?.let { field to it } }.toMap()
                    if (flat.isNotEmpty()) selectors += flat
                }
                // In particular, never visit any's unobserved alternatives.
                else -> Unit
            }
        }
        positive(root)
        val unique = selectors.distinct().sortedBy(Json::write)
        return if (unique.size < 2) null else Group(screen, unique)
    }

    fun normalized(groups: List<Group>): List<Group> = groups.distinct().sortedBy { Json.write(it.toMap()) }

    fun document(apps: Map<String, List<Group>>) = mapOf("version" to 1,
        "apps" to apps.toSortedMap().mapValues { (_, groups) -> normalized(groups).map(Group::toMap) })

    /** Strict private file boundary. Unknown versions or fields are preserved by the caller. */
    fun decode(value: Any?): Map<String, List<Group>> {
        val root = value as? Map<*, *> ?: error("Expected page knowledge")
        require(root.keys == setOf("version", "apps") && root["version"] == 1L)
        val apps = root["apps"] as? Map<*, *> ?: error("Expected applications")
        return apps.entries.associate { (key, value) ->
            val pkg = key as? String ?: error("Expected package")
            require(pkg.isNotBlank() && pkg.length <= 255)
            val groups = (value as? List<*> ?: error("Expected groups")).map { raw ->
                val group = raw as? Map<*, *> ?: error("Expected group")
                require(group.keys == setOf("screen", "selectors"))
                val screen = group["screen"] as? String ?: error("Expected screen")
                require(screen == "main" || screen == "background")
                val selectors = (group["selectors"] as? List<*> ?: error("Expected selectors")).map { rawSelector ->
                    val selector = rawSelector as? Map<*, *> ?: error("Expected selector")
                    require(selector.isNotEmpty() && selector.keys.all { it in fields })
                    fields.filter { it in selector }.associateWith { field ->
                        (selector[field] as? String ?: error("Expected literal")).also { require(it.isNotBlank()) }
                    }
                }.distinct().sortedBy(Json::write)
                require(selectors.size >= 2)
                Group(screen, selectors)
            }
            pkg to normalized(groups)
        }
    }
}
