package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen

class PlanParseException(val path: String, reason: String) : IllegalArgumentException("$path: $reason")

/** Model input only. No driver calls, schema coercion or execution-time validation. */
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

    fun parse(text: String): PhonePlan {
        // The escaped JSON can be larger than its decoded strings.
        if (text.length > MAX_TOTAL_TEXT_CHARS * 6) fail("plan", "JSON too large")
        val value = try { Json.parseStrict(text, maxDepth = 32) }
        catch (_: Json.JsonException) { fail("plan", "invalid JSON") }
        return parse(value)
    }

    fun parse(value: Any?): PhonePlan = Reader().parse(value)

    private class Reader {
        private var textChars = 0
        private var conditionCount = 0
        private var screen = PhoneScreen.MAIN

        fun parse(value: Any?): PhonePlan {
            val plan = obj(value, "plan", setOf("steps", "screen"))
            screen = when (optionalString(plan, "screen", "plan", 10)) {
                null, "main" -> PhoneScreen.MAIN
                "background" -> PhoneScreen.BACKGROUND
                else -> fail("plan.screen", "expected main or background")
            }
            val steps = array(plan["steps"], "plan.steps", MAX_STEPS)
                .mapIndexed { index, item -> step(item, "plan.steps[$index]") }
            return PhonePlan(steps, screen)
        }

        private fun step(value: Any?, path: String): PlanStep {
            val raw = obj(value, path)
            val name = string(raw["do"], "$path.do", 16)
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
            keys(raw, path, fields + setOf("do", "expect", "optional", "timeout_ms"))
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
                    if (raw.containsKey("max_pages")) integer(raw["max_pages"], "$path.max_pages", 1, 30).toInt() else 10,
                    if (raw.containsKey("until")) string(raw["until"], "$path.until", MAX_TEXT_CHARS, empty = true) else null)
                else -> PlanAction.Read
            }
            return PlanStep(action,
                expect = if (raw.containsKey("expect")) condition(raw["expect"], "$path.expect") else null,
                optional = bool(raw, "optional", path),
                timeoutMs = if (raw.containsKey("timeout_ms")) integer(raw["timeout_ms"], "$path.timeout_ms", 1, MAX_TIMEOUT_MS) else null)
        }

        private fun optionalSelector(raw: Map<*, *>, path: String): PlanSelector? =
            if (raw.containsKey("on")) selector(raw["on"], "$path.on") else null

        private fun selector(value: Any?, path: String, depth: Int = 1): PlanSelector {
            if (depth > MAX_DEPTH) fail(path, "selector nested too deeply")
            val raw = obj(value, path)
            if (raw.containsKey("screen") || raw.containsKey("id")) {
                keys(raw, path, setOf("screen", "id"))
                val sid = string(raw["screen"], "$path.screen", 64)
                if (!screenId.matches(sid)) fail("$path.screen", "invalid screen id")
                if (sid[0] != screen.prefix) fail("$path.screen", "selector belongs to another screen")
                return PlanSelector.Id(sid, integer(raw["id"], "$path.id", 1, Int.MAX_VALUE.toLong()).toInt())
            }
            keys(raw, path, setOf("text", "desc", "view_id", "role", "in", "index"))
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
    }

    private fun obj(value: Any?, path: String, allowed: Set<String>? = null): Map<*, *> {
        val raw = value as? Map<*, *> ?: fail(path, "expected object")
        if (raw.keys.any { it !is String }) fail(path, "object keys must be strings")
        if (allowed != null) keys(raw, path, allowed)
        return raw
    }

    private fun keys(raw: Map<*, *>, path: String, allowed: Set<String>) {
        if (raw.keys.any { it !in allowed }) fail(path, "unknown field")
    }

    private fun array(value: Any?, path: String, max: Int): List<*> {
        val values = value as? List<*> ?: fail(path, "expected array")
        if (values.isEmpty() || values.size > max) fail(path, "array length outside 1..$max")
        return values
    }

    private fun bool(raw: Map<*, *>, key: String, path: String): Boolean =
        if (raw.containsKey(key)) raw[key] as? Boolean ?: fail("$path.$key", "expected boolean") else false

    private fun integer(value: Any?, path: String, min: Long, max: Long): Long {
        val n = when (value) {
            is Int -> value.toLong()
            is Long -> value
            else -> fail(path, "expected integer")
        }
        if (n !in min..max) fail(path, "integer outside $min..$max")
        return n
    }

    private fun fail(path: String, reason: String): Nothing = throw PlanParseException(path, reason)
}
