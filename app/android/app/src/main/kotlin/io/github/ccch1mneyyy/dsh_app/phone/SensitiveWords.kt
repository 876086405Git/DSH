package io.github.ccch1mneyyy.dsh_app.phone

// The word lists behind the safety rules, in one place so the
// core's SafetyGate (which asks) and the accessibility ScreenReader (which marks
// `⚠` on the lines the gate will ask about) can never drift apart. Plain Kotlin,
// no Android types: JVM-tested.

object SensitiveWords {
    /** Sensitive actions: a target whose label or view id hits one of these needs a confirm. */
    val confirm: List<String> = listOf(
        // l10n:keep external UI matcher
        "发送", "发布", "提交", "支付", "付款", "购买", "下单", "转账", "发红包", "塞钱进红包",
        // l10n:keep external UI matcher
        "删除", "清空", "卸载", "注销", "退出登录", "授权", "拨打",
    )

    /**
     * Money and deletion words also count inside a short control label ("确认删除照片",
     * "Confirm payment of $10"), unless a noun follows them ("支付明细", "购买记录").
     */
    private val irreversible = listOf(
        "支付", "付款", "购买", "下单", "转账", "删除", "清空", "卸载", "注销", // l10n:keep external UI matcher
    )
    private val nounAfter = listOf(
        "宝", "记录", "明细", "历史", "详情", "方式", "设置", "管理", "搜索", // l10n:keep external UI matcher
    )
    private val irreversibleEnglish = listOf(
        "pay", "payment", "purchase", "buy", "checkout", "transfer", "delete", "uninstall", "clear all",
        "place order",
    ).map { word -> word to Regex(wholeWords(word).pattern + "(?!\\s+(?:history|details|method|settings))",
        RegexOption.IGNORE_CASE) }
    private const val SHORT_CONTROL = 12
    private const val SHORT_ENGLISH_CONTROL = 32

    /** The same intent in view-id words (`btn_send`, `payButton`). Matched as whole id words. */
    val confirmIdWords: Set<String> = setOf(
        "send", "publish", "submit", "pay", "payment", "checkout", "purchase", "buy",
        "transfer", "delete", "uninstall", "logout", "signout",
        "unregister", "authorize", "dial",
    )

    /** English control labels use word boundaries: "buy" must not match "buyer". */
    private val confirmEnglish = (confirmIdWords + setOf(
        "post", "call", "log out", "sign out", "place order",
    )).map { word -> word to wholeWords(word) }

    // Automatic taps have no model decision or user question; retain their original broad rules.
    private val autoConfirm = listOf(
        "发送", "发布", "提交", "支付", "付款", "购买", "下单", "转账", "红包", // l10n:keep external UI matcher
        "删除", "清空", "卸载", "注销", "退出登录", "授权", "同意", "拨打", // l10n:keep external UI matcher
    )
    private val autoConfirmIdWords = setOf(
        "send", "publish", "submit", "pay", "payment", "checkout", "purchase", "buy",
        "transfer", "redpacket", "hongbao", "delete", "uninstall", "logout", "signout",
        "unregister", "authorize", "agree", "clear", "dial",
    )
    private val autoConfirmEnglish = (autoConfirmIdWords + setOf(
        "post", "call", "log out", "sign out", "place order", "red packet",
    )).map { wholeWords(it) }

    fun autoTapBlocked(label: String?, viewId: String?): Boolean {
        val text = label?.trim().orEmpty()
        if (text.isNotEmpty()) {
            if (autoConfirm.any { text.contains(it) &&
                    (text.length <= 24 || text.startsWith(it) || text.endsWith(it)) }) return true
            if (autoConfirmEnglish.any { pattern -> pattern.findAll(text).any {
                    text.length <= 24 || it.range.first == 0 || it.range.last == text.lastIndex
                } }) return true
        }
        return idWords(viewId).any { it in autoConfirmIdWords }
    }

    /** Navigation, local history and receiving a code or gift are not outgoing actions. */
    private val nonActionLabels = setOf(
        // l10n:keep external UI matcher
        "支付宝", "购买记录", "订单记录", "发送验证码", "获取验证码",
        // l10n:keep external UI matcher
        "清空搜索历史", "搜索历史", "删除搜索记录", "领红包", "拆红包",
    )

    /** A price, count or arrow around the action word ("确认支付 ¥23.50", "发送(3)", "去付款 >") is not part of the label's edge. */
    private val edgeNoise = Regex(
        "^(?:[¥￥\$€£]\\s*)?\\d[\\d,.]*\\s*(?:元|块)?\\s+|" +
            "[\\s:：]*[(（\\[【]?\\s*(?:[¥￥\$€£]\\s*)?\\d[\\d,.]*\\s*(?:元|块|件|个)?\\s*[)）\\]】]?\$|" +
            "[\\s>›»→·•…!！。,，:：]+\$",
    )

    private fun actionText(label: String): String {
        var text = label
        while (true) {
            val next = edgeNoise.replace(text, "").trim()
            if (next == text || next.isEmpty()) return text
            text = next
        }
    }

    private fun wholeWords(word: String): Regex = Regex(
        "(?<![\\p{L}\\p{N}_])" + word.split(' ').joinToString("\\s+") { Regex.escape(it) } +
            "(?![\\p{L}\\p{N}_])", RegexOption.IGNORE_CASE,
    )

    private val otpHint = wholeWords("otp")
    private val oneTimeHint = wholeWords("one-time")

    /** Secret inputs: their contents stay masked even when the person permits typing. */
    val secret: List<String> = listOf(
        // l10n:keep external UI matcher
        "支付密码", "密码", "验证码", "校验码", "动态码", "安全码", "cvv", "cvc",
        "password", "passcode", "verification code",
    )

    /** Secret-field view-id words (`et_pwd`, `smsCode`). */
    val secretIdWords: Set<String> = setOf(
        "password", "passwd", "pwd", "passcode", "otp", "cvv", "cvc", "smscode", "verifycode", "authcode",
    )

    /**
     * The word that makes tapping this target sensitive, or null. [label] is the rendered
     * control text (text → contentDescription → hint), [viewId] the resource id if any.
     * Action words must open or close the label, including short labels.
     */
    fun confirmHit(label: String?, viewId: String?): String? {
        val text = actionText(label?.trim().orEmpty())
        if (text in nonActionLabels) return null
        if (text.isNotEmpty()) {
            for (word in confirm) {
                if (text.startsWith(word) || text.endsWith(word)) return word
            }
            for ((word, pattern) in confirmEnglish) {
                for (match in pattern.findAll(text)) {
                    if (match.range.first == 0 || match.range.last == text.lastIndex)
                        return word
                }
            }
            if (text.length <= SHORT_CONTROL) {
                for (word in irreversible) {
                    var at = text.indexOf(word)
                    while (at >= 0) {
                        val rest = text.substring(at + word.length)
                        if (nounAfter.none { rest.startsWith(it) }) return word
                        at = text.indexOf(word, at + 1)
                    }
                }
            }
            if (text.length <= SHORT_ENGLISH_CONTROL) {
                irreversibleEnglish.firstOrNull { (_, pattern) -> pattern.containsMatchIn(text) }?.let { return it.first }
            }
        }
        return idWords(viewId).firstOrNull { it in confirmIdWords }
    }

    /** The word that makes this input a secret (password / code) field, or null. */
    fun secretHit(hint: String?, description: String?, viewId: String?): String? {
        for (value in listOf(hint, description)) {
            val text = value?.lowercase() ?: continue
            secret.firstOrNull { text.contains(it) }?.let { return it }
            // Keep the background reader's OTP / one-time hints without matching "hotpot".
            if (otpHint.containsMatchIn(text)) return "otp"
            if (oneTimeHint.containsMatchIn(text)) return "one-time"
        }
        return idWords(viewId).firstOrNull { it in secretIdWords }
    }

    /**
     * `com.tencent.mm:id/btn_sendMsg` → [btn, send, msg, btnsend, sendmsg]: the id tail split
     * on separators and camelCase, lower-cased, plus each pair of neighbours joined (so
     * `verify_code` also yields `verifycode`).
     */
    fun idWords(viewId: String?): List<String> {
        if (viewId.isNullOrBlank()) return emptyList()
        val tail = viewId.substringAfterLast(":id/").substringAfterLast('/')
        val words = mutableListOf<String>()
        val current = StringBuilder()
        fun flush() { if (current.isNotEmpty()) { words.add(current.toString().lowercase()); current.setLength(0) } }
        for ((index, char) in tail.withIndex()) {
            when {
                !char.isLetterOrDigit() -> flush()
                char.isUpperCase() && index > 0 && tail[index - 1].isLowerCase() -> { flush(); current.append(char) }
                else -> current.append(char)
            }
        }
        flush()
        return words + words.zipWithNext { a, b -> a + b }
    }
}
