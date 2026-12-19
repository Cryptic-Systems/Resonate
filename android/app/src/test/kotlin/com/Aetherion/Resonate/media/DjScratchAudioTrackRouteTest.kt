package com.Aetherion.Resonate.media

import android.media.AudioDeviceInfo
import kotlin.test.Test
import kotlin.test.assertEquals

class DjScratchAudioTrackRouteTest {
    @Test
    fun prefersTheCanonicalDeckWhenItsSelectedRouteIsAvailable() {
        val routeA = snapshot(10, "built_in_speaker")
        val routeB = snapshot(20, "bluetooth_a2dp")

        val selected = DjScratchAudioTrackRoute.selectCanonicalRoute("B", routeA, routeB)

        assertEquals("B", selected?.first)
        assertEquals(20, selected?.second?.routeDeviceId)
    }

    @Test
    fun fallsBackToTheOtherDeckDuringCanonicalPromotionGap() {
        val standbyRoute = snapshot(20, "bluetooth_a2dp")

        val selected = DjScratchAudioTrackRoute.selectCanonicalRoute(
            activeDeckId = "B",
            routeA = standbyRoute,
            routeB = null,
        )

        assertEquals("A", selected?.first)
        assertEquals(20, selected?.second?.routeDeviceId)
        assertEquals("bluetooth_a2dp", selected?.second?.routeDeviceType)
    }

    @Test
    fun returnsUnresolvedWhenNeitherPhysicalDeckHasASelectedRoute() {
        assertEquals(
            null,
            DjScratchAudioTrackRoute.selectCanonicalRoute("A", null, null),
        )
    }

    private fun snapshot(id: Int, type: String) = DjScratchAudioTrackRoute.Snapshot(
        audioSessionId = id,
        routeDeviceId = id,
        routeDeviceType = type,
        routeDeviceName = type,
        sampleRate = 48_000,
        channelCount = 2,
        pcmEncoding = androidx.media3.common.C.ENCODING_PCM_16BIT,
        tunneling = false,
        offload = false,
    )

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
            "unknown",
            DjScratchAudioTrackRoute.routeTypeNameForTest(AudioDeviceInfo.TYPE_BUS),
        )
        assertEquals(
            "usb_audio",
            DjScratchAudioTrackRoute.routeTypeNameForTest(AudioDeviceInfo.TYPE_USB_DEVICE),
        )
    }
}
