package com.aetherion.resonate.dsp

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DjScratchTrackPcmWindowSourceTest {
    private class ManualExecutor : Executor {
        private val tasks = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) { tasks.addLast(command) }
        fun runNext() { tasks.removeFirst().run() }
        fun isEmpty() = tasks.isEmpty()
    }

    @Test
    fun cacheMissReturnsImmediatelyAndWorkerPublishesWindowForSubsequentReads() {
        val worker = ManualExecutor()
        val source = DjScratchTrackPcmWindowSource(
            worker = worker,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, _ ->
                DjScratchTrackPcmWindowSource.Window(
                    trackKey = key,
                    startMediaTimeUs = center - 1_000L,
                    sampleRate = 1_000,
                    channelCount = 1,
                    samples = shortArrayOf(100, 200, 300),
                )
            },
            windowDurationUs = 8_000L,
        )
        source.setTrack("deck-A-track-1")
        val sample = FloatArray(1)

        assertFalse(source.readFrame(1_000L, sample))
        assertFalse(worker.isEmpty())
        worker.runNext()
        assertTrue(source.readFrame(1_000L, sample))
        assertEquals(200f, sample[0], 0f)
        source.close()
    }

    @Test
    fun newTrackInvalidatesPreviouslyPublishedWindow() {
        val worker = ManualExecutor()
        val source = DjScratchTrackPcmWindowSource(
            worker = worker,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, _ ->
                DjScratchTrackPcmWindowSource.Window(
                    key, center, 1_000, 1, shortArrayOf(123, 456),
                )
            },
        )
        val sample = FloatArray(1)
        source.setTrack("old")
        assertFalse(source.readFrame(2_000L, sample))
        worker.runNext()
        assertTrue(source.readFrame(2_000L, sample))
        assertEquals(123f, sample[0], 0f)

        source.setTrack("new")
        assertFalse(source.readFrame(2_000L, sample))
        assertEquals(123f, sample[0], 0f) // miss never exposes stale PCM
        source.close()
    }

    @Test
    fun staleDecodeCannotPublishAfterTrackChangesDuringDecode() {
        val worker = ManualExecutor()
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val source = DjScratchTrackPcmWindowSource(
            worker = worker,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, _ ->
                if (key == "old") {
                    entered.countDown()
                    release.await(2, TimeUnit.SECONDS)
                }
                DjScratchTrackPcmWindowSource.Window(
                    key, center, 1_000, 1, shortArrayOf(777, 888),
                )
            },
        )
        val sample = FloatArray(1)
        source.setTrack("old")
        assertFalse(source.readFrame(3_000L, sample))
        val thread = Thread { worker.runNext() }
        thread.start()
        assertTrue(entered.await(2, TimeUnit.SECONDS))
        source.setTrack("new")
        release.countDown()
        thread.join(2_000)
        assertFalse(source.readFrame(3_000L, sample))
        source.close()
    }

    @Test
    fun rejectsOversizedDecodedWindows() {
        val tooManySamples = ShortArray(DjScratchTrackPcmWindowSource.MAX_WINDOW_FRAMES + 1)
        val rejected = runCatching {
            DjScratchTrackPcmWindowSource.Window(
                "track", 0L, 192_000, 1, tooManySamples,
            )
        }
        assertTrue(rejected.isFailure)
    }
}
