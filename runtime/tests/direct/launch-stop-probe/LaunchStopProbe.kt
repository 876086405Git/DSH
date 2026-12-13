package io.github.ccch1mneyyy.dsh_app.runtime

import android.content.Context
import android.os.MainQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

/** Each case runs in a fresh JVM: LaunchStart is deliberately once per process. */
fun main(args: Array<String>) {
    check(Thread.currentThread() === MainQueue.owner)
    val case = args.single()
    val context = Context()
    val controller = RuntimeController().also { context.controller = it }
    val errors = mutableListOf<String>()
    var waiterReleased: Boolean? = null
    fun expect(value: Boolean, message: String) { if (!value) errors += message }
    fun begin() {
        LaunchStart.onActivityCreate(context)
        check(MainQueue.beforePost.await(3, TimeUnit.SECONDS)) { "policy did not reach post" }
    }
    fun deliver() {
        MainQueue.releasePost.countDown()
        MainQueue.deliver()
    }
    try {
        when (case) {
            "pending-stop" -> {
                controller.phase = RuntimeController.Phase.STARTING
                begin()
                val waiterStarted = CountDownLatch(1)
                val waiterDone = CountDownLatch(1)
                val answer = AtomicReference<Boolean?>()
                val waiter = thread(name = "launch-decision-waiter", isDaemon = true) {
                    waiterStarted.countDown()
                    answer.set(LaunchStart.awaitDecision(2_000))
                    waiterDone.countDown()
                }
                check(waiterStarted.await(1, TimeUnit.SECONDS))
                expect(controller.stopProcess(), "ordinary stop was rejected")
                controller.worker.drain()
                expect(controller.phase == RuntimeController.Phase.INSTALLED, "queued stop did not complete")
                waiterReleased = waiterDone.await(250, TimeUnit.MILLISECONDS)
                expect(waiterReleased == true && answer.get() == false, "pending decision waiter was not retired by STOP")
                deliver()
                waiter.join(2_500)
                expect(controller.starts == 0, "late automatic callback requested START after STOP")
                expect(LaunchStart.decided == false, "cancelled auto-start decision was not false")
            }
            "stop-before-activity" -> {
                expect(controller.stopProcess(), "idle stop was rejected")
                begin()
                deliver()
                expect(controller.starts == 1 && LaunchStart.decided == true, "earlier STOP cancelled a later first Activity decision")
            }
            "rejected-stop" -> {
                begin()
                expect(!controller.stopProcess(expectedGeneration = 99, expectedOwner = "retired"), "stale stop was accepted")
                deliver()
                expect(controller.starts == 1 && LaunchStart.decided == true, "rejected STOP cancelled the pending decision")
            }
            "completed-decision" -> {
                begin()
                deliver()
                expect(controller.starts == 1 && LaunchStart.decided == true, "first decision did not request START")
                expect(controller.stopProcess(), "later stop was rejected")
                LaunchStart.onActivityCreate(context)
                expect(LaunchStart.decided == true, "later STOP rewrote a completed decision")
                expect(controller.starts == 1 && !MainQueue.hasQueued(), "Activity recreation repeated auto-start")
            }
            else -> error("unknown case")
        }
        expect(context.preferences.autoStart, "STOP changed the persistent auto-start preference")
    } finally {
        MainQueue.releasePost.countDown()
    }
    fun quote(value: String) = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
    println("{\"case\":${quote(case)},\"starts\":${controller.starts},\"decided\":${LaunchStart.decided}," +
        "\"waiterReleasedBeforeCallback\":$waiterReleased,\"autoStartPreference\":${context.preferences.autoStart}," +
        "\"errors\":[${errors.joinToString(",", transform = ::quote)}]}")
    check(errors.isEmpty()) { errors.joinToString("; ") }
}
