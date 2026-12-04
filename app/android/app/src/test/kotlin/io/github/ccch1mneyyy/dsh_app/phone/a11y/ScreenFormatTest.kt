package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.*
import org.junit.Assert.*
import org.junit.Test

class ScreenFormatTest {
    private fun format(vararg nodes: UiNode): FormattedScreen {
        val bounds = Box(0, 0, 400, 800)
        return ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false,
            listOf(UiWindow(1, WindowKind.APP, "example.app", null, bounds, UiNode(bounds = bounds, children = nodes.toList())))))
    }

    private fun companionInput(vararg nodes: UiNode, budget: Int = 3000): ScreenInput {
        val bounds = Box(0, 0, 400, 800)
        return ScreenInput("s1", "Example", "example.app", 400, 800, false,
            listOf(UiWindow(1, WindowKind.APP, "example.app", null, bounds,
                UiNode(bounds = bounds, children = nodes.toList()))), charBudget = budget)
    }

    private fun companion(input: ScreenInput): FormattedScreen {
        // On the original formatter, fail on the visible 60-character result,
        // not on an unavailable entry point. Invocation failures still fail.
        val method = try { ScreenFormat::class.java.getMethod("formatCompanion", ScreenInput::class.java) }
            catch (_: NoSuchMethodException) { null }
        return if (method == null) ScreenFormat.format(input)
            else method.invoke(ScreenFormat, input) as FormattedScreen
    }

    @Test fun companionRecallsIndividualChildrenOfOneClickableRow() {
        val bounds = Box(0, 100, 300, 150)
        val title = "灯塔 · 第八集"
        val author = "阿舟"
        val row = UiNode(clickable = true, bounds = bounds, children = listOf(
            UiNode(text = title, bounds = bounds),
            UiNode(desc = author, bounds = bounds),
            UiNode(text = author, bounds = bounds),
        ))
        val input = companionInput(row)
        val phone = ScreenFormat.format(input)
        val screen = companion(input)
        val label = "$title · $author"
        assertEquals(label, phone.elements.single().label)
        assertEquals(phone.elements.single().fingerprint, screen.elements.single().fingerprint)
        assertEquals(listOf(label, title, author), screen.companionElementTexts)
    }

    @Test fun companionKeepsTheChildrenOfAnAbsorbedCheckbox() {
        val bounds = Box(0, 100, 300, 150)
        val title = "灯塔 · 第八集"
        val author = "阿舟"
        val check = UiNode(checkable = true, bounds = bounds, children = listOf(
            UiNode(text = title, bounds = bounds), UiNode(text = author, bounds = bounds),
        ))
        for (prefix in listOf(null, "收藏")) {
            val row = UiNode(clickable = true, bounds = bounds, children =
                listOfNotNull(prefix?.let { UiNode(text = it, bounds = bounds) }, check))
            val input = companionInput(row)
            val label = listOfNotNull(prefix, title, author).joinToString(" · ")
            assertEquals(label, ScreenFormat.format(input).elements.single().label)
            assertEquals(listOfNotNull(label, prefix, title, author), companion(input).companionElementTexts)
        }
    }

    @Test fun companionOnlyRecallsComponentsPublishedWithinTheRowAndPageBudgets() {
        val bounds = Box(0, 100, 300, 150)
        fun row(vararg labels: String, own: String? = null) = UiNode(text = own, clickable = true,
            bounds = bounds, children = labels.map { UiNode(text = it, bounds = bounds) })
        val input = companionInput(
            row("可见作者", "甲".repeat(220), "截断后的作者"),
            row("未展示的孩子", own = "父标签"),
            *Array(12) { row("乙".repeat(70), "中间行作者$it") },
            budget = 600,
        )
        val screen = companion(input)
        assertTrue(screen.hidden > 0)
        val terms = screen.companionElementTexts
        assertTrue(terms.contains("可见作者"))
        assertTrue(terms.contains("父标签"))
        assertFalse(terms.contains("未展示的孩子"))
        assertFalse(terms.contains("甲".repeat(220)))
        assertFalse(terms.contains("截断后的作者"))
        for (index in 0 until 12) {
            val author = "中间行作者$index"
            assertEquals(screen.elements.any { it.label.endsWith(" · $author") }, terms.contains(author))
        }
    }

    @Test fun companionKeepsLongChatAndPostTextWithoutChangingPhoneLabels() {
        for (length in listOf(180, 199, 200)) {
            val raw = "甲".repeat(length - 6) + "饼干灯塔再见"
            val input = companionInput(UiNode(className = "android.widget.TextView", text = raw,
                bounds = Box(0, 100, 300, 150)))
            val phone = ScreenFormat.format(input)
            val screen = companion(input)
            assertEquals(raw, screen.elements.single().label)
            assertTrue(screen.text, screen.text.contains(raw))
            assertEquals(raw, screen.elements.single().fullText)
            assertEquals("甲".repeat(59) + "…", phone.elements.single().label)
            assertEquals(phone.text, ScreenFormat.format(input).text)
        }
    }

    @Test fun companionCapsAtTwoHundredWithoutSplittingUnicodeOrEscapingTheOriginalTwice() {
        val emoji = "\uD83D\uDE00"
        val cases = listOf(
            "甲".repeat(201) to ("甲".repeat(199) + "…"),
            ("甲".repeat(198) + emoji) to ("甲".repeat(198) + emoji),
            ("甲".repeat(198) + emoji + "乙") to ("甲".repeat(198) + "…"),
            ("甲".repeat(197) + emoji + "乙丙") to ("甲".repeat(197) + emoji + "…"),
            ("草稿 \"A\" \\ " + "甲".repeat(150)) to ("草稿 \"A\" \\ " + "甲".repeat(150)),
        )
        for ((raw, expected) in cases) {
            val input = companionInput(UiNode(className = "android.widget.Button", text = raw, clickable = true,
                bounds = Box(0, 100, 300, 150)))
            val screen = companion(input)
            val received = Json.parse(String(Json.write(screen.text).toByteArray(Charsets.UTF_8),
                Charsets.UTF_8)) as String
            assertEquals(expected, screen.elements.single().label)
            assertEquals(raw, screen.elements.single().fullText)
            assertEquals(screen.text, received)
            assertFalse(received.contains('\uFFFD'))
            val published = if ('"' in expected || '\\' in expected) Json.write(expected) else expected
            assertTrue(received, received.contains("[1] 按钮 $published"))
            assertTrue(ScreenFormat.format(input).elements.single().label.length <= 60)
        }
    }

    @Test fun companionReadsLongInputNamesAndValuesThroughTheSameMasking() {
        val label = "草稿" + "甲".repeat(178)
        val value = "乙".repeat(190)
        val input = companionInput(
            UiNode(className = "android.widget.EditText", desc = label, text = value, editable = true,
                bounds = Box(0, 100, 300, 150)),
            UiNode(className = "android.widget.EditText", hint = "密码", text = "never-visible-password",
                password = true, editable = true, bounds = Box(0, 200, 300, 250)),
            UiNode(className = "android.widget.EditText", hint = "验证码", text = "123456",
                editable = true, bounds = Box(0, 300, 300, 350)),
        )
        val screen = companion(input)
        assertEquals(label, screen.elements.first().label)
        assertEquals(value, screen.elements.first().value)
        assertTrue(screen.text, screen.text.contains("$label = ${Json.write(value)}"))
        assertFalse(screen.text.contains("never-visible-password"))
        assertFalse(screen.text.contains("123456"))
        val phone = ScreenFormat.format(input)
        assertEquals(60, phone.elements.first().label.length)
        assertTrue(phone.text.contains(Json.write("乙".repeat(59) + "…")))
        assertFalse(phone.text.contains(value))
    }

    @Test fun companionUsesItsLongEncodedRowsForThePageBudgetWithoutToolAdvice() {
        val nodes = (0..19).map { index ->
            UiNode(className = "android.widget.Button", text = "x\\\"".repeat(60) + index, clickable = true,
                bounds = Box(0, 10 + index * 24, 300, 30 + index * 24))
        }
        val input = companionInput(*nodes.toTypedArray(), budget = 600)
        val before = ScreenFormat.format(input)
        val screen = companion(input)
        val after = ScreenFormat.format(input)
        assertTrue(screen.hidden > 0)
        assertTrue("Encoded companion text fits its existing page budget: ${screen.text.length}",
            screen.text.length <= 600)
        assertTrue(screen.elements.isNotEmpty())
        assertEquals(nodes.first().text, screen.elements.first().label)
        assertTrue(screen.text.contains("…另有 ${screen.hidden} 项"))
        assertFalse(screen.text.contains("collect"))
        assertFalse(screen.text.contains("scroll"))
        assertTrue(before.text.contains("用 collect 或 scroll"))
        assertEquals(before.text, after.text)
        assertEquals(before.keys, after.keys)
        assertEquals(before.elements.map { it.fingerprint }, after.elements.map { it.fingerprint })
        assertTrue(after.elements.all { it.label.length <= 60 })
    }

    @Test fun companionDropsGeneratedPoorTreeAdviceButKeepsThoseWordsInPageText() {
        val raw = "这条帖子讨论 collect 和 scroll 的区别。"
        val input = companionInput(UiNode(text = raw, bounds = Box(0, 100, 300, 150)))
        val screen = companion(input)
        assertTrue(screen.poorTree)
        assertEquals(1, screen.textNodes)
        assertTrue(screen.text.contains(raw))
        assertFalse(screen.text.contains(ScreenFormat.POOR_TREE_NOTE))
        assertTrue(ScreenFormat.format(input).text.contains(ScreenFormat.POOR_TREE_NOTE))
    }

    private fun buttonWindows(viewId: String?): List<UiWindow> {
        val frame = Box(0, 0, 400, 800)
        val button = UiNode(className = "android.widget.Button", text = "继续", clickable = true,
            viewId = viewId, bounds = Box(0, 100, 300, 150))
        return listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame,
            UiNode(bounds = frame, children = listOf(button))))
    }

    private fun buttonElement(viewId: String?): ScreenElement = ScreenFormat.format(
        ScreenInput("s1", "Example", "example.app", 400, 800, false, buttonWindows(viewId)),
    ).elements.single()

    @Test fun aChangedButtonViewIdCannotResolveAnOldScreenElement() {
        val old = buttonElement("example.app:id/next_button")
        val fresh = ScreenFormat.index(buttonWindows("example.app:id/pay_button"))
        assertNull(fresh.firstOrNull { it.fingerprint == old.fingerprint })
        assertEquals(old.fingerprint,
            ScreenFormat.index(buttonWindows("example.app:id/next_button")).single().fingerprint)
    }

    @Test fun acquiringOrLosingAButtonViewIdAlsoInvalidatesItsIdentity() {
        for ((before, after) in listOf(null to "example.app:id/pay_button", "example.app:id/pay_button" to null)) {
            val old = buttonElement(before)
            assertNull(ScreenFormat.index(buttonWindows(after)).firstOrNull { it.fingerprint == old.fingerprint })
        }
        assertEquals(buttonElement(null).fingerprint, ScreenFormat.index(buttonWindows(null)).single().fingerprint)
    }

    @Test fun sameButtonLabelCanRequireANewConfirmationBecauseOfItsViewId() {
        val tasks = PhoneTasks().apply { begin(); approve("example.app") }
        val gate = SafetyGate({ PhonePolicies() }, tasks, { null })
        fun verdict(viewId: String?): SafetyGate.Verdict {
            val el = buttonElement(viewId)
            val target = TargetInfo("s1", el.id, el.role, el.label, "example.app", "Example",
                el.password, el.secret, el.editable, el.viewId)
            return gate.checkWrite(WriteKind.TAP, target, "example.app", "Example")
        }
        assertTrue(verdict("example.app:id/next_button") is SafetyGate.Verdict.Allow)
        val changed = verdict("example.app:id/pay_button") as SafetyGate.Verdict.Confirm
        assertEquals("sensitive:pay", changed.reason)
    }

    @Test fun passwordContentsNeverAppearAndCodesAreSecret() {
        val screen = format(
            UiNode(className = "android.widget.EditText", text = "never-visible-password", hint = "密码",
                bounds = Box(0, 100, 300, 150), editable = true, password = true),
            UiNode(className = "android.widget.EditText", text = "123456", hint = "验证码",
                bounds = Box(0, 200, 300, 250), editable = true),
        )
        assertFalse(screen.text.contains("never-visible-password"))
        assertFalse(screen.text.contains("123456"))
        assertTrue(screen.elements.any { it.password })
        assertTrue(screen.elements.any { it.secret && !it.password })
    }

    @Test fun warningMarkerAndWriteGateUseTheSameSensitiveSource() {
        val screen = format(UiNode(className = "android.widget.Button", text = "发送",
            bounds = Box(0, 100, 300, 150), clickable = true))
        val element = screen.elements.single()
        assertTrue(screen.text.contains("⚠"))
        val tasks = PhoneTasks().apply { begin(); approve("example.app") }
        val gate = SafetyGate({ PhonePolicies() }, tasks, { null })
        val target = TargetInfo("s1", element.id, element.role, element.label, "example.app", "Example",
            element.password, element.secret, element.editable, element.viewId)
        val verdict = gate.checkWrite(WriteKind.TAP, target, "example.app", "Example") as SafetyGate.Verdict.Confirm
        assertEquals("sensitive:${element.sensitiveWord}", verdict.reason)
    }

    @Test fun anUnreadableWindowIsNotCalledAPoorTree() {
        val frame = Box(0, 0, 400, 800)
        val windows = listOf(UiWindow(1, WindowKind.APP, "com.github.android", "GitHub", frame, UiNode(bounds = frame)))
        val unreadable = ScreenFormat.format(
            ScreenInput("s1", "GitHub", "com.github.android", 400, 800, false, windows,
                notes = listOf("提示：这一屏读不到"), unreadable = true),
        )
        assertFalse(unreadable.text.contains(ScreenFormat.POOR_TREE_NOTE))
        assertTrue(unreadable.text.contains("这一屏读不到"))

        // 同样的空树,没有"被过滤"的证据时,照旧说文字信息不足。
        val poor = ScreenFormat.format(ScreenInput("s2", "GitHub", "com.github.android", 400, 800, false, windows))
        assertTrue(poor.text.contains(ScreenFormat.POOR_TREE_NOTE))
    }

    @Test fun screenshotMasksIncludeFieldsOutsideTheTextBudget() {
        val frame = Box(0, 0, 400, 800)
        val passwordBox = Box(0, 500, 300, 550)
        val codeBox = Box(0, 600, 300, 650)
        val root = UiNode(bounds = frame, children = listOf(
            UiNode(bounds = passwordBox, password = true, editable = true),
            UiNode(bounds = codeBox, text = "验证码", showingHint = true, editable = true),
            UiNode(bounds = Box(0, 100, 300, 150), text = "ordinary", editable = true),
        ))
        val windows = listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, root))
        assertEquals(listOf(passwordBox, codeBox), secretFieldBounds(windows))
    }

    @Test fun splitWindowSourcesAreFilteredTogetherAndSurviveSnapshotCopies() {
        val display = Box(0, 0, 400, 800)
        val upper = Box(0, 0, 400, 400)
        val lower = Box(0, 400, 400, 800)
        val windows = listOf(
            UiWindow(7, WindowKind.APP, "allowed.app", "A", upper,
                UiNode(ref = 1, bounds = upper, children = listOf(
                    UiNode(ref = 2, text = "A_PUBLIC_MARKER", bounds = Box(10, 10, 300, 50))))),
            UiWindow(8, WindowKind.APP, "denied.app", "B", lower,
                UiNode(ref = 3, className = "android.widget.ListView", scrollable = true,
                    scroll = Scroll.FORWARD, bounds = lower, children = listOf(
                        UiNode(ref = 4, text = "B_PUBLIC_MARKER", bounds = Box(10, 410, 300, 450)))))
        )
        val formatted = ScreenFormat.format(ScreenInput("s1", "A", "allowed.app",
            display.width, display.height, false, windows))
        assertTrue(formatted.text.contains("A_PUBLIC_MARKER"))
        assertTrue(formatted.text.contains("B_PUBLIC_MARKER"))
        assertTrue(formatted.elements.any { it.packageName == "denied.app" })
        val list = ScreenFormat.index(windows).single { it.kind == ElementKind.LIST }
        assertEquals(8, list.windowId)
        assertTrue(list.itemTexts.any { it.contains("B_PUBLIC_MARKER") })
        val sources = windows.mapNotNull { it.packageName }.toSet()
        val snapshot = ScreenSnapshot("s1", formatted.text, "A", "allowed.app",
            readPackages = sources)
        val copied = snapshot.copy(image = byteArrayOf(1), imageMime = "image/png")
        assertEquals(sources, copied.readPackages)
        var policy = PhonePolicies()
        val gate = SafetyGate({ policy }, PhoneTasks(), { null })
        assertSame(copied, gate.filterScreen(copied))
        assertEquals("s1", gate.filterScreen(copied).id)
        policy = PhonePolicies(denyPackages = listOf("denied.app"))
        assertNull(gate.checkRead("allowed.app", "A"))
        assertEquals("deny-list", gate.checkRead("denied.app", "B")?.rule)
        val refused = gate.filterScreen(copied)
        assertFalse(refused.text.contains("A_PUBLIC_MARKER"))
        assertFalse(refused.text.contains("B_PUBLIC_MARKER"))
        assertNull(refused.image)
        assertEquals(sources, refused.readPackages)
        var policyReads = 0
        val changingGate = SafetyGate({
            policyReads++
            PhonePolicies(denyPackages = listOf(if (policyReads <= 2) "denied.app" else "allowed.app"))
        }, PhoneTasks(), { null })
        val changingResult = changingGate.filterScreen(copied)
        assertFalse(changingResult.text.contains("A_PUBLIC_MARKER"))
        assertFalse(changingResult.text.contains("B_PUBLIC_MARKER"))
        assertNull(changingResult.image)
        assertEquals(1, policyReads)
    }

    /** vivo's calculator: the display EditText reads "" with no hint while it shows 12+30. */
    @Test fun anInputWithoutAShownHintIsNotCalledEmpty() {
        val display = format(UiNode(className = "android.widget.EditText", text = "", hint = "",
            viewId = "com.android.bbkcalculator:id/formula", bounds = Box(0, 100, 300, 150), clickable = true, editable = true))
        val line = display.text.lines().single { it.contains("formula") }
        assertFalse(line, line.contains("空"))
        val search = format(UiNode(className = "android.widget.EditText", text = "搜索", showingHint = true,
            bounds = Box(0, 100, 300, 150), editable = true))
        assertTrue(search.text, search.text.lines().single { it.contains("搜索") }.contains("空"))
        // Hint metadata alone is not a hint on screen.
        val hinted = format(UiNode(className = "android.widget.EditText", hint = "昵称",
            bounds = Box(0, 100, 300, 150), editable = true))
        assertFalse(hinted.text, hinted.text.lines().single { it.contains("昵称") }.contains("空"))
    }
}
