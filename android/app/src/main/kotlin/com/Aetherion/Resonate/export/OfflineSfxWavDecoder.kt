package com.Aetherion.Resonate.export

import java.io.ByteArrayOutputStream
import kotlin.math.min

/**
 * Strict decoder for bundled uncompressed PCM16/PCM24 WAV one-shots used by
 * offline exports. Source samples are normalized to stereo PCM16 for the
 * shared renderer; compressed WAV variants remain deliberately unsupported.
 */
internal object OfflineSfxWavDecoder {
    internal const val MAX_ASSET_BYTES = 8 * 1024 * 1024

    fun decode(bytes: ByteArray, targetSampleRate: Int): ShortArray {
        require(bytes.size in 44..MAX_ASSET_BYTES) { "SFX WAV asset is empty or exceeds the size limit." }
        require(targetSampleRate in 32_000..48_000) { "Unsupported SFX target sample rate." }
        require(ascii(bytes, 0, "RIFF") && ascii(bytes, 8, "WAVE")) { "SFX asset is not a RIFF/WAVE file." }
        val riffEnd = uint32(bytes, 4) + 8L
        require(riffEnd == bytes.size.toLong()) { "SFX WAV RIFF length does not match its payload." }

        var offset = 12
        var format: Format? = null
        var pcmOffset = -1
        var pcmLength = -1
        while (offset <= bytes.size - 8) {
            val chunkId = asciiString(bytes, offset, 4)
            val chunkLength = uint32(bytes, offset + 4)
            val chunkStart = offset + 8
            require(chunkLength <= (bytes.size - chunkStart).toLong()) { "SFX WAV chunk exceeds the asset boundary." }
            when (chunkId) {
                "fmt " -> {
                    require(format == null) { "SFX WAV contains multiple format chunks." }
                    require(chunkLength >= 16L) { "SFX WAV format chunk is truncated." }
                    val audioFormat = uint16(bytes, chunkStart)
                    val channels = uint16(bytes, chunkStart + 2)
                    val sampleRate = uint32(bytes, chunkStart + 4)
                    val byteRate = uint32(bytes, chunkStart + 8)
                    val blockAlign = uint16(bytes, chunkStart + 12)
                    val bitsPerSample = uint16(bytes, chunkStart + 14)
                    val bytesPerSample = bitsPerSample / 8
                    require(audioFormat == 1 && channels in 1..2 && sampleRate in 8_000L..192_000L &&
                        bitsPerSample in setOf(16, 24) && blockAlign == channels * bytesPerSample &&
                        byteRate == sampleRate * blockAlign) {
                        "SFX WAV must contain PCM16 or PCM24 mono or stereo audio."
                    }
                    format = Format(sampleRate.toInt(), channels, blockAlign, bitsPerSample)
                }
                "data" -> {
                    require(pcmOffset < 0) { "SFX WAV contains multiple data chunks." }
                    pcmOffset = chunkStart
                    pcmLength = chunkLength.toInt()
                }
            }
            val next = chunkStart.toLong() + chunkLength + (chunkLength and 1L)
            require(next <= bytes.size.toLong()) { "SFX WAV chunk padding exceeds the asset boundary." }
            offset = next.toInt()
        }

        val source = format ?: throw IllegalArgumentException("SFX WAV format chunk is missing.")
        require(pcmOffset >= 0 && pcmLength > 0 && pcmLength % source.blockAlign == 0) {
            "SFX WAV PCM data is missing or contains a partial frame."
        }
        val sourceFrames = pcmLength / source.blockAlign
        require(sourceFrames.toLong() <= source.sampleRate.toLong() * 10L) { "SFX WAV duration exceeds the 10-second limit." }
        require(offset == bytes.size) { "SFX WAV contains an incomplete trailing chunk." }

        val normalizer = OfflinePcmNormalizer(source.sampleRate, source.channels, targetSampleRate)
        val output = ByteArrayOutputStream()
        val samplesPerChunk = 4_096
        val bytesPerSample = source.bitsPerSample / 8
        var frameOffset = 0
        while (frameOffset < sourceFrames) {
            val frames = min(samplesPerChunk, sourceFrames - frameOffset)
            val chunk = ShortArray(frames * source.channels)
            var sourceOffset = pcmOffset + frameOffset * source.blockAlign
            for (index in chunk.indices) {
                chunk[index] = when (source.bitsPerSample) {
                    16 -> uint16(bytes, sourceOffset).toShort()
                    24 -> pcm24ToPcm16(bytes, sourceOffset)
                    else -> throw IllegalStateException("Unsupported PCM bit depth.")
                }
                sourceOffset += bytesPerSample
            }
            append(output, normalizer.process(chunk))
            frameOffset += frames
        }
        append(output, normalizer.finish())
        val pcmBytes = output.toByteArray()
        require(pcmBytes.isNotEmpty() && pcmBytes.size % 4 == 0) { "SFX WAV normalization produced invalid stereo PCM." }
        val result = ShortArray(pcmBytes.size / 2)
        for (index in result.indices) {
            val low = pcmBytes[index * 2].toInt() and 0xff
            val high = pcmBytes[index * 2 + 1].toInt()
            result[index] = (low or (high shl 8)).toShort()
        }
        return result
    }

    /** Rounds a signed little-endian PCM24 sample to the nearest PCM16 value. */
    private fun pcm24ToPcm16(bytes: ByteArray, offset: Int): Short {
        val raw = (bytes[offset].toInt() and 0xff) or
            ((bytes[offset + 1].toInt() and 0xff) shl 8) or
            ((bytes[offset + 2].toInt() and 0xff) shl 16)
        val signed = if ((raw and 0x800000) != 0) raw or -0x1000000 else raw
        val rounded = if (signed >= 0) signed + 0x80 else signed + 0x7f
        return (rounded shr 8).coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
    }

    private fun append(output: ByteArrayOutputStream, samples: ShortArray) {
        for (sample in samples) {
            output.write(sample.toInt() and 0xff)
            output.write((sample.toInt() ushr 8) and 0xff)
        }
    }

    private data class Format(val sampleRate: Int, val channels: Int, val blockAlign: Int, val bitsPerSample: Int)

    private fun ascii(bytes: ByteArray, offset: Int, value: String): Boolean =
        offset >= 0 && offset + value.length <= bytes.size &&
            value.indices.all { bytes[offset + it].toInt().toChar() == value[it] }

    private fun asciiString(bytes: ByteArray, offset: Int, length: Int): String =
        String(bytes, offset, length, Charsets.US_ASCII)

    private fun uint16(bytes: ByteArray, offset: Int): Int =
        (bytes[offset].toInt() and 0xff) or ((bytes[offset + 1].toInt() and 0xff) shl 8)

    private fun uint32(bytes: ByteArray, offset: Int): Long =
        (bytes[offset].toLong() and 0xffL) or
            ((bytes[offset + 1].toLong() and 0xffL) shl 8) or
            ((bytes[offset + 2].toLong() and 0xffL) shl 16) or
            ((bytes[offset + 3].toLong() and 0xffL) shl 24)
}
