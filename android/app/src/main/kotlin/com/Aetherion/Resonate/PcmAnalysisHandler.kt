package com.Aetherion.Resonate

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Owns short-window PCM decoding and media-head reads used by background analysis.
 * Cancellation invalidates active and queued PCM requests without affecting playback.
 */
internal class PcmAnalysisHandler(context: Context) {
    // PCM work may outlive an Activity during configuration recreation. Keep
    // only application-scoped Android services and post channel replies to the
    // main looper without retaining the outgoing Activity instance.
    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val pcmExecutor = Executors.newSingleThreadExecutor()
    @Volatile private var cancellationGeneration: Long = 0L

    fun cancel(result: MethodChannel.Result) {
        // Invalidates active and already-queued PCM jobs. A fresh request captures
        // the new generation and remains eligible.
        cancellationGeneration += 1L
        result.success(true)
    }

    fun probeMaxBassGainDb(
        pcm16: ByteArray,
        channels: Int,
        sampleRate: Int,
        shelfFreqHz: Float,
        ceilingDb: Float,
        marginDb: Float,
        result: MethodChannel.Result,
    ) {
        val requestGeneration = cancellationGeneration
        pcmExecutor.execute {
            val value: Double? = try {
                if (pcm16.size > 3 * 1024 * 1024 || channels !in 1..8 ||
                    sampleRate !in 8000..192000 || requestGeneration != cancellationGeneration) {
                    null
                } else {
                    val gain = com.aetherion.resonate.dsp.DspEngineJni.nativeProbeMaxBassGainDb(
                        pcm16, channels, sampleRate.toFloat(), shelfFreqHz, ceilingDb, marginDb,
                    )
                    if (gain.isFinite() && gain >= 0f) gain.toDouble() else null
                }
            } catch (_: Throwable) {
                null
            }
            mainHandler.post {
                result.success(if (requestGeneration == cancellationGeneration) value else null)
            }
        }
    }

        /** Read first N bytes of a content:// or file path (ID3 head scan). */
        fun readMediaHead(uriString: String, maxBytes: Int, result: MethodChannel.Result) {
            if (uriString.isBlank()) { result.success(null); return }
            pcmExecutor.execute {
                try {
                    val uri = Uri.parse(uriString)
                    val limit = maxBytes.coerceIn(1024, 2 * 1024 * 1024)
                    val bytes = appContext.contentResolver.openInputStream(uri)?.use { input ->
                        val buf = ByteArray(limit)
                        var off = 0
                        while (off < limit) {
                            val n = input.read(buf, off, limit - off)
                            if (n <= 0) break
                            off += n
                        }
                        if (off <= 0) null else buf.copyOf(off)
                    }
                    mainHandler.post { result.success(bytes) }
                } catch (e: Exception) {
                    try {
                        val file = java.io.File(uriString)
                        if (file.exists() && file.canRead()) {
                            val limit = maxBytes.coerceIn(1024, 2 * 1024 * 1024)
                            val len = minOf(limit.toLong(), file.length()).toInt()
                            val bytes = file.inputStream().use { stream ->
                                val b = stream.readBytes()
                                if (b.size > len) b.copyOf(len) else b
                            }
                            mainHandler.post { result.success(bytes) }
                            return@execute
                        }
                    } catch (_: Exception) {}
                    mainHandler.post { result.success(null) }
                }
            }
        }
    
        /** Decode a short PCM window via MediaExtractor/MediaCodec (MP3/M4A/content://). */
        fun extractPcmWindow(uriString: String, maxSeconds: Double, startMs: Long, result: MethodChannel.Result) {
            if (uriString.isBlank()) { result.success(null); return }
            val requestGeneration = cancellationGeneration
            pcmExecutor.execute {
                var extractor: MediaExtractor? = null
                var codec: MediaCodec? = null
                var sourcePfd: ParcelFileDescriptor? = null
                try {
                    extractor = MediaExtractor()
                    val uri = Uri.parse(uriString)
                    var opened = false
                    try {
                        if (uriString.startsWith("content://") || uriString.startsWith("file://")) {
                            extractor.setDataSource(appContext, uri, null)
                            opened = true
                        }
                    } catch (_: Exception) {}
                    if (!opened) {
                        try {
                            // MediaExtractor may continue reading the descriptor
                            // throughout decode. Keep it open until extractor release;
                            // closing it immediately after setDataSource can truncate
                            // or fail provider-backed sources on some Android builds.
                            sourcePfd = appContext.contentResolver.openFileDescriptor(uri, "r")
                            val descriptor = sourcePfd?.fileDescriptor
                            if (descriptor != null) {
                                extractor.setDataSource(descriptor)
                                opened = true
                            }
                        } catch (_: Exception) {
                            try { sourcePfd?.close() } catch (_: Exception) {}
                            sourcePfd = null
                        }
                    }
                    if (!opened) {
                        try { extractor.setDataSource(uriString); opened = true } catch (_: Exception) {}
                    }
                    if (!opened) { mainHandler.post { result.success(null) }; return@execute }
                    var audioTrack = -1
                    var format: MediaFormat? = null
                    for (i in 0 until extractor.trackCount) {
                        val f = extractor.getTrackFormat(i)
                        val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                        if (mime.startsWith("audio/")) { audioTrack = i; format = f; break }
                    }
                    if (audioTrack < 0 || format == null) { mainHandler.post { result.success(null) }; return@execute }
                    extractor.selectTrack(audioTrack)
                    if (startMs > 0L) {
                        try {
                            extractor.seekTo(startMs * 1000L, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                        } catch (_: Exception) {}
                    }
                    val mime = format.getString(MediaFormat.KEY_MIME) ?: run {
                        mainHandler.post { result.success(null) }; return@execute
                    }
                    val sampleRate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) format.getInteger(MediaFormat.KEY_SAMPLE_RATE) else 44100
                    val channelCount = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) else 2
                    if (sampleRate !in 8000..192000 || channelCount !in 1..8) {
                        mainHandler.post { result.success(null) }
                        return@execute
                    }
                    // Decoder output can differ from the compressed source format
                    // (for example, a codec may downmix or resample). Report the
                    // actual PCM format consumed by all Dart-side analyzers.
                    var outputSampleRate = sampleRate
                    var outputChannelCount = channelCount
                    codec = MediaCodec.createDecoderByType(mime)
                    codec.configure(format, null, null, 0)
                    codec.start()
                    val boundedSeconds = maxSeconds.coerceIn(4.0, 25.0)
                    val maxUs = (boundedSeconds * 1_000_000.0).toLong()
                    var maxPcmBytes = pcmByteBudget(sampleRate, channelCount, boundedSeconds)
                    val outBytes = java.io.ByteArrayOutputStream(maxPcmBytes.coerceAtMost(512 * 1024))
                    val info = MediaCodec.BufferInfo()
                    var inputDone = false
                    var outputDone = false
                    var firstOutputPresentationTimeUs: Long? = null
                    var safety = 0
                    while (!outputDone &&
                        safety < 800 &&
                        outBytes.size() < maxPcmBytes &&
                        requestGeneration == cancellationGeneration
                    ) {
                        safety++
                        if (!inputDone) {
                            val inIndex = codec.dequeueInputBuffer(100)
                            if (inIndex >= 0) {
                                val inBuf = codec.getInputBuffer(inIndex)
                                if (inBuf != null) {
                                    inBuf.clear()
                                    val sampleSize = extractor.readSampleData(inBuf, 0)
                                    if (sampleSize < 0 || extractor.sampleTime < 0L || extractor.sampleTime > startMs * 1000L + maxUs) {
                                        codec.queueInputBuffer(inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                        inputDone = true
                                    } else {
                                        codec.queueInputBuffer(inIndex, 0, sampleSize, extractor.sampleTime.coerceAtLeast(0), 0)
                                        extractor.advance()
                                    }
                                }
                            }
                        }
                        val outIndex = codec.dequeueOutputBuffer(info, 100)
                        if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            val outputFormat = codec.outputFormat
                            if (outputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                                outputSampleRate = outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            }
                            if (outputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                                outputChannelCount = outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            }
                            if (outputSampleRate !in 8000..192000 || outputChannelCount !in 1..8) {
                                outputDone = true
                            } else {
                                // Recalculate against the PCM format actually
                                // emitted by this codec (not the compressed input
                                // format), otherwise resampling can truncate windows.
                                maxPcmBytes = pcmByteBudget(
                                    outputSampleRate, outputChannelCount, boundedSeconds,
                                )
                            }
                        } else if (outIndex >= 0) {
                            if (info.size > 0 && isPcmTimestampWithinRequestedWindow(
                                    info.presentationTimeUs, startMs, maxUs,
                                )) {
                                val outBuf = codec.getOutputBuffer(outIndex)
                                if (outBuf != null) {
                                    outBuf.position(info.offset)
                                    outBuf.limit(info.offset + info.size)
                                    val chunk = ByteArray(info.size)
                                    outBuf.get(chunk)
                                    if (chunk.isNotEmpty() && firstOutputPresentationTimeUs == null) {
                                        firstOutputPresentationTimeUs = info.presentationTimeUs
                                    }
                                    val room = maxPcmBytes - outBytes.size()
                                    if (room > 0) outBytes.write(chunk, 0, minOf(chunk.size, room))
                                }
                            }
                            codec.releaseOutputBuffer(outIndex, false)
                            if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outputDone = true
                            if (outBytes.size() >= maxPcmBytes) outputDone = true
                        }
                    }
                    if (requestGeneration != cancellationGeneration) {
                        mainHandler.post { result.success(null) }
                        return@execute
                    }
                    val pcm = outBytes.toByteArray()
                    val pcmFrameBytes = outputChannelCount * 2 // signed PCM16
                    val minimumPcmBytes = outputSampleRate.toLong() * pcmFrameBytes / 10L
                    if (outputSampleRate !in 8000..192000 ||
                        outputChannelCount !in 1..8 ||
                        pcm.size.toLong() < minimumPcmBytes ||
                        pcm.size % pcmFrameBytes != 0
                    ) {
                        mainHandler.post { result.success(null) }
                        return@execute
                    }
                    mainHandler.post {
                        result.success(hashMapOf(
                            "sampleRate" to outputSampleRate,
                            "channels" to outputChannelCount,
                            "startMs" to (firstOutputPresentationTimeUs?.div(1000L) ?: startMs),
                            "pcm" to pcm,
                        ))
                    }
                } catch (e: Exception) {
                    mainHandler.post { result.success(null) }
                } finally {
                    try { codec?.stop() } catch (_: Exception) {}
                    try { codec?.release() } catch (_: Exception) {}
                    try { extractor?.release() } catch (_: Exception) {}
                    try { sourcePfd?.close() } catch (_: Exception) {}
                }
            }
        }

    private fun pcmByteBudget(sampleRate: Int, channels: Int, seconds: Double): Int {
        val requested = (sampleRate.toLong() * channels.toLong() * 2L * seconds).toLong()
        // A bounded 24 MiB window covers 25 seconds of 192 kHz stereo PCM16
        // while preventing malformed provider metadata from allocating without limit.
        return requested.coerceIn(64L * 1024L, 24L * 1024L * 1024L).toInt()
    }

    fun release(preservePendingResults: Boolean = false) {
        if (preservePendingResults) {
            // The FlutterEngine and its MethodChannel results survive an
            // Activity configuration change. Do not invalidate these requests:
            // drain accepted work and let it complete against the retained
            // engine. New requests use the replacement Activity's executor.
            pcmExecutor.shutdown()
        } else {
            // A real Activity teardown also tears down its FlutterEngine.
            // Those callbacks can no longer be delivered, so cancel native work.
            cancellationGeneration += 1L
            pcmExecutor.shutdownNow()
        }
    }
}
