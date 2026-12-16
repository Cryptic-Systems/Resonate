package com.Aetherion.Resonate.export

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineMixMp3ExportRunnerTest {
    private class FakeNative : OfflineMp3Encoder.NativeApi {
        var destroyed = 0
        override fun create(sampleRate: Int, bitrateKbps: Int): Long = 9L
        override fun encode(handle: Long, interleavedStereoPcm16: ShortArray): ByteArray = byteArrayOf()
        override fun finish(handle: Long): ByteArray {
            val header = byteArrayOf(0xff.toByte(), 0xfb.toByte(), 0x90.toByte(), 0xc0.toByte())
            val frameLength = 144_000 * 128 / 44_100
            val frame = header + ByteArray(frameLength - header.size)
            return frame + frame
        }
        override fun destroy(handle: Long) { destroyed++ }
    }

    private fun plan() = OfflineMixRenderPlan(
        sampleRate = 44_100,
        totalFrames = 2L * 1152L,
        tracks = listOf(
            OfflineMixRenderPlan.Track("a", "content://music/a", 2304, 0, 0, 2304),
            OfflineMixRenderPlan.Track("b", "content://music/b", 2304, 1152, 0, 2304),
        ),
        transitions = listOf(
            OfflineMixRenderPlan.Transition("a", "b", 1152, 1152, 1152, 0),
        ),
    )

    private fun metadata() = OfflineId3Tag.Metadata(
        title = "Offline Mix",
        artists = listOf("Artist"),
        album = "Resonate",
        trackListing = listOf("Artist - One", "Artist - Two"),
    )

    private fun publisher(): (File, File, Int, Int, Long) -> OfflineMp3Publisher.PublishedFile =
        { temporary: File, destination: File, rate: Int, bitrate: Int, frames: Long ->
            OfflineMp3Publisher.publish(
                temporary, destination, rate, bitrate, frames,
                rename = { source, target -> assertTrue(File(source).renameTo(File(target))) },
            )
        }

    @Test
    fun rendersEncodesValidatesAndPublishesCompleteMix() {
        val directory = createTempDir(prefix = "resonate-export-runner-")
        val destination = File(directory, "offline-mix.mp3")
        val native = FakeNative()
        val runner = OfflineMixMp3ExportRunner(
            context = null,
            renderMix = { _, _, _, _, onBlock ->
                onBlock(0L, ShortArray(2304 * 2))
                OfflineMixRenderResult(OfflineMixRenderResult.Status.COMPLETED, 2304L)
            },
            publishFile = publisher(),
            decodeOutput = { _, _ ->
                OfflineDecodeResult(
                    OfflineDecodeResult.Status.COMPLETED,
                    decodedFrames = 2304L,
                    format = OfflinePcmFormat(44_100, 2),
                )
            },
        )

        val result = runner.export(
            plan(), directory, destination, metadata(), 128, native,
        )

        assertEquals(OfflineMixMp3ExportRunner.Result.Status.COMPLETED, result.status)
        assertEquals(2304L, result.renderedFrames)
        assertTrue(destination.isFile)
        assertEquals(1, native.destroyed)
        directory.deleteRecursively()
    }

    @Test
    fun cancellationNeverPublishesPartialMp3() {
        val directory = createTempDir(prefix = "resonate-export-cancel-")
        val destination = File(directory, "offline-mix.mp3")
        val native = FakeNative()
        val runner = OfflineMixMp3ExportRunner(
            context = null,
            renderMix = { _, _, _, _, _ ->
                OfflineMixRenderResult(OfflineMixRenderResult.Status.CANCELLED, 512L)
            },
            publishFile = publisher(),
        )

        val result = runner.export(
            plan(), directory, destination, metadata(), 128, native,
        )

        assertEquals(OfflineMixMp3ExportRunner.Result.Status.CANCELLED, result.status)
        assertFalse(destination.exists())
        assertEquals(1, native.destroyed)
        directory.deleteRecursively()
    }

    @Test
    fun rejectsUndecodableMp3BeforePublishing() {
        val directory = createTempDir(prefix = "resonate-export-decode-failure-")
        val destination = File(directory, "offline-mix.mp3")
        val native = FakeNative()
        val runner = OfflineMixMp3ExportRunner(
            context = null,
            renderMix = { _, _, _, _, onBlock ->
                onBlock(0L, ShortArray(2304 * 2))
                OfflineMixRenderResult(OfflineMixRenderResult.Status.COMPLETED, 2304L)
            },
            publishFile = publisher(),
            decodeOutput = { _, _ ->
                OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, detail = "Decoder rejected test MP3.")
            },
        )

        val result = runner.export(plan(), directory, destination, metadata(), 128, native)

        assertEquals(OfflineMixMp3ExportRunner.Result.Status.FAILED, result.status)
        assertFalse(destination.exists())
        assertEquals(1, native.destroyed)
        directory.deleteRecursively()
    }

    @Test
    fun rejectsRenderedFrameCountMismatchBeforePublishing() {
        val directory = createTempDir(prefix = "resonate-export-short-")
        val destination = File(directory, "offline-mix.mp3")
        val native = FakeNative()
        val runner = OfflineMixMp3ExportRunner(
            context = null,
            renderMix = { _, _, _, _, onBlock ->
                onBlock(0L, ShortArray(1024 * 2))
                OfflineMixRenderResult(OfflineMixRenderResult.Status.COMPLETED, 1024L)
            },
            publishFile = publisher(),
        )

        val result = runner.export(
            plan(), directory, destination, metadata(), 128, native,
        )

        assertEquals(OfflineMixMp3ExportRunner.Result.Status.FAILED, result.status)
        assertFalse(destination.exists())
        assertEquals(1, native.destroyed)
        directory.deleteRecursively()
    }
}
