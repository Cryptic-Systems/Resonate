package com.aetherion.resonate.dsp

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

class DjRealtimeFxAudioProcessorTest {
    private fun processor(): DjRealtimeFxAudioProcessor =
        DjRealtimeFxAudioProcessor("A").apply {
            configure(AudioProcessor.AudioFormat(1000, 1, C.ENCODING_PCM_16BIT))
        }

    private fun render(
        processor: DjRealtimeFxAudioProcessor,
        samples: ShortArray,
    ): ShortArray {
        val input = ByteBuffer.allocateDirect(samples.size * Short.SIZE_BYTES)
            .order(ByteOrder.LITTLE_ENDIAN)
        samples.forEach(input::putShort)
        input.flip()
        processor.queueInput(input)
        val output = processor.output.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        return ShortArray(output.remaining() / Short.SIZE_BYTES) { output.short }
    }

    @Test
    fun clearing_automatic_fx_after_deck_retirement_is_idempotent() {
        DspEngineSinkHook.resetForTests()

        // A released player removes its processor set with forgetDeck().
        // A delayed cleanup from the completed transition must not be treated
        // as a native failure when there is no processor left to clear.
        assertTrue(DspEngineSinkHook.clearAutomaticFx("A"))
        assertTrue(DspEngineSinkHook.clearAutomaticFx("B"))
        assertFalse(DspEngineSinkHook.clearAutomaticFx("legacy"))
    }

    @Test
    fun echo_repeats_actual_pcm_after_configured_delay() {
        val processor = processor()
        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, 0.5f, 0.4f, 40f, 0.25f,
        ))
        val input = ShortArray(100)
        input[0] = 10000
        val output = render(processor, input)
        assertTrue(kotlin.math.abs(output[0].toInt()) in 9600..9900)
        assertTrue(kotlin.math.abs(output[40].toInt()) in 4900..5100)
    }

    @Test
    fun flanger_and_phaser_change_pcm_without_recorded_samples() {
        val source = ShortArray(160) { index ->
            (kotlin.math.sin(index * 0.21) * 12000).toInt().toShort()
        }
        val flanger = processor()
        assertTrue(flanger.publish(
            DjRealtimeFxAudioProcessor.MODE_FLANGER, 0.4f, 0.2f, 40f, 0.8f,
        ))
        val flanged = render(flanger, source)
        assertTrue(flanged.indices.any { flanged[it] != source[it] })

        val phaser = processor()
        assertTrue(phaser.publish(
            DjRealtimeFxAudioProcessor.MODE_PHASER, 0.4f, 0f, 40f, 0.4f,
        ))
        val phased = render(phaser, source)
        assertTrue(phased.indices.any { phased[it] != source[it] })
    }

    @Test
    fun disabled_mode_is_bit_exact_passthrough() {
        val processor = processor()
        val source = shortArrayOf(0, 1, -1, 12000, -12000, Short.MAX_VALUE, Short.MIN_VALUE)
        assertEquals(source.toList(), render(processor, source).toList())
    }

    @Test
    fun zero_wet_preserves_full_scale_pcm_bit_exactly() {
        val processor = processor()
        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, 0f, 0.4f, 40f, 0.25f,
        ))
        val source = shortArrayOf(
            Short.MIN_VALUE, Short.MAX_VALUE, -30000, 30000, -1, 0, 1,
        )
        assertEquals(source.toList(), render(processor, source).toList())
    }

    @Test
    fun disabling_and_reenabling_effect_does_not_replay_stale_delay_tail() {
        val processor = processor()
        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, 0.7f, 0.5f, 40f, 0.25f,
        ))
        render(processor, shortArrayOf(12000))

        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_OFF, 0f, 0f, 40f, 0.25f,
        ))
        render(processor, shortArrayOf(0))

        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, 0.7f, 0.5f, 40f, 0.25f,
        ))
        val output = render(processor, ShortArray(41))
        assertEquals(0.toShort(), output[40])
    }



    @Test
    fun disabling_active_effect_fades_to_bit_exact_dry_without_truncating_block() {
        val processor = processor()
        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_PHASER, 0.7f, 0f, 40f, 0.4f,
        ))
        val source = ShortArray(96) { index ->
            (kotlin.math.sin(index * 0.31) * 12000).toInt().toShort()
        }
        render(processor, source)

        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_OFF, 0f, 0f, 40f, 0.4f,
        ))
        val releaseInput = ShortArray(64) { index ->
            (kotlin.math.sin((index + 96) * 0.31) * 12000).toInt().toShort()
        }
        val released = render(processor, releaseInput)

        assertEquals(releaseInput.size, released.size)
        assertTrue(released.takeLast(24).toList() == releaseInput.takeLast(24).toList())
    }

    @Test
    fun stereo_echo_keeps_left_and_right_delay_histories_isolated() {
        val processor = DjRealtimeFxAudioProcessor("A").apply {
            configure(AudioProcessor.AudioFormat(1_000, 2, C.ENCODING_PCM_16BIT))
        }
        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, 0.5f, 0f, 40f, 0.25f,
        ))
        val interleaved = ShortArray(100 * 2)
        interleaved[0] = 12_000 // left impulse only
        interleaved[1] = 0
        val input = ByteBuffer.allocateDirect(interleaved.size * Short.SIZE_BYTES)
            .order(ByteOrder.LITTLE_ENDIAN)
        interleaved.forEach(input::putShort)
        input.flip()
        processor.queueInput(input)
        val output = processor.output.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        val rendered = ShortArray(output.remaining() / Short.SIZE_BYTES) { output.short }

        assertTrue(kotlin.math.abs(rendered[0].toInt()) in 11_500..12_000)
        assertEquals(0.toShort(), rendered[1])
        assertTrue(kotlin.math.abs(rendered[80].toInt()) in 5_900..6_100)
        assertEquals(0.toShort(), rendered[81])
    }

    @Test
    fun switching_effect_modes_fades_old_mode_out_before_new_mode_in() {
        val processor = processor()
        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, 0.6f, 0.35f, 40f, 0.25f,
        ))
        val warmup = ShortArray(96) { index ->
            (kotlin.math.sin(index * 0.29) * 12000).toInt().toShort()
        }
        render(processor, warmup)

        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_PHASER, 0.5f, 0f, 40f, 0.6f,
        ))
        val switchInput = ShortArray(64) { index ->
            (kotlin.math.sin((index + 96) * 0.29) * 12000).toInt().toShort()
        }
        val switched = render(processor, switchInput)

        assertEquals(switchInput.size, switched.size)
        // After the 20-frame fade-out and 20-frame fade-in, the replacement
        // phaser is active and contributes non-dry samples in this block.
        assertTrue((40 until switched.size).any { switched[it] != switchInput[it] })
    }

    @Test
    fun parameter_smoothing_is_independent_of_audio_block_size() {
        fun prepared(): DjRealtimeFxAudioProcessor {
            val processor = processor()
            assertTrue(processor.publish(
                DjRealtimeFxAudioProcessor.MODE_ECHO, 0.4f, 0.1f, 80f, 0.2f,
            ))
            render(processor, ShortArray(100) { index ->
                (kotlin.math.sin(index * 0.17) * 9000).toInt().toShort()
            })
            assertTrue(processor.publish(
                DjRealtimeFxAudioProcessor.MODE_ECHO, 0.4f, 0.6f, 220f, 2.4f,
            ))
            return processor
        }

        val source = ShortArray(180) { index ->
            (kotlin.math.sin((index + 100) * 0.23) * 11000).toInt().toShort()
        }
        val wholeBlock = render(prepared(), source)

        val chunkedProcessor = prepared()
        val chunkSizes = intArrayOf(1, 7, 13, 3, 29, 5, 41, 2, 17, 31, 31)
        val chunked = ArrayList<Short>(source.size)
        var offset = 0
        for (requestedSize in chunkSizes) {
            if (offset >= source.size) break
            val end = (offset + requestedSize).coerceAtMost(source.size)
            chunked.addAll(render(chunkedProcessor, source.copyOfRange(offset, end)).toList())
            offset = end
        }
        if (offset < source.size) {
            chunked.addAll(render(chunkedProcessor, source.copyOfRange(offset, source.size)).toList())
        }

        assertEquals(wholeBlock.toList(), chunked)
    }

    @Test
    fun flush_invalidates_echo_history_before_the_next_audio_segment() {
        val processor = processor()
        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, 0.5f, 0f, 40f, 0.25f,
        ))
        val first = ShortArray(100)
        first[0] = 12_000
        render(processor, first)

        processor.flush()
        val nextSegment = render(processor, ShortArray(100))
        assertEquals(0.toShort(), nextSegment[40])
    }

    @Test
    fun invalid_effect_parameters_are_rejected_without_replacing_state() {
        val processor = processor()
        assertFalse(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, Float.NaN, 0.2f, 200f, 0.2f,
        ))
        assertTrue(processor.publish(
            DjRealtimeFxAudioProcessor.MODE_ECHO, 0.4f, 0.2f, 200f, 0.2f,
        ))
    }
}
