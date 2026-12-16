package com.Aetherion.Resonate.dsp

import com.aetherion.resonate.dsp.DspEngineJni

import java.nio.ByteBuffer

/**
 * A deliberately unregistered DSP-ENGINE handle for offline rendering.
 * It never enters DspEngineRegistry or binds to a Media3 deck.
 * The export worker owns its lifetime and must call close in a finally block.
 */
internal class OfflineDspSession private constructor(
    private val api: NativeApi,
    private val sampleRate: Int,
    private val channels: Int,
    private var handle: Long,
) : AutoCloseable {

    internal interface NativeApi {
        fun ensureLoaded(): Boolean
        fun create(sampleRate: Double, channels: Int): Long
        fun process(handle: Long, buffer: ByteBuffer, frames: Int, channels: Int, sampleRate: Double): Int
        fun destroy(handle: Long)
    }

    private val lock = Any()

    val isOpen: Boolean
        get() = synchronized(lock) { handle != 0L }

    /** Processes one in-place direct PCM16 block, capped at 4096 frames. */
    fun processPcm16(block: ByteBuffer, frames: Int): Boolean = synchronized(lock) {
        val current = handle
        if (current == 0L || !block.isDirect || block.position() != 0 || frames !in 1..MAX_FRAMES) return@synchronized false
        val expectedBytes = frames.toLong() * channels * Short.SIZE_BYTES
        if (expectedBytes > Int.MAX_VALUE || block.remaining().toLong() != expectedBytes) {
            return@synchronized false
        }
        try {
            api.process(current, block, frames, channels, sampleRate.toDouble()) == 0
        } catch (_: Throwable) {
            false
        }
    }

    override fun close() = synchronized(lock) {
        val current = handle
        if (current == 0L) return@synchronized
        handle = 0L
        try {
            api.destroy(current)
        } catch (_: Throwable) {
            // Keep teardown idempotent even if JNI destruction fails.
        }
    }

    companion object {
        private const val MAX_FRAMES = 4096

        private val jniApi = object : NativeApi {
            override fun ensureLoaded(): Boolean = DspEngineJni.ensureLoaded()
            override fun create(sampleRate: Double, channels: Int): Long =
                DspEngineJni.nativeCreate(sampleRate, channels)
            override fun process(handle: Long, buffer: ByteBuffer, frames: Int, channels: Int, sampleRate: Double): Int =
                DspEngineJni.nativeProcessPcm16Direct(handle, buffer, frames, channels, sampleRate)
            override fun destroy(handle: Long) = DspEngineJni.nativeDestroy(handle)
        }

        fun create(sampleRate: Int, channels: Int): OfflineDspSession? =
            create(sampleRate, channels, jniApi)

        internal fun create(sampleRate: Int, channels: Int, api: NativeApi): OfflineDspSession? {
            if (sampleRate !in 8_000..192_000 || channels !in 1..2) return null
            return try {
                if (!api.ensureLoaded()) return null
                val handle = api.create(sampleRate.toDouble(), channels)
                if (handle == 0L) null else OfflineDspSession(api, sampleRate, channels, handle)
            } catch (_: Throwable) {
                null
            }
        }
    }
}
