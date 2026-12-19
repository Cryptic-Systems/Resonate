package com.Aetherion.Resonate.dsp

import com.aetherion.resonate.dsp.DspEngineJni
import java.nio.ByteBuffer

/** An unregistered DSP-ENGINE handle owned exclusively by one offline export. */
internal class OfflineDspSession private constructor(
    private val api: NativeApi,
    private val sampleRate: Int,
    private val channels: Int,
    private var handle: Long,
) : AutoCloseable {
    internal interface NativeApi {
        fun ensureLoaded(): Boolean
        fun create(sampleRate: Double, channels: Int): Long
        fun configure(handle: Long, config: OfflineDspConfiguration): Boolean
        fun process(handle: Long, buffer: ByteBuffer, frames: Int, channels: Int, sampleRate: Double): Int
        fun destroy(handle: Long)
    }

    private val lock = Any()
    private var configured = false
    val isOpen: Boolean get() = synchronized(lock) { handle != 0L }
    val isConfigured: Boolean get() = synchronized(lock) { handle != 0L && configured }

    fun configure(settingsJson: String): Boolean = synchronized(lock) {
        val current = handle
        if (current == 0L) return@synchronized false
        val config = try { OfflineDspConfiguration.fromJson(settingsJson) }
        catch (_: Exception) { return@synchronized false }
        configured = try { api.configure(current, config) } catch (_: Throwable) { false }
        configured
    }

    fun processPcm16(block: ByteBuffer, frames: Int): Boolean = synchronized(lock) {
        val current = handle
        if (current == 0L || !configured || !block.isDirect ||
            block.position() != 0 || frames !in 1..MAX_FRAMES
        ) return@synchronized false
        val expectedBytes = frames.toLong() * channels * Short.SIZE_BYTES
        if (expectedBytes > Int.MAX_VALUE || block.remaining().toLong() != expectedBytes) {
            return@synchronized false
        }
        try { api.process(current, block, frames, channels, sampleRate.toDouble()) == 0 }
        catch (_: Throwable) { false }
    }

    override fun close() = synchronized(lock) {
        val current = handle
        if (current == 0L) return@synchronized
        handle = 0L
        configured = false
        try { api.destroy(current) } catch (_: Throwable) {}
    }

    companion object {
        private const val MAX_FRAMES = 4096
        private val jniApi = object : NativeApi {
            override fun ensureLoaded(): Boolean = DspEngineJni.ensureLoaded()
            override fun create(sampleRate: Double, channels: Int): Long =
                DspEngineJni.nativeCreate(sampleRate, channels)

            override fun configure(handle: Long, config: OfflineDspConfiguration): Boolean = try {
                DspEngineJni.nativeSetProcessingEnabled(handle, config.processingEnabled)
                DspEngineJni.nativeSetParametricEqBands(
                    handle, config.frequenciesHz, config.gainsDb, config.qs, config.types,
                    config.processingEnabled && config.eqEnabled,
                )
                DspEngineJni.nativeSetPreamp(handle, config.preampLinear)
                DspEngineJni.nativeSetLimiterConfig(
                    handle, config.limiterEnabled, config.limiterMode,
                    config.limiterThresholdDb, config.limiterReleaseMs,
                    config.limiterAttackMs, config.limiterLookaheadMs, config.limiterKneeDb,
                )
                DspEngineJni.nativeSetLimiterCeiling(
                    handle, config.limiterHighCeilingDb, config.limiterLowCeilingDb,
                )
                DspEngineJni.nativeSetCrossoverHz(handle, config.crossoverHz)
                DspEngineJni.nativeSetDither(handle, config.ditherEnabled, config.ditherMode)

                // Hardware-bound and adaptive/live-only processing is excluded.
                DspEngineJni.nativeSetDvc(handle, false, 0f, false, 0f)
                DspEngineJni.nativeSetSpeakerMode(handle, false)
                DspEngineJni.nativeSetVirtualBass(handle, 0.0)
                DspEngineJni.nativeSetIntelligenceConfig(
                    handle, 0.5f, 0.2f, 0.3f,
                    false, 0f, false, 0.55f, false, -70f, 500f,
                )
                DspEngineJni.nativeSetAutoDynamicsConfig(
                    handle, false, 4f, 1f, 80f,
                    false, -18f, 0f, 6f, 12f, 400f,
                )
                true
            } catch (_: Throwable) { false }

            override fun process(handle: Long, buffer: ByteBuffer, frames: Int, channels: Int, sampleRate: Double): Int =
                DspEngineJni.nativeProcessPcm16Direct(handle, buffer, frames, channels, sampleRate)
            override fun destroy(handle: Long) = DspEngineJni.nativeDestroy(handle)
        }

        fun create(sampleRate: Int, channels: Int): OfflineDspSession? = create(sampleRate, channels, jniApi)

        internal fun create(sampleRate: Int, channels: Int, api: NativeApi): OfflineDspSession? {
            if (sampleRate !in 8_000..192_000 || channels !in 1..2) return null
            return try {
                if (!api.ensureLoaded()) return null
                val handle = api.create(sampleRate.toDouble(), channels)
                if (handle == 0L) null else OfflineDspSession(api, sampleRate, channels, handle)
            } catch (_: Throwable) { null }
        }
    }
}
