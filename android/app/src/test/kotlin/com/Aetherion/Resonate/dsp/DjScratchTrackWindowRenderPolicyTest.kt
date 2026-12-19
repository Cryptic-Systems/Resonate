package com.Aetherion.Resonate.dsp

import com.aetherion.resonate.dsp.DjScratchControlMailbox
import com.aetherion.resonate.dsp.DjScratchTrackPcmWindowSource
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DjScratchTrackWindowRenderPolicyTest {
    private class ManualExecutor : Executor {
        private val tasks = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) { tasks.addLast(command) }
        fun runNext() { tasks.removeFirst().run() }
    }

    private fun pcm16(vararg samples: Int): ByteBuffer =
        ByteBuffer.allocate(samples.size * Short.SIZE_BYTES)
            .order(ByteOrder.LITTLE_ENDIAN)
            .apply { samples.forEach { putShort(it.toShort()) }; flip() }

    private fun read(buffer: ByteBuffer): List<Int> {
        val view = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val values = mutableListOf<Int>()
        while (view.remaining() >= Short.SIZE_BYTES) values += view.short.toInt()
        return values
    }

    private fun command(sequence: Long, active: Boolean, velocity: Double, anchorUs: Long) =
        DjScratchControlMailbox.Snapshot(
            sequence = sequence,
            generation = 0L,
            mediaId = "track",
            active = active,
            velocity = velocity,
            anchorMediaTimeUs = anchorUs,
        )

    private fun source(worker: ManualExecutor): DjScratchTrackPcmWindowSource =
        DjScratchTrackPcmWindowSource(
            worker = worker,
            windowDurationUs = 4_000_000L,
            decoder = DjScratchTrackPcmWindowSource.Decoder { key, center, _ ->
                val start = (center - 2_000_000L).coerceAtLeast(0L)
                // Window enforces Android decoder-supported PCM rates (8 kHz+).
                // Keep the assertions in millisecond units by repeating each
                // millisecond value across its eight 8-kHz samples.
                val samples = ShortArray(32_001) { index -> (index / 8).toShort() }
                DjScratchTrackPcmWindowSource.Window(key, start, 8_000, 1, samples)
            },
        ).also {
            it.setTrack("deck-A|track")
            it.request(2_000_000L)
            worker.runNext()
        }

    @Test
    fun rendersTrackWindowWithSignedPlatterMovement() {
        val worker = ManualExecutor()
        val source = source(worker)
        val output = ByteBuffer.allocate(4)
        val policy = DjScratchTrackWindowRenderPolicy()

        assertTrue(policy.render(
            pcm16(9_000, 9_000), output, source, 1_000, 1,
            command(1L, true, 1.0, 1_000_000L),
        ))
        assertEquals(listOf(1_000, 1_001), read(output))
        assertEquals(1_002_000L, policy.cursorMediaTimeUs())

        assertTrue(policy.render(
            pcm16(9_000, 9_000), output, source, 1_000, 1,
            command(2L, true, -1.0, 1_003_000L),
        ))
        assertEquals(listOf(1_003, 1_002), read(output))
        source.close()
    }

    @Test
    fun cacheMissKeepsCursorRecoverableAndRequestsAWindowAcrossBoundary() {
        val worker = ManualExecutor()
        val source = source(worker)
        val policy = DjScratchTrackWindowRenderPolicy()
        val output = ByteBuffer.allocate(4)

        assertTrue(policy.render(
            pcm16(0, 0), output, source, 1_000, 1,
            command(1L, true, 1.0, 3_999_000L),
        ))
        assertEquals(listOf(3_999, 4_000), read(output))

        assertFalse(policy.render(
            pcm16(0, 0), output, source, 1_000, 1,
            command(2L, true, 1.0, 4_000_000L),
        ))
        assertTrue(policy.isScratchActive())
        // The renderer only publishes the missing-page request; the control
        // plane is responsible for pumping the asynchronous decoder worker.
        source.request(4_000_000L)
        worker.runNext()
        // A completed decode must not revive the same stale anchor: the
        // decoder passthrough may have advanced while the cache was missing.
        assertFalse(policy.render(
            pcm16(0, 0), output, source, 1_000, 1,
            command(2L, true, 1.0, 4_000_000L),
        ))
        // A fresh platter position is safe to resume from once the window is ready.
        assertTrue(policy.render(
            pcm16(0, 0), output, source, 1_000, 1,
            command(3L, true, 1.0, 4_001_000L),
        ))
        // The replacement page is centered on the first missing microsecond,
        // so linear interpolation rounds these samples just above 2,000/2,001.
        assertEquals(listOf(2_001, 2_002), read(output))
        source.close()
    }

    @Test
    fun releaseContinuesFromTheScratchCursorAtNormalSpeed() {
        val worker = ManualExecutor()
        val source = source(worker)
        val policy = DjScratchTrackWindowRenderPolicy()
        val output = ByteBuffer.allocate(4)

        assertTrue(policy.render(
            pcm16(0, 0), output, source, 1_000, 1,
            command(1L, true, -1.0, 2_000_000L),
        ))
        assertEquals(listOf(2_000, 1_999), read(output))

        // The final pointer-up anchor may be ahead of the last coalesced audio
        // command. Release must use it, not the renderer's older local cursor.
        val release = command(2L, false, 1.0, 2_500_000L)
        assertTrue(policy.render(pcm16(0, 0), output, source, 1_000, 1, release))
        assertEquals(listOf(2_500, 2_501), read(output))
        assertEquals(2_502_000L, policy.cursorMediaTimeUs())

        // Subsequent release blocks continue monotonically at normal speed.
        assertTrue(policy.render(pcm16(0, 0), output, source, 1_000, 1, release))
        assertEquals(listOf(2_502, 2_503), read(output))
        assertEquals(2_504_000L, policy.cursorMediaTimeUs())
        source.close()
    }
}
