package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json

/** Independent historical facts: coexisting features and verified close-control text, never actions. */
internal object PhoneSkillPageKnowledge {
    const val MAX_BYTES = 32 * 1024
    private val fields = listOf("text", "desc", "view_id", "role")

    data class Group(val screen: String, val selectors: List<Map<String, String>>) {
        fun toMap() = mapOf("screen" to screen, "selectors" to selectors)
    }
    data class Knowledge(val apps: Map<String, List<Group>> = emptyMap(),
        val closedControls: Map<String, List<String>> = emptyMap())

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
    fun normalizedControls(labels: List<String>): List<String> = labels.onEach { require(it.isNotBlank()) }.distinct().sorted()

    fun document(apps: Map<String, List<Group>>, closedControls: Map<String, List<String>> = emptyMap()) = mapOf("version" to 2,
        "apps" to apps.toSortedMap().mapValues { (_, groups) -> normalized(groups).map(Group::toMap) },
        "closedControls" to closedControls.toSortedMap().mapValues { (_, labels) -> normalizedControls(labels) })

    /** Strict private file boundary. Unknown versions or fields are preserved by the caller. */
    fun decode(value: Any?): Knowledge {
        val root = value as? Map<*, *> ?: error("Expected page knowledge")
        when (root["version"]) {
            1L -> require(root.keys == setOf("version", "apps"))
            2L -> require(root.keys == setOf("version", "apps", "closedControls"))
            else -> error("Unknown knowledge version")
        }
        fun packageName(value: Any?): String = (value as? String ?: error("Expected package"))
            .also { require(it.isNotBlank() && it.length <= 255) }
        val apps = root["apps"] as? Map<*, *> ?: error("Expected applications")
        val groupsByApp = apps.entries.associate { (key, value) ->
            val pkg = packageName(key)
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
        val closed = if (root["version"] == 1L) emptyMap() else {
            val controls = root["closedControls"] as? Map<*, *> ?: error("Expected closed controls")
            controls.entries.associate { (key, value) ->
                packageName(key) to normalizedControls((value as? List<*> ?: error("Expected labels")).map {
                    it as? String ?: error("Expected label")
                })
            }
        }
        return Knowledge(groupsByApp, closed)
    }
}
