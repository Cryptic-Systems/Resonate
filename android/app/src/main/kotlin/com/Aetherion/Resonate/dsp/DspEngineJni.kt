package com.aetherion.resonate.dsp

object DspEngineJni {
    @Volatile private var dspEngineLoaded = false
    @Volatile private var dspJniLoaded = false
    @Volatile private var lastLoadFailure: String? = null

    init {
        ensureLoaded()
    }

    /** Retryable native-library bootstrap for transient early-startup load failures. */
    @JvmStatic
    @Synchronized
    fun ensureLoaded(): Boolean {
        if (!dspEngineLoaded) {
            try {
                System.loadLibrary("dsp_engine")
                dspEngineLoaded = true
            } catch (error: Throwable) {
                lastLoadFailure = "dsp_engine: " + error.javaClass.simpleName + ": " + error.message.orEmpty()
            }
        }
        if (!dspJniLoaded) {
            try {
                System.loadLibrary("dsp_jni")
                dspJniLoaded = true
            } catch (error: Throwable) {
                lastLoadFailure = "dsp_jni: " + error.javaClass.simpleName + ": " + error.message.orEmpty()
            }
        }
        if (dspEngineLoaded && dspJniLoaded) lastLoadFailure = null
        return dspEngineLoaded && dspJniLoaded
    }

    @JvmStatic
    fun loadStatus(): Map<String, Any> = mapOf(
        "dspEngineLoaded" to dspEngineLoaded,
        "dspJniLoaded" to dspJniLoaded,
        "loadFailure" to (lastLoadFailure ?: ""),
    )

    external fun nativeCreate(sampleRate: Double, channels: Int): Long
    external fun nativeDestroy(handle: Long)
    external fun nativeProcessPcm16Direct(
        handle: Long,
        buffer: java.nio.ByteBuffer,
        frames: Int,
        channels: Int,
        sampleRate: Double
    ): Int
    external fun nativeSetEnabled(handle: Long, enabled: Boolean)
    external fun nativeSetProcessingEnabled(handle: Long, enabled: Boolean)
    external fun nativeSetVolume(handle: Long, linearGain: Double)
    external fun nativeSetEqBands(
        handle: Long,
        centersHz: DoubleArray?,
        gainsDb: DoubleArray,
        enabled: Boolean
    )
    external fun nativeSetSpeakerMode(handle: Long, enabled: Boolean)
    external fun nativeSetVirtualBass(handle: Long, amount: Double)
    external fun nativeSetPreamp(handle: Long, linearGain: Double)
    external fun nativeSetLimiterCeiling(handle: Long, highDb: Float, lowDb: Float)
    external fun nativeSetCrossoverHz(handle: Long, freqHz: Float)
    external fun nativeSetParametricEqBands(
        handle: Long,
        frequenciesHz: FloatArray,
        gainsDb: FloatArray,
        qs: FloatArray,
        types: IntArray,
        enabled: Boolean
    )
    external fun nativeSetDvc(
        handle: Long,
        enabled: Boolean,
        gainDb: Float,
        smoothing: Boolean,
        smoothingMs: Float
    )
    external fun nativeSetLimiterConfig(
        handle: Long,
        enabled: Boolean,
        mode: Int,
        thresholdDb: Float,
        releaseMs: Float,
        attackMs: Float,
        lookaheadMs: Float,
        kneeDb: Float
    )
    external fun nativeSetDither(handle: Long, enabled: Boolean, mode: Int)
    external fun nativeSetIntelligenceConfig(
        handle: Long,
        bassWeight: Float,
        preampWeight: Float,
        gainWeight: Float,
        autoPreampEnabled: Boolean,
        autoPreampTargetDb: Float,
        autoVirtualBassEnabled: Boolean,
        autoVirtualBassTarget: Float,
        silenceHygieneEnabled: Boolean,
        silenceThresholdDb: Float,
        silenceHoldMs: Float,
    )

    external fun nativeSetAutoDynamicsConfig(
        handle: Long,
        autoBassEnabled: Boolean,
        autoBassTargetDb: Float,
        autoBassMarginDb: Float,
        autoBassFreqHz: Float,
        autoGainEnabled: Boolean,
        autoGainTargetRmsDb: Float,
        autoGainBiasDb: Float,
        autoGainMaxBoostDb: Float,
        autoGainMaxCutDb: Float,
        autoGainWindowMs: Float,
    )
    external fun nativeSetAnalysisHint(
        handle: Long,
        enabled: Boolean,
        samplePeakDb: Float,
        truePeakDb: Float,
        rmsDb: Float,
        crestDb: Float,
        bassEnergyDb: Float,
        maxSafeBassDb: Float,
    )
    external fun nativeSetAdaptiveEqGains(
        handle: Long,
        gainsDb: FloatArray,
        enabled: Boolean,
        transitionMs: Float,
    ): Boolean
    external fun nativeGetAdaptiveEqHeadroomBudgetDb(handle: Long): Float

    /** [processCalls, avgUs, maxUs, overruns, lastFrames, sampleRate] */
    /** 20-value snapshot: level/limiter/auto stages plus auto-gain decision and guard state. */
    external fun nativeGetMeters(handle: Long): FloatArray?
    external fun nativeGetStats(handle: Long): DoubleArray?
    external fun nativeProbeMaxBassGainDb(
        pcm16: ByteArray, channels: Int, sampleRate: Float,
        shelfFreqHz: Float, ceilingDb: Float, marginDb: Float,
    ): Float

    external fun nativeAnalyzeTrackMetrics(
        stableId: String,
        fileSizeBytes: Long,
        modifiedTimeNs: Long,
        rmsValues: FloatArray,
        peakValues: FloatArray,
        bassValues: FloatArray,
        bandRmsValues: FloatArray,
        durations: FloatArray,
        detectedDeviceKind: Int,
        detectionConfidence: Float,
        hasManualOverride: Boolean,
        manualDeviceKind: Int,
        routeIdentity: Long,
        mode: Int,
        availableHeadroomDb: Float,
        safetyMarginDb: Float,
        listenerBassDb: Float,
        listenerMidsDb: Float,
        listenerTrebleDb: Float,
        listenerLoudnessDb: Float,
        customBassPriority: Float,
        customMidsPriority: Float,
        customTreblePriority: Float,
        calibrationCorrectionsDb: FloatArray?,
        calibrationConfidence: Float,
        calibrationMeasurementCount: Int,
        calibrationRouteIdentity: Long,
        calibrationValid: Boolean,
    ): FloatArray?

    /** One centered Tonal frame per sampled PCM window; background-only. */
    external fun nativeAnalyzeTonalPcmWindows(
        pcmWindows: Array<ByteArray>,
        sampleRates: FloatArray,
        channelCounts: IntArray,
        startsMs: LongArray,
    ): FloatArray?

    external fun nativeGetTrackCacheStats(): LongArray?

    /** Route-bound acoustic calibration accumulator; host owns capture and target response. */
    external fun nativeResetAcousticCalibration()
    external fun nativeAddAcousticCalibrationMeasurement(
        measuredBandsDb: FloatArray, confidence: Float, routeIdentity: Long,
    ): Boolean
    /** Returns eight correction values, confidence and measurement count, or null. */
    external fun nativeFinalizeAcousticCalibration(
        targetBandsDb: FloatArray, routeIdentity: Long,
    ): FloatArray?

    external fun nativeResetStats(handle: Long)

}
