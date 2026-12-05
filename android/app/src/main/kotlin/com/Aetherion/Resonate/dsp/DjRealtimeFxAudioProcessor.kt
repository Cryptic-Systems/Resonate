package com.aetherion.resonate.dsp

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.PI
import kotlin.math.sin

/**
 * Per-physical-deck PCM effects stage. Runs after Resonate's main DSP and before
 * the post-DSP scratch-release capture, so scratch release remains sample-aligned.
 *
 * All delay storage is allocated in onConfigure. queueInput performs no locks,
 * I/O, callbacks or per-sample allocations.
 */
internal class DjRealtimeFxAudioProcessor(
    private val deckId: String,
) : BaseAudioProcessor() {
    data class Settings(
        val mode: Int = MODE_OFF,
        val wet: Float = 0f,
        val feedback: Float = 0f,
        val delayMs: Float = 280f,
        val rateHz: Float = 0.25f,
        val sequence: Long = 0L,
    )

    private val settings = AtomicReference(Settings())
    private val sequence = AtomicLong()
    private var sampleRate = 0
    private var channels = 0
    private var delayCapacityFrames = 0
    private var delayLine = FloatArray(0)
    private var allPassState = FloatArray(0)
    private var writeFrame = 0
    // Number of initialized frames in the circular delay line. Resetting this
    // counter invalidates stale tails without clearing a large array on the
    // real-time audio thread.
    private var validFrames = 0
    private var phase = 0.0
    private var activeMode = MODE_OFF
    private var currentWet = 0f
    private var currentFeedback = 0f
    private var currentDelayMs = 280f
    private var currentRateHz = 0.25f

    fun publish(
        mode: Int,
        wet: Float,
        feedback: Float,
        delayMs: Float,
        rateHz: Float,
    ): Boolean {
        if (mode !in MODE_OFF..MODE_PHASER ||
            !wet.isFinite() || wet !in 0f..0.7f ||
            !feedback.isFinite() || feedback !in 0f..0.65f ||
            !delayMs.isFinite() || delayMs !in 40f..650f ||
            !rateHz.isFinite() || rateHz !in 0.05f..3f
        ) return false
        settings.set(Settings(mode, wet, feedback, delayMs, rateHz, sequence.incrementAndGet()))
        return true
    }

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        sampleRate = inputAudioFormat.sampleRate
        channels = inputAudioFormat.channelCount
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT ||
            sampleRate <= 0 || channels !in 1..2
        ) {
            delayCapacityFrames = 0
            delayLine = FloatArray(0)
            allPassState = FloatArray(0)
        } else {
            delayCapacityFrames = (sampleRate * MAX_DELAY_SECONDS).toInt().coerceAtLeast(64)
            delayLine = FloatArray(delayCapacityFrames * channels)
            allPassState = FloatArray(ALL_PASS_STAGES * channels)
        }
        resetState()
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: java.nio.ByteBuffer) {
        if (!inputBuffer.hasRemaining()) return
        val snapshot = settings.get()
        val bytes = inputBuffer.remaining()
        val bytesPerFrame = channels * Short.SIZE_BYTES
        val output = replaceOutputBuffer(bytes)
        if (delayCapacityFrames <= 0 || bytesPerFrame <= 0 ||
            bytes % bytesPerFrame != 0 || snapshot.mode == MODE_OFF
        ) {
            // Clear a previous effect's delay/all-pass history exactly once when
            // automation disables it; do not repeatedly clear on every dry block.
            if (snapshot.mode == MODE_OFF && activeMode != MODE_OFF) resetState()
            output.put(inputBuffer)
            output.flip()
            return
        }

        if (snapshot.mode != activeMode) {
            resetState()
            activeMode = snapshot.mode
            // Start the selected effect at its requested value; subsequent
            // automation changes are smoothed to avoid zipper noise.
            currentWet = snapshot.wet
            currentFeedback = snapshot.feedback
            currentDelayMs = snapshot.delayMs
            currentRateHz = snapshot.rateHz
        } else {
            currentWet += (snapshot.wet - currentWet) * PARAMETER_SMOOTHING
            currentFeedback += (snapshot.feedback - currentFeedback) * PARAMETER_SMOOTHING
            currentDelayMs += (snapshot.delayMs - currentDelayMs) * PARAMETER_SMOOTHING
            currentRateHz += (snapshot.rateHz - currentRateHz) * PARAMETER_SMOOTHING
        }

        val source = inputBuffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        output.order(ByteOrder.LITTLE_ENDIAN)
        val frames = bytes / bytesPerFrame
        for (frame in 0 until frames) {
            val lfo = sin(phase)
            phase += 2.0 * PI * currentRateHz.toDouble() / sampleRate.toDouble()
            if (phase >= 2.0 * PI) phase -= 2.0 * PI

            val delayMs = when (snapshot.mode) {
                MODE_FLANGER -> 2.0 + (lfo + 1.0) * 4.0
                else -> currentDelayMs.toDouble()
            }
            val delayFrames = (delayMs * sampleRate / 1000.0)
                .toInt().coerceIn(1, delayCapacityFrames - 1)
            val readFrame = (writeFrame - delayFrames + delayCapacityFrames) % delayCapacityFrames
            for (channel in 0 until channels) {
                val dry = source.short.toFloat() / 32768f
                val slot = writeFrame * channels + channel
                val delayed = if (validFrames >= delayFrames) {
                    delayLine[readFrame * channels + channel]
                } else {
                    0f
                }
                val wetSignal: Float
                val stored: Float
                when (snapshot.mode) {
                    MODE_ECHO -> {
                        wetSignal = delayed
                        stored = (dry + delayed * currentFeedback).coerceIn(-1f, 1f)
                    }
                    MODE_FLANGER -> {
                        wetSignal = delayed
                        stored = (dry + delayed * currentFeedback * 0.5f).coerceIn(-1f, 1f)
                    }
                    MODE_PHASER -> {
                        var allPass = dry
                        val coefficient = (0.25 + 0.55 * lfo).toFloat()
                        for (stage in 0 until ALL_PASS_STAGES) {
                            val stateIndex = stage * channels + channel
                            val previous = allPassState[stateIndex]
                            val next = -coefficient * allPass + previous
                            allPassState[stateIndex] = allPass + coefficient * next
                            allPass = next
                        }
                        wetSignal = allPass.coerceIn(-1f, 1f)
                        stored = dry
                    }
                    else -> {
                        wetSignal = dry
                        stored = dry
                    }
                }
                delayLine[slot] = stored
                val mixed = (dry * (1f - currentWet) + wetSignal * currentWet)
                    .coerceIn(-1f, 1f)
                // Use the asymmetric PCM16 range so dry/full-scale samples remain
                // bit-exact instead of being attenuated by an unrelated limiter.
                output.putShort((mixed * 32768f).toInt().coerceIn(-32768, 32767).toShort())
            }
            writeFrame++
            if (writeFrame == delayCapacityFrames) writeFrame = 0
            if (validFrames < delayCapacityFrames) validFrames++
        }
        inputBuffer.position(inputBuffer.limit())
        output.flip()
    }

    private fun resetState() {
        // Invalidate delay history in O(1); do not zero the full delay line
        // from queueInput, which runs on Media3's real-time audio path.
        validFrames = 0
        allPassState.fill(0f)
        writeFrame = 0
        phase = 0.0
        activeMode = MODE_OFF
    }

    override fun onFlush() = resetState()
    override fun onReset() {
        resetState()
        sampleRate = 0
        channels = 0
        delayCapacityFrames = 0
        delayLine = FloatArray(0)
        allPassState = FloatArray(0)
    }

    companion object {
        const val MODE_OFF = 0
        const val MODE_ECHO = 1
        const val MODE_FLANGER = 2
        const val MODE_PHASER = 3
        private const val MAX_DELAY_SECONDS = 0.70
        private const val ALL_PASS_STAGES = 4
        private const val PARAMETER_SMOOTHING = 0.08f
    }
}
