package com.Aetherion.Resonate.export

import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.OutputStream

/**
 * Bounded-memory streaming MP3 encoder facade.
 *
 * NativeApi is backed by the pinned LAME encoder JNI library in production and
 * is injectable for deterministic lifecycle tests. PCM is stereo interleaved
 * signed 16-bit little-endian samples, at the configured output sample rate.
 */
internal class OfflineMp3Encoder private constructor(
    private val outputFile: File,
    private val output: OutputStream,
    private val nativeApi: NativeApi,
    private val nativeHandle: Long,
) : AutoCloseable {
    internal interface NativeApi {
        fun create(sampleRate: Int, bitrateKbps: Int): Long
        /** Returns one bounded encoded byte chunk for the supplied interleaved stereo PCM. */
        fun encode(handle: Long, interleavedStereoPcm16: ShortArray): ByteArray
        /** Flushes encoder delay and writes the final Xing/LAME frame. */
        fun finish(handle: Long): ByteArray
        fun destroy(handle: Long)
    }

    enum class State { OPEN, FINISHED, ABORTED, CLOSED }

    var state: State = State.OPEN
        private set
    var inputFrames: Long = 0L
        private set
    var outputBytes: Long = 0L
        private set
    private var nativeHandleDestroyed = false

    @Synchronized
    fun encodeBlock(interleavedStereoPcm16: ShortArray) {
        check(state == State.OPEN) { "MP3 encoder is not open." }
        require(interleavedStereoPcm16.isNotEmpty()) { "PCM block is empty." }
        require(interleavedStereoPcm16.size % CHANNELS == 0) {
            "Stereo PCM block must contain complete frames."
        }
        require(interleavedStereoPcm16.size / CHANNELS <= MAX_BLOCK_FRAMES) {
            "PCM block exceeds the bounded encoder block size."
        }
        try {
            val encoded = nativeApi.encode(nativeHandle, interleavedStereoPcm16)
            writeBytes(encoded)
            inputFrames = Math.addExact(inputFrames, (interleavedStereoPcm16.size / CHANNELS).toLong())
        } catch (error: Throwable) {
            abortInternal()
            throw error
        }
    }

    @Synchronized
    fun finish() {
        check(state == State.OPEN) { "MP3 encoder cannot be finalized from $state." }
        require(inputFrames > 0L) { "Cannot finalize an empty MP3 stream." }
        try {
            writeBytes(nativeApi.finish(nativeHandle))
            output.flush()
            destroyNativeHandle()
            state = State.FINISHED
        } catch (error: Throwable) {
            abortInternal()
            throw error
        }
    }

    @Synchronized
    fun abort() {
        if (state != State.OPEN) return
        abortInternal()
    }

    @Synchronized
    override fun close() {
        if (state == State.CLOSED) return
        if (state == State.OPEN) abortInternal()
        try {
            output.close()
        } finally {
            destroyNativeHandle()
            state = State.CLOSED
        }
    }

    private fun writeBytes(bytes: ByteArray) {
        if (bytes.isEmpty()) return
        output.write(bytes)
        outputBytes = Math.addExact(outputBytes, bytes.size.toLong())
    }

    private fun abortInternal() {
        try {
            output.close()
        } finally {
            destroyNativeHandle()
            outputFile.delete()
            state = State.ABORTED
        }
    }

    private fun destroyNativeHandle() {
        if (nativeHandleDestroyed) return
        nativeHandleDestroyed = true
        nativeApi.destroy(nativeHandle)
    }

    companion object {
        private const val CHANNELS = 2
        private const val MAX_BLOCK_FRAMES = 4096

        fun open(
            outputFile: File,
            metadata: OfflineId3Tag.Metadata,
            sampleRate: Int,
            bitrateKbps: Int,
            nativeApi: NativeApi,
        ): OfflineMp3Encoder {
            require(sampleRate in setOf(32_000, 44_100, 48_000)) { "Unsupported MP3 sample rate." }
            require(bitrateKbps in setOf(128, 192, 256, 320)) { "Unsupported MP3 bitrate." }
            val id3Tag = OfflineId3Tag.encode(metadata)
            require(!outputFile.exists() || outputFile.delete()) {
                "Could not replace the temporary MP3 output."
            }
            outputFile.parentFile?.let { parent ->
                require(parent.isDirectory || parent.mkdirs()) { "Could not create MP3 output directory." }
            }
            val handle = nativeApi.create(sampleRate, bitrateKbps)
            require(handle != 0L) { "Native MP3 encoder could not be initialized." }
            var stream: OutputStream? = null
            try {
                val openedStream = BufferedOutputStream(FileOutputStream(outputFile), 64 * 1024)
                stream = openedStream
                val encoder = OfflineMp3Encoder(outputFile, openedStream, nativeApi, handle)
                encoder.writeBytes(id3Tag)
                return encoder
            } catch (error: Throwable) {
                try { stream?.close() } catch (_: Throwable) {}
                nativeApi.destroy(handle)
                outputFile.delete()
                throw error
            }
        }
    }
}
