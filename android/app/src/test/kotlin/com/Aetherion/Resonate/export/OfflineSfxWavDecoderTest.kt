package com.Aetherion.Resonate.export

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class OfflineSfxWavDecoderTest {
    @Test
    fun decodesBundledStyleMonoPcm16AndDuplicatesToStereo() {
        val decoded = OfflineSfxWavDecoder.decode(wav(sampleRate = 44_100, channels = 1, samples = shortArrayOf(1000, -1000)), 44_100)
        assertEquals(4, decoded.size)
        assertEquals(1000.toShort(), decoded[0])
        assertEquals(1000.toShort(), decoded[1])
        assertEquals((-1000).toShort(), decoded[2])
        assertEquals((-1000).toShort(), decoded[3])
    }


    @Test
    fun decodesPcm24StereoWithSignedDownConversionToPcm16() {
        val decoded = OfflineSfxWavDecoder.decode(
            wav24(sampleRate = 48_000, channels = 2,
                samples = intArrayOf(0x400000, -0x400000, 0x7fffff, -0x800000)),
            48_000,
        )
        assertEquals(4, decoded.size)
        assertEquals(16_384.toShort(), decoded[0])
        assertEquals((-16_384).toShort(), decoded[1])
        assertEquals(32_767.toShort(), decoded[2])
        assertEquals(Short.MIN_VALUE, decoded[3])
    }


    @Test
    fun roundsPcm24ToNearestPcm16SampleWithoutSignBias() {
        val decoded = OfflineSfxWavDecoder.decode(
            wav24(
                sampleRate = 48_000,
                channels = 2,
                samples = intArrayOf(0x12347f, 0x123480, -0x123480, -0x12347f),
            ),
            48_000,
        )
        assertEquals(0x1234.toShort(), decoded[0])
        assertEquals(0x1235.toShort(), decoded[1])
        assertEquals((-0x1235).toShort(), decoded[2])
        assertEquals((-0x1234).toShort(), decoded[3])
    }

    @Test
    fun acceptsPcm24AssetLargerThanPreviousOneMiBLimit() {
        val decoded = OfflineSfxWavDecoder.decode(
            wav24(sampleRate = 48_000, channels = 1, samples = IntArray(400_000) { 0x123456 }),
            48_000,
        )
        assertEquals(800_000, decoded.size)
        assertEquals(0x1234.toShort(), decoded[0])
        assertEquals(0x1234.toShort(), decoded[1])
    }

    @Test
    fun rejectsTrailingIncompleteChunks() {
        val valid = wav(sampleRate = 44_100, channels = 1, samples = shortArrayOf(1))
        assertThrows(IllegalArgumentException::class.java) {
            OfflineSfxWavDecoder.decode(valid + byteArrayOf(1, 2, 3), 44_100)
        }
    }

    @Test
    fun resamplesToRequestedOutputRate() {
        val decoded = OfflineSfxWavDecoder.decode(wav(sampleRate = 22_050, channels = 1, samples = ShortArray(220) { 1000 }), 44_100)
        assertEquals(880, decoded.size)
    }

    @Test
    fun rejectsCompressedUnsupportedAndMalformedWaveFiles() {
        assertThrows(IllegalArgumentException::class.java) {
            OfflineSfxWavDecoder.decode("not a wave file".toByteArray(), 44_100)
        }
        assertThrows(IllegalArgumentException::class.java) {
            OfflineSfxWavDecoder.decode(wav(sampleRate = 44_100, channels = 1, samples = shortArrayOf(1), audioFormat = 3), 44_100)
        }
        assertThrows(IllegalArgumentException::class.java) {
            OfflineSfxWavDecoder.decode(wav24(sampleRate = 44_100, channels = 1, samples = intArrayOf(1), bitsPerSample = 32), 44_100)
        }
        val malformed = wav(sampleRate = 44_100, channels = 1, samples = shortArrayOf(1)).copyOf().also { it[40] = 0x7f }
        assertThrows(IllegalArgumentException::class.java) {
            OfflineSfxWavDecoder.decode(malformed, 44_100)
        }
    }

    @Test
    fun mixesOnlyCueFramesThatOverlapCurrentOutputBlock() {
        val output = ShortArray(8) { 1000 }
        OfflinePcmSfxMixer.mixInto(output, outputStartFrame = 10, cueStartFrame = 11,
            cueStereoPcm16 = shortArrayOf(1000, -1000, 2000, -2000), gain = 0.1)
        assertEquals(1000.toShort(), output[0])
        assertEquals(1100.toShort(), output[2])
        assertEquals(900.toShort(), output[3])
        assertEquals(1200.toShort(), output[4])
        assertEquals(800.toShort(), output[5])
        assertEquals(1000.toShort(), output[6])
    }

    @Test
    fun saturatesAtPcm16LimitsAndRejectsUnsafeGain() {
        val output = shortArrayOf(32_760, -32_760)
        OfflinePcmSfxMixer.mixInto(output, 0, 0, shortArrayOf(10_000, -10_000), 0.12)
        assertEquals(Short.MAX_VALUE, output[0])
        assertEquals(Short.MIN_VALUE, output[1])
        assertThrows(IllegalArgumentException::class.java) {
            OfflinePcmSfxMixer.mixInto(output, 0, 0, shortArrayOf(1, 1), 0.13)
        }
    }

    private fun wav24(
        sampleRate: Int,
        channels: Int,
        samples: IntArray,
        bitsPerSample: Int = 24,
    ): ByteArray {
        require(samples.size % channels == 0)
        val bytesPerSample = bitsPerSample / 8
        val dataBytes = samples.size * bytesPerSample
        val bytes = ByteArray(44 + dataBytes)
        fun putAscii(offset: Int, value: String) {
            value.toByteArray(Charsets.US_ASCII).copyInto(bytes, offset)
        }
        fun put16(offset: Int, value: Int) {
            bytes[offset] = value.toByte()
            bytes[offset + 1] = (value ushr 8).toByte()
        }
        fun put32(offset: Int, value: Int) {
            for (index in 0..3) bytes[offset + index] = (value ushr (index * 8)).toByte()
        }
        putAscii(0, "RIFF")
        put32(4, bytes.size - 8)
        putAscii(8, "WAVE")
        putAscii(12, "fmt ")
        put32(16, 16)
        put16(20, 1)
        put16(22, channels)
        put32(24, sampleRate)
        put32(28, sampleRate * channels * bytesPerSample)
        put16(32, channels * bytesPerSample)
        put16(34, bitsPerSample)
        putAscii(36, "data")
        put32(40, dataBytes)
        samples.forEachIndexed { index, sample ->
            for (byteIndex in 0 until bytesPerSample) {
                bytes[44 + index * bytesPerSample + byteIndex] = (sample ushr (byteIndex * 8)).toByte()
            }
        }
        return bytes
    }

    private fun wav(
        sampleRate: Int,
        channels: Int,
        samples: ShortArray,
        audioFormat: Int = 1,
    ): ByteArray {
        require(samples.size % channels == 0)
        val dataBytes = samples.size * 2
        val bytes = ByteArray(44 + dataBytes)
        fun putAscii(offset: Int, value: String) {
            value.toByteArray(Charsets.US_ASCII).copyInto(bytes, offset)
        }
        fun put16(offset: Int, value: Int) {
            bytes[offset] = value.toByte()
            bytes[offset + 1] = (value ushr 8).toByte()
        }
        fun put32(offset: Int, value: Int) {
            for (index in 0..3) bytes[offset + index] = (value ushr (index * 8)).toByte()
        }
        putAscii(0, "RIFF")
        put32(4, bytes.size - 8)
        putAscii(8, "WAVE")
        putAscii(12, "fmt ")
        put32(16, 16)
        put16(20, audioFormat)
        put16(22, channels)
        put32(24, sampleRate)
        put32(28, sampleRate * channels * 2)
        put16(32, channels * 2)
        put16(34, 16)
        putAscii(36, "data")
        put32(40, dataBytes)
        samples.forEachIndexed { index, sample -> put16(44 + index * 2, sample.toInt()) }
        return bytes
    }
}
