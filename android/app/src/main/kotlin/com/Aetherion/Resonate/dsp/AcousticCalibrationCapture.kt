package com.aetherion.resonate.dsp

import android.content.Context
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Full-duplex, low-level stepped-tone capture. This is deliberately user initiated:
 * the user must pause music, keep the phone/microphone position stable and use a
 * speaker-type output in a quiet room. It does not claim laboratory-grade SPL accuracy.
 */
internal object AcousticCalibrationCapture {
    private const val SAMPLE_RATE = 48000
    private const val SWEEP_COUNT = 3
    private const val TONE_DURATION_MS = 900
    private const val OUTPUT_AMPLITUDE = 0.12f

    fun run(context: Context, routeIdentity: Long): AcousticCalibrationProfileStore.Profile {
        require(routeIdentity > 0L)
        check(DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity)) {
            "Output route changed before calibration started."
        }
        check(Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            "This Android version does not support the required low-latency capture path."
        }
        check(context.checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED) {
            "Microphone permission is required for acoustic calibration."
        }

        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        check(!audioManager.isMusicActive) {
            "Pause Resonate and other audio playback before starting acoustic calibration."
        }

        val recordMin = AudioRecord.getMinBufferSize(
            SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
        )
        val trackMin = AudioTrack.getMinBufferSize(
            SAMPLE_RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT,
        )
        check(recordMin > 0 && trackMin > 0) { "Audio capture or output is unsupported." }
        val frameCount = SAMPLE_RATE * TONE_DURATION_MS / 1000
        val recordBufferBytes = maxOf(recordMin, frameCount * 2)
        // Keep the output queue short so the capture window follows the tone
        // being written instead of recording silence while a large queue drains.
        val trackBufferBytes = maxOf(trackMin, SAMPLE_RATE * 2 / 10)

        fun createRecorder(source: Int): AudioRecord? = runCatching {
            val candidate = AudioRecord(
                source, SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT, recordBufferBytes,
            )
            if (candidate.state == AudioRecord.STATE_INITIALIZED) candidate
            else {
                candidate.release()
                null
            }
        }.getOrNull()

        val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            createRecorder(MediaRecorder.AudioSource.UNPROCESSED)
                ?: createRecorder(MediaRecorder.AudioSource.MIC)
        } else {
            createRecorder(MediaRecorder.AudioSource.MIC)
        } ?: error("Android could not initialize microphone capture.")
        val track = AudioTrack(
            android.media.AudioManager.STREAM_MUSIC, SAMPLE_RATE,
            AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT,
            trackBufferBytes, AudioTrack.MODE_STREAM,
        )
        check(recorder.state == AudioRecord.STATE_INITIALIZED &&
            track.state == AudioTrack.STATE_INITIALIZED) {
            recorder.release()
            track.release()
            "Android could not initialize microphone capture or calibration output."
        }

        val effects = listOfNotNull(
            if (AutomaticGainControl.isAvailable()) runCatching {
                AutomaticGainControl.create(recorder.audioSessionId)?.apply { enabled = false }
            }.getOrNull() else null,
            if (NoiseSuppressor.isAvailable()) runCatching {
                NoiseSuppressor.create(recorder.audioSessionId)?.apply { enabled = false }
            }.getOrNull() else null,
            if (AcousticEchoCanceler.isAvailable()) runCatching {
                AcousticEchoCanceler.create(recorder.audioSessionId)?.apply { enabled = false }
            }.getOrNull() else null,
        )

        try {
            DspEngineJni.nativeResetAcousticCalibration()
            recorder.startRecording()
            track.play()
            track.setVolume(0.15f)

            repeat(SWEEP_COUNT) {
                check(!Thread.currentThread().isInterrupted) {
                    "Acoustic calibration was cancelled."
                }
                check(DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity)) {
                    "Output route changed during calibration."
                }
                val measured = FloatArray(AcousticCalibrationSignalProcessor.bandFrequenciesHz.size)
                val valid = BooleanArray(measured.size)
                val confidences = FloatArray(measured.size)
                AcousticCalibrationSignalProcessor.bandFrequenciesHz.forEachIndexed { index, hz ->
                    check(!Thread.currentThread().isInterrupted) {
                        "Acoustic calibration was cancelled."
                    }
                    check(DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity)) {
                        "Output route changed during calibration."
                    }
                    val tone = AcousticCalibrationSignalProcessor.createTone(
                        hz, SAMPLE_RATE, frameCount, OUTPUT_AMPLITUDE,
                    )
                    val captured = captureTone(recorder, track, tone)
                    val level = AcousticCalibrationSignalProcessor.measureToneDbfs(
                        captured, SAMPLE_RATE, hz,
                    )
                    if (level != null) {
                        measured[index] = level
                        confidences[index] = AcousticCalibrationSignalProcessor.confidence(
                            captured, SAMPLE_RATE, hz,
                        )
                        valid[index] = confidences[index] >= 0.5f
                    }
                }
                val validIndices = valid.indices.filter { valid[it] }
                check(validIndices.size >= 6) {
                    "Too many calibration bands were inaudible. Move closer to the speaker and try again."
                }
                val neutralLevel = validIndices.map { measured[it] }.average().toFloat()
                for (index in measured.indices) {
                    if (!valid[index]) measured[index] = neutralLevel
                }
                val relative = AcousticCalibrationSignalProcessor.relativeBandLevelsDb(measured)
                    ?: error("Calibration response contained invalid measurements.")
                val confidence = validIndices.map { confidences[it] }.average().toFloat() *
                    (validIndices.size.toFloat() / measured.size)
                check(confidence >= 0.5f) {
                    "Microphone signal quality was too low. Reduce room noise and try again."
                }
                check(DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity)) {
                    "Output route changed before the measurement could be saved."
                }
                check(DspEngineJni.nativeAddAcousticCalibrationMeasurement(
                    relative, confidence, routeIdentity,
                )) { "Native calibration rejected a measurement." }
            }

            check(DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity)) {
                "Output route changed before calibration could be finalized."
            }
            val target = FloatArray(8)
            val values = DspEngineJni.nativeFinalizeAcousticCalibration(target, routeIdentity)
                ?: error("The three calibration sweeps were inconsistent or had insufficient confidence.")
            check(DspEngineRegistry.isCurrentSpeakerRoute(routeIdentity)) {
                "Output route changed before calibration could be stored."
            }
            val profile = AcousticCalibrationProfileStore.Profile(
                correctionsDb = values.copyOfRange(0, 8),
                confidence = values[8],
                measurementCount = values[9].toInt(),
                routeIdentity = routeIdentity,
            )
            check(AcousticCalibrationProfileStore.save(context, profile)) {
                "Calibration profile could not be saved."
            }
            // Existing plans were built without this new measurement; remove only
            // the adaptive layer so the next explicit review uses the calibrated profile.
            DspEngineRegistry.clearAdaptiveEqPlansAll()
            return profile
        } finally {
            runCatching { track.pause() }
            runCatching { track.flush() }
            runCatching { track.stop() }
            runCatching { recorder.stop() }
            effects.forEach { runCatching { it.release() } }
            track.release()
            recorder.release()
        }
    }

    private fun captureTone(
        recorder: AudioRecord,
        track: AudioTrack,
        tone: ShortArray,
    ): ShortArray {
        val captured = ShortArray(tone.size)
        val failure = AtomicReference<Throwable?>(null)
        val finished = CountDownLatch(1)
        val reader = Thread({
            try {
                var offset = 0
                while (offset < captured.size) {
                    val read = recorder.read(
                        captured, offset, captured.size - offset, AudioRecord.READ_BLOCKING,
                    )
                    check(read > 0) { "Microphone capture stopped unexpectedly ($read)." }
                    offset += read
                }
            } catch (error: Throwable) {
                failure.set(error)
            } finally {
                finished.countDown()
            }
        }, "PsychicCalibrationCapture")
        // A failed output write or interrupted wait must not strand a blocking
        // AudioRecord.read thread. Daemonize as a final safeguard for vendor APIs
        // that fail to unblock promptly when recording is stopped.
        reader.isDaemon = true
        reader.start()
        try {
            var offset = 0
            while (offset < tone.size) {
                check(!Thread.currentThread().isInterrupted) {
                    "Acoustic calibration was cancelled."
                }
                val written = track.write(tone, offset, tone.size - offset, AudioTrack.WRITE_BLOCKING)
                check(written > 0) { "Calibration tone output failed ($written)." }
                offset += written
            }
            check(finished.await(4, TimeUnit.SECONDS)) { "Microphone capture timed out." }
            failure.get()?.let {
                throw IllegalStateException(it.message ?: "Microphone capture failed.", it)
            }
            return captured
        } catch (error: Throwable) {
            // AudioRecord.read(READ_BLOCKING) is not reliably interruptible.
            // stop() is the supported way to release the reader on cancellation.
            runCatching { recorder.stop() }
            reader.interrupt()
            try {
                reader.join(1000L)
            } catch (interrupted: InterruptedException) {
                Thread.currentThread().interrupt()
            }
            throw error
        }
    }
}
