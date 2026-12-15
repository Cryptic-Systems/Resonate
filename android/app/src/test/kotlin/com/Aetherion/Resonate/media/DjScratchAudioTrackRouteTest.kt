package com.Aetherion.Resonate.media

import android.media.AudioDeviceInfo
import kotlin.test.Test
import kotlin.test.assertEquals

class DjScratchAudioTrackRouteTest {
    @Test
    fun mapsSelectedPlatformOutputTypesToStableRouteKinds() {
        assertEquals(
            "built_in_speaker",
            DjScratchAudioTrackRoute.routeTypeNameForTest(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER),
        )
        assertEquals(
            "bluetooth_a2dp",
            DjScratchAudioTrackRoute.routeTypeNameForTest(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP),
        )
        assertEquals(
            "car_audio",
            DjScratchAudioTrackRoute.routeTypeNameForTest(AudioDeviceInfo.TYPE_BUS),
        )
        assertEquals(
            "usb_audio",
            DjScratchAudioTrackRoute.routeTypeNameForTest(AudioDeviceInfo.TYPE_USB_DEVICE),
        )
    }
}
