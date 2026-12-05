package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.PhonePolicies
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.SafetyGate
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.WriteKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.DispatchTargetMatch
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class BackgroundDispatchTargetTest {
    @Test fun onlyAnExplicitNativeMissingReplyBeforeAnyInputCanSkipAnOptionalStep() {
        val response = mapOf<String, Any?>(Proto.OK to false, Proto.ERROR to "targetMatchRefused",
            Proto.DISPATCH_TARGET_MISSING to true, Proto.ACTION_ATTEMPTED to false)
        assertTrue(BackgroundDispatchTarget.missing(response::get))
        val invalid = listOf(Proto.OK to null, Proto.OK to true, Proto.OK to 0,
            Proto.ERROR to null, Proto.ERROR to "dispatchTargetRecheck", Proto.ERROR to "elementMissing",
            Proto.DISPATCH_TARGET_MISSING to null, Proto.DISPATCH_TARGET_MISSING to false,
            Proto.DISPATCH_TARGET_MISSING to 1, Proto.DISPATCH_TARGET_MISSING to "true",
            Proto.ACTION_ATTEMPTED to null, Proto.ACTION_ATTEMPTED to true, Proto.ACTION_ATTEMPTED to 0,
            Proto.ACCEPTED to true, Proto.ACCEPTED to false)
        for ((key, value) in invalid)
            assertFalse(key, BackgroundDispatchTarget.missing((response + (key to value))::get))
        assertFalse(BackgroundDispatchTarget.missing(emptyMap<String, Any?>()::get))
    }

    private fun target(label: String = "打开", viewId: String? = "example:id/open", pkg: String = "example.app") =
        TargetInfo("b1", 1, "按钮", label, pkg, null, false, false, false, viewId)
    private fun facts(vararg values: Element) = values.map { BackgroundRuntime.Fact(it, true, false, false) }
    private fun item(id: Int, text: String, indent: Int = 0, list: Boolean = false) =
        Element(id, if (list) "列表" else "按钮", text, Region.MIDDLE, indent = indent, isScrollable = list,
            bounds = ElementBounds(0, id * 30, 100, id * 30 + 20),
            nativeWindowId = 43, nativeBounds = ElementBounds(0, id * 30, 100, id * 30 + 20))

    @Test fun literalUsesTheFreshTextMatchRatherThanThePreviousIndexOrViewId() {
        val selector = PlanSelector.Literal(text = "打开")
        val encoded = BackgroundDispatchTarget.selector(selector)
        val decoded = checkNotNull(BackgroundDispatchTarget.selector(encoded))
        val current = facts(item(1, "删除"), item(2, "打开").copy(viewId = "example:id/new_open"))
        val result = BackgroundTargetMatch.literal(decoded, current, "example.app", true, 0)
        assertEquals(current[1].element.copy(selectorRecordable = true,
            selectorResolved = PlanSelector.Literal(text = "打开", viewId = "example:id/new_open", role = "button"),
            selectorResolvedRecordable = true),
            (result as DispatchTargetMatch.Result.Found<Element>).target)
    }

    @Test fun literalKeepsItsExplicitOrdinalAndRealWithinScope() {
        val selector = PlanSelector.Literal(text = "打开", within = PlanSelector.Literal(text = "第二组"), index = 1)
        val current = facts(item(1, "第一组", list = true), item(2, "打开", 1),
            item(3, "第二组", list = true), item(4, "打开", 1), item(5, "打开", 1))
        val decoded = checkNotNull(BackgroundDispatchTarget.selector(BackgroundDispatchTarget.selector(selector)))
        assertEquals(5, (BackgroundTargetMatch.literal(decoded, current, "example.app", true, 0)
            as DispatchTargetMatch.Result.Found<Element>).target.id)
        val ambiguous = BackgroundTargetMatch.literal(decoded.copy(index = null), current, "example.app", true, 0)
            as DispatchTargetMatch.Result.Ambiguous
        assertEquals(2, ambiguous.count)
        assertEquals(listOf(4, 5), ambiguous.candidates.map { it.id })
        assertEquals(listOf("打开", "打开"), ambiguous.candidates.map { it.text })
        assertEquals(listOf("button", "button"), ambiguous.candidates.map { it.role })
        assertTrue(ambiguous.candidates.all { it.region?.contains("第二组") == true })
        assertEquals(ambiguous.candidates,
            BackgroundDispatchTarget.candidates(BackgroundDispatchTarget.candidates(ambiguous.candidates)))
        assertEquals(DispatchTargetMatch.Result.Missing,
            BackgroundTargetMatch.literal(decoded.copy(text = "不在场"), current, "example.app", true, 0))
    }

    @Test fun partialLiteralOrdinalsRefuseEvenWithZeroOrOneVisibleMatch() {
        val selector = PlanSelector.Literal(text = "打开", index = 0)
        for (count in 0..2) for ((complete, omitted) in listOf(false to 0, true to 4)) {
            val current = facts(*(1..count).map { item(it, "打开") }.toTypedArray())
            val matched = BackgroundTargetMatch.literal(selector, current, "example.app", complete, omitted)
            assertTrue(matched.toString(), matched is DispatchTargetMatch.Result.Ambiguous)
            assertEquals(count, (matched as DispatchTargetMatch.Result.Ambiguous).candidates.size)
            assertTrue(DispatchTargetMatch.refusal(matched, "打开").contains("不完整"))
        }
    }

    @Test fun partialUniqueLiteralsWithoutOrdinalsRemainUsable() {
        for ((complete, omitted) in listOf(false to 0, true to 4)) {
            val matched = BackgroundTargetMatch.literal(PlanSelector.Literal(text = "打开"),
                facts(item(1, "打开")), "example.app", complete, omitted)
            assertEquals(1, (matched as DispatchTargetMatch.Result.Found<Element>).target.id)
        }
    }

    @Test fun aNumberBoundWithinScopeKeepsItsPrivateWireName() {
        val wire = "甲".repeat(60) + "乙"
        val parent = PlanSelector.Literal(text = BackgroundTree.cap(wire), role = "list",
            bound = PlanSelector.Literal(text = wire, role = "list"))
        val selector = PlanSelector.Literal(text = "打开", within = parent)
        val decoded = checkNotNull(BackgroundDispatchTarget.selector(BackgroundDispatchTarget.selector(selector)))
        assertEquals(parent.bound, (decoded.within as PlanSelector.Literal).bound)
        val current = facts(item(1, wire, list = true), item(2, "打开", 1),
            item(3, "甲".repeat(60) + "丙", list = true), item(4, "打开", 1))
        assertEquals(2, (BackgroundTargetMatch.literal(decoded, current, "example.app", true, 0)
            as DispatchTargetMatch.Result.Found<Element>).target.id)
    }

    @Test fun targetReceiptKeepsTheInputNameSeparateFromTheEnteredValue() {
        val actual = target("typed value").copy(role = "输入框", isEditable = true, inputLabel = "搜索")
        assertEquals(actual, BackgroundDispatchTarget.target(BackgroundDispatchTarget.target(actual)))
        val confirmation = DispatchTargetConfirmation("submit", "example.app", "本次确认句", "label:typed value")
        val previous = checkNotNull(BackgroundDispatchTarget.authorization(
            BackgroundDispatchTarget.authorization(DispatchTargetAuthorization(actual, confirmation))))
        assertEquals(actual, previous.target)
        assertEquals("搜索", previous.target.inputLabel)
        assertEquals(confirmation.targetProjection, previous.confirmation?.targetProjection)
    }

    @Test fun nativeSearchClassificationKeepsItsSubmitPolicyThroughDispatchFacts() {
        val tasks = PhoneTasks().apply { begin(); approve("example.app") }
        val gate = SafetyGate({ PhonePolicies() }, tasks, { null })
        for (nativeSearch in listOf(false, true)) {
            val input = target("Search", "example:id/search").copy(role = "输入框", isEditable = true,
                inputLabel = "Search", isSearchField = nativeSearch)
            val receipt = checkNotNull(BackgroundDispatchTarget.target(BackgroundDispatchTarget.target(input)))
            val authorization = checkNotNull(BackgroundDispatchTarget.authorization(
                BackgroundDispatchTarget.authorization(DispatchTargetAuthorization(input, null)))).target
            for (current in listOf(receipt, authorization)) {
                val verdict = gate.checkWrite(WriteKind.TYPE, current, current.packageName, null,
                    typed = "coffee", submit = true)
                if (nativeSearch) assertSame(SafetyGate.Verdict.Allow, verdict)
                else assertEquals("submit", (verdict as SafetyGate.Verdict.Confirm).reason)
            }
        }
    }

    @Test fun aFreshPrivateScopeKeepsItsNonrecordableFactThroughTheActualTargetReceipt() {
        val raw = "甲".repeat(47) + "1234567890123"
        val longWire = BackgroundTree.label(raw, "", false, false, false)
        val short = BackgroundTree.cap(longWire)
        fun page(duplicate: Boolean): List<BackgroundRuntime.Fact> {
            val parents = if (duplicate) listOf(short, raw) else listOf(short)
            return parents.flatMapIndexed { index, parent -> facts(
                item(2 * index + 1, BackgroundTree.label(parent, "", false, false, false), list = true),
                item(2 * index + 2, "Query", 1).copy(role = "输入框", isEditable = true,
                    viewId = "example:id/query", inputLabel = "Query")) }
        }
        val before = BackgroundRuntime.frame(ScreenSnapshot("b1", "", null, "example.app"),
            page(false), true, 0, true, false)
        val literal = checkNotNull(PhoneSelector.bind(PlanSelector.Literal(viewId = "example:id/query",
            within = PlanSelector.Id("b1", 1)), "b1", before.formatted))
        val decoded = checkNotNull(BackgroundDispatchTarget.selector(BackgroundDispatchTarget.selector(literal)))
        val native = (BackgroundTargetMatch.literal(decoded, page(true), "example.app", true, 0)
            as DispatchTargetMatch.Result.Found<Element>).target
        assertEquals(2, native.id)
        assertEquals(false, native.selectorRecordable)
        val info = target(native.label, native.viewId).copy(elementId = native.id, role = native.role,
            isEditable = true, inputLabel = native.inputLabel, selectorRecordable = native.selectorRecordable)
        val observed = checkNotNull(BackgroundDispatchTarget.target(BackgroundDispatchTarget.target(info)))
        assertEquals(false, observed.selectorRecordable)
        assertEquals("Query", observed.inputLabel)
        assertNull(BackgroundDispatchTarget.target(BackgroundDispatchTarget.target(info.copy(selectorRecordable = null)))
            ?.selectorRecordable)
        assertFalse(BackgroundDispatchTarget.target(info.copy(selectorRecordable = null)).contains("selectorRecordable"))
    }

    @Test fun ordinarySameAppTargetChangesDoNotRequestAnotherPolicyRoundTrip() {
        val previous = BackgroundDispatchTarget.Authorization(target(), null)
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.TAP,
            target("详情", "example:id/details").copy(elementId = 7), previous, false))
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.TYPE,
            target("查询", "example:id/search").copy(role = "输入框", isEditable = true), previous, false))
    }

    @Test fun aChangedSecretOrSensitiveWordReturnsBeforeInput() {
        val previous = BackgroundDispatchTarget.Authorization(target(), null)
        val secret = target().copy(isPassword = true, isEditable = true)
        assertTrue(BackgroundDispatchTarget.needsPolicy(WriteKind.TYPE, secret, previous, false))
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.TYPE, secret, previous, true))
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.TYPE, secret,
            BackgroundDispatchTarget.Authorization(secret, null), true))
        val sensitive = target("删除", "example:id/delete")
        assertNotNull(SafetyRules.sensitiveWord(sensitive.label, sensitive.viewId))
        assertTrue(BackgroundDispatchTarget.needsPolicy(WriteKind.TAP, sensitive, previous, false))
        assertTrue(BackgroundDispatchTarget.needsPolicy(WriteKind.LONG_TAP, sensitive, previous, false))
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.SCROLL, sensitive, previous, false))
    }

    @Test fun onlyTheExistingConfirmationProjectionChangesNeedReapproval() {
        val old = target("甲".repeat(35))
        val confirmation = BackgroundDispatchTarget.Confirmation("every-write", old.packageName,
            "label:" + SafetyRules.quoteText(old.label, 30))
        val previous = BackgroundDispatchTarget.Authorization(old, confirmation)
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.TAP,
            old.copy(label = "甲".repeat(34) + "乙", elementId = 5), previous, false))
        assertTrue(BackgroundDispatchTarget.needsPolicy(WriteKind.TAP, old.copy(label = "详情"), previous, false))
        assertTrue(BackgroundDispatchTarget.needsPolicy(WriteKind.TAP, old.copy(packageName = "another.app"), previous, false))
        assertTrue(BackgroundDispatchTarget.needsPolicy(WriteKind.SCROLL, old.copy(packageName = "another.app"), previous, false))
    }

    @Test fun liftedSecretMetadataOnlyReturnsForAChangedTypeConfirmationSentence() {
        val old = target().copy(isEditable = true)
        val actual = old.copy(isSecretField = true)
        val previous = BackgroundDispatchTarget.Authorization(old,
            BackgroundDispatchTarget.Confirmation("every-write", old.packageName,
                "label:" + SafetyRules.quoteText(old.label, 30)))
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.TAP, actual, previous, true))
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.LONG_TAP, actual, previous, true))
        assertTrue(BackgroundDispatchTarget.needsPolicy(WriteKind.TYPE, actual, previous, true, "value"))
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.TYPE, actual, previous, true, SafetyRules.MASK))
        assertFalse(BackgroundDispatchTarget.needsPolicy(WriteKind.TYPE, actual, previous.copy(confirmation = null), true, "value"))
    }

    @Test fun onlyAnExplicitUnattemptedReplyCanAskTheHostToResumeAdmission() {
        val reply = mapOf<String, Any?>(Proto.OK to false, Proto.ERROR to "dispatchTargetRecheck",
            Proto.DISPATCH_TARGET_RECHECK to 1, Proto.DISPATCH_TARGET_INDEX to 2, Proto.ACTION_ATTEMPTED to false)
        assertTrue(BackgroundDispatchTarget.recheck(reply::get))
        for (key in reply.keys) assertFalse(key, BackgroundDispatchTarget.recheck((reply - key)::get))
        for (changed in listOf(reply + (Proto.OK to true), reply + (Proto.ACTION_ATTEMPTED to true),
            reply + (Proto.ACCEPTED to true), reply + (Proto.ACCEPTED to false),
            reply + (Proto.ERROR to "inputRejected"), reply + (Proto.DISPATCH_TARGET_INDEX to 0))) {
            assertFalse(changed.toString(), BackgroundDispatchTarget.recheck(changed::get))
        }
    }

    @Test fun aSuccessfulTargetedReplyRequiresBothTheCheckMarkerAndMatchingFacts() {
        val actual = target().copy(elementId = 2)
        val reply = mapOf<String, Any?>(Proto.DISPATCH_TARGET_RECHECK to 0,
            Proto.DISPATCH_TARGET_INDEX to 2, Proto.DISPATCH_TARGET_FACTS to BackgroundDispatchTarget.target(actual))
        assertTrue(BackgroundDispatchTarget.acknowledged(reply::get, "b1"))
        for (key in reply.keys) assertFalse(key, BackgroundDispatchTarget.acknowledged((reply - key)::get, "b1"))
        for (changed in listOf(reply + (Proto.DISPATCH_TARGET_RECHECK to 1),
            reply + (Proto.DISPATCH_TARGET_RECHECK to false), reply + (Proto.DISPATCH_TARGET_INDEX to 1),
            reply + (Proto.DISPATCH_TARGET_FACTS to "{}"), reply + (Proto.DISPATCH_TARGET_FACTS to 1))) {
            assertFalse(changed.toString(), BackgroundDispatchTarget.acknowledged(changed::get, "b1"))
        }
        assertFalse(BackgroundDispatchTarget.acknowledged(reply::get, "b2"))
        val message = Reasons.of("dispatchTargetUnverified", null)
        assertTrue(message.contains("无法确认"))
        assertTrue(message.contains("不要自动重复动作"))
        assertFalse(message.contains("没有执行"))
    }

    @Test fun aMatchingRefusalPreservesItsSpecificMaskedReasonOnlyBeforeInput() {
        val detail = DispatchTargetMatch.refusal(DispatchTargetMatch.Result.Replaced("另一个人"), "原目标")
        assertEquals(detail, Reasons.of("targetMatchRefused", detail, actionAttempted = false))
        assertTrue(Reasons.of("targetMatchRefused", detail, textAccepted = true, actionAttempted = true)
            .startsWith("输入框已接受文字请求"))
        assertTrue(Reasons.of("targetMatchRefused", detail, textAccepted = true, actionAttempted = false)
            .startsWith("输入框已接受文字请求"))
    }
}
