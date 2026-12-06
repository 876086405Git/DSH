package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen

class PlanParseException(val path: String, reason: String) : IllegalArgumentException("$path: $reason")

/** Model input only. Normalize non-target integer bounds and ignore extras; never coerce types or execute. */
object PhonePlanParser {
    const val MAX_STEPS = 30
    const val MAX_TEXT_CHARS = 2_000
    const val MAX_BACKGROUND_TEXT_CHARS = 500
    const val MAX_SELECTOR_CHARS = 300
    const val MAX_TOTAL_TEXT_CHARS = 65_536
    const val MAX_DEPTH = 8
    const val MAX_CONDITION_ITEMS = 30
    const val MAX_CONDITIONS = 256
    const val MAX_TIMEOUT_MS = 60_000L
    private val screenId = Regex("[sb][1-9][0-9]*")
    private const val MAX_WARNING_PATHS = 12

    fun parse(text: String): PhonePlan {
        // The escaped JSON can be larger than its decoded strings.
        if (text.length > MAX_TOTAL_TEXT_CHARS * 6) fail("plan", "JSON too large")
        val value = try { Json.parseStrict(text, maxDepth = 32) }
        catch (_: Json.JsonException) { fail("plan", "invalid JSON") }
        return parse(value)
    }

    fun parse(value: Any?): PhonePlan = Reader(recover = true).parse(value)

    /** Stored callers retain their exact grammar instead of silently changing saved instructions. */
    internal fun parseExact(value: Any?): PhonePlan = Reader(recover = false).parse(value)

    private class Reader(private val recover: Boolean) {
        private var textChars = 0
        private var conditionCount = 0
        private var screen = PhoneScreen.MAIN
        private data class Adjustment(val notes: MutableList<String> = mutableListOf(), var count: Int = 0)
        private val adjustments = linkedMapOf<String, Adjustment>()

        fun parse(value: Any?): PhonePlan {
            val plan = obj(value, "plan", setOf("steps", "screen"))
            screen = when (optionalString(plan, "screen", "plan", 10)) {
                null, "main" -> PhoneScreen.MAIN
                "background" -> PhoneScreen.BACKGROUND
                else -> fail("plan.screen", "expected main or background")
            }
            val steps = array(plan["steps"], "plan.steps", MAX_STEPS)
                .mapIndexed { index, item -> step(item, "plan.steps[$index]") }
            val warnings = adjustments.entries.take(MAX_WARNING_PATHS)
                .map { (path, change) -> "$path：${change.notes.joinToString("；")}" }.toMutableList() // l10n:keep
            val omitted = adjustments.entries.drop(MAX_WARNING_PATHS)
            if (omitted.isNotEmpty()) warnings +=
                "另有 ${omitted.size} 处路径的 ${omitted.sumOf { it.value.count }} 项调整，详情已省略。" // l10n:keep
            return PhonePlan(steps, screen, warnings.toList())
        }

        private fun step(value: Any?, path: String): PlanStep {
            val input = obj(value, path)
            val name = string(input["do"], "$path.do", 16)
            val fields = when (name) {
                "open" -> setOf("app", "url")
                "tap" -> setOf("on", "long")
                "type" -> setOf("on", "text", "submit")
                "scroll" -> setOf("on", "dir")
                "key" -> setOf("key")
                "wait" -> setOf("until")
                "collect" -> setOf("on", "max_pages", "until")
                "read" -> emptySet()
                else -> fail("$path.do", "unknown action")
            }
            val raw = filterFields(input, path, fields + setOf("do", "expect", "optional", "timeout_ms"))
            val action = when (name) {
                "open" -> {
                    if (raw.containsKey("app") == raw.containsKey("url")) fail(path, "open needs exactly one of app or url")
                    PlanAction.Open(if (raw.containsKey("app")) OpenTarget.App(string(raw["app"], "$path.app", 512))
                        else OpenTarget.Url(string(raw["url"], "$path.url", 2048)))
                }
                "tap" -> PlanAction.Tap(selector(raw["on"], "$path.on"), bool(raw, "long", path))
                "type" -> {
                    val max = if (screen == PhoneScreen.BACKGROUND) MAX_BACKGROUND_TEXT_CHARS else MAX_TEXT_CHARS
                    val text = string(raw["text"], "$path.text", max, empty = true)
                    if (screen == PhoneScreen.BACKGROUND && '\u0000' in text) fail("$path.text", "background input cannot contain NUL")
                    PlanAction.Type(text, optionalSelector(raw, path), bool(raw, "submit", path))
                }
                "scroll" -> PlanAction.Scroll(when (string(raw["dir"], "$path.dir", 8)) {
                    "up" -> PhoneAction.Direction.UP
                    "down" -> PhoneAction.Direction.DOWN
                    "left" -> PhoneAction.Direction.LEFT
                    "right" -> PhoneAction.Direction.RIGHT
                    else -> fail("$path.dir", "expected up, down, left or right")
                }, optionalSelector(raw, path))
                "key" -> PlanAction.Key(when (string(raw["key"], "$path.key", 16)) {
                    "back" -> PhoneAction.GlobalKey.BACK
                    "home" -> PhoneAction.GlobalKey.HOME
                    "recents" -> PhoneAction.GlobalKey.RECENTS
                    "notifications" -> PhoneAction.GlobalKey.NOTIFICATIONS
                    else -> fail("$path.key", "unknown key")
                })
                "wait" -> PlanAction.Wait(condition(raw["until"], "$path.until"))
                "collect" -> PlanAction.Collect(selector(raw["on"], "$path.on"),
                    if (raw.containsKey("max_pages")) integer(raw["max_pages"], "$path.max_pages", 1, 30, clamp = true).toInt() else 10,
                    if (raw.containsKey("until")) string(raw["until"], "$path.until", MAX_TEXT_CHARS, empty = true) else null)
                else -> PlanAction.Read
            }
            return PlanStep(action,
                expect = if (raw.containsKey("expect")) condition(raw["expect"], "$path.expect") else null,
                optional = bool(raw, "optional", path),
                timeoutMs = if (raw.containsKey("timeout_ms")) integer(raw["timeout_ms"], "$path.timeout_ms", 1, MAX_TIMEOUT_MS, clamp = true) else null)
        }

        private fun optionalSelector(raw: Map<*, *>, path: String): PlanSelector? =
            if (raw.containsKey("on")) selector(raw["on"], "$path.on") else null

        private fun selector(value: Any?, path: String, depth: Int = 1): PlanSelector {
            if (depth > MAX_DEPTH) fail(path, "selector nested too deeply")
            val input = obj(value, path)
            val literalFields = setOf("text", "desc", "view_id", "role", "in", "index")
            if (input.containsKey("screen") || input.containsKey("id")) {
                if (literalFields.any(input::containsKey)) fail(path, "selector cannot mix numbered and literal attributes")
                val raw = filterFields(input, path, setOf("screen", "id"))
                val sid = string(raw["screen"], "$path.screen", 64)
                if (!screenId.matches(sid)) fail("$path.screen", "invalid screen id")
                if (sid[0] != screen.prefix) fail("$path.screen", "selector belongs to another screen")
                return PlanSelector.Id(sid, integer(raw["id"], "$path.id", 1, Int.MAX_VALUE.toLong()).toInt())
            }
            val raw = filterFields(input, path, literalFields)
            if (listOf("text", "desc", "view_id", "role").none(raw::containsKey)) fail(path, "selector needs a literal attribute")
            return PlanSelector.Literal(
                text = optionalString(raw, "text", path, MAX_SELECTOR_CHARS),
                desc = optionalString(raw, "desc", path, MAX_SELECTOR_CHARS),
                viewId = optionalString(raw, "view_id", path, MAX_SELECTOR_CHARS),
                role = optionalString(raw, "role", path, 64),
                within = if (raw.containsKey("in")) selector(raw["in"], "$path.in", depth + 1) else null,
                index = if (raw.containsKey("index")) integer(raw["index"], "$path.index", 0, Int.MAX_VALUE.toLong()).toInt() else null,
            )
        }

        private fun condition(value: Any?, path: String, depth: Int = 1): PlanCondition {
            if (depth > MAX_DEPTH) fail(path, "condition nested too deeply")
            if (++conditionCount > MAX_CONDITIONS) fail(path, "too many conditions")
            val raw = obj(value, path, setOf("exists", "gone", "app", "changed", "text_equals", "any", "all"))
            if (raw.size != 1) fail(path, "condition needs exactly one operator")
            val (name, argument) = raw.entries.single()
            return when (name) {
                "exists" -> PlanCondition.Exists(selector(argument, "$path.exists"))
                "gone" -> PlanCondition.Gone(selector(argument, "$path.gone"))
                "app" -> PlanCondition.App(string(argument, "$path.app", 512))
                "changed" -> {
                    if (argument != true) fail("$path.changed", "expected true")
                    PlanCondition.Changed
                }
                "text_equals" -> {
                    val text = obj(argument, "$path.text_equals", setOf("on", "text"))
                    PlanCondition.TextEquals(selector(text["on"], "$path.text_equals.on"),
                        string(text["text"], "$path.text_equals.text", MAX_TEXT_CHARS, empty = true))
                }
                else -> {
                    val conditions = array(argument, "$path.$name", MAX_CONDITION_ITEMS)
                        .mapIndexed { index, item -> condition(item, "$path.$name[$index]", depth + 1) }
                    if (name == "any") PlanCondition.AnyOf(conditions) else PlanCondition.AllOf(conditions)
                }
            }
        }

        private fun string(value: Any?, path: String, max: Int, empty: Boolean = false): String {
            val text = value as? String ?: fail(path, "expected string")
            if ((!empty && text.isBlank()) || text.length > max) fail(path, "string length outside ${if (empty) 0 else 1}..$max")
            textChars += text.length
            if (textChars > MAX_TOTAL_TEXT_CHARS) fail("plan", "total text too large")
            return text
        }

        private fun optionalString(raw: Map<*, *>, key: String, path: String, max: Int): String? =
            if (raw.containsKey(key)) string(raw[key], "$path.$key", max) else null

        private fun obj(value: Any?, path: String, allowed: Set<String>? = null): Map<*, *> {
            val raw = value as? Map<*, *> ?: fail(path, "expected object")
            if (raw.keys.any { it !is String }) fail(path, "object keys must be strings")
            return if (allowed == null) raw else filterFields(raw, path, allowed)
        }

        private fun filterFields(raw: Map<*, *>, path: String, allowed: Set<String>): Map<*, *> {
            val unknown = raw.keys.filter { it !in allowed }
            if (unknown.isEmpty()) return raw
            if (!recover) fail(path, "unknown field")
            val names = unknown.take(6).map { value ->
                val name = value as String
                if (name.codePointCount(0, name.length) <= 64) name
                    else name.substring(0, name.offsetByCodePoints(0, 63)) + "…"
            }
            val rest = if (unknown.size > names.size) "，另有 ${unknown.size - names.size} 个" else "" // l10n:keep
            note(path, "已忽略 ${unknown.size} 个未知字段（${Json.write(names)}$rest）", unknown.size) // l10n:keep
            return raw.filterKeys { it in allowed }
        }

        private fun integer(value: Any?, path: String, min: Long, max: Long, clamp: Boolean = false): Long {
            val n = when (value) {
                is Int -> value.toLong()
                is Long -> value
                else -> fail(path, "expected integer")
            }
            if ((!recover || !clamp) && n !in min..max) fail(path, "integer outside $min..$max")
            val clamped = n.coerceIn(min, max)
            if (clamped != n) note(path.substringBeforeLast('.'),
                "${path.substringAfterLast('.')} 从 $n 调整为 $clamped（范围 $min..$max）") // l10n:keep
            return clamped
        }

        private fun note(path: String, text: String, count: Int = 1) {
            val change = adjustments.getOrPut(path) { Adjustment() }
            change.notes += text
            change.count += count
        }
    }

    private fun array(value: Any?, path: String, max: Int): List<*> {
        val values = value as? List<*> ?: fail(path, "expected array")
        if (values.isEmpty() || values.size > max) fail(path, "array length outside 1..$max")
        return values
    }

    private fun bool(raw: Map<*, *>, key: String, path: String): Boolean =
        if (raw.containsKey(key)) raw[key] as? Boolean ?: fail("$path.$key", "expected boolean") else false

    private fun fail(path: String, reason: String): Nothing = throw PlanParseException(path, reason)
}
