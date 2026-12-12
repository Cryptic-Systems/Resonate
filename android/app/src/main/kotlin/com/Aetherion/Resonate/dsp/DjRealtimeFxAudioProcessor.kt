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
    private var wetRampTarget = 0f
    private var wetRampStep = 0f
    private var wetRampRemainingFrames = 0
    private var currentFeedback = 0f
    private var currentDelayMs = 280f
    private var currentRateHz = 0.25f
    private var feedbackRampTarget = 0f
    private var feedbackRampStep = 0f
    private var feedbackRampRemainingFrames = 0
    private var delayRampTarget = 280f
    private var delayRampStep = 0f
    private var delayRampRemainingFrames = 0
    private var rateRampTarget = 0.25f
    private var rateRampStep = 0f
    private var rateRampRemainingFrames = 0
    private var pendingModeSettings: Settings? = null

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
            bytes % bytesPerFrame != 0
        ) {
            output.put(inputBuffer)
            output.flip()
            return
        }

        if (snapshot.mode != MODE_OFF && snapshot.mode != activeMode) {
            if (activeMode == MODE_OFF) {
                activateMode(snapshot)
            } else {
                // Preserve the current effect tail while fading it out. The
                // replacement cue starts only after the old wet path is dry.
                pendingModeSettings = snapshot
                configureWetRamp(0f)
            }
        } else if (snapshot.mode == MODE_OFF && activeMode != MODE_OFF) {
            pendingModeSettings = null
            // Keep rendering the current algorithm while its wet contribution
            // ramps to zero; only then retire its delay and all-pass history.
            configureWetRamp(0f)
        } else if (activeMode == MODE_OFF) {
            output.put(inputBuffer)
            output.flip()
            return
        } else {
            pendingModeSettings = null
            if (snapshot.mode != MODE_OFF) configureWetRamp(snapshot.wet)
            configureParameterRamp(
                snapshot.feedback, currentFeedback, feedbackRampTarget,
                feedbackRampRemainingFrames,
            ) { target, step, remaining ->
                feedbackRampTarget = target
                feedbackRampStep = step
                feedbackRampRemainingFrames = remaining
            }
            configureParameterRamp(
                snapshot.delayMs, currentDelayMs, delayRampTarget,
                delayRampRemainingFrames,
            ) { target, step, remaining ->
                delayRampTarget = target
                delayRampStep = step
                delayRampRemainingFrames = remaining
            }
            configureParameterRamp(
                snapshot.rateHz, currentRateHz, rateRampTarget,
                rateRampRemainingFrames,
            ) { target, step, remaining ->
                rateRampTarget = target
                rateRampStep = step
                rateRampRemainingFrames = remaining
            }
        }

        val source = inputBuffer.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        output.order(ByteOrder.LITTLE_ENDIAN)
        val frames = bytes / bytesPerFrame
        for (frame in 0 until frames) {
            advanceParameterRamps()
            if (wetRampRemainingFrames > 0) {
                currentWet += wetRampStep
                wetRampRemainingFrames--
                if (wetRampRemainingFrames == 0) currentWet = wetRampTarget
            }
            val lfo = sin(phase)
            phase += 2.0 * PI * currentRateHz.toDouble() / sampleRate.toDouble()
            if (phase >= 2.0 * PI) phase -= 2.0 * PI

            val effectMode = activeMode
            val delayMs = when (effectMode) {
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
                when (effectMode) {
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
            if (activeMode != MODE_OFF &&
                wetRampRemainingFrames == 0 &&
                wetRampTarget == 0f &&
                currentWet == 0f
            ) {
                val replacement = pendingModeSettings
                if (replacement != null) {
                    // The previous effect has reached dry. Retire its history
                    // in O(1), then enter the replacement with a fresh fade-in.
                    resetState()
                    pendingModeSettings = null
                    activateMode(replacement)
                } else if (snapshot.mode == MODE_OFF) {
                    // O(1) retirement; the large delay array remains untouched.
                    validFrames = 0
                    writeFrame = 0
                    phase = 0.0
                    allPassState.fill(0f)
                    activeMode = MODE_OFF
                }
            }
        }
        inputBuffer.position(inputBuffer.limit())
        output.flip()
    }

    private fun activateMode(snapshot: Settings) {
        activeMode = snapshot.mode
        currentWet = 0f
        wetRampTarget = 0f
        configureWetRamp(snapshot.wet)
        currentFeedback = snapshot.feedback
        currentDelayMs = snapshot.delayMs
        currentRateHz = snapshot.rateHz
        resetParameterRamps()
    }

    private inline fun configureParameterRamp(
        target: Float,
        current: Float,
        previousTarget: Float,
        remainingFrames: Int,
        publish: (Float, Float, Int) -> Unit,
    ) {
        if (target == previousTarget && remainingFrames > 0) return
        if (target == previousTarget && current == target) return
        val frames = (sampleRate * PARAMETER_RAMP_MILLISECONDS / 1000).coerceAtLeast(1)
        publish(target, (target - current) / frames.toFloat(), frames)
    }

    private fun advanceParameterRamps() {
        if (feedbackRampRemainingFrames > 0) {
            currentFeedback += feedbackRampStep
            feedbackRampRemainingFrames--
            if (feedbackRampRemainingFrames == 0) currentFeedback = feedbackRampTarget
        }
        if (delayRampRemainingFrames > 0) {
            currentDelayMs += delayRampStep
            delayRampRemainingFrames--
            if (delayRampRemainingFrames == 0) currentDelayMs = delayRampTarget
        }
        if (rateRampRemainingFrames > 0) {
            currentRateHz += rateRampStep
            rateRampRemainingFrames--
            if (rateRampRemainingFrames == 0) currentRateHz = rateRampTarget
        }
    }

    private fun resetParameterRamps() {
        feedbackRampTarget = currentFeedback
        feedbackRampStep = 0f
        feedbackRampRemainingFrames = 0
        delayRampTarget = currentDelayMs
        delayRampStep = 0f
        delayRampRemainingFrames = 0
        rateRampTarget = currentRateHz
        rateRampStep = 0f
        rateRampRemainingFrames = 0
    }

    private fun configureWetRamp(target: Float) {
        if (target == wetRampTarget && wetRampRemainingFrames > 0) return
        if (target == wetRampTarget && currentWet == target) return
        wetRampTarget = target
        wetRampRemainingFrames = (sampleRate * WET_RAMP_MILLISECONDS / 1000)
            .coerceAtLeast(1)
        wetRampStep = (target - currentWet) / wetRampRemainingFrames.toFloat()
    }

    private fun resetState() {
        // Invalidate delay history in O(1); do not zero the full delay line
        // from queueInput, which runs on Media3's real-time audio path.
        validFrames = 0
        allPassState.fill(0f)
        writeFrame = 0
        phase = 0.0
        activeMode = MODE_OFF
        currentWet = 0f
        wetRampTarget = 0f
        wetRampStep = 0f
        wetRampRemainingFrames = 0
        resetParameterRamps()
        pendingModeSettings = null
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
        private const val PARAMETER_RAMP_MILLISECONDS = 20
        private const val WET_RAMP_MILLISECONDS = 20
    }
}
