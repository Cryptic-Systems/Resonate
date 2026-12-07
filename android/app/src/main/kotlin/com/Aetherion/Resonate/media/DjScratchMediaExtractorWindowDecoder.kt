package com.Aetherion.Resonate.media

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import com.aetherion.resonate.dsp.DjScratchTrackPcmWindowSource
import java.io.IOException
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

/**
 * MediaCodec output buffers are concatenated into one time-addressed PCM window.
 * Reject a chunk whose PTS would make that concatenation lie about source time.
 * A two-microsecond tolerance covers integer-microsecond PTS rounding at the
 * supported sample rates without bridging a real timestamp discontinuity.
 */
internal fun isDjScratchPcmChunkContiguous(
    expectedNextSampleTimeUs: Double,
    actualChunkStartTimeUs: Long,
): Boolean =
    expectedNextSampleTimeUs.isFinite() &&
        actualChunkStartTimeUs >= 0L &&
        abs(actualChunkStartTimeUs.toDouble() - expectedNextSampleTimeUs) <= 2.0

/**
 * Bounded, off-audio-thread decoder for a random-access scratch PCM window.
 *
 * The caller owns the worker executor and invokes [decode] away from playback
 * and render callbacks. Content/file sources are supported here; network
 * sources deliberately return null until a Media3-compatible DataSource
 * adapter can provide authenticated/ranged input without duplicating headers.
 */
internal class DjScratchMediaExtractorWindowDecoder(
    private val context: Context,
) {
    fun decode(
        uri: Uri,
        trackKey: String,
        centerMediaTimeUs: Long,
        durationUs: Long,
    ): DjScratchTrackPcmWindowSource.Window? {
        if (trackKey.isBlank() || centerMediaTimeUs < 0L ||
            durationUs !in MIN_WINDOW_US..MAX_WINDOW_US ||
            uri.scheme !in setOf("content", "file", "android.resource")
        ) return null

        val halfWindowUs = durationUs / 2L
        val requestedStartUs = (centerMediaTimeUs - halfWindowUs).coerceAtLeast(0L)
        val requestedEndUs = if (centerMediaTimeUs > Long.MAX_VALUE - halfWindowUs) {
            Long.MAX_VALUE
        } else {
            centerMediaTimeUs + halfWindowUs
        }

        var extractor: MediaExtractor? = null
        var codec: MediaCodec? = null
        try {
            extractor = MediaExtractor()
            extractor.setDataSource(context, uri, null)

            var audioFormat: MediaFormat? = null
            var audioTrackIndex = -1
            for (index in 0 until extractor.trackCount) {
                val candidate = extractor.getTrackFormat(index)
                val mime = candidate.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioFormat = candidate
                    audioTrackIndex = index
                    break
                }
            }
            val sourceFormat = audioFormat ?: return null
            if (audioTrackIndex < 0) return null
            extractor.selectTrack(audioTrackIndex)
            extractor.seekTo(requestedStartUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

            val mime = sourceFormat.getString(MediaFormat.KEY_MIME) ?: return null
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(sourceFormat, null, null, 0)
            codec.start()

            var sampleRate = sourceFormat.integerOr(MediaFormat.KEY_SAMPLE_RATE, 0)
            var channels = sourceFormat.integerOr(MediaFormat.KEY_CHANNEL_COUNT, 0)
            if (sampleRate !in 8_000..192_000 || channels !in 1..2) return null

            var pcm = ShortArray(0)
            var writtenSamples = 0
            var firstSampleTimeUs: Long? = null
            var inputEos = false
            var outputEos = false
            var outputFormatSeen = false
            var iterations = 0
            val info = MediaCodec.BufferInfo()

            while (!outputEos && iterations++ < MAX_CODEC_ITERATIONS) {
                if (!inputEos) {
                    val inputIndex = codec.dequeueInputBuffer(CODEC_TIMEOUT_US)
                    if (inputIndex >= 0) {
                        val input = codec.getInputBuffer(inputIndex)
                        if (input == null) {
                            codec.queueInputBuffer(inputIndex, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEos = true
                        } else {
                            input.clear()
                            val sampleSize = extractor.readSampleData(input, 0)
                            val sampleTimeUs = extractor.sampleTime
                            if (sampleSize < 0 || sampleTimeUs < 0L || sampleTimeUs > requestedEndUs) {
                                codec.queueInputBuffer(inputIndex, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                inputEos = true
                            } else {
                                codec.queueInputBuffer(inputIndex, 0, sampleSize, sampleTimeUs, 0)
                                extractor.advance()
                            }
                        }
                    }
                }

                when (val outputIndex = codec.dequeueOutputBuffer(info, CODEC_TIMEOUT_US)) {
                    MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outputFormat = codec.outputFormat
                        sampleRate = outputFormat.integerOr(MediaFormat.KEY_SAMPLE_RATE, sampleRate)
                        channels = outputFormat.integerOr(MediaFormat.KEY_CHANNEL_COUNT, channels)
                        val pcmEncoding = outputFormat.integerOr(
                            MediaFormat.KEY_PCM_ENCODING,
                            AudioFormat.ENCODING_PCM_16BIT,
                        )
                        if (sampleRate !in 8_000..192_000 || channels !in 1..2 ||
                            pcmEncoding != AudioFormat.ENCODING_PCM_16BIT
                        ) return null
                        outputFormatSeen = true
                        val maxFrames = min(
                            DjScratchTrackPcmWindowSource.MAX_WINDOW_FRAMES.toLong(),
                            ceil(durationUs.toDouble() * sampleRate / 1_000_000.0).toLong() + 2L,
                        ).toInt()
                        pcm = ShortArray(maxFrames * channels)
                    }
                    MediaCodec.INFO_TRY_AGAIN_LATER -> Unit
                    else -> if (outputIndex >= 0) {
                        try {
                            if (info.size > 0 && info.presentationTimeUs <= requestedEndUs) {
                                val output = codec.getOutputBuffer(outputIndex) ?: return null
                                output.position(info.offset)
                                output.limit(info.offset + info.size)
                                val bytesPerFrame = channels * Short.SIZE_BYTES
                                val frameCount = output.remaining() / bytesPerFrame
                                val chunkStartUs = info.presentationTimeUs
                                val skipFrames = if (chunkStartUs < requestedStartUs) {
                                    (((requestedStartUs - chunkStartUs).toDouble() * sampleRate / 1_000_000.0).toLong())
                                        .coerceIn(0L, frameCount.toLong()).toInt()
                                } else 0
                                val startUs = chunkStartUs + skipFrames.toLong() * 1_000_000L / sampleRate
                                if (skipFrames < frameCount && startUs <= requestedEndUs) {
                                    val allowedFrames = min(
                                        frameCount - skipFrames,
                                        (((requestedEndUs - startUs).toDouble() * sampleRate / 1_000_000.0).toLong() + 1L)
                                            .coerceAtLeast(0L).toInt(),
                                    )
                                    output.position(output.position() + skipFrames * bytesPerFrame)
                                    val availableSamples = min(
                                        allowedFrames * channels,
                                        pcm.size - writtenSamples,
                                    )
                                    if (availableSamples > 0) {
                                        val firstTimeUs = firstSampleTimeUs
                                        val expectedNextTimeUs = if (firstTimeUs == null) {
                                            null
                                        } else {
                                            firstTimeUs.toDouble() +
                                                (writtenSamples / channels).toDouble() *
                                                1_000_000.0 / sampleRate.toDouble()
                                        }
                                        if (expectedNextTimeUs != null &&
                                            !isDjScratchPcmChunkContiguous(expectedNextTimeUs, startUs)
                                        ) {
                                            // Never concatenate samples across a PTS hole: the
                                            // resulting window would map unrelated PCM to a
                                            // continuous media-time range and scratch audibly jumps.
                                            outputEos = true
                                        } else {
                                            if (firstTimeUs == null) firstSampleTimeUs = startUs
                                            repeat(availableSamples) {
                                                pcm[writtenSamples++] = output.order(java.nio.ByteOrder.LITTLE_ENDIAN).short
                                            }
                                        }
                                    }
                                }
                            }
                        } finally {
                            codec.releaseOutputBuffer(outputIndex, false)
                        }
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0 ||
                            info.presentationTimeUs > requestedEndUs ||
                            (outputFormatSeen && writtenSamples >= pcm.size)
                        ) outputEos = true
                    }
                }
                if (outputFormatSeen && pcm.isEmpty()) return null
            }

            if (iterations >= MAX_CODEC_ITERATIONS || writtenSamples < channels * sampleRate / 10 ||
                firstSampleTimeUs == null
            ) return null
            val completeSamples = writtenSamples - (writtenSamples % channels)
            val result = pcm.copyOf(completeSamples)
            if (result.isEmpty()) return null
            return DjScratchTrackPcmWindowSource.Window(
                trackKey = trackKey,
                startMediaTimeUs = firstSampleTimeUs,
                sampleRate = sampleRate,
                channelCount = channels,
                samples = result,
            )
        } catch (_: IOException) {
            return null
        } catch (_: RuntimeException) {
            return null
        } finally {
            try { codec?.stop() } catch (_: Exception) { }
            try { codec?.release() } catch (_: Exception) { }
            try { extractor?.release() } catch (_: Exception) { }
        }
    }

    private fun MediaFormat.integerOr(key: String, fallback: Int): Int =
        if (containsKey(key)) getInteger(key) else fallback

    private companion object {
        const val MIN_WINDOW_US = 250_000L
        const val MAX_WINDOW_US = 8_000_000L
        const val CODEC_TIMEOUT_US = 10_000L
        const val MAX_CODEC_ITERATIONS = 2_000
    }
}
