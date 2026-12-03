package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneToolCatalog
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import org.junit.Assert.*
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Real Core -> recorder -> compiler -> store -> resolver, with S27's unchanged goal checks. */
@RunWith(Parameterized::class)
class PhoneSkillObservedReplayTest(private val scenarioId: String) {
    companion object {
        @JvmStatic @Parameterized.Parameters(name = "{0}")
        fun scenarios() = listOf("continuous-feed", "draft-save", "duplicate-buttons", "form-submit",
            "mid-task-confirmation", "search-results", "toggle-setting", "web-filter", "web-page-two")
            .map { arrayOf(it) }
    }

    @Test fun theFirstReplayResponseAlreadySatisfiesTheOriginalGoal() {
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == scenarioId }
        val request = PhonePlanRequests.batch(scenario.model, BenchmarkPlanStrategy.READS_AND_ACTIONS).single()
        assertTrue(request is BenchmarkRequest.Plan)
        request as BenchmarkRequest.Plan
        assertEquals(scenario.model, request.steps)
        val folder = TemporaryFolder()
        folder.create()
        try {
            val compiled = PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
                PhoneReplaySkills(fixture, folder.newFolder("training"), "training").use { skills ->
                    val model = ScriptedPhoneModel()
                    val arguments = model.requestPlan(request.steps, request.strategy)
                    fixture.clock.advance(2_000, "main_model")
                    val output = skills.core.call(PhoneToolCatalog.RUN, arguments)
                    model.receive(output, request.steps.last())
                    val native = checkNotNull(output.nativePlanResult)
                    assertEquals(PlanOutcome.DONE, native.outcome)
                    assertTrue(native.steps.all { it.completed })
                    fixture.finish(1, output.text.length.toLong())
                    val compilation = skills.compileTraining(goalVerified = true)
                    assertTrue(compilation.toString(), compilation is PhoneReplaySkills.Compilation.Ready)
                    (compilation as PhoneReplaySkills.Compilation.Ready).compiled
                }
            }
            PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
                PhoneReplaySkills(fixture, folder.newFolder("replay"), "replay").use { skills ->
                    val arguments = skills.install(compiled)
                    fixture.clock.advance(2_000, "main_model")
                    val output = skills.core.call(PhoneToolCatalog.RUN, arguments)
                    val native = checkNotNull(output.nativePlanResult)
                    assertEquals(output.text, PlanOutcome.DONE, native.outcome)
                    assertEquals(compiled.script.steps.size, native.steps.size)
                    assertTrue(native.steps.all { it.completed })
                    // No follow-up screen read or write retry can repair this assertion.
                    ScriptedPhoneModel().receive(output, request.steps.last())
                    val measured = fixture.finish(1, output.text.length.toLong())
                    assertEquals(scenario.transitions.size, measured.dispatches)
                    assertEquals(1, measured.modelCalls)
                    skills.finish(goalVerified = true)
                }
            }
        } finally { folder.delete() }
    }
}
