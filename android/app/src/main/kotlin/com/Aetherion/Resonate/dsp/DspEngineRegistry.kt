package com.aetherion.resonate.dsp

import android.util.Log
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.pow

/**
 * Live native engine handles for dual-player (A/B) sinks.
 *
 * Sticky DSP settings: when player B is created mid-session, [register] reapplies
 * the last UI settings so both engines stay in sync during crossfade. Registration,
 * unregistration, and updates share the object monitor: otherwise an update can race
 * between sticky-state capture and handle publication and leave the new engine stale.
 */
object DspEngineRegistry {
    private const val TAG = "DspEngineRegistry"

    private data class RegisteredEngine(val handle: Long, val deckId: String)
    private data class EqOverlay(val centersHz: DoubleArray, val gainsDb: DoubleArray)
    private data class DeckFilter(val type: Int, val cutoffHz: Double)
    private data class DeckAnalysisHint(
        val songId: String,
        val samplePeakDb: Float,
        val truePeakDb: Float,
        val rmsDb: Float,
        val crestDb: Float,
        val bassEnergyDb: Float,
        val maxSafeBassDb: Float,
    )
    private data class DeckAdaptiveEqPlan(
        val songId: String,
        val gainsDb: FloatArray,
        val confidence: Float,
        val status: Int,
        val routeIdentity: Long,
        val deviceKind: Int,
        val transitionMs: Float,
    )

    private val handles = ConcurrentHashMap<Int, RegisteredEngine>()
    private val temporaryEqOverlays = mutableMapOf<String, EqOverlay>()
    // Persistent DJ channel EQ is keyed to physical A/B decks and never shares
    // ownership with the short-lived transition overlay above.
    private val djEqOverlays = mutableMapOf<String, EqOverlay>()
    // One mutually-exclusive LP/HP filter per physical DJ deck; type 0 means bypass.
    private val djDeckFilters = mutableMapOf<String, DeckFilter>()
    // Analysis belongs to a physical deck + current media identity, never to
    // the global sticky profile shared by both crossfade engines.
    private val deckTracks = mutableMapOf<String, String>()
    private val deckAnalysisHints = mutableMapOf<String, DeckAnalysisHint>()
    // Adaptive EQ is a separate 31-band DSP layer, owned by physical deck+track.
    private val deckAdaptiveEqPlans = mutableMapOf<String, DeckAdaptiveEqPlan>()
    private var currentRouteIdentity: Long = 0L
    private var currentDeviceKind: Int = 0
    private var activeDeckId: String = "A"

    /** Small native seam so registry inheritance can be tested without loading JNI in JVM tests. */
    internal interface NativeDspApi {
        fun setEnabled(handle: Long, enabled: Boolean)
        fun getMeters(handle: Long): FloatArray? = null
        fun setProcessingEnabled(handle: Long, enabled: Boolean)
        fun setVolume(handle: Long, linearGain: Double)
        fun setEqBands(handle: Long, centersHz: DoubleArray?, gainsDb: DoubleArray, enabled: Boolean)
        fun setSpeakerMode(handle: Long, enabled: Boolean)
        fun setVirtualBass(handle: Long, amount: Double)
        fun setPreamp(handle: Long, linearGain: Double)
        fun setLimiterCeiling(handle: Long, highDb: Float, lowDb: Float)
        fun setCrossoverHz(handle: Long, freqHz: Float)
        fun setParametricEqBands(handle: Long, frequenciesHz: FloatArray, gainsDb: FloatArray, qs: FloatArray, types: IntArray, enabled: Boolean) {
            setEqBands(handle, frequenciesHz.map { it.toDouble() }.toDoubleArray(), gainsDb.map { it.toDouble() }.toDoubleArray(), enabled)
        }
        fun setDvc(handle: Long, enabled: Boolean, gainDb: Float, smoothing: Boolean, smoothingMs: Float) {}
        fun setLimiterConfig(handle: Long, enabled: Boolean, mode: Int, thresholdDb: Float, releaseMs: Float, attackMs: Float, lookaheadMs: Float, kneeDb: Float) {}
        fun setDither(handle: Long, enabled: Boolean, mode: Int) {}
        fun setAnalysisHint(
            handle: Long, enabled: Boolean, samplePeakDb: Float, truePeakDb: Float,
            rmsDb: Float, crestDb: Float, bassEnergyDb: Float, maxSafeBassDb: Float,
        ) {}
        fun setAutoDynamicsConfig(
            handle: Long, autoBassEnabled: Boolean, autoBassTargetDb: Float,
            autoBassMarginDb: Float, autoBassFreqHz: Float, autoGainEnabled: Boolean,
            autoGainTargetRmsDb: Float, autoGainBiasDb: Float, autoGainMaxBoostDb: Float,
            autoGainMaxCutDb: Float, autoGainWindowMs: Float,
        ) {}
        fun setIntelligenceConfig(
            handle: Long, bassWeight: Float, preampWeight: Float, gainWeight: Float,
            autoPreampEnabled: Boolean, autoPreampTargetDb: Float,
            autoVirtualBassEnabled: Boolean, autoVirtualBassTarget: Float,
            silenceHygieneEnabled: Boolean, silenceThresholdDb: Float, silenceHoldMs: Float,
        ) {}
        fun setAdaptiveEqGains(handle: Long, gainsDb: FloatArray, enabled: Boolean, transitionMs: Float): Boolean = true
        fun getAdaptiveEqHeadroomBudgetDb(handle: Long): Float = 0f
    }

    private val jniApi = object : NativeDspApi {
        override fun setEnabled(handle: Long, enabled: Boolean) = DspEngineJni.nativeSetEnabled(handle, enabled)
        override fun getMeters(handle: Long): FloatArray? = DspEngineJni.nativeGetMeters(handle)
        override fun setProcessingEnabled(handle: Long, enabled: Boolean) = DspEngineJni.nativeSetProcessingEnabled(handle, enabled)
        override fun setVolume(handle: Long, linearGain: Double) = DspEngineJni.nativeSetVolume(handle, linearGain)
        override fun setEqBands(handle: Long, centersHz: DoubleArray?, gainsDb: DoubleArray, enabled: Boolean) =
            DspEngineJni.nativeSetEqBands(handle, centersHz, gainsDb, enabled)
        override fun setSpeakerMode(handle: Long, enabled: Boolean) = DspEngineJni.nativeSetSpeakerMode(handle, enabled)
        override fun setVirtualBass(handle: Long, amount: Double) = DspEngineJni.nativeSetVirtualBass(handle, amount)
        override fun setPreamp(handle: Long, linearGain: Double) = DspEngineJni.nativeSetPreamp(handle, linearGain)
        override fun setLimiterCeiling(handle: Long, highDb: Float, lowDb: Float) =
            DspEngineJni.nativeSetLimiterCeiling(handle, highDb, lowDb)
        override fun setCrossoverHz(handle: Long, freqHz: Float) = DspEngineJni.nativeSetCrossoverHz(handle, freqHz)
        override fun setParametricEqBands(handle: Long, frequenciesHz: FloatArray, gainsDb: FloatArray, qs: FloatArray, types: IntArray, enabled: Boolean) =
            DspEngineJni.nativeSetParametricEqBands(handle, frequenciesHz, gainsDb, qs, types, enabled)
        override fun setDvc(handle: Long, enabled: Boolean, gainDb: Float, smoothing: Boolean, smoothingMs: Float) =
            DspEngineJni.nativeSetDvc(handle, enabled, gainDb, smoothing, smoothingMs)
        override fun setLimiterConfig(handle: Long, enabled: Boolean, mode: Int, thresholdDb: Float, releaseMs: Float, attackMs: Float, lookaheadMs: Float, kneeDb: Float) =
            DspEngineJni.nativeSetLimiterConfig(handle, enabled, mode, thresholdDb, releaseMs, attackMs, lookaheadMs, kneeDb)
        override fun setDither(handle: Long, enabled: Boolean, mode: Int) =
            DspEngineJni.nativeSetDither(handle, enabled, mode)
        override fun setAnalysisHint(
            handle: Long, enabled: Boolean, samplePeakDb: Float, truePeakDb: Float,
            rmsDb: Float, crestDb: Float, bassEnergyDb: Float, maxSafeBassDb: Float,
        ) = DspEngineJni.nativeSetAnalysisHint(
            handle, enabled, samplePeakDb, truePeakDb, rmsDb, crestDb, bassEnergyDb, maxSafeBassDb,
        )
        override fun setAutoDynamicsConfig(
            handle: Long, autoBassEnabled: Boolean, autoBassTargetDb: Float,
            autoBassMarginDb: Float, autoBassFreqHz: Float, autoGainEnabled: Boolean,
            autoGainTargetRmsDb: Float, autoGainBiasDb: Float, autoGainMaxBoostDb: Float,
            autoGainMaxCutDb: Float, autoGainWindowMs: Float,
        ) = DspEngineJni.nativeSetAutoDynamicsConfig(
            handle, autoBassEnabled, autoBassTargetDb, autoBassMarginDb, autoBassFreqHz,
            autoGainEnabled, autoGainTargetRmsDb, autoGainBiasDb, autoGainMaxBoostDb,
            autoGainMaxCutDb, autoGainWindowMs,
        )
        override fun setIntelligenceConfig(
            handle: Long, bassWeight: Float, preampWeight: Float, gainWeight: Float,
            autoPreampEnabled: Boolean, autoPreampTargetDb: Float,
            autoVirtualBassEnabled: Boolean, autoVirtualBassTarget: Float,
            silenceHygieneEnabled: Boolean, silenceThresholdDb: Float, silenceHoldMs: Float,
        ) = DspEngineJni.nativeSetIntelligenceConfig(
            handle, bassWeight, preampWeight, gainWeight,
            autoPreampEnabled, autoPreampTargetDb,
            autoVirtualBassEnabled, autoVirtualBassTarget,
            silenceHygieneEnabled, silenceThresholdDb, silenceHoldMs,
        )
        override fun setAdaptiveEqGains(handle: Long, gainsDb: FloatArray, enabled: Boolean, transitionMs: Float): Boolean =
            DspEngineJni.nativeSetAdaptiveEqGains(handle, gainsDb, enabled, transitionMs)
        override fun getAdaptiveEqHeadroomBudgetDb(handle: Long): Float =
            DspEngineJni.nativeGetAdaptiveEqHeadroomBudgetDb(handle)
    }

    @Volatile
    internal var nativeApi: NativeDspApi = jniApi

    /**
     * One immutable generation of DSP settings. Publishing the whole state through
     * one volatile reference prevents a newly-created A/B engine from observing a
     * mixed generation (for example, new EQ with old preamp) during rapid UI changes.
     */
    private data class StickyState(
        val linearGain: Double = 1.0,
        val eqEnabled: Boolean = true,
        val dspEnabled: Boolean = true,
        val centersHz: DoubleArray? = null,
        val gainsDb: DoubleArray? = null,
        val eqQ: FloatArray? = null,
        val eqTypes: IntArray? = null,
        val speakerMode: Boolean = false,
        val virtualBass: Double = 0.55,
        val preamp: Double = 1.0,
        val limiterHigh: Float = -0.5f,
        val limiterLow: Float = -0.2f,
        val crossoverHz: Float = 120f,
        val dvcEnabled: Boolean = true,
        val dvcDb: Float = 0f,
        val dvcSmoothing: Boolean = true,
        val dvcSmoothingMs: Float = 15f,
        val limiterEnabled: Boolean = true,
        val limiterMode: Int = 0,
        val limiterThresholdDb: Float = -1f,
        val limiterReleaseMs: Float = 50f,
        val limiterAttackMs: Float = 0.1f,
        val limiterLookaheadMs: Float = 2f,
        val limiterKneeDb: Float = 0f,
        val ditherEnabled: Boolean = false,
        val ditherMode: Int = 1,
        val headroomBassWeight: Float = 0.50f,
        val headroomPreampWeight: Float = 0.20f,
        val headroomGainWeight: Float = 0.30f,
        val autoPreampEnabled: Boolean = false,
        val autoPreampTargetDb: Float = 0f,
        val autoVirtualBassEnabled: Boolean = false,
        val autoVirtualBassTarget: Float = 0.55f,
        val silenceHygieneEnabled: Boolean = false,
        val silenceThresholdDb: Float = -70f,
        val silenceHoldMs: Float = 500f,
        val autoBassEnabled: Boolean = false,
        val autoBassTargetDb: Float = 4f,
        val autoBassMarginDb: Float = 1f,
        val autoBassFreqHz: Float = 80f,
        val autoGainEnabled: Boolean = false,
        val autoGainTargetRmsDb: Float = -18f,
        val autoGainBiasDb: Float = 0f,
        val autoGainMaxBoostDb: Float = 6f,
        val autoGainMaxCutDb: Float = 12f,
        val autoGainWindowMs: Float = 400f,
    )

    @Volatile
    private var stickyState = StickyState()

    @JvmStatic
    @Synchronized
    fun register(processorId: Int, handle: Long, deckId: String = "A"): Boolean {
        if (handle == 0L || deckId !in setOf("A", "B", "legacy", "preview_out", "preview_in")) return false

        // Configure the new engine before publishing it to the live registry.
        // If JNI configuration fails, the caller still owns the handle and can
        // destroy it safely; the registry never exposes a partially configured
        // engine to A/B-wide setting updates.
        if (!applyStickyToHandle(handle, deckId)) {
            Log.w(TAG, "reject id=$processorId handle=$handle: sticky configuration failed")
            return false
        }

        handles[processorId] = RegisteredEngine(handle, deckId)
        Log.i(TAG, "register id=$processorId handle=$handle active=${handles.size}")
        return true
    }

    @Synchronized
    internal fun resetForTests() {
        handles.clear()
        stickyState = StickyState()
        temporaryEqOverlays.clear()
        djEqOverlays.clear()
        djDeckFilters.clear()
        deckTracks.clear()
        deckAnalysisHints.clear()
        deckAdaptiveEqPlans.clear()
        currentRouteIdentity = 0L
        currentDeviceKind = 0
        activeDeckId = "A"
        nativeApi = jniApi
    }

    @JvmStatic
    @Synchronized
    fun unregister(processorId: Int) {
        val engine = handles.remove(processorId)
        Log.i(TAG, "unregister id=$processorId handle=${engine?.handle} active=${handles.size}")
    }

    @JvmStatic
    @Synchronized
    fun activeCount(): Int = handles.size

    /**
     * Bind a physical Media3 deck to its current media identity. Reusing a deck
     * for another track invalidates its old hint before any new PCM is processed.
     * A null/blank song id clears both identity and hint.
     */
    @JvmStatic
    @Synchronized
    fun setDeckTrack(deckId: String, songId: String?): Boolean {
        if (deckId !in setOf("A", "B")) return false
        val normalized = songId?.trim()?.takeIf { it.isNotEmpty() }
        if (deckTracks[deckId] == normalized) return true
        val siblingDeckId = if (deckId == "A") "B" else "A"
        // Repeat One can prepare the same media item on the opposite physical
        // deck. Carry its hint only when the exact stable song ID matches.
        val inheritedHint = normalized?.let { songId ->
            deckAnalysisHints[siblingDeckId]?.takeIf { it.songId == songId }
        }
        val inheritedPlan = normalized?.let { songId ->
            deckAdaptiveEqPlans[siblingDeckId]?.takeIf {
                it.songId == songId && it.routeIdentity == currentRouteIdentity &&
                    it.deviceKind == currentDeviceKind
            }
        }
        if (normalized == null) deckTracks.remove(deckId) else deckTracks[deckId] = normalized
        deckAnalysisHints.remove(deckId)
        deckAdaptiveEqPlans.remove(deckId)
        handles.values.filter { it.deckId == deckId }.forEach { engine ->
            runCatching {
                clearAnalysisHint(engine.handle)
                clearAdaptiveEqPlan(engine.handle)
            }.onFailure { Log.w(TAG, "clear deck track context failed deck=$deckId handle=${engine.handle}", it) }
        }
        if (inheritedHint != null) applyAnalysisHintToDeck(deckId, inheritedHint)
        if (inheritedPlan != null) applyAdaptiveEqPlanToDeck(deckId, inheritedPlan)
        return true
    }

    /** Apply measured PCM metrics only when they still belong to this deck's current song. */
    @JvmStatic
    @Synchronized
    fun applyDeckAnalysisHint(
        deckId: String, songId: String, samplePeakDb: Float, truePeakDb: Float,
        rmsDb: Float, crestDb: Float, bassEnergyDb: Float, maxSafeBassDb: Float = 24f,
    ): Boolean = applyDeckAnalysisHintWithReason(
        deckId, songId, samplePeakDb, truePeakDb, rmsDb, crestDb, bassEnergyDb, maxSafeBassDb,
    ).first

    /** Same guarded write with a stable reason for diagnostics and support reports. */
    @JvmStatic
    @Synchronized
    fun applyDeckAnalysisHintWithReason(
        deckId: String, songId: String, samplePeakDb: Float, truePeakDb: Float,
        rmsDb: Float, crestDb: Float, bassEnergyDb: Float, maxSafeBassDb: Float = 24f,
    ): Pair<Boolean, String> {
        if (deckId !in setOf("A", "B")) return false to "invalid_deck"
        if (songId.isBlank()) return false to "blank_song_id"
        val registeredSongId = deckTracks[deckId]
        if (registeredSongId != songId) {
            return false to if (registeredSongId == null) "deck_track_unbound" else "deck_song_mismatch"
        }
        val metrics = floatArrayOf(samplePeakDb, truePeakDb, rmsDb, crestDb, bassEnergyDb, maxSafeBassDb)
        if (metrics.any { !it.isFinite() } ||
            samplePeakDb !in -160f..6f || truePeakDb !in -160f..6f ||
            rmsDb !in -160f..0.1f || crestDb !in 0f..30f ||
            bassEnergyDb !in -160f..0.1f ||
            (maxSafeBassDb != 24f && maxSafeBassDb !in 0f..18f)
        ) return false to "invalid_metrics"
        val hint = DeckAnalysisHint(songId, samplePeakDb, truePeakDb, rmsDb, crestDb, bassEnergyDb, maxSafeBassDb)
        if (!applyAnalysisHintToDeck(deckId, hint)) return false to "native_apply_failed"
        // If both physical decks currently hold the exact same track (Repeat
        // One), keep their independent engines on the same measured profile.
        val siblingDeckId = if (deckId == "A") "B" else "A"
        if (deckTracks[siblingDeckId] == songId) {
            applyAnalysisHintToDeck(siblingDeckId, hint)
        }
        val engineCount = handles.values.count { it.deckId == deckId }
        return true to if (engineCount == 0) "cached_for_future_engine" else "applied"
    }

    private fun applyAnalysisHintToDeck(deckId: String, hint: DeckAnalysisHint): Boolean {
        val engines = handles.values.filter { it.deckId == deckId }
        return try {
            engines.forEach { engine -> applyAnalysisHint(engine.handle, hint) }
            deckAnalysisHints[deckId] = hint
            true
        } catch (t: Throwable) {
            Log.w(TAG, "apply deck analysis hint failed deck=$deckId song=${hint.songId}", t)
            engines.forEach { engine -> runCatching { clearAnalysisHint(engine.handle) } }
            deckAnalysisHints.remove(deckId)
            false
        }
    }

    private fun applyAnalysisHint(handle: Long, hint: DeckAnalysisHint) {
        nativeApi.setAnalysisHint(
            handle, true, hint.samplePeakDb, hint.truePeakDb, hint.rmsDb,
            hint.crestDb, hint.bassEnergyDb, hint.maxSafeBassDb,
        )
    }

    private fun clearAnalysisHint(handle: Long) {
        // Finite digital-silence sentinels clear bass/level context. JNI applies
        // crest=0 explicitly to restore the engine's base limiter personality.
        nativeApi.setAnalysisHint(handle, false, -160f, -160f, -160f, 0f, -160f, 24f)
    }

    private fun clearAdaptiveEqPlan(handle: Long) {
        nativeApi.setAdaptiveEqGains(handle, FloatArray(31), false, 25f)
    }

    private fun applyAdaptiveEqPlan(handle: Long, plan: DeckAdaptiveEqPlan) {
        check(nativeApi.setAdaptiveEqGains(handle, plan.gainsDb, true, plan.transitionMs)) {
            "native adaptive EQ rejected the plan"
        }
    }

    private fun applyAdaptiveEqPlanToDeck(deckId: String, plan: DeckAdaptiveEqPlan): Boolean {
        if (plan.routeIdentity != currentRouteIdentity ||
            plan.deviceKind != currentDeviceKind || deckTracks[deckId] != plan.songId)
            return false
        val engines = handles.values.filter { it.deckId == deckId }
        val previous = deckAdaptiveEqPlans[deckId]
        try {
            engines.forEach { applyAdaptiveEqPlan(it.handle, plan) }
            deckAdaptiveEqPlans[deckId] = plan.copy(gainsDb = plan.gainsDb.copyOf())
            return true
        } catch (error: Throwable) {
            Log.w(TAG, "adaptive EQ apply failed deck=$deckId song=${plan.songId}", error)
            engines.forEach { engine ->
                runCatching {
                    if (previous != null && previous.routeIdentity == currentRouteIdentity &&
                        previous.songId == deckTracks[deckId]) applyAdaptiveEqPlan(engine.handle, previous)
                    else clearAdaptiveEqPlan(engine.handle)
                }
            }
            if (previous == null) deckAdaptiveEqPlans.remove(deckId)
            return false
        }
    }

    /** Current physical route + effective device category. Either change invalidates plans. */
    @JvmStatic
    @Synchronized
    fun setOutputDeviceContext(routeIdentity: Long, deviceKind: Int): Boolean {
        if (routeIdentity < 0L || deviceKind !in 0..10) return false
        if (routeIdentity == currentRouteIdentity && deviceKind == currentDeviceKind) return true
        currentRouteIdentity = routeIdentity
        currentDeviceKind = deviceKind
        clearAdaptiveEqPlansAll()
        return true
    }

    /** Calibration capture/finalization must remain bound to the live output route. */
    @JvmStatic
    @Synchronized
    fun isCurrentOutputRoute(routeIdentity: Long): Boolean =
        routeIdentity > 0L && routeIdentity == currentRouteIdentity

    /** Only speaker-like acoustic outputs are valid targets for microphone calibration. */
    @JvmStatic
    @Synchronized
    fun isCurrentSpeakerRoute(routeIdentity: Long): Boolean =
        routeIdentity > 0L && routeIdentity == currentRouteIdentity &&
            currentDeviceKind in setOf(1, 2, 3, 9, 10)

    /** Experimental override may bypass planner abstention, never identity or numeric bounds. */
    @JvmStatic
    @Synchronized
    fun applyDeckAdaptiveEqPlanWithReason(
        deckId: String, songId: String, gainsDb: FloatArray, confidence: Float,
        status: Int, routeIdentity: Long, deviceKind: Int, transitionMs: Float = 25f,
        allowExperimentalStatus: Boolean = false,
    ): Pair<Boolean, String> {
        if (deckId !in setOf("A", "B")) return false to "invalid_deck"
        if (songId.isBlank()) return false to "blank_song_id"
        if (deckTracks[deckId] != songId) {
            return false to if (deckTracks[deckId] == null) "deck_track_unbound" else "deck_song_mismatch"
        }
        if (currentRouteIdentity == 0L || routeIdentity != currentRouteIdentity)
            return false to "output_route_mismatch"
        if (deviceKind !in 0..10 || deviceKind != currentDeviceKind)
            return false to "output_device_mismatch"
        if (gainsDb.size != 31 || gainsDb.any { !it.isFinite() || it !in -12f..12f })
            return false to "invalid_gains"
        if (!confidence.isFinite() || confidence !in 0f..1f ||
            (!allowExperimentalStatus && (status < 0 || (status and 1) != 0)) || !transitionMs.isFinite() || transitionMs !in 0f..500f)
            return false to "invalid_or_insufficient_plan"
        val plan = DeckAdaptiveEqPlan(
            songId, gainsDb.copyOf(), confidence, status, routeIdentity, deviceKind, transitionMs,
        )
        if (!applyAdaptiveEqPlanToDeck(deckId, plan)) return false to "native_apply_failed"
        val sibling = if (deckId == "A") "B" else "A"
        if (deckTracks[sibling] == songId) applyAdaptiveEqPlanToDeck(sibling, plan)
        val count = handles.values.count { it.deckId == deckId }
        return true to if (count == 0) "cached_for_future_engine" else "applied"
    }

    /** Clear the adaptive layer without touching the manual 31-band EQ or DJ filter. */
    @JvmStatic
    @Synchronized
    fun clearAdaptiveEqPlansAll() {
        deckAdaptiveEqPlans.clear()
        handles.values.forEach { engine ->
            runCatching { clearAdaptiveEqPlan(engine.handle) }
                .onFailure { Log.w(TAG, "clear adaptive EQ failed handle=${engine.handle}", it) }
        }
    }


    /** True when this physical deck currently owns the canonical MediaSession role. */
    @JvmStatic
    @Synchronized
    fun isActiveDeck(deckId: String): Boolean = deckId == activeDeckId

    @JvmStatic
    @Synchronized
    fun snapshotHandles(): List<Long> = handles.values.map { it.handle }.filter { it != 0L }

    /** Phone-speaker delivery: HPF + virtual bass + tighter limiter. */
    @JvmStatic
    @Synchronized
    fun applySpeakerModeAll(enabled: Boolean) {
        stickyState = stickyState.copy(speakerMode = enabled)
        val list = snapshotHandles()
        for (h in list) {
            try {
                nativeApi.setSpeakerMode(h, enabled)
                nativeApi.setVirtualBass(h, stickyState.virtualBass)
            } catch (t: Throwable) {
                Log.w(TAG, "setSpeakerMode failed handle=$h", t)
            }
        }
        Log.i(TAG, "applySpeakerModeAll enabled=$enabled targets=${list.size}")
    }

    @JvmStatic
    @Synchronized
    fun applyVirtualBassAll(amount: Double) {
        stickyState = stickyState.copy(virtualBass = amount.coerceIn(0.0, 1.0))
        if (!stickyState.speakerMode) return
        val list = snapshotHandles()
        for (h in list) {
            try {
                nativeApi.setVirtualBass(h, stickyState.virtualBass)
            } catch (t: Throwable) {
                Log.w(TAG, "setVirtualBass failed handle=$h", t)
            }
        }
    }

    /** Aggregate Phase-2 latency across all live engines. */
    @JvmStatic
    @Synchronized
    fun latencySnapshot(): Map<String, Any> {
        var calls = 0.0
        var avgUs = 0.0
        var maxUs = 0.0
        var overruns = 0.0
        var lastFrames = 0.0
        var sampleRate = 0.0
        var n = 0
        for (h in snapshotHandles()) {
            try {
                val s = DspEngineJni.nativeGetStats(h) ?: continue
                if (s.size < 6) continue
                calls += s[0]
                avgUs += s[1]
                if (s[2] > maxUs) maxUs = s[2]
                overruns += s[3]
                lastFrames = s[4]
                sampleRate = s[5]
                n++
            } catch (_: Throwable) {
            }
        }
        if (n > 0) avgUs /= n.toDouble()
        return mapOf(
            "processCalls" to calls,
            "avgUs" to avgUs,
            "maxUs" to maxUs,
            "overruns" to overruns,
            "lastFrames" to lastFrames,
            "sampleRate" to sampleRate,
            "engines" to n,
        )
    }

    @JvmStatic
    @Synchronized
    fun statusMap(): Map<String, Any> {
        val base = mutableMapOf<String, Any>(
            "activeEngines" to activeCount(),
            "gateTripped" to DspSessionGate.isTripped(),
            "nativeAllowed" to DspSessionGate.isNativeAllowed(),
            "nativeCreateFailures" to DspSessionGate.createFailureCount(),
            "linearGain" to stickyState.linearGain,
            "eqEnabled" to stickyState.eqEnabled,
            "dspEnabled" to stickyState.dspEnabled,
            "eqBands" to (stickyState.gainsDb?.size ?: 0),
            "speakerMode" to stickyState.speakerMode,
            "virtualBass" to stickyState.virtualBass,
            // These are the registry's last-requested values and the defaults
            // inherited by new engines, not a hardware measurement.
            "preampLinearGain" to stickyState.preamp,
            "limiterHighDb" to stickyState.limiterHigh,
            "limiterLowDb" to stickyState.limiterLow,
            "crossoverHz" to stickyState.crossoverHz,
            "dvcEnabled" to stickyState.dvcEnabled,
            "dvcDb" to stickyState.dvcDb,
            "limiterEnabled" to stickyState.limiterEnabled,
            "limiterMode" to stickyState.limiterMode,
            "limiterThresholdDb" to stickyState.limiterThresholdDb,
            "limiterReleaseMs" to stickyState.limiterReleaseMs,
            "limiterAttackMs" to stickyState.limiterAttackMs,
            "limiterLookaheadMs" to stickyState.limiterLookaheadMs,
            "limiterKneeDb" to stickyState.limiterKneeDb,
            "ditherEnabled" to stickyState.ditherEnabled,
            "ditherMode" to stickyState.ditherMode,
            "headroomBassWeight" to stickyState.headroomBassWeight,
            "headroomPreampWeight" to stickyState.headroomPreampWeight,
            "headroomGainWeight" to stickyState.headroomGainWeight,
            "autoPreampEnabled" to stickyState.autoPreampEnabled,
            "autoPreampTargetDb" to stickyState.autoPreampTargetDb,
            "autoVirtualBassEnabled" to stickyState.autoVirtualBassEnabled,
            "autoVirtualBassTarget" to stickyState.autoVirtualBassTarget,
            "silenceHygieneEnabled" to stickyState.silenceHygieneEnabled,
            "silenceThresholdDb" to stickyState.silenceThresholdDb,
            "silenceHoldMs" to stickyState.silenceHoldMs,
            "autoBassEnabled" to stickyState.autoBassEnabled,
            "autoBassTargetDb" to stickyState.autoBassTargetDb,
            "autoBassMarginDb" to stickyState.autoBassMarginDb,
            "autoBassFreqHz" to stickyState.autoBassFreqHz,
            "autoGainEnabled" to stickyState.autoGainEnabled,
            "autoGainTargetRmsDb" to stickyState.autoGainTargetRmsDb,
            "autoGainBiasDb" to stickyState.autoGainBiasDb,
            "autoGainMaxBoostDb" to stickyState.autoGainMaxBoostDb,
            "autoGainMaxCutDb" to stickyState.autoGainMaxCutDb,
            "autoGainWindowMs" to stickyState.autoGainWindowMs,
        )
        val metersByDeck = handles.values
            .groupBy { it.deckId }
            .mapNotNull { (deckId, engines) ->
                val snapshot = engines.firstNotNullOfOrNull { engine ->
                    runCatching { nativeApi.getMeters(engine.handle) }.getOrNull()
                }?.takeIf { it.size >= 20 } ?: return@mapNotNull null
                deckId to mapOf(
                    "inputPeakDb" to snapshot[0],
                    "inputTruePeakDb" to snapshot[1],
                    "postEqPeakDb" to snapshot[2],
                    "bassBandPeakDb" to snapshot[3],
                    "headroomDb" to snapshot[4],
                    "shortTermRmsDb" to snapshot[5],
                    "limiterGrDb" to snapshot[6],
                    "limiterGrPeakDb" to snapshot[7],
                    "autoBassAppliedDb" to snapshot[8],
                    "autoGainAppliedDb" to snapshot[9],
                    "autoPreampAppliedDb" to snapshot[10],
                    "autoVirtualBassApplied" to snapshot[11],
                    "autoGainPreDvcPeakDb" to snapshot[12],
                    "autoGainTargetRmsDb" to snapshot[13],
                    "autoGainRmsErrorDb" to snapshot[14],
                    "autoGainConstrainedTargetDb" to snapshot[15],
                    "autoGainPeakGainCapDb" to snapshot[16],
                    "autoGainAppliedTelemetryDb" to snapshot[17],
                    "autoGainPeakLimited" to (snapshot[18] >= 0.5f),
                    "autoGainSilenceGateActive" to (snapshot[19] >= 0.5f),
                    "analysisHintActive" to deckAnalysisHints.containsKey(deckId),
                    "adaptiveEqPlanActive" to (deckAdaptiveEqPlans[deckId]?.let {
                        it.songId == deckTracks[deckId] && it.routeIdentity == currentRouteIdentity &&
                            it.deviceKind == currentDeviceKind
                    } ?: false),
                    "adaptiveEqPlanConfidence" to (deckAdaptiveEqPlans[deckId]?.confidence ?: 0f),
                    "adaptiveEqPlanStatus" to (deckAdaptiveEqPlans[deckId]?.status ?: 0),
                    "adaptiveEqPlanDeviceKind" to (deckAdaptiveEqPlans[deckId]?.deviceKind ?: 0),
                    "outputDeviceKind" to currentDeviceKind,
                    "adaptiveEqHeadroomBudgetDb" to (engines.firstNotNullOfOrNull { engine ->
                        runCatching { nativeApi.getAdaptiveEqHeadroomBudgetDb(engine.handle) }.getOrNull()
                    }?.takeIf { it.isFinite() }?.coerceIn(0f, 24f) ?: 0f),
                    "songId" to (deckTracks[deckId] ?: ""),
                )
            }.toMap()
        base["liveMetersByDeck"] = metersByDeck
        base["activeDeckId"] = activeDeckId
        base["dspVersion"] = "0.6.1"
        base.putAll(latencySnapshot())
        return base
    }


    /** Master native DSP enable; independent from EQ-band enable and DVC gain. */
    @JvmStatic
    @Synchronized
    fun applyEnabledAll(enabled: Boolean) {
        // Compatibility entry point only: Resonate's processing chain is
        // intentionally always on. No caller can bypass EQ/DSP at runtime.
        stickyState = stickyState.copy(dspEnabled = true, eqEnabled = true)
        val state = stickyState
        val engines = handles.values.toList()
        for (engine in engines) {
            try {
                nativeApi.setProcessingEnabled(engine.handle, true)
                val gains = state.gainsDb
                if (gains != null && gains.isNotEmpty() || temporaryEqOverlays.containsKey(engine.deckId)) {
                    applyEqForEngine(engine.handle, engine.deckId, state)
                } else {
                    nativeApi.setEnabled(engine.handle, true)
                }
            } catch (t: Throwable) {
                Log.w(TAG, "applyEnabledAll failed handle=${engine.handle}", t)
            }
        }
        Log.i(TAG, "applyEnabledAll forced-on (requested=$enabled) targets=${engines.size}")
    }

    /** True preamp (v0.4) — separate from DVC/volume. */
    @JvmStatic
    @Synchronized
    fun applyPreampAll(linearGain: Double) {
        val g = linearGain.coerceIn(0.0, 4.0)
        stickyState = stickyState.copy(preamp = g)
        val state = stickyState
        val engines = handles.values.toList()
        for (engine in engines) {
            try {
                nativeApi.setPreamp(
                    engine.handle,
                    effectivePreampForEngine(state, engine.deckId),
                )
            } catch (t: Throwable) {
                Log.w(TAG, "setPreamp failed handle=${engine.handle}", t)
            }
        }
        Log.i(TAG, "applyPreampAll gain=$g targets=${engines.size}")
    }

    @JvmStatic
    @Synchronized
    fun applyLimiterCeilingAll(highDb: Float, lowDb: Float) {
        stickyState = stickyState.copy(limiterHigh = highDb.coerceIn(-12f, -0.05f), limiterLow = lowDb.coerceIn(-12f, -0.05f))
        val list = snapshotHandles()
        for (h in list) {
            try {
                nativeApi.setLimiterCeiling(h, stickyState.limiterHigh, stickyState.limiterLow)
            } catch (t: Throwable) {
                Log.w(TAG, "setLimiter failed handle=$h", t)
            }
        }
    }

    @JvmStatic
    @Synchronized
    fun applyCrossoverHzAll(hz: Float) {
        stickyState = stickyState.copy(crossoverHz = hz.coerceIn(80f, 200f))
        val list = snapshotHandles()
        for (h in list) {
            try {
                nativeApi.setCrossoverHz(h, stickyState.crossoverHz)
            } catch (t: Throwable) {
                Log.w(TAG, "setCrossover failed handle=$h", t)
            }
        }
    }

    /** Preamp / DVC — linear gain (1.0 = unity). Call off the audio thread. */
    @JvmStatic
    @Synchronized
    fun applyVolumeAll(linearGain: Double) {
        val g = linearGain.coerceIn(0.0, 4.0)
        stickyState = stickyState.copy(linearGain = g, dvcDb = (20.0 * kotlin.math.log10(g.coerceAtLeast(1.0e-6))).toFloat())
        val state = stickyState
        val engines = handles.values.toList()
        for (engine in engines) {
            try {
                if (state.dvcEnabled) {
                    nativeApi.setVolume(engine.handle, g)
                } else {
                    nativeApi.setPreamp(
                        engine.handle,
                        effectivePreampForEngine(state, engine.deckId),
                    )
                }
            } catch (t: Throwable) {
                Log.w(TAG, "setVolume failed handle=${engine.handle}", t)
            }
        }
        Log.i(TAG, "applyVolumeAll gain=$g targets=${engines.size}")
    }

    @JvmStatic
    @Synchronized
    fun applyDvcAll(enabled: Boolean, gainDb: Float, smoothing: Boolean, smoothingMs: Float) {
        stickyState = stickyState.copy(
            dvcEnabled = enabled,
            dvcDb = gainDb.coerceIn(-120f, 24f),
            dvcSmoothing = smoothing,
            dvcSmoothingMs = smoothingMs.coerceIn(0f, 200f),
            linearGain = Math.pow(10.0, gainDb.coerceIn(-120f, 24f).toDouble() / 20.0),
        )
        val state = stickyState
        handles.values.forEach { engine ->
            runCatching {
                nativeApi.setDvc(engine.handle, state.dvcEnabled, state.dvcDb, state.dvcSmoothing, state.dvcSmoothingMs)
                nativeApi.setPreamp(engine.handle, effectivePreampForEngine(state, engine.deckId))
            }.onFailure { Log.w(TAG, "setDvc failed handle=${engine.handle}", it) }
        }
    }

    @JvmStatic
    @Synchronized
    fun applyLimiterConfigAll(
        enabled: Boolean, mode: Int, thresholdDb: Float, releaseMs: Float,
        attackMs: Float, lookaheadMs: Float, kneeDb: Float,
    ) {
        stickyState = stickyState.copy(
            limiterEnabled = enabled,
            limiterMode = mode.coerceIn(0, 3),
            limiterThresholdDb = thresholdDb.coerceIn(-24f, 0f),
            limiterReleaseMs = releaseMs.coerceIn(1f, 2000f),
            limiterAttackMs = attackMs.coerceIn(0.01f, 100f),
            limiterLookaheadMs = lookaheadMs.coerceIn(0f, 40f),
            limiterKneeDb = kneeDb.coerceIn(0f, 12f),
        )
        val state = stickyState
        handles.values.forEach { engine ->
            runCatching {
                nativeApi.setLimiterConfig(
                    engine.handle, state.limiterEnabled, state.limiterMode,
                    state.limiterThresholdDb, state.limiterReleaseMs,
                    state.limiterAttackMs, state.limiterLookaheadMs, state.limiterKneeDb,
                )
            }.onFailure { Log.w(TAG, "setLimiterConfig failed handle=${engine.handle}", it) }
        }
    }

    @JvmStatic
    @Synchronized
    fun applyDitherAll(enabled: Boolean, mode: Int) {
        stickyState = stickyState.copy(ditherEnabled = enabled, ditherMode = mode.coerceIn(0, 2))
        val state = stickyState
        handles.values.forEach { engine ->
            runCatching { nativeApi.setDither(engine.handle, state.ditherEnabled, state.ditherMode) }
                .onFailure { Log.w(TAG, "setDither failed handle=${engine.handle}", it) }
        }
    }

    @JvmStatic
    @Synchronized
    fun applyIntelligenceConfigAll(
        bassWeight: Float, preampWeight: Float, gainWeight: Float,
        autoPreampEnabled: Boolean, autoPreampTargetDb: Float,
        autoVirtualBassEnabled: Boolean, autoVirtualBassTarget: Float,
        silenceHygieneEnabled: Boolean, silenceThresholdDb: Float, silenceHoldMs: Float,
    ) {
        val weights = floatArrayOf(bassWeight, preampWeight, gainWeight)
        if (weights.any { !it.isFinite() || it < 0f } || weights.sum() <= 0f ||
            !autoPreampTargetDb.isFinite() || !autoVirtualBassTarget.isFinite() ||
            !silenceThresholdDb.isFinite() || !silenceHoldMs.isFinite()
        ) return
        val total = weights.sum()
        stickyState = stickyState.copy(
            headroomBassWeight = weights[0] / total,
            headroomPreampWeight = weights[1] / total,
            headroomGainWeight = weights[2] / total,
            autoPreampEnabled = autoPreampEnabled,
            autoPreampTargetDb = autoPreampTargetDb.coerceIn(-12f, 12f),
            autoVirtualBassEnabled = autoVirtualBassEnabled,
            autoVirtualBassTarget = autoVirtualBassTarget.coerceIn(0f, 1f),
            silenceHygieneEnabled = silenceHygieneEnabled,
            silenceThresholdDb = silenceThresholdDb.coerceIn(-120f, -20f),
            silenceHoldMs = silenceHoldMs.coerceIn(50f, 5000f),
        )
        val state = stickyState
        handles.values.forEach { engine ->
            runCatching {
                nativeApi.setIntelligenceConfig(
                    engine.handle,
                    state.headroomBassWeight, state.headroomPreampWeight, state.headroomGainWeight,
                    state.autoPreampEnabled, state.autoPreampTargetDb,
                    state.autoVirtualBassEnabled, state.autoVirtualBassTarget,
                    state.silenceHygieneEnabled, state.silenceThresholdDb, state.silenceHoldMs,
                )
            }.onFailure { Log.w(TAG, "setIntelligenceConfig failed handle=" + engine.handle, it) }
        }
    }

    /** Configure the upstream v0.5 online auto-bass and auto-DVC processors. */
    @JvmStatic
    @Synchronized
    fun applyAutoDynamicsConfigAll(
        autoBassEnabled: Boolean, autoBassTargetDb: Float, autoBassMarginDb: Float,
        autoBassFreqHz: Float, autoGainEnabled: Boolean, autoGainTargetRmsDb: Float,
        autoGainBiasDb: Float, autoGainMaxBoostDb: Float, autoGainMaxCutDb: Float,
        autoGainWindowMs: Float,
    ): Boolean {
        val values = floatArrayOf(
            autoBassTargetDb, autoBassMarginDb, autoBassFreqHz, autoGainTargetRmsDb,
            autoGainBiasDb, autoGainMaxBoostDb, autoGainMaxCutDb, autoGainWindowMs,
        )
        if (values.any { !it.isFinite() } ||
            autoBassTargetDb !in 0f..12f || autoBassMarginDb !in 0f..12f ||
            autoBassFreqHz !in 40f..160f || autoGainTargetRmsDb !in -30f..-8f ||
            autoGainBiasDb !in -6f..6f || autoGainMaxBoostDb !in 0f..12f ||
            autoGainMaxCutDb !in 0f..24f || autoGainWindowMs !in 200f..3000f
        ) return false
        stickyState = stickyState.copy(
            autoBassEnabled = autoBassEnabled,
            autoBassTargetDb = autoBassTargetDb,
            autoBassMarginDb = autoBassMarginDb,
            autoBassFreqHz = autoBassFreqHz,
            autoGainEnabled = autoGainEnabled,
            autoGainTargetRmsDb = autoGainTargetRmsDb,
            autoGainBiasDb = autoGainBiasDb,
            autoGainMaxBoostDb = autoGainMaxBoostDb,
            autoGainMaxCutDb = autoGainMaxCutDb,
            autoGainWindowMs = autoGainWindowMs,
        )
        val state = stickyState
        handles.values.forEach { engine ->
            runCatching {
                nativeApi.setAutoDynamicsConfig(
                    engine.handle, state.autoBassEnabled, state.autoBassTargetDb,
                    state.autoBassMarginDb, state.autoBassFreqHz, state.autoGainEnabled,
                    state.autoGainTargetRmsDb, state.autoGainBiasDb, state.autoGainMaxBoostDb,
                    state.autoGainMaxCutDb, state.autoGainWindowMs,
                )
            }.onFailure { Log.w(TAG, "setAutoDynamicsConfig failed handle=" + engine.handle, it) }
        }
        return true
    }

    @JvmStatic
    @Synchronized
    fun applyParametricEqBandsAll(
        frequenciesHz: FloatArray, gainsDb: FloatArray, qs: FloatArray, types: IntArray,
    ): Boolean {
        val count = frequenciesHz.size
        if (count > 31 || gainsDb.size != count || qs.size != count || types.size != count ||
            frequenciesHz.any { !it.isFinite() || it !in 20f..20000f } ||
            gainsDb.any { !it.isFinite() || it !in -24f..24f } ||
            qs.any { !it.isFinite() || it !in 0.1f..18f } ||
            types.any { it !in 0..4 }
        ) return false
        stickyState = stickyState.copy(
            eqEnabled = true,
            dspEnabled = true,
            centersHz = frequenciesHz.map { it.toDouble() }.toDoubleArray(),
            gainsDb = gainsDb.map { it.toDouble() }.toDoubleArray(),
            eqQ = qs.copyOf(),
            eqTypes = types.copyOf(),
        )
        val state = stickyState
        handles.values.forEach { engine ->
            runCatching { applyEqForEngine(engine.handle, engine.deckId, state) }
                .onFailure { Log.w(TAG, "setParametricEqBands failed handle=${engine.handle}", it) }
        }
        return true
    }

    /** Studio curve → all live engines. */
    @JvmStatic
    @Synchronized
    fun applyEqBandsAll(centersHz: DoubleArray?, gainsDb: DoubleArray, enabled: Boolean) {
        // `enabled` is the persisted EQ preference, not the effective gate.
        // Master DSP can be off while EQ remains selected for the next enable.
        stickyState = stickyState.copy(
            eqEnabled = true,
            dspEnabled = true,
            centersHz = centersHz?.copyOf(),
            gainsDb = gainsDb.copyOf(),
            eqQ = defaultEqQ(gainsDb.size),
            eqTypes = IntArray(gainsDb.size) { 0 },
        )
        val state = stickyState
        val effectiveEqEnabled = true
        val engines = handles.values.toList()
        for (engine in engines) {
            try {
                applyEqForEngine(engine.handle, engine.deckId, state)
            } catch (t: Throwable) {
                Log.w(TAG, "setEqBands failed handle=${engine.handle}", t)
            }
        }
        Log.i(TAG, "applyEqBandsAll bands=${gainsDb.size} eqEnabled=$enabled effective=$effectiveEqEnabled targets=${engines.size}")
    }


    /**
     * The active/standby labels are logical roles. The service updates this
     * mapping when its two ExoPlayers exchange roles after a completed fade.
     */
    @JvmStatic
    @Synchronized
    fun setActiveDeck(deckId: String): Boolean {
        if (deckId !in setOf("A", "B")) return false
        activeDeckId = deckId
        return true
    }

    @JvmStatic
    @Synchronized
    fun setTemporaryEqOverlay(
        deckRole: String,
        centersHz: DoubleArray,
        gainsDb: DoubleArray,
    ): Boolean {
        if (deckRole !in setOf("active", "standby") ||
            centersHz.isEmpty() || centersHz.size != gainsDb.size ||
            centersHz.size > 31 ||
            centersHz.any { !it.isFinite() || it !in 20.0..20000.0 } ||
            gainsDb.any { !it.isFinite() || it !in -12.0..12.0 } ||
            centersHz.asList().zipWithNext().any { it.first >= it.second }
        ) return false

        val deckId = if (deckRole == "active") activeDeckId else if (activeDeckId == "A") "B" else "A"
        val previous = temporaryEqOverlays[deckId]
        temporaryEqOverlays[deckId] = EqOverlay(centersHz.copyOf(), gainsDb.copyOf())
        val state = stickyState
        val engines = handles.values.filter { it.deckId == deckId }
        for (engine in engines) {
            try {
                applyEqForEngine(engine.handle, deckId, state)
            } catch (t: Throwable) {
                Log.w(TAG, "setTemporaryEqOverlay failed deck=$deckRole handle=${engine.handle}", t)
                if (previous == null) temporaryEqOverlays.remove(deckId)
                else temporaryEqOverlays[deckId] = previous
                engines.forEach { registered ->
                    runCatching { applyEqForEngine(registered.handle, deckId, state) }
                }
                return false
            }
        }
        return true
    }

    @JvmStatic
    @Synchronized
    fun clearTemporaryEqOverlay(deckRole: String): Boolean {
        if (deckRole !in setOf("active", "standby")) return false
        val deckId = if (deckRole == "active") activeDeckId else if (activeDeckId == "A") "B" else "A"
        val previous = temporaryEqOverlays.remove(deckId)
        val state = stickyState
        val engines = handles.values.filter { it.deckId == deckId }
        for (engine in engines) {
            try {
                applyEqForEngine(engine.handle, deckId, state)
            } catch (t: Throwable) {
                Log.w(TAG, "clearTemporaryEqOverlay failed deck=$deckRole handle=${engine.handle}", t)
                if (previous != null) temporaryEqOverlays[deckId] = previous
                engines.forEach { registered ->
                    runCatching { applyEqForEngine(registered.handle, deckId, state) }
                }
                return false
            }
        }
        return true
    }

    /** Persistent three-band DJ channel EQ, isolated from transition overlays. */
    @JvmStatic
    @Synchronized
    fun setDjEqOverlay(
        deckId: String,
        centersHz: DoubleArray,
        gainsDb: DoubleArray,
    ): Boolean {
        if (deckId !in setOf("A", "B") ||
            centersHz.size != 3 || gainsDb.size != 3 ||
            centersHz.any { !it.isFinite() || it !in 20.0..20000.0 } ||
            gainsDb.any { !it.isFinite() || it !in -12.0..12.0 } ||
            centersHz.asList().zipWithNext().any { it.first >= it.second }
        ) return false
        val previous = djEqOverlays[deckId]
        djEqOverlays[deckId] = EqOverlay(centersHz.copyOf(), gainsDb.copyOf())
        val state = stickyState
        val engines = handles.values.filter { it.deckId == deckId }
        for (engine in engines) {
            try {
                applyEqForEngine(engine.handle, deckId, state)
            } catch (t: Throwable) {
                Log.w(TAG, "setDjEqOverlay failed deck=$deckId handle=${engine.handle}", t)
                if (previous == null) djEqOverlays.remove(deckId)
                else djEqOverlays[deckId] = previous
                engines.forEach { registered ->
                    runCatching { applyEqForEngine(registered.handle, deckId, state) }
                }
                return false
            }
        }
        return true
    }

    @JvmStatic
    @Synchronized
    fun clearDjEqOverlay(deckId: String): Boolean {
        if (deckId !in setOf("A", "B")) return false
        val previous = djEqOverlays.remove(deckId)
        val state = stickyState
        val engines = handles.values.filter { it.deckId == deckId }
        for (engine in engines) {
            try {
                applyEqForEngine(engine.handle, deckId, state)
            } catch (t: Throwable) {
                Log.w(TAG, "clearDjEqOverlay failed deck=$deckId handle=${engine.handle}", t)
                if (previous != null) djEqOverlays[deckId] = previous
                engines.forEach { registered ->
                    runCatching { applyEqForEngine(registered.handle, deckId, state) }
                }
                return false
            }
        }
        return true
    }

    /** Independent DJ filter: 0=bypass, 3=low-pass, 4=high-pass. */
    @JvmStatic
    @Synchronized
    fun setDjDeckFilter(deckId: String, type: Int, cutoffHz: Double): Boolean {
        if (deckId !in setOf("A", "B") || type !in setOf(0, 3, 4) ||
            !cutoffHz.isFinite() || cutoffHz !in 40.0..18000.0
        ) return false
        val previous = djDeckFilters[deckId]
        if (type == 0) djDeckFilters.remove(deckId)
        else djDeckFilters[deckId] = DeckFilter(type, cutoffHz)
        val state = stickyState
        val engines = handles.values.filter { it.deckId == deckId }
        for (engine in engines) {
            try {
                applyEqForEngine(engine.handle, deckId, state)
            } catch (t: Throwable) {
                Log.w(TAG, "setDjDeckFilter failed deck=$deckId handle=${engine.handle}", t)
                if (previous == null) djDeckFilters.remove(deckId) else djDeckFilters[deckId] = previous
                engines.forEach { registered -> runCatching { applyEqForEngine(registered.handle, deckId, state) } }
                return false
            }
        }
        return true
    }

    @JvmStatic
    @Synchronized
    fun clearDjDeckFilter(deckId: String): Boolean = setDjDeckFilter(deckId, 0, 1000.0)

    @JvmStatic
    @Synchronized
    fun clearAllTemporaryEqOverlays() {
        clearTemporaryEqOverlay("active")
        clearTemporaryEqOverlay("standby")
    }

    /**
     * Service teardown is not a normal DJ-session exit: remove process-local
     * DJ overlays even if a native processor is already failing or retiring.
     * Reapply the non-DJ sticky curve to any still-registered physical deck.
     */
    @JvmStatic
    @Synchronized
    fun resetDjDeckOverlaysForServiceTeardown() {
        val state = stickyState
        for (deckId in listOf("A", "B")) {
            djEqOverlays.remove(deckId)
            djDeckFilters.remove(deckId)
            handles.values.filter { it.deckId == deckId }.forEach { engine ->
                runCatching { applyEqForEngine(engine.handle, deckId, state) }
                    .onFailure { error ->
                        Log.w(TAG, "resetDjDeckOverlaysForServiceTeardown failed deck=$deckId handle=${engine.handle}", error)
                    }
            }
        }
    }

    private fun applyEqForEngine(handle: Long, deckId: String, state: StickyState) {
        val base = state.gainsDb
        val temporaryOverlay = temporaryEqOverlays[deckId]
        val djOverlay = djEqOverlays[deckId]
        val filter = djDeckFilters[deckId]
        nativeApi.setPreamp(handle, effectivePreampForEngine(state, deckId))

        // Keep the full 31-band Player/DJ EQ grid and append one dedicated
        // filter biquad. DSP capacity is 32, so no existing EQ band is sacrificed.
        val count = base?.size?.takeIf { it > 0 } ?: 31
        val centers = state.centersHz?.takeIf { base != null && it.size >= count }
            ?.copyOf(count) ?: defaultCenters(count)
        val hasFilter = filter != null
        val total = count + if (hasFilter) 1 else 0
        val frequencies = FloatArray(total)
        val gains = FloatArray(total)
        val qs = FloatArray(total)
        val types = IntArray(total)
        for (index in 0 until count) {
            frequencies[index] = centers[index].toFloat()
            gains[index] = ((base?.getOrNull(index) ?: 0.0) +
                (temporaryOverlay?.let { interpolateDb(it, centers[index]) } ?: 0.0) +
                (djOverlay?.let { interpolateDb(it, centers[index]) } ?: 0.0))
                .coerceIn(-24.0, 24.0).toFloat()
            qs[index] = state.eqQ?.getOrNull(index) ?: if (count >= 24) 4.3f else 1.4f
            types[index] = state.eqTypes?.getOrNull(index) ?: 0
        }
        if (filter != null) {
            frequencies[count] = filter.cutoffHz.toFloat()
            gains[count] = 0f
            qs[count] = 0.707f
            types[count] = filter.type
        }
        nativeApi.setParametricEqBands(handle, frequencies, gains, qs, types, true)
    }

    private fun interpolateDb(overlay: EqOverlay, frequencyHz: Double): Double {
        val pairs = overlay.centersHz.indices
            .map { overlay.centersHz[it] to overlay.gainsDb[it] }
            .sortedBy { it.first }
        if (frequencyHz <= pairs.first().first) return pairs.first().second
        if (frequencyHz >= pairs.last().first) return pairs.last().second
        for (index in 0 until pairs.lastIndex) {
            val (lowHz, lowDb) = pairs[index]
            val (highHz, highDb) = pairs[index + 1]
            if (frequencyHz in lowHz..highHz) {
                val fraction = (kotlin.math.ln(frequencyHz) - kotlin.math.ln(lowHz)) /
                    (kotlin.math.ln(highHz) - kotlin.math.ln(lowHz))
                return lowDb + (highDb - lowDb) * fraction
            }
        }
        return 0.0
    }

    private fun defaultEqQ(count: Int): FloatArray =
        FloatArray(count) { if (count >= 24) 4.3f else 1.4f }

    private fun defaultCenters(count: Int): DoubleArray =
        DoubleArray(count) { index ->
            20.0 * 1000.0.pow(index.toDouble() / (count - 1).coerceAtLeast(1))
        }

    private fun effectivePreamp(state: StickyState): Double =
        (state.preamp * if (state.dvcEnabled) 1.0 else state.linearGain).coerceIn(0.0, 4.0)

    /**
     * DJ EQ is a boost-capable filter stage. Reserve 1 dB of additional
     * inter-sample margin and attenuate the deck preamp by the largest positive
     * DJ-band gain before the EQ stage. This keeps bass boosts from exceeding
     * digital full scale without relying on the optional peak limiter.
     */
    private fun effectivePreampForEngine(state: StickyState, deckId: String): Double {
        val djOverlay = djEqOverlays[deckId]
            ?: return effectivePreamp(state)

        // Headroom must cover the curve the DSP actually receives, not just
        // the three DJ knob values. Player EQ and a live transition overlay
        // are summed into the same 31-band bank before the DJ overlay is added.
        val base = state.gainsDb
        val count = base?.size?.takeIf { it > 0 } ?: 31
        val centers = state.centersHz?.takeIf { base != null && it.size >= count }
            ?.copyOf(count) ?: defaultCenters(count)
        val temporaryOverlay = temporaryEqOverlays[deckId]
        var maxCompositeBoostDb = 0.0
        for (index in 0 until count) {
            val frequencyHz = centers[index]
            val compositeGainDb = (
                (base?.getOrNull(index) ?: 0.0) +
                    (temporaryOverlay?.let { interpolateDb(it, frequencyHz) } ?: 0.0) +
                    (interpolateDb(djOverlay, frequencyHz))
                ).coerceIn(-24.0, 24.0)
            maxCompositeBoostDb = maxOf(maxCompositeBoostDb, compositeGainDb)
        }

        // Keep 1 dB of inter-sample margin above the largest combined band
        // gain. The calculation is per physical deck and never touches the
        // normal Player path when no DJ EQ overlay is installed.
        val safetyMarginDb = if (maxCompositeBoostDb > 0.0) 1.0 else 0.0
        val headroomLinear = Math.pow(
            10.0,
            -(maxCompositeBoostDb + safetyMarginDb) / 20.0,
        )
        return (effectivePreamp(state) * headroomLinear).coerceIn(0.0, 4.0)
    }

    private fun applyStickyToHandle(handle: Long, deckId: String): Boolean {
        val state = stickyState
        try {
            nativeApi.setVolume(handle, state.linearGain)
            nativeApi.setProcessingEnabled(handle, state.dspEnabled)
            nativeApi.setDvc(handle, state.dvcEnabled, state.dvcDb, state.dvcSmoothing, state.dvcSmoothingMs)
            val gains = state.gainsDb
            if (gains != null && gains.isNotEmpty() || temporaryEqOverlays[deckId] != null || djEqOverlays[deckId] != null || djDeckFilters[deckId] != null) {
                applyEqForEngine(handle, deckId, state)
            } else {
                // With no persistent curve, a deck-local overlay can still
                // provide its own EQ curve. Otherwise keep the native EQ gate
                // enabled and leave the processor's flat default untouched.
                val overlay = temporaryEqOverlays[deckId]
                if (overlay != null) {
                    nativeApi.setParametricEqBands(
                        handle,
                        overlay.centersHz.map { it.toFloat() }.toFloatArray(),
                        overlay.gainsDb.map { it.toFloat() }.toFloatArray(),
                        defaultEqQ(overlay.gainsDb.size),
                        IntArray(overlay.gainsDb.size),
                        true,
                    )
                } else {
                    nativeApi.setEnabled(handle, state.eqEnabled && state.dspEnabled)
                }
            }
            nativeApi.setSpeakerMode(handle, state.speakerMode)
            nativeApi.setVirtualBass(handle, state.virtualBass)
            nativeApi.setPreamp(handle, effectivePreampForEngine(state, deckId))
            nativeApi.setLimiterCeiling(handle, state.limiterHigh, state.limiterLow)
            nativeApi.setCrossoverHz(handle, state.crossoverHz)
            nativeApi.setLimiterConfig(handle, state.limiterEnabled, state.limiterMode, state.limiterThresholdDb, state.limiterReleaseMs, state.limiterAttackMs, state.limiterLookaheadMs, state.limiterKneeDb)
            nativeApi.setDither(handle, state.ditherEnabled, state.ditherMode)
            nativeApi.setIntelligenceConfig(
                handle,
                state.headroomBassWeight, state.headroomPreampWeight, state.headroomGainWeight,
                state.autoPreampEnabled, state.autoPreampTargetDb,
                state.autoVirtualBassEnabled, state.autoVirtualBassTarget,
                state.silenceHygieneEnabled, state.silenceThresholdDb, state.silenceHoldMs,
            )
            nativeApi.setAutoDynamicsConfig(
                handle, state.autoBassEnabled, state.autoBassTargetDb,
                state.autoBassMarginDb, state.autoBassFreqHz, state.autoGainEnabled,
                state.autoGainTargetRmsDb, state.autoGainBiasDb, state.autoGainMaxBoostDb,
                state.autoGainMaxCutDb, state.autoGainWindowMs,
            )
            deckAnalysisHints[deckId]?.takeIf { deckTracks[deckId] == it.songId }?.let {
                applyAnalysisHint(handle, it)
            }
            deckAdaptiveEqPlans[deckId]?.takeIf {
                deckTracks[deckId] == it.songId && it.routeIdentity == currentRouteIdentity &&
                    it.deviceKind == currentDeviceKind
            }?.let { applyAdaptiveEqPlan(handle, it) }
        } catch (t: Throwable) {
            Log.w(TAG, "applySticky failed handle=$handle", t)
            return false
        }
        return true
    }
}
