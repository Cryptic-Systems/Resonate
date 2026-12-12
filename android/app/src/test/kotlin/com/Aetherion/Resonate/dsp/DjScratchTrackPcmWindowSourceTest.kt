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
                    startMediaTimeUs = center - 125L,
                    sampleRate = 8_000,
                    channelCount = 1,
                    samples = shortArrayOf(100, 200, 300),
                )
            },
            windowDurationUs = 8_000L,
        )
        source.setTrack("deck-A-track-1")
        val sample = FloatArray(1)

        assertFalse(source.readFrame(1_000L, sample))
        assertTrue(worker.isEmpty())
        source.request(1_000L)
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
                    key, center, 8_000, 1, shortArrayOf(123, 456),
                )
            },
        )
        val sample = FloatArray(1)
        source.setTrack("old")
        assertFalse(source.readFrame(2_000L, sample))
        source.request(2_000L)
        worker.runNext()
        assertTrue(source.readFrame(2_000L, sample))
        assertEquals(123f, sample[0], 0f)

        source.setTrack("new")
        assertFalse(source.readFrame(2_000L, sample))
        source.request(2_000L)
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
                    key, center, 8_000, 1, shortArrayOf(777, 888),
                )
            },
        )
        val sample = FloatArray(1)
        source.setTrack("old")
        assertFalse(source.readFrame(3_000L, sample))
        source.request(3_000L)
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

    @Test
    fun forwardScratchPrefetchesOverlappingWindowsBeyondOneWindowDuration() {
        val worker = ManualExecutor()
        var decodeCount = 0
        val source = DjScratchTrackPcmWindowSource(
            worker = worker,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, duration ->
                decodeCount += 1
                val frames = (duration * 8_000L / 1_000_000L).toInt()
                DjScratchTrackPcmWindowSource.Window(
                    key, (center - duration / 2L).coerceAtLeast(0L),
                    8_000, 1, ShortArray(frames) { 321 },
                )
            },
        )
        source.setTrack("long-forward-scratch")
        source.request(4_000_000L)
        worker.runNext()

        // Approaching the first page's forward edge schedules its neighbor early.
        assertTrue(source.canReadRange(6_600_000.0, 6_700_000.0))
        source.request(6_600_000L)
        assertFalse(worker.isEmpty())
        worker.runNext()
        assertTrue(source.canReadRange(9_000_000.0, 9_100_000.0))

        // The next page is prefetched before its edge too; the performance has
        // crossed the original eight-second decode window without a cache gap.
        assertTrue(source.canReadRange(12_600_000.0, 12_700_000.0))
        source.request(12_600_000L)
        worker.runNext()
        assertTrue(source.canReadRange(17_000_000.0, 17_100_000.0))
        assertEquals(3, decodeCount)
        source.close()
    }

    @Test
    fun highVelocityRenderRangeRequestsTheMissingForwardAndReversePage() {
        fun sourceFor(trackKey: String): Pair<DjScratchTrackPcmWindowSource, ManualExecutor> {
            val worker = ManualExecutor()
            val source = DjScratchTrackPcmWindowSource(
                worker = worker,
                decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, duration ->
                    val frames = (duration * 8_000L / 1_000_000L).toInt()
                    DjScratchTrackPcmWindowSource.Window(
                        key, (center - duration / 2L).coerceAtLeast(0L),
                        8_000, 1, ShortArray(frames) { 432 },
                    )
                },
            )
            source.setTrack(trackKey)
            return source to worker
        }

        // A fast forward platter step can cross the page before the normal
        // prefetch lead is reached. The midpoint is still in the old page;
        // the missing edge itself must trigger the next decode.
        val (forward, forwardWorker) = sourceFor("fast-forward")
        forward.request(4_000_000L)
        forwardWorker.runNext()
        assertFalse(forward.canReadRange(7_500_000.0, 8_500_000.0))
        assertTrue(forwardWorker.isEmpty())
        forward.request(7_500_000L)
        forwardWorker.runNext()
        assertTrue(forward.canReadRange(7_500_000.0, 8_500_000.0))
        forward.close()

        // Reverse motion needs the page before the earliest retained window.
        // A midpoint-based request can land in a gap or in the wrong page.
        val (reverse, reverseWorker) = sourceFor("fast-reverse")
        reverse.request(20_000_000L)
        reverseWorker.runNext()
        assertFalse(reverse.canReadRange(11_500_000.0, 12_500_000.0))
        assertTrue(reverseWorker.isEmpty())
        reverse.request(11_500_000L)
        reverseWorker.runNext()
        assertTrue(reverse.canReadRange(11_500_000.0, 12_500_000.0))
        reverse.close()
    }

    @Test
    fun aRenderRangeCanCrossAnOverlappingPageBoundaryWithoutMissing() {
        val worker = ManualExecutor()
        val source = DjScratchTrackPcmWindowSource(
            worker = worker,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, duration ->
                val frames = (duration * 8_000L / 1_000_000L).toInt()
                val value = if (center < 8_000_000L) 321 else 654
                DjScratchTrackPcmWindowSource.Window(
                    key, (center - duration / 2L).coerceAtLeast(0L),
                    8_000, 1, ShortArray(frames) { value.toShort() },
                )
            },
        )
        source.setTrack("boundary-spanning-scratch")
        source.request(4_000_000L)
        worker.runNext()
        assertTrue(source.canReadRange(6_600_000.0, 6_700_000.0))
        source.request(6_600_000L)
        worker.runNext()

        // This block starts in the original page and ends in its prefetched
        // overlapping neighbor. Both sides must be available before rendering.
        assertTrue(source.canReadRange(7_950_000.0, 8_050_000.0))
        val sample = FloatArray(1)
        assertEquals(1, source.readFrameCached(7_990_000.0, sample))
        assertEquals(321f, sample[0], 0f)
        assertEquals(1, source.readFrameCached(8_010_000.0, sample))
        assertEquals(654f, sample[0], 0f)
        source.close()
    }

    @Test
    fun reverseScratchPrefetchesOverlappingWindowsAcrossMultiplePages() {
        val worker = ManualExecutor()
        var decodeCount = 0
        val source = DjScratchTrackPcmWindowSource(
            worker = worker,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, duration ->
                decodeCount += 1
                val frames = (duration * 8_000L / 1_000_000L).toInt()
                DjScratchTrackPcmWindowSource.Window(
                    key, (center - duration / 2L).coerceAtLeast(0L),
                    8_000, 1, ShortArray(frames) { 654 },
                )
            },
        )
        source.setTrack("long-reverse-scratch")
        source.request(20_000_000L)
        worker.runNext()

        assertTrue(source.canReadRange(17_300_000.0, 17_400_000.0))
        source.request(17_300_000L)
        worker.runNext()
        assertTrue(source.canReadRange(12_000_000.0, 12_100_000.0))

        assertTrue(source.canReadRange(11_300_000.0, 11_400_000.0))
        source.request(11_300_000L)
        worker.runNext()
        assertTrue(source.canReadRange(6_000_000.0, 6_100_000.0))
        assertEquals(3, decodeCount)
        source.close()
    }

}
