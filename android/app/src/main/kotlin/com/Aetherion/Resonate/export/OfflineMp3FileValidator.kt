package com.Aetherion.Resonate.export

import java.io.File
import java.io.RandomAccessFile
import kotlin.math.abs

/** Structural validator for Resonate's CBR MPEG-1 Layer III export profile. */
internal object OfflineMp3FileValidator {
    data class Result(
        val sampleRate: Int,
        val bitrateKbps: Int,
        val frameCount: Long,
        val durationMs: Long,
        val fileBytes: Long,
    )

    fun validate(
        file: File,
        expectedSampleRate: Int,
        expectedBitrateKbps: Int,
        expectedPcmFrames: Long,
    ): Result {
        require(file.isFile && file.length() > ID3_HEADER_BYTES) { "MP3 output is missing or empty." }
        require(expectedSampleRate in SUPPORTED_SAMPLE_RATES) { "Unsupported expected MP3 sample rate." }
        require(expectedBitrateKbps in SUPPORTED_BITRATES) { "Unsupported expected MP3 bitrate." }
        require(expectedPcmFrames > 0L) { "Expected PCM duration must be positive." }

        RandomAccessFile(file, "r").use { input ->
            val header = ByteArray(ID3_HEADER_BYTES)
            input.readFully(header)
            require(header[0] == 'I'.code.toByte() &&
                header[1] == 'D'.code.toByte() &&
                header[2] == '3'.code.toByte()) { "MP3 output is missing its ID3v2 header." }
            require(header[3].toInt() == 4 && header[4].toInt() == 0) {
                "MP3 output must contain an ID3v2.4 tag."
            }
            require(header[5].toInt() == 0) { "Unsupported ID3 tag flags." }
            val tagSize = decodeSyncSafe(header, 6)
            val audioStart = ID3_HEADER_BYTES.toLong() + tagSize
            require(audioStart < input.length()) { "ID3 tag extends beyond the MP3 file." }

            input.seek(audioStart)
            var frames = 0L
            var observedRate = -1
            var observedBitrate = -1
            while (input.filePointer < input.length()) {
                require(input.length() - input.filePointer >= 4L) { "Truncated MPEG audio frame header." }
                val b0 = input.readUnsignedByte()
                val b1 = input.readUnsignedByte()
                val b2 = input.readUnsignedByte()
                val b3 = input.readUnsignedByte()
                val word = (b0 shl 24) or (b1 shl 16) or (b2 shl 8) or b3
                require(((word ushr 21) and 0x7ff) == 0x7ff) { "Invalid MPEG frame sync." }
                val version = (word ushr 19) and 0x3
                val layer = (word ushr 17) and 0x3
                require(version == 3 && layer == 1) { "Only MPEG-1 Layer III frames are accepted." }
                val bitrateIndex = (word ushr 12) and 0xf
                val sampleRateIndex = (word ushr 10) and 0x3
                require(bitrateIndex in 1..14 && sampleRateIndex in 0..2) {
                    "MPEG frame has a reserved bitrate or sample rate."
                }
                val bitrate = MPEG1_LAYER3_BITRATES[bitrateIndex]
                val sampleRate = MPEG1_SAMPLE_RATES[sampleRateIndex]
                require(bitrate == expectedBitrateKbps && sampleRate == expectedSampleRate) {
                    "MPEG frame configuration does not match the export manifest."
                }
                if (observedRate == -1) {
                    observedRate = sampleRate
                    observedBitrate = bitrate
                }
                val padding = (word ushr 9) and 1
                val frameLength = (144_000L * bitrate / sampleRate) + padding
                val remainingAfterHeader = input.length() - input.filePointer
                require(frameLength >= 4L && frameLength - 4L <= remainingAfterHeader) {
                    "MPEG audio frame is truncated."
                }
                input.seek(input.filePointer + frameLength - 4L)
                frames = Math.addExact(frames, 1L)
            }
            require(frames >= 2L) { "MP3 output contains too few MPEG frames." }
            val decodedFrames = Math.multiplyExact(frames, MPEG1_SAMPLES_PER_FRAME.toLong())
            val tolerance = 2L * MPEG1_SAMPLES_PER_FRAME
            require(abs(decodedFrames - expectedPcmFrames) <= tolerance) {
                "Encoded MP3 duration differs materially from the rendered PCM timeline."
            }
            return Result(
                sampleRate = observedRate,
                bitrateKbps = observedBitrate,
                frameCount = frames,
                durationMs = decodedFrames * 1000L / observedRate,
                fileBytes = input.length(),
            )
        }
    }

    private fun decodeSyncSafe(bytes: ByteArray, offset: Int): Int {
        var value = 0
        repeat(4) { index ->
            val part = bytes[offset + index].toInt() and 0xff
            require(part and 0x80 == 0) { "Invalid ID3 sync-safe size." }
            value = (value shl 7) or part
        }
        return value
    }

    private const val ID3_HEADER_BYTES = 10
    private const val MPEG1_SAMPLES_PER_FRAME = 1152
    private val SUPPORTED_SAMPLE_RATES = setOf(32_000, 44_100, 48_000)
    private val SUPPORTED_BITRATES = setOf(128, 192, 256, 320)
    private val MPEG1_LAYER3_BITRATES = intArrayOf(0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0)
    private val MPEG1_SAMPLE_RATES = intArrayOf(44_100, 48_000, 32_000)
}
