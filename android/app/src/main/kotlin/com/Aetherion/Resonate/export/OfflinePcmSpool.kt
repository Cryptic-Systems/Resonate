package com.Aetherion.Resonate.export

import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Bounded-memory temporary store for normalized stereo PCM16 tracks.
 *
 * Each source track is decoded once into a private cache file. The renderer
 * can then read only the source windows needed for each output block instead
 * of retaining whole songs in heap memory.
 */
internal class OfflinePcmSpool private constructor(file: File, truncate: Boolean) : AutoCloseable {
    constructor(file: File) : this(file, true)
    private val randomAccessFile: RandomAccessFile
    private var closed = false

    var frameCount: Long = 0L
        private set

    init {
        require(file.parentFile?.let { it.exists() || it.mkdirs() } != false) {
            "Could not create PCM spool directory."
        }
        randomAccessFile = RandomAccessFile(file, "rw")
        if (truncate) {
            randomAccessFile.setLength(0L)
        } else {
            require(randomAccessFile.length() % BYTES_PER_FRAME == 0L) {
                "Existing PCM spool has a partial stereo frame."
            }
            frameCount = randomAccessFile.length() / BYTES_PER_FRAME
        }
    }

    @Synchronized
    fun appendStereoPcm16(samples: ShortArray) {
        check(!closed) { "PCM spool is closed." }
        require(samples.size % CHANNELS == 0) { "PCM spool accepts complete stereo frames only." }
        require(samples.size <= Int.MAX_VALUE / Short.SIZE_BYTES) { "PCM append block is too large." }
        if (samples.isEmpty()) return

        val bytes = ByteBuffer.allocate(samples.size * Short.SIZE_BYTES).order(ByteOrder.LITTLE_ENDIAN)
        for (sample in samples) bytes.putShort(sample)
        randomAccessFile.seek(randomAccessFile.length())
        randomAccessFile.write(bytes.array())
        frameCount += samples.size / CHANNELS
    }

    /** Reads exactly [requestedFrames], zero-padding any range beyond end-of-track. */
    @Synchronized
    fun readFrames(startFrame: Long, requestedFrames: Int): ShortArray {
        check(!closed) { "PCM spool is closed." }
        require(startFrame >= 0L) { "Start frame must not be negative." }
        require(requestedFrames >= 0) { "Requested frame count must not be negative." }
        require(requestedFrames <= Int.MAX_VALUE / CHANNELS) { "Requested PCM block is too large." }

        val result = ShortArray(requestedFrames * CHANNELS)
        val availableFrames = (frameCount - startFrame).coerceAtLeast(0L)
            .coerceAtMost(requestedFrames.toLong()).toInt()
        if (availableFrames == 0) return result

        val byteCount = availableFrames * CHANNELS * Short.SIZE_BYTES
        val bytes = ByteArray(byteCount)
        val byteOffset = Math.multiplyExact(startFrame, BYTES_PER_FRAME.toLong())
        randomAccessFile.seek(byteOffset)
        randomAccessFile.readFully(bytes)
        val view = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        view.get(result, 0, availableFrames * CHANNELS)
        return result
    }

    @Synchronized
    override fun close() {
        if (closed) return
        closed = true
        randomAccessFile.close()
    }

    companion object {
        fun openExisting(file: File): OfflinePcmSpool {
            require(file.isFile) { "PCM spool file does not exist." }
            return OfflinePcmSpool(file, truncate = false)
        }

        private const val CHANNELS = 2
        private const val BYTES_PER_FRAME = CHANNELS * Short.SIZE_BYTES
    }
}
