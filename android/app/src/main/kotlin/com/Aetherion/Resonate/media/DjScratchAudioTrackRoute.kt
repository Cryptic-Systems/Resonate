package com.Aetherion.Resonate.media

import android.media.AudioTrack
import android.os.Build
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import java.util.concurrent.atomic.AtomicReference

/**
 * Observes the exact platform AudioTrack created by this deck's Media3 sink.
 *
 * The provider delegates construction to Media3's own default provider; it
 * does not replace Media3's output path. Route identity is reported only after
 * the platform track is initialized and Android exposes its selected route.
 */
@androidx.media3.common.util.UnstableApi
internal class DjScratchAudioTrackRoute {
    data class Snapshot(
        val audioSessionId: Int,
        val routeDeviceId: Int,
        val routeDeviceType: String,
        val routeDeviceName: String,
        val sampleRate: Int,
        val channelCount: Int,
        val pcmEncoding: Int,
        val tunneling: Boolean,
        val offload: Boolean,
    ) {
        fun isUsableForScratch(): Boolean =
            audioSessionId > 0 &&
                routeDeviceId > 0 &&
                sampleRate > 0 &&
                channelCount in 1..2 &&
                pcmEncoding == C.ENCODING_PCM_16BIT &&
                !tunneling &&
                !offload
    }

    private data class Entry(
        val track: AudioTrack,
        val config: AudioSink.AudioTrackConfig,
        val requestedSessionId: Int,
    )

    private val current = AtomicReference<Entry?>(null)

    val audioTrackProvider: DefaultAudioSink.AudioTrackProvider =
        object : DefaultAudioSink.AudioTrackProvider {
            private val delegate = DefaultAudioSink.AudioTrackProvider.DEFAULT

            override fun getAudioTrack(
                audioTrackConfig: AudioSink.AudioTrackConfig,
                audioAttributes: AudioAttributes,
                audioSessionId: Int,
            ): AudioTrack {
                val track = delegate.getAudioTrack(audioTrackConfig, audioAttributes, audioSessionId)
                current.set(Entry(track, audioTrackConfig, audioSessionId))
                return track
            }
        }

    /** Exact selected AudioTrack route, even when its format is not scratch-eligible. */
    fun outputSnapshot(): Snapshot? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val entry = current.get() ?: return null
        val track = entry.track
        if (track.state != AudioTrack.STATE_INITIALIZED) return null
        val device = track.routedDevice ?: return null
        val snapshot = Snapshot(
            audioSessionId = track.audioSessionId,
            routeDeviceId = device.id,
            routeDeviceType = routeTypeName(device.type),
            routeDeviceName = device.productName?.toString()?.trim().orEmpty(),
            sampleRate = track.sampleRate,
            channelCount = track.channelCount,
            pcmEncoding = entry.config.encoding,
            tunneling = entry.config.tunneling,
            offload = entry.config.offload,
        )
        return snapshot.takeIf {
            it.audioSessionId == entry.requestedSessionId && it.routeDeviceId > 0
        }
    }

    /** Scratch consumers require a narrower PCM contract than route detection. */
    fun snapshot(): Snapshot? = outputSnapshot()?.takeIf { it.isUsableForScratch() }

    companion object {
        @androidx.annotation.VisibleForTesting
        internal fun routeTypeNameForTest(type: Int): String = routeTypeName(type)

        private fun routeTypeName(type: Int): String = when (type) {
        android.media.AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "built_in_speaker"
        android.media.AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "built_in_earpiece"
        android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET -> "wired_headset"
        android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "wired_headphones"
        android.media.AudioDeviceInfo.TYPE_HEARING_AID -> "hearing_aid"
        android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "bluetooth_a2dp"
        android.media.AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "bluetooth_sco"
        android.media.AudioDeviceInfo.TYPE_BLE_HEADSET,
        android.media.AudioDeviceInfo.TYPE_BLE_SPEAKER -> "bluetooth_le"
        // TYPE_BUS is a generic Android bus endpoint, not proof of a vehicle.
        // Some OEMs expose ordinary built-in routes this way; keep it unknown.
        android.media.AudioDeviceInfo.TYPE_BUS -> "unknown"
        android.media.AudioDeviceInfo.TYPE_USB_DEVICE,
        android.media.AudioDeviceInfo.TYPE_USB_ACCESSORY -> "usb_audio"
        android.media.AudioDeviceInfo.TYPE_USB_HEADSET -> "usb_headset"
        android.media.AudioDeviceInfo.TYPE_HDMI,
        android.media.AudioDeviceInfo.TYPE_HDMI_ARC -> "hdmi"
        android.media.AudioDeviceInfo.TYPE_LINE_ANALOG,
        android.media.AudioDeviceInfo.TYPE_LINE_DIGITAL -> "line_analog"
        android.media.AudioDeviceInfo.TYPE_DOCK -> "external_speaker"
        else -> "unknown"
        }
    }

    /** Invalidates route identity before a sink flush/reset/reconfiguration. */
    fun clear() {
        current.set(null)
    }
}
