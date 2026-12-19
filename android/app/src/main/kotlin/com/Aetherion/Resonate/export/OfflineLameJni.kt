package com.Aetherion.Resonate.export

/** JNI adapter for the bundled, encoder-only LAME 3.100 shared library. */
internal object OfflineLameJni : OfflineMp3Encoder.NativeApi {
    init {
        System.loadLibrary("lame_jni")
    }

    @JvmStatic
    private external fun nativeCreate(sampleRate: Int, bitrateKbps: Int): Long

    @JvmStatic
    private external fun nativeEncode(handle: Long, interleavedStereoPcm16: ShortArray): ByteArray

    @JvmStatic
    private external fun nativeFinish(handle: Long): ByteArray

    @JvmStatic
    private external fun nativeDestroy(handle: Long)

    override fun create(sampleRate: Int, bitrateKbps: Int): Long =
        nativeCreate(sampleRate, bitrateKbps)

    override fun encode(handle: Long, interleavedStereoPcm16: ShortArray): ByteArray =
        nativeEncode(handle, interleavedStereoPcm16)

    override fun finish(handle: Long): ByteArray = nativeFinish(handle)

    override fun destroy(handle: Long) = nativeDestroy(handle)
}
