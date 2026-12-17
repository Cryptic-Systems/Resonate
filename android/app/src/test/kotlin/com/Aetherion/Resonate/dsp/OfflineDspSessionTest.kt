package com.Aetherion.Resonate.dsp

import java.nio.ByteBuffer
import org.junit.Assert.*
import org.junit.Test

class OfflineDspSessionTest {
    private class FakeNativeApi : OfflineDspSession.NativeApi {
        var nextHandle = 40L
        val created = mutableListOf<Long>()
        val destroyed = mutableListOf<Long>()
        val processed = mutableListOf<Long>()
        val configured = mutableListOf<Pair<Long, OfflineDspConfiguration>>()
        var loadAvailable = true
        var processResult = 0
        var configureResult = true
        override fun ensureLoaded() = loadAvailable
        override fun create(sampleRate: Double, channels: Int): Long {
            val handle = nextHandle++
            created += handle
            return handle
        }
        override fun configure(handle: Long, config: OfflineDspConfiguration): Boolean {
            configured += handle to config
            return configureResult
        }
        override fun process(handle: Long, buffer: ByteBuffer, frames: Int, channels: Int, sampleRate: Double): Int {
            processed += handle
            return processResult
        }
        override fun destroy(handle: Long) { destroyed += handle }
    }

    @Test fun offlineSessionsOwnIndependentHandlesAndRequireConfiguration() {
        val api = FakeNativeApi()
        val first = OfflineDspSession.create(48_000, 2, api)!!
        val second = OfflineDspSession.create(48_000, 2, api)!!
        assertNotEquals(first, second)
        assertEquals(listOf(40L, 41L), api.created)
        assertFalse(first.processPcm16(ByteBuffer.allocateDirect(16), 4))
        assertTrue(first.configure("""{"masterEnabled":true,"eqEnabled":true,"preampDb":-2.0}"""))
        assertTrue(first.isConfigured)
        assertTrue(first.processPcm16(ByteBuffer.allocateDirect(16), 4))
        assertFalse(second.isConfigured)
        first.close()
        assertEquals(listOf(40L), api.destroyed)
        assertTrue(second.isOpen)
        second.close()
        assertEquals(listOf(40L, 41L), api.destroyed)
    }

    @Test fun rejectsUnsupportedFormatsAndUnavailableNativeLibrary() {
        val api = FakeNativeApi()
        assertNull(OfflineDspSession.create(7_999, 2, api))
        assertNull(OfflineDspSession.create(48_000, 3, api))
        api.loadAvailable = false
        assertNull(OfflineDspSession.create(48_000, 2, api))
        assertTrue(api.created.isEmpty())
    }

    @Test fun processesOnlyExactDirectPcm16BlocksAfterConfiguration() {
        val api = FakeNativeApi()
        val session = OfflineDspSession.create(44_100, 2, api)!!
        assertTrue(session.configure("{}"))
        assertTrue(session.processPcm16(ByteBuffer.allocateDirect(16), 4))
        assertFalse(session.processPcm16(ByteBuffer.allocate(16), 4))
        assertFalse(session.processPcm16(ByteBuffer.allocateDirect(14), 4))
        val offset = ByteBuffer.allocateDirect(20).apply { position(2); limit(18) }
        assertFalse(session.processPcm16(offset, 4))
        assertFalse(session.processPcm16(ByteBuffer.allocateDirect(16), 0))
        assertEquals(listOf(40L), api.processed)
        session.close()
        assertFalse(session.processPcm16(ByteBuffer.allocateDirect(16), 4))
    }

    @Test fun rejectsInvalidSnapshotsAndFailedConfiguration() {
        val api = FakeNativeApi()
        val session = OfflineDspSession.create(48_000, 2, api)!!
        assertFalse(session.configure("""{"preampDb":99.0}"""))
        api.configureResult = false
        assertFalse(session.configure("""{"preampDb":-2.0}"""))
        assertFalse(session.isConfigured)
        assertFalse(session.processPcm16(ByteBuffer.allocateDirect(16), 4))
        session.close()
    }

    @Test fun closeIsIdempotentAndNativeProcessingErrorsAreSurfaced() {
        val api = FakeNativeApi()
        val session = OfflineDspSession.create(48_000, 1, api)!!
        assertTrue(session.configure("{}"))
        api.processResult = -1
        assertFalse(session.processPcm16(ByteBuffer.allocateDirect(8), 4))
        session.close()
        session.close()
        assertEquals(listOf(40L), api.destroyed)
    }
}
