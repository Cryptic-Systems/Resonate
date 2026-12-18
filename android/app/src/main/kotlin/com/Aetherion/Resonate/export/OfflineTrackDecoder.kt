package com.Aetherion.Resonate.export

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.io.IOException
import java.nio.ByteOrder

internal object OfflineDecodePolicy {
    fun supportsUri(uri: Uri): Boolean = supportsScheme(uri.scheme)

    /** Pure scheme policy kept separate so it can be tested on the JVM without Android Uri stubs. */
    fun supportsScheme(scheme: String?): Boolean = scheme in setOf("content", "file", "android.resource")

    fun supportsPcm(sampleRate: Int, channels: Int, encoding: Int): Boolean =
        sampleRate in 8_000..192_000 &&
            channels in 1..2 &&
            encoding == AudioFormat.ENCODING_PCM_16BIT
}

internal data class OfflinePcmFormat(
    val sampleRate: Int,
    val channels: Int,
)

internal data class OfflineDecodeResult(
    val status: Status,
    val decodedFrames: Long = 0L,
    val format: OfflinePcmFormat? = null,
    val detail: String? = null,
) {
    enum class Status { COMPLETED, CANCELLED, UNSUPPORTED, FAILED }
}

/**
 * Bounded-memory MediaExtractor/MediaCodec decoder for offline exports.
 *
 * PCM blocks are delivered synchronously to the caller; this decoder never
 * accumulates an entire track in memory. The consumer must copy/process each
 * block before returning. It deliberately accepts only PCM16 mono/stereo so
 * unsupported decoder output fails explicitly rather than being misread.
 */
internal class OfflineTrackDecoder(private val context: Context) {
    fun decode(
        uri: Uri,
        onPcmBlock: (samples: ShortArray, format: OfflinePcmFormat, presentationTimeUs: Long) -> Boolean,
        shouldContinue: () -> Boolean = { true },
    ): OfflineDecodeResult {
        if (!OfflineDecodePolicy.supportsUri(uri)) {
            return OfflineDecodeResult(OfflineDecodeResult.Status.UNSUPPORTED, detail = "Unsupported source URI scheme.")
        }

        var extractor: MediaExtractor? = null
        var codec: MediaCodec? = null
        var decodedFrames = 0L
        var outputFormat: OfflinePcmFormat? = null
        var inputEos = false
        var outputEos = false
        var idleOutputPolls = 0
        val info = MediaCodec.BufferInfo()

        try {
            extractor = MediaExtractor()
            extractor.setDataSource(context, uri, null)

            var selectedFormat: MediaFormat? = null
            for (track in 0 until extractor.trackCount) {
                val candidate = extractor.getTrackFormat(track)
                val mime = candidate.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    selectedFormat = candidate
                    extractor.selectTrack(track)
                    break
                }
            }
            val sourceFormat = selectedFormat
                ?: return OfflineDecodeResult(OfflineDecodeResult.Status.UNSUPPORTED, detail = "No audio track found.")
            val mime = sourceFormat.getString(MediaFormat.KEY_MIME)
                ?: return OfflineDecodeResult(OfflineDecodeResult.Status.UNSUPPORTED, detail = "Audio MIME type is missing.")

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(sourceFormat, null, null, 0)
            codec.start()

            while (!outputEos) {
                if (!shouldContinue()) {
                    return OfflineDecodeResult(OfflineDecodeResult.Status.CANCELLED, decodedFrames, outputFormat)
                }
                if (!inputEos) {
                    val inputIndex = codec.dequeueInputBuffer(CODEC_TIMEOUT_US)
                    if (inputIndex >= 0) {
                        val inputBuffer = codec.getInputBuffer(inputIndex)
                            ?: return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, decodedFrames, outputFormat, "Decoder input buffer unavailable.")
                        inputBuffer.clear()
                        val sampleSize = extractor.readSampleData(inputBuffer, 0)
                        if (sampleSize < 0) {
                            codec.queueInputBuffer(inputIndex, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputEos = true
                        } else {
                            val presentationTimeUs = extractor.sampleTime.coerceAtLeast(0L)
                            codec.queueInputBuffer(inputIndex, 0, sampleSize, presentationTimeUs, extractor.sampleFlags)
                            extractor.advance()
                        }
                    }
                }

                when (val outputIndex = codec.dequeueOutputBuffer(info, CODEC_TIMEOUT_US)) {
                    MediaCodec.INFO_TRY_AGAIN_LATER -> {
                        idleOutputPolls++
                        if (idleOutputPolls > MAX_IDLE_POLLS) {
                            return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, decodedFrames, outputFormat, "Decoder stopped producing output.")
                        }
                    }
                    MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val format = codec.outputFormat
                        val sampleRate = format.integerOr(MediaFormat.KEY_SAMPLE_RATE, 0)
                        val channels = format.integerOr(MediaFormat.KEY_CHANNEL_COUNT, 0)
                        val encoding = format.integerOr(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                        if (!OfflineDecodePolicy.supportsPcm(sampleRate, channels, encoding)) {
                            return OfflineDecodeResult(
                                OfflineDecodeResult.Status.UNSUPPORTED,
                                decodedFrames,
                                detail = "Decoder output must be PCM16 mono/stereo at 8–192 kHz.",
                            )
                        }
                        val nextFormat = OfflinePcmFormat(sampleRate, channels)
                        if (outputFormat != null && outputFormat != nextFormat) {
                            return OfflineDecodeResult(
                                OfflineDecodeResult.Status.UNSUPPORTED,
                                decodedFrames,
                                outputFormat,
                                "Decoder output format changed mid-track.",
                            )
                        }
                        outputFormat = nextFormat
                        idleOutputPolls = 0
                    }
                    else -> if (outputIndex >= 0) {
                        idleOutputPolls = 0
                        try {
                            if (info.size > 0) {
                                val format = outputFormat
                                    ?: return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, decodedFrames, detail = "PCM output format was not announced.")
                                val bytesPerFrame = format.channels * Short.SIZE_BYTES
                                if (info.offset < 0 || info.size < 0 || info.size % bytesPerFrame != 0) {
                                    return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, decodedFrames, format, "Decoder returned a partial PCM frame.")
                                }
                                val buffer = codec.getOutputBuffer(outputIndex)
                                    ?: return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, decodedFrames, format, "Decoder output buffer unavailable.")
                                if (info.offset.toLong() + info.size > buffer.capacity()) {
                                    return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, decodedFrames, format, "Decoder output range exceeds buffer capacity.")
                                }
                                buffer.position(info.offset)
                                buffer.limit(info.offset + info.size)
                                val pcm = ShortArray(info.size / Short.SIZE_BYTES)
                                val view = buffer.slice().order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                                view.get(pcm)
                                if (pcm.isNotEmpty()) {
                                    if (!onPcmBlock(pcm, format, info.presentationTimeUs)) {
                                        return OfflineDecodeResult(OfflineDecodeResult.Status.CANCELLED, decodedFrames, format)
                                    }
                                    decodedFrames += pcm.size / format.channels
                                }
                            }
                            if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outputEos = true
                        } finally {
                            codec.releaseOutputBuffer(outputIndex, false)
                        }
                    }
                }
            }

            val format = outputFormat
                ?: return OfflineDecodeResult(OfflineDecodeResult.Status.UNSUPPORTED, decodedFrames, detail = "No decoded PCM format was produced.")
            if (decodedFrames == 0L) {
                return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, detail = "Audio decoder produced no samples.")
            }
            return OfflineDecodeResult(OfflineDecodeResult.Status.COMPLETED, decodedFrames, format)
        } catch (error: IOException) {
            return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, decodedFrames, outputFormat, error.message ?: "Audio source could not be read.")
        } catch (error: RuntimeException) {
            return OfflineDecodeResult(OfflineDecodeResult.Status.FAILED, decodedFrames, outputFormat, error.message ?: "Audio decoder failed.")
        } finally {
            try { codec?.stop() } catch (_: Exception) { }
            try { codec?.release() } catch (_: Exception) { }
            try { extractor?.release() } catch (_: Exception) { }
        }
    }

    private fun MediaFormat.integerOr(key: String, fallback: Int): Int =
        if (containsKey(key)) getInteger(key) else fallback

    private companion object {
        const val CODEC_TIMEOUT_US = 10_000L
        const val MAX_IDLE_POLLS = 500
    }
}
