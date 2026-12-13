package android.os

import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** The policy thread is paused before enqueue, never by reversing a main-loop queue. */
object MainQueue {
    val owner: Thread = Thread.currentThread()
    val beforePost = CountDownLatch(1)
    val releasePost = CountDownLatch(1)
    private val tasks = LinkedBlockingQueue<Runnable>()
    fun post(action: Runnable): Boolean {
        beforePost.countDown()
        check(releasePost.await(5, TimeUnit.SECONDS)) { "fixture post barrier timed out" }
        tasks.put(action)
        return true
    }
    fun deliver() {
        check(Thread.currentThread() === owner) { "main-loop action changed threads" }
        checkNotNull(tasks.poll(3, TimeUnit.SECONDS)) { "policy callback was not posted" }.run()
    }
    fun hasQueued(): Boolean = tasks.isNotEmpty()
}

class Looper {
    companion object {
        private val main = Looper()
        fun getMainLooper(): Looper = main
    }
}

class Handler(looper: Looper) {
    init { check(looper === Looper.getMainLooper()) }
    fun post(action: Runnable): Boolean = MainQueue.post(action)
}
